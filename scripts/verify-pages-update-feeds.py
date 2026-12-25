#!/usr/bin/env python3
"""Verify Sparkle appcast feeds and mirrored installer packages for Pages."""
import argparse
import base64
import json
import hashlib
import re
import os
import subprocess
import tempfile
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

SPARKLE = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
PAGES_DOWNLOADS_BASE = 'https://remote.zfdang.com/downloads'
GITHUB_RELEASE_BASE = 'https://github.com/zfdang/remote-buddy/releases/download'
MAX_PAGES_FILE_BYTES = 25 * 1024 * 1024
MAX_RECENT_RELEASES = 10
MAX_RELEASE_NOTES_CHARS = 4000
MAX_RECENT_ENTRY_NOTES_CHARS = 2000
MACOS_TAG_RE = re.compile(r'^v[0-9]+-[0-9]+-[0-9]+\.[0-9]{3,4}$')
STANDALONE_COMPARE_LINK_RE = re.compile(r'^\[查看完整变化\]\(https?://[^)\s]+\)$')
GITHUB_PR_SUFFIX_RE = re.compile(
    r' by @[^\s]+ in https://github\.com/[^/\s]+/[^/\s]+/pull/(\d+)',
    re.IGNORECASE,
)
MARKDOWN_LINK_RE = re.compile(r'\[([^\]]+)\]\(https?://[^)\s]+\)')
MARKDOWN_ESCAPE_RE = re.compile(r'\\([\\`\*_\[\]<>])')


def normalize_release_notes(body, max_chars=MAX_RELEASE_NOTES_CHARS):
    """Clean GitHub Release markdown into compact, safe plain text for updater UIs."""
    if not body or not isinstance(body, str) or max_chars <= 0:
        return None

    normalized = body.replace('\r\n', '\n').replace('\r', '\n')
    cleaned = []
    previous_blank = True

    for raw_line in normalized.split('\n'):
        filtered = ''.join(
            ch for ch in raw_line if ch == '\t' or (ord(ch) >= 32 and ord(ch) != 127)
        )
        trimmed = filtered.strip()
        if not trimmed:
            if not previous_blank:
                cleaned.append('')
                previous_blank = True
            continue

        lowered = trimmed.lower()
        if (
            lowered == "## what's changed"
            or lowered.startswith('**full changelog**:')
            or STANDALONE_COMPARE_LINK_RE.fullmatch(trimmed)
        ):
            continue

        line = filtered.rstrip()
        if trimmed.startswith('* '):
            idx = line.find('*')
            if idx >= 0:
                line = line[:idx] + '-' + line[idx + 1:]

        line = GITHUB_PR_SUFFIX_RE.sub(r' (#\1)', line)
        line = MARKDOWN_LINK_RE.sub(r'\1', line)
        line = MARKDOWN_ESCAPE_RE.sub(r'\1', line)
        line = line.rstrip()
        if not line:
            continue

        cleaned.append(line)
        previous_blank = False

    while cleaned and not cleaned[-1]:
        cleaned.pop()

    result = '\n'.join(cleaned).strip()
    if not result:
        return None
    if len(result) > max_chars:
        result = result[:max(1, max_chars - 1)].rstrip() + '…'
    return result


def read_appcast_description(directory):
    """Fallback to the staged Sparkle appcast description when release JSON omits body."""
    for filename in ('appcast-arm64.xml', 'appcast-intel.xml'):
        path = Path(directory) / filename
        if not path.is_file():
            continue
        try:
            text = ET.parse(path).findtext('channel/item/description')
            normalized = normalize_release_notes(text)
            if normalized:
                return normalized
        except (ET.ParseError, OSError):
            continue
    return None


def normalize_recent_releases(raw_releases, limit=MAX_RECENT_RELEASES):
    """Filter and normalize recent stable macOS releases for multi-version changelogs."""
    if not isinstance(raw_releases, list):
        return []
    entries = []
    seen_tags = set()
    for item in raw_releases:
        if not isinstance(item, dict):
            continue
        if item.get('draft') or item.get('prerelease'):
            continue
        tag = (item.get('tag_name') or item.get('tagName') or '').strip()
        if not MACOS_TAG_RE.fullmatch(tag):
            continue
        tag_key = tag.lower()
        if tag_key in seen_tags:
            continue
        notes = normalize_release_notes(item.get('body') or item.get('notes'), MAX_RECENT_ENTRY_NOTES_CHARS)
        if not notes:
            continue
        seen_tags.add(tag_key)
        entry = {'tag': tag, 'notes': notes}
        published_at = item.get('published_at') or item.get('publishedAt')
        if isinstance(published_at, str) and published_at.strip():
            entry['publishedAt'] = published_at.strip()
        entries.append(entry)
        if len(entries) >= limit:
            break
    return entries


