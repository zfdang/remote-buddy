#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/architecture.sh"
helper="$root/dist/Remote Buddy HID Helper.app"
[[ -d "$helper" ]] || { echo 'Run scripts/build-hid-helper.sh first' >&2; exit 1; }
test -s "$helper/Contents/MacOS/RemoteBuddyHIDHelper"
codesign --verify --deep --strict "$helper"
release_metadata="$("$root/scripts/release-metadata.sh")"
while IFS='=' read -r key value; do
    case "$key" in
        RELEASE_PACKAGE_VERSION) export "$key=$value" ;;
    esac
done <<< "$release_metadata"
version="${HID_HELPER_VERSION_OVERRIDE:-${RELEASE_PACKAGE_VERSION:-0.1.0}}"
work="$(mktemp -d "$root/.build/hid-helper-package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/payload/Library/Application Support/RemoteBuddy" \
    "$work/payload/Library/LaunchDaemons" \
    "$work/scripts"
ditto "$helper" "$work/payload/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app"
cp "$root/Sources/RemoteBuddyHIDHelper/com.zfdang.remote-buddy.hid-helper.plist" \
    "$work/payload/Library/LaunchDaemons/com.zfdang.remote-buddy.hid-helper.plist"
chmod 644 "$work/payload/Library/LaunchDaemons/com.zfdang.remote-buddy.hid-helper.plist"
cp "$root/scripts/hid-helper-package/"{preinstall,postinstall} "$work/scripts/"
cp "$root/scripts/installation-common.sh" "$work/scripts/installation-common.sh"
chmod 755 "$work/scripts/preinstall" "$work/scripts/postinstall"
chmod 644 "$work/scripts/installation-common.sh"
pkgbuild --analyze --root "$work/payload" "$work/components.plist"
python3 "$root/scripts/configure-component-plist.py" "$work/components.plist" \
    --require-bundle com.zfdang.remote-buddy.hid-helper
pkgbuild --root "$work/payload" --component-plist "$work/components.plist" \
    --identifier com.zfdang.remote-buddy.hid-helper.installer \
    --version "$version" --min-os-version 14.0 --compression latest \
    --scripts "$work/scripts" --install-location / \
    "$work/component.pkg"
/usr/sbin/pkgutil --expand "$work/component.pkg" "$work/expanded"
python3 - "$work/expanded/PackageInfo" <<'PYTHON'
import sys
from xml.etree import ElementTree

info = ElementTree.parse(sys.argv[1]).getroot()
if info.get('relocatable') != 'false' or info.findall('.//relocate/bundle'):
    sys.exit('HID helper bundle must install at its fixed location')
if info.findall('./bundle-version/bundle'):
    sys.exit('HID helper bundle must not be version-gated')
upgrade_ids = {b.get('id') for b in info.findall('./upgrade-bundle/bundle')}
if 'com.zfdang.remote-buddy.hid-helper' not in upgrade_ids:
    sys.exit('HID helper bundle must be atomically replaced on every install')
strict_ids = {b.get('id') for b in info.findall('./strict-identifier/bundle')}
if 'com.zfdang.remote-buddy.hid-helper' not in strict_ids:
    sys.exit('HID helper bundle must enforce strict bundle identifier matching')
PYTHON
"$root/scripts/build-installer-product.sh" "$work/component.pkg" "$root/dist/RemoteBuddy-HID-Helper.pkg"
echo 'Built unsigned, unnotarized experimental HID helper installer PKG.'
