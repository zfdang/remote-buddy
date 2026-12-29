#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/architecture.sh"
cd "$root"
: "${RELEASE_TAG:?Run release-metadata.sh first}"
: "${RELEASE_PACKAGE_VERSION:?Run release-metadata.sh first}"
app="$root/dist/Remote Buddy.app"
driver="$root/dist/RemoteBuddyMic.driver"
hid_helper="$root/dist/Remote Buddy HID Helper.app"
codesign --verify --deep --strict "$app"
codesign --verify --deep --strict "$driver"
codesign --verify --deep --strict "$hid_helper"
work="$(mktemp -d "$root/.build/release-package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/payload/Applications" \
    "$work/payload/Library/Audio/Plug-Ins/HAL" \
    "$work/payload/Library/Application Support/RemoteBuddy" \
    "$work/payload/Library/LaunchDaemons" \
    "$work/scripts" "$root/dist/release"
ditto "$app" "$work/payload/Applications/Remote Buddy.app"
ditto "$driver" "$work/payload/Library/Audio/Plug-Ins/HAL/RemoteBuddyMic.driver"
ditto "$hid_helper" "$work/payload/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app"
cp Sources/RemoteBuddyHIDHelper/com.zfdang.remote-buddy.hid-helper.plist \
    "$work/payload/Library/LaunchDaemons/com.zfdang.remote-buddy.hid-helper.plist"
chmod 644 "$work/payload/Library/LaunchDaemons/com.zfdang.remote-buddy.hid-helper.plist"
cp scripts/driver-package/preinstall scripts/installation-common.sh "$work/scripts/"
cp scripts/app-package/postinstall "$work/scripts/postinstall"
cp scripts/driver-package/postinstall "$work/scripts/driver-postinstall"
cp scripts/hid-helper-package/preinstall "$work/scripts/hid-helper-preinstall"
cp scripts/hid-helper-package/postinstall "$work/scripts/hid-helper-postinstall"
chmod 755 "$work/scripts/preinstall"
chmod 755 "$work/scripts/postinstall"
chmod 755 "$work/scripts/driver-postinstall"
chmod 755 "$work/scripts/hid-helper-preinstall"
chmod 755 "$work/scripts/hid-helper-postinstall"
chmod 644 "$work/scripts/installation-common.sh"
# Disable bundle relocation: always update the canonical /Applications copy.
pkgbuild --analyze --root "$work/payload" "$work/components.plist"
python3 - "$work/components.plist" <<'PY'
import plistlib, sys
path = sys.argv[1]
with open(path, 'rb') as f:
    components = plistlib.load(f)
for component in components:
    component['BundleIsRelocatable'] = False
    component['BundleOverwriteAction'] = 'upgrade'
with open(path, 'wb') as f:
    plistlib.dump(components, f)
PY
pkgbuild --root "$work/payload" --component-plist "$work/components.plist" \
    --identifier com.zfdang.remote-buddy.installer --version "$RELEASE_PACKAGE_VERSION" \
    --min-os-version 14.0 --compression latest \
    --scripts "$work/scripts" --install-location / \
    "$work/component.pkg"
"$root/scripts/build-installer-product.sh" "$work/component.pkg" \
    "$root/dist/release/Remote_Buddy_${RELEASE_TAG}_macOS_${RELEASE_ARCH_LABEL}.pkg"
