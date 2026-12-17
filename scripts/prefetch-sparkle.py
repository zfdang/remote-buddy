#!/usr/bin/env python3
"""Seed SwiftPM only after validating the full digest of the pinned binary."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def prefetch(asset, directory):
    version = asset['version']
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
        raise ValueError('Invalid Sparkle version')
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / ('https___github_com_sparkle_project_Sparkle_releases_download_'
                          + version.replace('.', '_') + '_Sparkle_for_Swift_Package_Manager_zip')
    expected = asset.get('sha256')
    if not isinstance(expected, str) or not re.fullmatch('[0-9a-fA-F]{64}', expected):
        target.unlink(missing_ok=True)
        raise ValueError('Expected a complete SHA-256 digest for Sparkle')
    if target.is_file() and hashlib.sha256(target.read_bytes()).hexdigest() == expected.lower():
        return
    target.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(dir=directory) as temp:
        candidate = Path(temp) / 'Sparkle.zip'
        with candidate.open('wb') as stream:
            subprocess.run(['gh', 'api', f"repos/sparkle-project/Sparkle/releases/assets/{asset['assetID']}",
                            '-H', 'Accept: application/octet-stream'], stdout=stream, check=True)
        if hashlib.sha256(candidate.read_bytes()).hexdigest() != expected.lower():
            print('Sparkle download digest mismatch. Leaving the cache empty.', file=sys.stderr)
            return
        candidate.replace(target)


if __name__ == '__main__':
    prefetch(json.loads(Path(__file__).with_name('sparkle-release-asset.json').read_text()),
             Path.home() / 'Library/Caches/org.swift.swiftpm/artifacts')
