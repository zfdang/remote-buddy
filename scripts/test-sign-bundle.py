#!/usr/bin/env python3
"""Verify nested signing order, identity, symlinks and failure propagation."""
import json
import os
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('sign-bundle.sh').resolve()

class SigningTests(unittest.TestCase):
    def test_nested_code_is_signed_inside_out_with_the_release_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / 'Example App.app'
            framework = app / 'Contents/Frameworks/Example.framework'
            library = framework / 'Versions/A/Example'
            library.parent.mkdir(parents=True)
            library.write_bytes(bytes.fromhex('cffaedfe') + b'fixture')
            helper = framework / 'Versions/A/Helpers/Update.xpc'
            executable = helper / 'Contents/MacOS/Update'
            executable.parent.mkdir(parents=True)
            executable.write_bytes(bytes.fromhex('cffaedfe') + b'fixture')
            (framework / 'Versions/Current').symlink_to('A', target_is_directory=True)
            (framework / 'Example').symlink_to('Versions/Current/Example')
            log = root / 'calls.jsonl'
            codesign = root / 'codesign'
            codesign.write_text('#!/usr/bin/env python3\nimport json,os,sys\n'
                'with open(os.environ["SIGNING_TEST_LOG"], "a") as stream: stream.write(json.dumps(sys.argv[1:])+"\\n")\n'
                'if os.environ.get("SIGNING_TEST_FAIL") == sys.argv[-1]: sys.exit(1)\n')
            codesign.chmod(0o755)
            env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ['PATH'],
                SIGNING_TEST_LOG=str(log), CODE_SIGN_IDENTITY='fixed release certificate',
                CODE_SIGN_KEYCHAIN='/tmp/release-test.keychain')
            subprocess.run(['bash', str(SCRIPT), str(app)], env=env, check=True)
            calls = [json.loads(line) for line in log.read_text().splitlines()]
            signed = [call[-1] for call in calls]
            self.assertEqual(set(signed), {str(library), str(executable), str(helper), str(framework), str(app)})
            self.assertLess(signed.index(str(executable)), signed.index(str(helper)))
            self.assertLess(signed.index(str(helper)), signed.index(str(framework)))
            self.assertEqual(signed[-1], str(app))
            for call in calls:
                self.assertNotIn('--deep', call)
                self.assertEqual(call[call.index('--sign') + 1], env['CODE_SIGN_IDENTITY'])
                self.assertEqual(call[call.index('--keychain') + 1], env['CODE_SIGN_KEYCHAIN'])
            log.unlink()
            result = subprocess.run(['bash', str(SCRIPT), str(app)],
                env=dict(env, SIGNING_TEST_FAIL=str(executable)), capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn(str(app), [json.loads(line)[-1] for line in log.read_text().splitlines()])


    @unittest.skipUnless(sys.platform == 'darwin', 'requires Apple clang and codesign')
    def test_unsigned_intel_app_signs_after_its_embedded_xpc_service(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / 'Example.app'
            helper = app / 'Contents/XPCServices/ExampleHelper.xpc'
            source = root / 'fixture.c'
            source.write_text('int main(void) { return 0; }\n')
            for bundle, name, kind in [(app, 'Example', 'APPL'), (helper, 'ExampleHelper', 'XPC!')]:
                executable = bundle / 'Contents/MacOS' / name
                executable.parent.mkdir(parents=True)
                info = {
                    'CFBundleExecutable': name,
                    'CFBundleIdentifier': 'org.example.' + name.lower(),
                    'CFBundlePackageType': kind,
                    'CFBundleVersion': '1',
                }
                if kind == 'XPC!':
                    info['XPCService'] = {'ServiceType': 'Application'}
                (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
                subprocess.run(['/usr/bin/xcrun', 'clang', '-arch', 'x86_64', '-Wl,-no_adhoc_codesign',
                                str(source), '-o', str(executable)], check=True, capture_output=True)
                self.assertNotEqual(subprocess.run(['/usr/bin/codesign', '--display', str(executable)],
                                                  capture_output=True).returncode, 0)

            env = {**os.environ, 'CODE_SIGN_IDENTITY': '-', 'CODE_SIGN_KEYCHAIN': ''}
            result = subprocess.run(['bash', str(SCRIPT), str(app)], capture_output=True, text=True, env=env)
            self.assertEqual(result.returncode, 0, result.stderr)
            subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)],
                           check=True, capture_output=True)

if __name__ == '__main__':
    unittest.main()
