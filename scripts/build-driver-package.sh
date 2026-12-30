#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/architecture.sh"
[[ -d "$root/dist/RemoteBuddyMic.driver" ]] || { echo 'Run scripts/build-driver.sh first' >&2; exit 1; }
test -s "$root/dist/RemoteBuddyMic.driver/Contents/MacOS/RemoteBuddyMic"
codesign --verify --deep --strict "$root/dist/RemoteBuddyMic.driver"
work="$(mktemp -d "$root/.build/driver-package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/payload/Library/Audio/Plug-Ins/HAL" "$work/scripts"
cp "$root/scripts/driver-package/"{preinstall,postinstall} "$root/scripts/installation-common.sh" "$work/scripts/"
chmod 755 "$work/scripts/"*
cp -R "$root/dist/RemoteBuddyMic.driver" "$work/payload/Library/Audio/Plug-Ins/HAL/"
pkgbuild --analyze --root "$work/payload" "$work/components.plist"
python3 "$root/scripts/configure-component-plist.py" "$work/components.plist" \
    --require-bundle com.zfdang.remote-buddy.mic
pkgbuild --root "$work/payload" --component-plist "$work/components.plist" \
    --identifier com.zfdang.remote-buddy.mic.installer \
    --version 0.1.7 --min-os-version 14.0 --compression latest \
    --scripts "$work/scripts" --install-location / "$work/component.pkg"
pkgutil --expand "$work/component.pkg" "$work/expanded"
python3 - "$work/expanded/PackageInfo" <<'PYTHON'
import sys
from xml.etree import ElementTree

info = ElementTree.parse(sys.argv[1]).getroot()
if info.get('relocatable') != 'false' or info.findall('.//relocate/bundle'):
    sys.exit('HAL driver must install at its fixed location')
if info.findall('./bundle-version/bundle'):
    sys.exit('HAL driver must not be version-gated')
upgrade_ids = {b.get('id') for b in info.findall('./upgrade-bundle/bundle')}
if 'com.zfdang.remote-buddy.mic' not in upgrade_ids:
    sys.exit('HAL driver must be atomically replaced on every install')
strict_ids = {b.get('id') for b in info.findall('./strict-identifier/bundle')}
if 'com.zfdang.remote-buddy.mic' not in strict_ids:
    sys.exit('HAL driver must enforce strict bundle identifier matching')
PYTHON
"$root/scripts/build-installer-product.sh" "$work/component.pkg" "$root/dist/RemoteBuddy-Microphone.pkg"
echo 'Built unsigned, unnotarized installer with a pre-install audio interruption notice.'
