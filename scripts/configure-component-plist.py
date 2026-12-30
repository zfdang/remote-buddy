#!/usr/bin/env python3
"""Configure pkgbuild components for unconditional atomic replacement.

Version-gated installs skip a bundle whose on-disk CFBundleVersion is newer than
the package's. When the app and privileged HID helper ship in one package, that
can leave them on mismatched helper protocols with no way for the user to recover
by installing the package. Every component must be replaced together.
"""
import argparse
import plistlib
from pathlib import Path

REQUIRED_COMPONENT_PATHS = {
    "com.zfdang.remote-buddy": "Applications/Remote Buddy.app",
    "com.zfdang.remote-buddy.mic": "Library/Audio/Plug-Ins/HAL/RemoteBuddyMic.driver",
    "com.zfdang.remote-buddy.hid-helper":
        "Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app",
}


def configure(path: Path, require_bundle_ids=()) -> None:
    unknown = sorted(set(require_bundle_ids) - set(REQUIRED_COMPONENT_PATHS))
    if unknown:
        raise SystemExit(f"Unknown required bundle IDs: {unknown}")
    with path.open("rb") as handle:
        components = plistlib.load(handle)
    if not components:
        raise SystemExit("No component bundles found in component plist")
    configured_paths = set()
    for component in components:
        component["BundleIsRelocatable"] = False
        component["BundleIsVersionChecked"] = False
        component["BundleHasStrictIdentifier"] = True
        # upgrade atomically replaces the bundle (and removes stale paths)
        # in addition to bypassing the version check above.
        component["BundleOverwriteAction"] = "upgrade"
        relative_path = component.get("RootRelativeBundlePath")
        if relative_path:
            configured_paths.add(relative_path)
    missing = sorted(
        REQUIRED_COMPONENT_PATHS[bundle_id]
        for bundle_id in require_bundle_ids
        if REQUIRED_COMPONENT_PATHS[bundle_id] not in configured_paths
    )
    if missing:
        raise SystemExit(f"Missing expected component bundles: {missing}")
    with path.open("wb") as handle:
        plistlib.dump(components, handle)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("components_plist", type=Path)
    parser.add_argument(
        "--require-bundle",
        action="append",
        choices=sorted(REQUIRED_COMPONENT_PATHS),
        default=[],
    )
    args = parser.parse_args()
    configure(args.components_plist, args.require_bundle)


if __name__ == "__main__":
    main()
