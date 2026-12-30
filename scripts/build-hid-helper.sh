#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
release_metadata="$(scripts/release-metadata.sh)"
while IFS='=' read -r key value; do
    case "$key" in
        RELEASE_TAG|RELEASE_BUNDLE_VERSION|RELEASE_COMMIT_COUNT|RELEASE_PACKAGE_VERSION)
            export "$key=$value" ;;
    esac
done <<< "$release_metadata"
configuration="${CONFIGURATION:-release}"
source scripts/architecture.sh
scratch="${APP_BUILD_SCRATCH_PATH:-$root/.build/app-$BUILD_ARCH}"
swift_build_flags=(--disable-keychain --scratch-path "$scratch" -c "$configuration" --arch "$BUILD_ARCH")
if [[ "${SWIFT_BUILD_DISABLE_INDEX_STORE:-0}" == "1" ]]; then
    swift_build_flags+=(--disable-index-store)
fi
swift build "${swift_build_flags[@]}" --product RemoteBuddyHIDHelper
bin="$(swift build "${swift_build_flags[@]}" --show-bin-path)"
destination="${HID_HELPER_BUNDLE_DESTINATION:-$root/dist/Remote Buddy HID Helper.app}"
mkdir -p "$root/dist" "$(dirname "$destination")"
staging="$(mktemp -d "$root/dist/.hid-helper-build.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
helper="$staging/Remote Buddy HID Helper.app"
mkdir -p "$helper/Contents/MacOS" "$helper/Contents/Resources"
cp "$bin/RemoteBuddyHIDHelper" "$helper/Contents/MacOS/RemoteBuddyHIDHelper"
cp Sources/RemoteBuddyHIDHelper/Info.plist "$helper/Contents/Info.plist"
cp Resources/AppIcon.icns "$helper/Contents/Resources/AppIcon.icns"
cp LICENSE THIRD_PARTY_NOTICES.md "$helper/Contents/Resources/"
if [[ -n "${HID_HELPER_VERSION_OVERRIDE:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $HID_HELPER_VERSION_OVERRIDE" "$helper/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $HID_HELPER_VERSION_OVERRIDE" "$helper/Contents/Info.plist"
elif [[ -n "${RELEASE_BUNDLE_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $RELEASE_BUNDLE_VERSION" "$helper/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $RELEASE_COMMIT_COUNT" "$helper/Contents/Info.plist"
fi
if [[ "$configuration" == "release" ]]; then
    strip -x "$helper/Contents/MacOS/RemoteBuddyHIDHelper"
fi
"$root/scripts/sign-bundle.sh" "$helper"
rm -rf "$destination"
mv "$helper" "$destination"
printf 'Built %s\n' "$destination"