def _release_packages(release):
    tag = release['tagName']
    assets = {asset['name']: asset for asset in release.get('assets', [])}
    uninstaller_name = f'Remote_Buddy_Uninstaller_{tag}_macOS_universal.pkg'
    installers = {
        arch: f'Remote_Buddy_{tag}_macOS_{arch}.pkg'
        for arch in ('arm64', 'intel')
    }
    return tag, assets, installers, (uninstaller_name if uninstaller_name in assets else None)


def write_latest_manifest(directory, release, recent_releases=None):
    """Write downloads/latest.json from verified release metadata and staged files."""
    tag, assets, installers, uninstaller_name = _release_packages(release)
    downloads_dir = directory / 'downloads'
    downloads_dir.mkdir(parents=True, exist_ok=True)
    packages = {}
    for key, filename in [*installers.items(), *(([('uninstaller', uninstaller_name)]) if uninstaller_name else [])]:
        pkg_path = downloads_dir / filename
        size = pkg_path.stat().st_size if pkg_path.exists() else assets.get(filename, {}).get('size')
        entry = {'name': filename}
        if size is not None:
            entry['size'] = int(size)
        packages[key] = entry
    manifest = {
        'tag': tag,
        'releasesUrl': f'https://github.com/zfdang/remote-buddy/releases/tag/{tag}',
        'packages': packages,
    }
    if release.get('publishedAt'):
        manifest['publishedAt'] = release['publishedAt']
    notes = normalize_release_notes(release.get('body')) or read_appcast_description(directory)
    if notes:
        manifest['notes'] = notes
    normalized_recent = normalize_recent_releases(recent_releases) if recent_releases else []
    if notes and not any(item.get('tag', '').lower() == tag.lower() for item in normalized_recent):
        current_entry = {
            'tag': tag,
            'notes': normalize_release_notes(release.get('body'), MAX_RECENT_ENTRY_NOTES_CHARS)
            or normalize_release_notes(notes, MAX_RECENT_ENTRY_NOTES_CHARS)
            or notes,
        }
        if release.get('publishedAt'):
            current_entry['publishedAt'] = release['publishedAt']
        normalized_recent = [current_entry, *normalized_recent][:MAX_RECENT_RELEASES]
    if normalized_recent:
        manifest['recentReleases'] = normalized_recent
    manifest_path = downloads_dir / 'latest.json'
    manifest_path.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest_path


def rewrite_github_release_enclosures(directory, release):
    """Migrate a trusted GitHub Release appcast enclosure URL to the Pages mirror."""
    tag, _, installers, _ = _release_packages(release)
    for architecture, package in installers.items():
        path = directory / f'appcast-{architecture}.xml'
        if not path.exists():
            continue
        tree = ET.parse(path)
        enclosure = tree.find('channel/item/enclosure')
        if enclosure is None:
            continue
        github_url = f'{GITHUB_RELEASE_BASE}/{tag}/{package}'
        if enclosure.get('url') == github_url:
            enclosure.set('url', f'{PAGES_DOWNLOADS_BASE}/{package}')
            tree.write(path, encoding='utf-8', xml_declaration=True)


def verify_published_assets(directory, release):
    """Accept only a complete published feed/package set, including the uninstaller and GPL source archive metadata."""
    directory = Path(directory)
    tag, assets, installers, _ = _release_packages(release)
    expected = [*installers.values(), f'Remote_Buddy_Uninstaller_{tag}_macOS_universal.pkg',
                'appcast-arm64.xml', 'appcast-intel.xml']
    for filename in expected:
        asset = assets.get(filename)
        if asset is None:
            raise ValueError(f'Incomplete published release: missing {filename}')
        path = directory / filename
        if not path.is_file():
            raise FileNotFoundError(f'Missing downloaded published asset: {filename}')
        if path.stat().st_size != asset.get('size'):
            raise ValueError(f'Published asset size mismatch: {filename}')
        digest = asset.get('digest', '')
        if not isinstance(digest, str) or not re.fullmatch(r'sha256:[0-9a-f]{64}', digest):
            raise ValueError(f'Missing SHA-256 digest for published asset: {filename}')
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if digest != 'sha256:' + actual:
            raise ValueError(f'Published asset digest mismatch: {filename}')
    source_archive = f'Remote_Buddy_{tag}_sources.tar.gz'
    source_asset = assets.get(source_archive)
    if source_asset is None:
        raise ValueError(f'Incomplete published release: missing {source_archive}')
    if not isinstance(source_asset.get('size'), int) or source_asset['size'] <= 0:
        raise ValueError(f'Published source archive has invalid size: {source_archive}')
    source_digest = source_asset.get('digest', '')
    if not isinstance(source_digest, str) or not re.fullmatch(r'sha256:[0-9a-f]{64}', source_digest):
        raise ValueError(f'Missing SHA-256 digest for published asset: {source_archive}')


