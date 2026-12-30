#!/usr/bin/env python3
"""Build, verify, package, and optionally install Remote Buddy HID Helper with the pinned signing identity."""
import argparse
import base64
from importlib.util import module_from_spec, spec_from_file_location
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent


def load_signing_verifier():
    spec = spec_from_file_location('verify_release_signing', ROOT / 'scripts/verify-release-signing.py')
    module = module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def build_and_package(identity_directory, configuration, with_app=False):
    archive = identity_directory / 'release-signing.p12'
    password = identity_directory / 'password.txt'
    if not archive.is_file() or not password.is_file():
        raise RuntimeError('The existing signing identity and password are required; no new identity was generated.')
    temporary = Path(tempfile.mkdtemp(prefix='remote-buddy-hid-helper-signing-'))
    environment_file = temporary / 'environment'
    # Use Apple's PKCS#12-compatible tools rather than an unrelated Python env's OpenSSL.
    local_environment = dict(os.environ, PATH='/usr/bin:/usr/sbin:/bin:' + os.environ.get('PATH', ''))
    for key in ('MACOS_SIGNING_P12_BASE64', 'MACOS_SIGNING_P12_PASSWORD'):
        local_environment.pop(key, None)
    setup_environment = dict(
        local_environment,
        RUNNER_TEMP=str(temporary),
        GITHUB_ENV=str(environment_file),
    )
    credentials = dict(
        MACOS_SIGNING_P12_BASE64=base64.b64encode(archive.read_bytes()).decode(),
        MACOS_SIGNING_P12_PASSWORD=password.read_text().strip(),
    )
    helper = ROOT / 'scripts/release-signing-keychain.py'
    cleanup_environment = dict(local_environment, RUNNER_TEMP=str(temporary))
    try:
        subprocess.run(
            [sys.executable, str(helper), '--credentials-stdin', 'setup'],
            env=setup_environment,
            input=json.dumps(credentials).encode(),
            check=True,
        )
        build_environment = dict(local_environment, CONFIGURATION=configuration)
        # Signing credentials belong only to setup, never to compiler or package scripts.
        for key in ('MACOS_SIGNING_P12_BASE64', 'MACOS_SIGNING_P12_PASSWORD'):
            build_environment.pop(key, None)
        signing_environment = {}
        for line in environment_file.read_text().splitlines():
            key, value = line.split('=', 1)
            if key not in ('CODE_SIGN_IDENTITY', 'CODE_SIGN_KEYCHAIN') or not value:
                raise RuntimeError('Unexpected signing environment field')
            signing_environment[key] = value
        if signing_environment.keys() != {'CODE_SIGN_IDENTITY', 'CODE_SIGN_KEYCHAIN'}:
            raise RuntimeError('Fixed signing identity was not prepared')
        build_environment.update(signing_environment)

        scripts = ['build-hid-helper.sh']
        if with_app:
            scripts.append('build-app.sh')
        for script in scripts:
            subprocess.run(['bash', str(ROOT / 'scripts' / script)], cwd=ROOT, env=build_environment, check=True)

        subprocess.run(
            [sys.executable, str(ROOT / 'scripts/verify-release-signing.py'), '--hid-helper-only'],
            cwd=ROOT,
            env=build_environment,
            check=True,
        )
        if with_app:
            load_signing_verifier().verify(ROOT / 'dist/Remote Buddy.app', 'com.zfdang.remote-buddy')

        subprocess.run(
            ['bash', str(ROOT / 'scripts/build-hid-helper-package.sh')],
            cwd=ROOT,
            env=build_environment,
            check=True,
        )
    finally:
        subprocess.run([sys.executable, str(helper), 'cleanup'], env=cleanup_environment, check=False)
        if (temporary / 'remote-buddy-signing/state.json').exists():
            print(f'Signing cleanup needs a retry; recovery state retained at {temporary}', file=sys.stderr)
        else:
            shutil.rmtree(temporary)


def install_helper_package():
    pkg_path = ROOT / 'dist/RemoteBuddy-HID-Helper.pkg'
    subprocess.run(['sudo', '/usr/sbin/installer', '-pkg', str(pkg_path), '-target', '/'], check=True)

    info_plist = '/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app/Contents/Info.plist'
    short_version = subprocess.run(
        ['/usr/libexec/PlistBuddy', '-c', 'Print :CFBundleShortVersionString', info_plist],
        capture_output=True, text=True, check=False,
    ).stdout.strip()
    build_version = subprocess.run(
        ['/usr/libexec/PlistBuddy', '-c', 'Print :CFBundleVersion', info_plist],
        capture_output=True, text=True, check=False,
    ).stdout.strip()
    print(f'Installed Remote Buddy HID Helper: {short_version} ({build_version})')

    launchctl = subprocess.run(
        ['/bin/launchctl', 'print', 'system/com.zfdang.remote-buddy.hid-helper'],
        capture_output=True, text=True, check=False,
    )
    wanted = ('state =', 'pid =', 'minimum runtime', 'exit timeout', 'last exit code')
    for line in (launchctl.stdout + launchctl.stderr).splitlines():
        if any(token in line for token in wanted):
            print(line)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        '--identity-directory',
        type=Path,
        default=Path.home() / 'Library/Application Support/RemoteBuddySigning',
    )
    parser.add_argument('--configuration', choices=('debug', 'release'), default='debug')
    parser.add_argument(
        '--with-app',
        action='store_true',
        help='Also rebuild and verify dist/Remote Buddy.app using the same signing session.',
    )
    parser.add_argument(
        '--no-install',
        action='store_true',
        help='Build, verify, and package dist/RemoteBuddy-HID-Helper.pkg without running sudo installer.',
    )
    arguments = parser.parse_args()
    try:
        build_and_package(
            arguments.identity_directory,
            arguments.configuration,
            with_app=arguments.with_app,
        )
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError):
        # Exception details or child environments can contain credentials.
        print('Fixed-identity HID helper build failed; signing credentials were not printed.', file=sys.stderr)
        return 1
    if not arguments.no_install:
        install_helper_package()
    return 0


if __name__ == '__main__':
    sys.exit(main())
