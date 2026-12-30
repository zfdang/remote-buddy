#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/architecture.sh"
: "${RELEASE_TAG:?Run release-metadata.sh first}"
work="$(mktemp -d "$root/.build/verify-package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
pkgutil --expand-full "$root/dist/release/Remote_Buddy_${RELEASE_TAG}_macOS_${RELEASE_ARCH_LABEL}.pkg" "$work/expanded"
python3 - "$work/expanded/Distribution" "$BUILD_ARCH" <<'PYTHON'
import sys
import xml.etree.ElementTree as ET
options = ET.parse(sys.argv[1]).getroot().find('options')
assert options is not None and options.get('hostArchitectures') == sys.argv[2], 'Installer architecture mismatch'
PYTHON
component="$work/expanded/RemoteBuddyPayload.pkg"
test -s "$work/expanded/Resources/ReadMe.html"
app="$component/Payload/Applications/Remote Buddy.app"
driver="$component/Payload/Library/Audio/Plug-Ins/HAL/RemoteBuddyMic.driver"
hid_helper="$component/Payload/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app"
hid_plist="$component/Payload/Library/LaunchDaemons/com.zfdang.remote-buddy.hid-helper.plist"
test -s "$app/Contents/MacOS/RemoteBuddy"
test -s "$driver/Contents/MacOS/RemoteBuddyMic"
test -s "$hid_helper/Contents/MacOS/RemoteBuddyHIDHelper"
test -s "$hid_plist"
test -x "$component/Scripts/postinstall"
cmp "$root/scripts/app-package/postinstall" "$component/Scripts/postinstall"
cmp "$root/scripts/driver-package/postinstall" "$component/Scripts/driver-postinstall"
cmp "$root/scripts/driver-package/preinstall" "$component/Scripts/preinstall"
cmp "$root/scripts/hid-helper-package/preinstall" "$component/Scripts/hid-helper-preinstall"
cmp "$root/scripts/hid-helper-package/postinstall" "$component/Scripts/hid-helper-postinstall"
cmp "$root/scripts/installation-common.sh" "$component/Scripts/installation-common.sh"
python3 "$root/scripts/verify-onboarding-resources.py" "$app/Contents/Resources"
codesign --verify --deep --strict "$app"
codesign --verify --deep --strict "$driver"
codesign --verify --deep --strict "$hid_helper"
[[ "$(lipo -archs "$app/Contents/MacOS/RemoteBuddy")" == "$BUILD_ARCH" ]]
[[ "$(lipo -archs "$driver/Contents/MacOS/RemoteBuddyMic")" == "$BUILD_ARCH" ]]
[[ "$(lipo -archs "$hid_helper/Contents/MacOS/RemoteBuddyHIDHelper")" == "$BUILD_ARCH" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" == "$RELEASE_COMMIT_COUNT" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :BuddyReleaseVersion' "$app/Contents/Info.plist")" == "$RELEASE_TAG" ]]
python3 - "$component/PackageInfo" <<'PYTHON'
import sys
import xml.etree.ElementTree as ET
info = ET.parse(sys.argv[1]).getroot()
expected = {
    'com.zfdang.remote-buddy',
    'com.zfdang.remote-buddy.mic',
    'com.zfdang.remote-buddy.hid-helper',
}
version_gated = {b.get('id') for b in info.findall('./bundle-version/bundle')}
upgraded = {b.get('id') for b in info.findall('./upgrade-bundle/bundle')}
strict_ids = {b.get('id') for b in info.findall('./strict-identifier/bundle')}
assert info.get('relocatable') == 'false' and not info.findall('.//relocate/bundle'), \
    'Bundled components must not be relocatable'
assert not version_gated, f'Version-gated bundles must be disabled: {sorted(version_gated)}'
assert expected <= upgraded, f'Missing atomic replacement: {sorted(expected - upgraded)}'
assert expected <= strict_ids, f'Missing strict identifier check: {sorted(expected - strict_ids)}'
PYTHON
echo 'Verified architecture-specific app, HAL driver, HID helper, version and installation scripts.'