def verify_payload_signature(package_path, signature_b64, public_key_b64):
    """Verify package Ed25519 signature against public key."""
    if len(base64.b64decode(signature_b64, validate=True)) != 64:
        raise ValueError("Invalid signature length")

    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
        pub = Ed25519PublicKey.from_public_bytes(base64.b64decode(public_key_b64))
        pub.verify(base64.b64decode(signature_b64), package_path.read_bytes())
        return True
    except ImportError:
        pass

    if sys.platform.startswith('linux'):
        # OpenSSL 3 supports Ed25519 via pkeyutl on the Pages runner.
        with tempfile.TemporaryDirectory() as directory:
            public = Path(directory) / 'public.der'
            signature = Path(directory) / 'signature'
            public.write_bytes(bytes.fromhex('302a300506032b6570032100') +
                               base64.b64decode(public_key_b64, validate=True))
            signature.write_bytes(base64.b64decode(signature_b64, validate=True))
            subprocess.run(['openssl', 'pkeyutl', '-verify', '-rawin', '-pubin', '-keyform', 'DER',
                            '-inkey', public, '-in', package_path, '-sigfile', signature], check=True)
            return True

    verify_script = Path(__file__).with_name("verify-update-signature.swift")
    result = subprocess.run(
        ["swift", str(verify_script), public_key_b64, signature_b64, str(package_path)],
        capture_output=True,
        text=True
    )
    if result.returncode != 0:
        raise ValueError(f"Signature verification failed: {result.stderr.strip()}")
    return True


