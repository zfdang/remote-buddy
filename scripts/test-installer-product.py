#!/usr/bin/env python3
"""Build and inspect an inert package; never install it or restart Core Audio."""
from pathlib import Path
import importlib.util
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location(
    'configure_component_plist', ROOT / 'scripts/configure-component-plist.py')
configure_component_plist = importlib.util.module_from_spec(spec)
spec.loader.exec_module(configure_component_plist)
configure = configure_component_plist.configure

@unittest.skipUnless(all(shutil.which(t) for t in ('pkgbuild', 'productbuild', 'pkgutil')), 'macOS packaging tools required')
class InstallerNoticeTests(unittest.TestCase):
    def test_notice_precedes_install_and_payload_identity_survives(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            # Reproduce a fresh CI checkout before Swift creates .build.
            checkout = work / 'fresh checkout'
            scripts = checkout / 'scripts'
            scripts.mkdir(parents=True)
            helper = scripts / 'build-installer-product.sh'
            shutil.copy2(ROOT / 'scripts/build-installer-product.sh', helper)
            shutil.copy2(ROOT / 'scripts/architecture.sh', scripts / 'architecture.sh')
            shutil.copytree(ROOT / 'scripts/installer-resources', scripts / 'installer-resources')
            self.assertFalse((checkout / '.build').exists())
            component, product = work / 'component.pkg', work / 'product.pkg'
            subprocess.run(['pkgbuild', '--nopayload', '--identifier', 'com.example.inert-test',
                            '--version', '1.0', str(component)], check=True)
            subprocess.run([str(helper), str(component), str(product)],
                           env={**os.environ, 'BUILD_ARCH': 'arm64'}, check=True)
            subprocess.run(['pkgutil', '--expand-full', str(product), str(work / 'expanded')],
                           check=True)
            self.assertFalse((checkout / '.build').exists())
            expanded = work / 'expanded'
            distribution = ET.parse(expanded / 'Distribution').getroot()
            self.assertEqual(distribution.find('options').get('hostArchitectures'), 'arm64')
            self.assertEqual(distribution.find('options').get('rootVolumeOnly'), 'true')
            domains = distribution.find('domains')
            self.assertIsNotNone(domains)
            self.assertEqual(domains.get('enable_localSystem'), 'true')
            self.assertEqual(domains.get('enable_currentUserHome'), 'false')
            self.assertEqual(domains.get('enable_anywhere'), 'false')
            self.assertEqual(distribution.find('readme').get('file'), 'ReadMe.html')
            notice = (expanded / 'Resources/ReadMe.html').read_text()
            self.assertIn('all system playback and recording', notice)
            self.assertIn('系统全部播放和录音', notice)
            self.assertLess(notice.index('安装前请确认'), notice.index('Before installing'))
            self.assertIn('not notarized', notice)
            intel_product = work / 'intel.pkg'
            subprocess.run([str(helper), str(component), str(intel_product)],
                           env={**os.environ, 'BUILD_ARCH': 'x86_64'}, check=True)
            subprocess.run(['pkgutil', '--expand', str(intel_product), str(work / 'intel')], check=True)
            self.assertEqual(ET.parse(work / 'intel/Distribution').getroot().find('options').get('hostArchitectures'), 'x86_64')
            info = ET.parse(expanded / 'RemoteBuddyPayload.pkg/PackageInfo').getroot()
            self.assertEqual(info.get('identifier'), 'com.example.inert-test')
            self.assertEqual(info.get('version'), '1.0')

    def test_components_replace_bundles_without_version_gating(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            bundle = work / 'root' / 'Applications' / 'Test.app'
            (bundle / 'Contents/MacOS').mkdir(parents=True)
            (bundle / 'Contents/MacOS/Test').write_text('binary')
            (bundle / 'Contents/Info.plist').write_text(
                '<?xml version="1.0" encoding="UTF-8"?>'
                '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
                '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
                '<plist version="1.0"><dict>'
                '<key>CFBundleIdentifier</key><string>com.example.Test</string>'
                '<key>CFBundleVersion</key><string>1264</string>'
                '<key>CFBundleShortVersionString</key><string>26.12.30</string>'
                '</dict></plist>'
            )
            components = work / 'components.plist'
            subprocess.run(['pkgbuild', '--analyze', '--root', str(work / 'root'), str(components)],
                           check=True, capture_output=True)
            with self.assertRaises(SystemExit):
                configure(components, ['com.zfdang.remote-buddy'])
            configure(components)
            package, expanded = work / 'component.pkg', work / 'expanded'
            subprocess.run(['pkgbuild', '--root', str(work / 'root'),
                            '--component-plist', str(components),
                            '--identifier', 'com.example.Test.installer',
                            '--version', '1.0', str(package)],
                           check=True, capture_output=True)
            subprocess.run(['pkgutil', '--expand', str(package), str(expanded)],
                           check=True, capture_output=True)
            info = ET.parse(expanded / 'PackageInfo').getroot()
            self.assertEqual(info.get('relocatable'), 'false')
            self.assertEqual(info.findall('.//relocate/bundle'), [])
            self.assertEqual(info.findall('./bundle-version/bundle'), [])
            self.assertEqual(
                {b.get('id') for b in info.findall('./upgrade-bundle/bundle')},
                {'com.example.Test'},
            )
            self.assertEqual(
                {b.get('id') for b in info.findall('./strict-identifier/bundle')},
                {'com.example.Test'},
            )

    def test_configure_component_plist_rejects_empty_and_unknown_bundles(self):
        import plistlib
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            empty_plist = work / 'empty.plist'
            with empty_plist.open('wb') as handle:
                plistlib.dump([], handle)
            with self.assertRaises(SystemExit):
                configure(empty_plist)

            valid_plist = work / 'valid.plist'
            with valid_plist.open('wb') as handle:
                plistlib.dump([
                    {'RootRelativeBundlePath': 'Applications/Remote Buddy.app'}
                ], handle)
            with self.assertRaises(SystemExit):
                configure(valid_plist, ['com.example.unknown'])
            configure(valid_plist, ['com.zfdang.remote-buddy'])
            with valid_plist.open('rb') as handle:
                updated = plistlib.load(handle)
            self.assertEqual(updated, [{
                'RootRelativeBundlePath': 'Applications/Remote Buddy.app',
                'BundleIsRelocatable': False,
                'BundleIsVersionChecked': False,
                'BundleHasStrictIdentifier': True,
                'BundleOverwriteAction': 'upgrade',
            }])

if __name__ == '__main__':
    unittest.main()