def verify(directory, release, *, require_packages=False, public_key=None):
    directory = Path(directory)
    tag, assets, installers, uninstaller_name = _release_packages(release)
    downloads_dir = directory / 'downloads'
    check_packages = public_key is not None or require_packages or downloads_dir.exists()
    signatures = {}
    enclosure_lengths = {}

    for architecture, package in installers.items():
        path = directory / f'appcast-{architecture}.xml'
        tree = ET.parse(path)
        item = tree.find('channel/item')
        if item is None:
            raise ValueError(f'Missing channel/item in {path.name}')
        short_version = item.findtext(f'{{{SPARKLE}}}shortVersionString')
        if short_version != tag:
            raise ValueError(f'{path.name} shortVersionString {short_version!r} does not match release {tag!r}')
        version = item.findtext(f'{{{SPARKLE}}}version', '')
        tag_suffix = tag.rsplit('.', 1)[-1]
        if (
            not version.isdigit()
            or int(version) <= 0
            or not tag_suffix.isdigit()
            or len(tag_suffix) not in (3, 4)
            or not version.zfill(len(tag_suffix)).endswith(tag_suffix)
        ):
            raise ValueError('Mismatched build version')
        if architecture == 'arm64' and item.findtext(f'{{{SPARKLE}}}hardwareRequirements') != 'arm64':
            raise ValueError('Missing Apple Silicon requirement')
        enclosure = item.find('enclosure')
        expected_url = f'{PAGES_DOWNLOADS_BASE}/{package}'
        if enclosure is None or enclosure.get('url') != expected_url:
            raise ValueError(f'{path.name} enclosure URL must match {expected_url}')
        if package not in assets:
            raise ValueError(f'Release metadata is missing expected asset {package}')
        asset = assets[package]
        if 'size' in asset:
            if int(asset['size']) > MAX_PAGES_FILE_BYTES:
                raise ValueError(
                    f'Mirrored package {package} exceeds GitHub Pages 25 MB limit ({asset["size"]} bytes)'
                )
            expected_length = str(asset['size'])
            if enclosure.get('length') != expected_length:
                raise ValueError(
                    f"Enclosure length mismatch: feed has {enclosure.get('length')}, release asset has {expected_length}"
                )
        enclosure_lengths[package] = enclosure.get('length')
        signatures[package] = enclosure.get(f'{{{SPARKLE}}}edSignature', '')
        if len(base64.b64decode(signatures[package], validate=True)) != 64:
            raise ValueError(f'{path.name} is missing a valid 64-byte Ed25519 signature')

    if check_packages:
        if not downloads_dir.is_dir():
            raise FileNotFoundError(f'Missing Pages downloads directory: {downloads_dir}')
        expected_files = list(installers.values())
        if uninstaller_name:
            expected_files.append(uninstaller_name)
        if public_key is not None:
            if len(base64.b64decode(public_key, validate=True)) != 32:
                raise ValueError('Expected a Sparkle Ed25519 public key')
            if {path.name for path in downloads_dir.glob('*.pkg')} != set(expected_files):
                raise ValueError('Mirror package set does not match the release')
        for filename in expected_files:
            pkg_path = downloads_dir / filename
            if not pkg_path.is_file():
                raise FileNotFoundError(f'Missing mirrored package in Pages downloads: {pkg_path.name}')
            actual_size = pkg_path.stat().st_size
            if actual_size > MAX_PAGES_FILE_BYTES:
                raise ValueError(
                    f'Mirrored package {filename} exceeds GitHub Pages 25 MB limit ({actual_size} bytes)'
                )
            asset = assets.get(filename, {})
            if 'size' in asset and actual_size != asset['size']:
                raise ValueError(
                    f'Mirrored package size mismatch for {filename}: got {actual_size}, release has {asset["size"]}'
                )
            if filename in enclosure_lengths and enclosure_lengths[filename] != str(actual_size):
                raise ValueError(
                    f'Mirrored package size mismatch vs appcast for {filename}: got {actual_size}, feed has {enclosure_lengths[filename]}'
                )
            if public_key is not None:
                digest = 'sha256:' + hashlib.sha256(pkg_path.read_bytes()).hexdigest()
                if asset.get('digest') != digest:
                    raise ValueError(f'Missing or mismatched release digest for {filename}')
                if filename in signatures:
                    verify_payload_signature(pkg_path, signatures[filename], public_key)
        manifest_path = downloads_dir / 'latest.json'
        if not manifest_path.is_file():
            raise FileNotFoundError('Missing downloads/latest.json manifest')
        manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
        if manifest.get('tag') != tag:
            raise ValueError(f'Manifest tag {manifest.get("tag")!r} does not match release {tag!r}')
        manifest_packages = manifest.get('packages') or {}
        for key, filename in [*installers.items(), *(([('uninstaller', uninstaller_name)]) if uninstaller_name else [])]:
            entry = manifest_packages.get(key) or {}
            if entry.get('name') != filename:
                raise ValueError(f'Manifest package {key!r} mismatch: expected {filename!r}, got {entry.get("name")!r}')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('directory', type=Path)
    parser.add_argument('release_json', type=Path)
    parser.add_argument('--verify-mirror', action='store_true')
    parser.add_argument('--require-packages', action='store_true')
    parser.add_argument('--published-assets', action='store_true')
    parser.add_argument('--write-manifest', action='store_true')
    parser.add_argument('--recent-releases-file', type=Path)
    parser.add_argument('--rewrite-github-enclosures', action='store_true')
    args = parser.parse_args()
    release = json.loads(args.release_json.read_text(encoding='utf-8'))
    recent_releases = None
    if args.recent_releases_file and args.recent_releases_file.is_file():
        try:
            recent_releases = json.loads(args.recent_releases_file.read_text(encoding='utf-8'))
        except (OSError, json.JSONDecodeError) as exc:
            print(f'Warning: Ignoring unreadable recent releases file ({exc}).', file=sys.stderr)
    if args.rewrite_github_enclosures:
        rewrite_github_release_enclosures(args.directory, release)
    if args.write_manifest:
        write_latest_manifest(args.directory, release, recent_releases=recent_releases)
        return
    if args.published_assets:
        verify_published_assets(args.directory, release)
    verify(args.directory, release, require_packages=args.require_packages,
           public_key=os.environ['SPARKLE_PUBLIC_KEY'] if args.verify_mirror else None)


if __name__ == '__main__':
    main()
