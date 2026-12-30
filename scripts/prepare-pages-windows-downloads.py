#!/usr/bin/env python3
"""Mirror the latest Remote Buddy for Windows release zip into pages/downloads/."""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import zipfile

DEFAULT_WINDOWS_REPO = "zfdang/remote-buddy-windows"
DEFAULT_LIVE_BASE_URL = "https://remote.zfdang.com/downloads"
MAX_WINDOWS_PACKAGE_BYTES = 100 * 1024 * 1024
MAX_SIGNATURE_BYTES = 64 * 1024
MAX_RECENT_RELEASES = 10
MAX_RELEASE_NOTES_CHARS = 4000
MAX_RECENT_ENTRY_NOTES_CHARS = 2000
SIGNATURE_VERSION = 1
SIGNATURE_ALGORITHM = "ecdsa-p256-sha256"
REQUIRED_SIGNED_FILES = ("RemoteBuddy.App.exe", "RemoteBuddyHidTap.dll")
SUPPORTED_ARCHES = ("x64", "arm64")
ASSET_NAME_RE = re.compile(r"^Remote_Buddy_Windows_.*_(?:x64|arm64)\.zip$")
SHA256_HEX_RE = re.compile(r"^[0-9a-fA-F]{64}$")
SHA256_DIGEST_RE = re.compile(r"^sha256:([0-9a-fA-F]{64})$")
KEY_ID_RE = re.compile(r"^[a-zA-Z0-9._-]{1,32}$")
WINDOWS_TAG_RE = re.compile(r"^v[0-9]+-[0-9]+-[0-9]+\.[0-9]+$")
STANDALONE_COMPARE_LINK_RE = re.compile(r"^\[查看完整变化\]\(https?://[^)\s]+\)$")
GITHUB_PR_SUFFIX_RE = re.compile(
    r" by @[^\s]+ in https://github\.com/[^/\s]+/[^/\s]+/pull/(\d+)",
    re.IGNORECASE,
)
MARKDOWN_LINK_RE = re.compile(r"\[([^\]]+)\]\(https?://[^)\s]+\)")
MARKDOWN_ESCAPE_RE = re.compile(r"\\([\\`\*_\[\]<>])")


def normalize_release_notes(
    body: str | None,
    max_chars: int = MAX_RELEASE_NOTES_CHARS,
) -> str | None:
    """Clean GitHub Release markdown into compact, safe plain text for the updater UI."""
    if not body or not isinstance(body, str) or max_chars <= 0:
        return None

    normalized = body.replace("\r\n", "\n").replace("\r", "\n")
    cleaned: list[str] = []
    previous_blank = True

    for raw_line in normalized.split("\n"):
        filtered = "".join(
            ch for ch in raw_line if ch == "\t" or (ord(ch) >= 32 and ord(ch) != 127)
        )
        trimmed = filtered.strip()
        if not trimmed:
            if not previous_blank:
                cleaned.append("")
                previous_blank = True
            continue

        lowered = trimmed.lower()
        if (
            lowered.startswith("remote buddy for windows automated release ")
            or lowered == "## what's changed"
            or lowered.startswith("**full changelog**:")
            or STANDALONE_COMPARE_LINK_RE.fullmatch(trimmed)
        ):
            continue

        line = filtered.rstrip()
        if trimmed.startswith("* "):
            idx = line.find("*")
            if idx >= 0:
                line = line[:idx] + "-" + line[idx + 1 :]

        line = GITHUB_PR_SUFFIX_RE.sub(r" (#\1)", line)
        line = MARKDOWN_LINK_RE.sub(r"\1", line)
        line = MARKDOWN_ESCAPE_RE.sub(r"\1", line)
        line = line.rstrip()
        if not line:
            continue

        cleaned.append(line)
        previous_blank = False

    while cleaned and not cleaned[-1]:
        cleaned.pop()

    result = "\n".join(cleaned).strip()
    if not result:
        return None
    if len(result) > max_chars:
        result = result[: max(1, max_chars - 1)].rstrip() + "…"
    return result


def _validate_safe_basename(name: str) -> None:
    if (
        not name
        or name in (".", "..")
        or "/" in name
        or "\\" in name
        or Path(name).name != name
    ):
        raise ValueError(f"Unsafe asset filename: {name!r}")


def select_optional_windows_asset(release: dict, arch: str = "x64") -> dict | None:
    """Select the Windows zip asset for the given architecture from release metadata, if present."""
    if arch not in SUPPORTED_ARCHES:
        raise ValueError(f"Unsupported Windows architecture: {arch!r}")

    tag = (release.get("tagName") or "").strip()
    if not WINDOWS_TAG_RE.fullmatch(tag):
        raise ValueError(f"Invalid or missing release tagName: {tag!r}")

    raw_assets = release.get("assets") or []
    assets = [
        asset
        for asset in raw_assets
        if isinstance(asset, dict) and isinstance(asset.get("name"), str)
    ]

    exact_name = f"Remote_Buddy_Windows_{tag}_{arch}.zip"
    selected = next((a for a in assets if a["name"] == exact_name), None)
    if selected is None:
        if any(ASSET_NAME_RE.fullmatch(a["name"]) and a["name"].endswith(f"_{arch}.zip") for a in assets):
            raise ValueError(f"Windows {arch} zip does not match release tag {tag}")
        if select_windows_signature_asset(release, tag, arch) is not None:
            raise ValueError(f"Windows {arch} signature has no matching zip")
        return None

    _validate_safe_basename(selected["name"])
    if selected.get("size") is not None:
        size = int(selected["size"])
        if size <= 0 or size > MAX_WINDOWS_PACKAGE_BYTES:
            raise ValueError(
                f"Windows asset {selected['name']} size {size} exceeds 100 MB limit"
            )

    return selected


def select_windows_asset(release: dict, arch: str = "x64") -> tuple[str, dict]:
    """Select the required Windows zip asset for the given architecture from release metadata."""
    tag = (release.get("tagName") or "").strip()
    selected = select_optional_windows_asset(release, arch=arch)
    if selected is None:
        raise ValueError(f"Release {tag} has no matching Windows {arch} zip asset")
    return tag, selected


def verify_downloaded_asset(path: Path, asset: dict) -> int:
    """Verify file existence, size limits, expected size, and required SHA-256 digest."""
    if not path.is_file():
        raise FileNotFoundError(f"Missing downloaded Windows package: {path}")

    actual_size = path.stat().st_size
    if actual_size <= 0 or actual_size > MAX_WINDOWS_PACKAGE_BYTES:
        raise ValueError(
            f"Windows package {path.name} size {actual_size} exceeds 100 MB limit"
        )

    if asset.get("size") is not None:
        expected_size = int(asset["size"])
        if actual_size != expected_size:
            raise ValueError(
                f"Size mismatch for {path.name}: got {actual_size}, expected {expected_size}"
            )

    digest = asset.get("digest")
    if not digest:
        raise ValueError(f"Missing SHA-256 digest for {path.name}")
    if not isinstance(digest, str):
        raise ValueError(f"Invalid digest type for {path.name}: {digest!r}")
    match = SHA256_DIGEST_RE.fullmatch(digest.strip())
    if not match:
        raise ValueError(f"Unsupported digest format for {path.name}: {digest!r}")
    expected_hex = match.group(1).lower()
    hasher = hashlib.sha256()
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            hasher.update(chunk)
    actual_hex = hasher.hexdigest()
    if actual_hex != expected_hex:
        raise ValueError(
            f"SHA-256 mismatch for {path.name}: got {actual_hex}, expected {expected_hex}"
        )

    return actual_size


def select_windows_signature_asset(release: dict, tag: str, arch: str = "x64") -> dict | None:
    """Select the sibling ECDSA signature manifest asset for a Windows release, if present."""
    if arch not in SUPPORTED_ARCHES:
        raise ValueError(f"Unsupported Windows architecture: {arch!r}")
    expected_name = f"Remote_Buddy_Windows_{tag}_{arch}.sig.json"
    for asset in release.get("assets") or []:
        if not isinstance(asset, dict):
            continue
        if asset.get("name") != expected_name:
            continue
        _validate_safe_basename(expected_name)
        if asset.get("size") is not None:
            size = int(asset["size"])
            if size <= 0 or size > MAX_SIGNATURE_BYTES:
                raise ValueError(
                    f"Windows signature asset {expected_name} size {size} exceeds {MAX_SIGNATURE_BYTES} bytes limit"
                )
        return asset
    return None


def require_dual_release_signatures(release: dict, tag: str) -> None:
    for arch in SUPPORTED_ARCHES:
        if select_windows_signature_asset(release, tag, arch) is None:
            raise ValueError(f"Missing Windows {arch} signature for dual release {tag}")


def build_canonical_update_signature_payload(
    key_id: str,
    tag: str,
    package_name: str,
    package_size: int,
    package_sha256: str,
    files: dict[str, str],
) -> bytes:
    """Build the deterministic UTF-8 payload signed by ECDSA P-256."""
    lines = [
        "remote-buddy-windows-update-v1",
        f"key-id:{key_id}",
        f"tag:{tag}",
        f"package:{package_name}",
        f"package-size:{int(package_size)}",
        f"package-sha256:{package_sha256.lower()}",
    ]
    for rel_path in sorted(files.keys()):
        lines.append(f"file:{rel_path}:{files[rel_path].lower()}")
    return ("\n".join(lines) + "\n").encode("utf-8")


def normalize_spki_public_key_pem(raw_key: str) -> str:
    """Normalize a PEM or raw Base64 SPKI public key into standard PEM format."""
    stripped = (raw_key or "").strip()
    if not stripped:
        raise ValueError("Empty Windows update signing public key")
    if "-----BEGIN PUBLIC KEY-----" in stripped:
        return stripped if stripped.endswith("\n") else stripped + "\n"
    compact = "".join(stripped.split())
    try:
        base64.b64decode(compact, validate=True)
    except Exception as exc:
        raise ValueError("Invalid Base64 in Windows update signing public key") from exc
    wrapped = "\n".join(compact[i : i + 64] for i in range(0, len(compact), 64))
    return f"-----BEGIN PUBLIC KEY-----\n{wrapped}\n-----END PUBLIC KEY-----\n"


def verify_ecdsa_signature(public_key_raw: str, payload: bytes, signature_b64: str) -> None:
    """Verify an RFC 3279 DER ECDSA-SHA256 signature using openssl."""
    try:
        sig_bytes = base64.b64decode(signature_b64.strip(), validate=True)
    except Exception as exc:
        raise ValueError("Invalid Base64 in Windows update signature") from exc
    if not sig_bytes:
        raise ValueError("Empty Windows update signature")
    pub_pem = normalize_spki_public_key_pem(public_key_raw)
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        pub_path = tmp_dir / "pub.pem"
        payload_path = tmp_dir / "payload.txt"
        sig_path = tmp_dir / "sig.der"
        pub_path.write_text(pub_pem, encoding="ascii")
        payload_path.write_bytes(payload)
        sig_path.write_bytes(sig_bytes)
        proc = subprocess.run(
            [
                "openssl",
                "dgst",
                "-sha256",
                "-verify",
                str(pub_path),
                "-signature",
                str(sig_path),
                str(payload_path),
            ],
            capture_output=True,
            text=True,
            timeout=30,
        )
        if proc.returncode != 0:
            detail = (proc.stderr or proc.stdout).strip() or f"exit {proc.returncode}"
            raise ValueError(f"Windows update ECDSA signature verification failed: {detail}")


def _validate_signed_file_path(path: str) -> None:
    if (
        not path
        or path.startswith("/")
        or "\\" in path
        or ".." in path.split("/")
        or any(part in ("", ".") for part in path.split("/"))
    ):
        raise ValueError(f"Invalid signed file path: {path!r}")


def verify_zip_signed_files(zip_path: Path, files: dict[str, str]) -> None:
    """Verify that every signed binary exists in the ZIP and matches its SHA-256."""
    with zipfile.ZipFile(zip_path, "r") as archive:
        entries = {info.filename.replace("\\", "/"): info for info in archive.infolist() if not info.is_dir()}
        for rel_path, expected_hex in files.items():
            info = entries.get(rel_path)
            if info is None:
                raise ValueError(f"Signed file {rel_path} is missing from {zip_path.name}")
            hasher = hashlib.sha256()
            with archive.open(info, "r") as handle:
                while True:
                    chunk = handle.read(65536)
                    if not chunk:
                        break
                    hasher.update(chunk)
            actual_hex = hasher.hexdigest().lower()
            if actual_hex != expected_hex:
                raise ValueError(
                    f"Signed file SHA-256 mismatch for {rel_path}: got {actual_hex}, expected {expected_hex}"
                )


def verify_and_normalize_signature(
    sig_obj: dict,
    tag: str,
    package_name: str,
    package_size: int,
    package_digest: str,
    zip_path: Path,
    public_key: str | None = None,
    is_release_asset: bool = True,
    require_public_key: bool = False,
) -> dict:
    """Validate signature metadata, ZIP binary hashes, and (when configured) ECDSA signature."""
    if not isinstance(sig_obj, dict):
        raise ValueError("Windows update signature must be a JSON object")
    if sig_obj.get("version") != SIGNATURE_VERSION:
        raise ValueError(f"Unsupported Windows update signature version: {sig_obj.get('version')!r}")
    if sig_obj.get("algorithm") != SIGNATURE_ALGORITHM:
        raise ValueError(f"Unsupported Windows update signature algorithm: {sig_obj.get('algorithm')!r}")
    key_id = sig_obj.get("keyId")
    if not isinstance(key_id, str) or not KEY_ID_RE.fullmatch(key_id):
        raise ValueError(f"Invalid Windows update signature keyId: {key_id!r}")

    digest_match = SHA256_DIGEST_RE.fullmatch(package_digest.strip())
    if not digest_match:
        raise ValueError(f"Unsupported digest format for {package_name}: {package_digest!r}")
    package_sha256 = digest_match.group(1).lower()

    if is_release_asset:
        if sig_obj.get("tag") != tag:
            raise ValueError(f"Windows signature tag mismatch: {sig_obj.get('tag')!r} != {tag!r}")
        pkg = sig_obj.get("package")
        if not isinstance(pkg, dict):
            raise ValueError("Windows signature asset is missing package metadata")
        if pkg.get("name") != package_name:
            raise ValueError(f"Windows signature package name mismatch: {pkg.get('name')!r}")
        if int(pkg.get("size", -1)) != int(package_size):
            raise ValueError(f"Windows signature package size mismatch: {pkg.get('size')!r}")
        sig_pkg_sha = pkg.get("sha256")
        if not isinstance(sig_pkg_sha, str) or sig_pkg_sha.lower() != package_sha256:
            raise ValueError("Windows signature package SHA-256 mismatch")
        sig_value = sig_obj.get("signature")
    else:
        sig_value = sig_obj.get("value")

    if not isinstance(sig_value, str) or not sig_value.strip():
        raise ValueError("Windows update signature value is missing")
    sig_value = sig_value.strip()

    raw_files = sig_obj.get("files")
    if not isinstance(raw_files, dict) or not raw_files:
        raise ValueError("Windows update signature is missing signed file hashes")
    normalized_files: dict[str, str] = {}
    for rel_path, file_sha in raw_files.items():
        if not isinstance(rel_path, str) or not isinstance(file_sha, str):
            raise ValueError("Windows update signature files must map string paths to SHA-256 hex strings")
        _validate_signed_file_path(rel_path)
        if not SHA256_HEX_RE.fullmatch(file_sha.strip()):
            raise ValueError(f"Invalid SHA-256 hex for signed file {rel_path}: {file_sha!r}")
        normalized_files[rel_path] = file_sha.strip().lower()
    for required in REQUIRED_SIGNED_FILES:
        if required not in normalized_files:
            raise ValueError(f"Windows update signature is missing required file entry: {required}")

    verify_zip_signed_files(zip_path, normalized_files)

    if public_key:
        payload = build_canonical_update_signature_payload(
            key_id, tag, package_name, package_size, package_sha256, normalized_files
        )
        verify_ecdsa_signature(public_key, payload, sig_value)
    elif require_public_key:
        raise ValueError(
            "WINDOWS_UPDATE_SIGNING_PUBLIC_KEY is required to verify the Windows update signature"
        )

    return {
        "version": SIGNATURE_VERSION,
        "algorithm": SIGNATURE_ALGORITHM,
        "keyId": key_id,
        "files": {k: normalized_files[k] for k in sorted(normalized_files)},
        "value": sig_value,
    }


def build_manifest(
    tag: str,
    asset_name: str,
    size: int,
    digest: str,
    repo: str = DEFAULT_WINDOWS_REPO,
    notes: str | None = None,
    recent_releases: list[dict] | None = None,
    signature: dict | None = None,
    arm64_package: dict | None = None,
) -> dict:
    """Build pages/downloads/windows-latest.json manifest payload."""
    _validate_safe_basename(asset_name)
    x64_pkg: dict = {
        "name": asset_name,
        "size": int(size),
        "digest": digest,
    }
    if signature is not None:
        x64_pkg["signature"] = signature
    packages: dict = {
        "x64": x64_pkg,
    }
    if arm64_package is not None:
        arm64_name = arm64_package["name"]
        _validate_safe_basename(arm64_name)
        entry: dict = {
            "name": arm64_name,
            "size": int(arm64_package["size"]),
            "digest": arm64_package["digest"],
        }
        if arm64_package.get("signature") is not None:
            entry["signature"] = arm64_package["signature"]
        packages["arm64"] = entry
    manifest: dict = {
        "tag": tag,
        "releasesUrl": f"https://github.com/{repo}/releases/tag/{tag}",
        "packages": packages,
    }
    if notes:
        manifest["notes"] = notes
    if recent_releases:
        manifest["recentReleases"] = recent_releases
    return manifest


def fetch_release_metadata(repo: str, tag: str = "") -> dict:
    """Use a tagged release to independently verify a previous live mirror."""
    if tag and not WINDOWS_TAG_RE.fullmatch(tag):
        raise ValueError("Unexpected Windows release tag")
    try:
        proc = subprocess.run(
            ["gh", "release", "view", *([tag] if tag else []), "--repo", repo, "--json", "tagName,assets,publishedAt,body"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=True,
            timeout=60,
        )
        return json.loads(proc.stdout)
    except (FileNotFoundError, subprocess.SubprocessError, json.JSONDecodeError) as gh_err:
        endpoint = f"tags/{tag}" if tag else "latest"
        api_url = f"https://api.github.com/repos/{repo}/releases/{endpoint}"
        headers = {
            "Accept": "application/vnd.github+json",
            "User-Agent": "remote-buddy-pages",
        }
        token = os.environ.get("GH_TOKEN", "").strip()
        if token:
            headers["Authorization"] = f"Bearer {token}"
        req = urllib.request.Request(api_url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                raw = json.loads(resp.read().decode("utf-8"))
        except (urllib.error.URLError, json.JSONDecodeError, OSError) as api_err:
            raise RuntimeError(
                f"Failed to fetch release metadata for {repo}: gh={gh_err}; api={api_err}"
            ) from api_err

        normalized_assets = []
        for item in raw.get("assets") or []:
            if not isinstance(item, dict):
                continue
            entry = {
                "name": item.get("name"),
                "size": item.get("size"),
                "url": item.get("browser_download_url") or item.get("url"),
            }
            if item.get("digest"):
                entry["digest"] = item["digest"]
            normalized_assets.append(entry)

        return {
            "tagName": raw.get("tag_name") or raw.get("tagName"),
            "publishedAt": raw.get("published_at"),
            "body": raw.get("body"),
            "assets": normalized_assets,
        }


def fetch_recent_releases(
    repo: str,
    limit: int = MAX_RECENT_RELEASES,
) -> list[dict]:
    """Fetch recent stable release summaries for multi-version update notes."""
    try:
        raw_releases: list | None = None
        try:
            proc = subprocess.run(
                ["gh", "api", f"repos/{repo}/releases?per_page=20"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                check=True,
                timeout=60,
            )
            parsed = json.loads(proc.stdout)
            if isinstance(parsed, list):
                raw_releases = parsed
        except (FileNotFoundError, subprocess.SubprocessError, json.JSONDecodeError):
            api_url = f"https://api.github.com/repos/{repo}/releases?per_page=20"
            headers = {
                "Accept": "application/vnd.github+json",
                "User-Agent": "remote-buddy-pages",
            }
            token = os.environ.get("GH_TOKEN", "").strip()
            if token:
                headers["Authorization"] = f"Bearer {token}"
            req = urllib.request.Request(api_url, headers=headers)
            with urllib.request.urlopen(req, timeout=60) as resp:
                parsed = json.loads(resp.read().decode("utf-8"))
            if isinstance(parsed, list):
                raw_releases = parsed

        if not raw_releases:
            return []

        entries: list[dict] = []
        seen_tags: set[str] = set()
        for item in raw_releases:
            if not isinstance(item, dict):
                continue
            if item.get("draft") or item.get("prerelease"):
                continue
            tag = (item.get("tag_name") or item.get("tagName") or "").strip()
            if not WINDOWS_TAG_RE.fullmatch(tag):
                continue
            tag_key = tag.lower()
            if tag_key in seen_tags:
                continue
            notes = normalize_release_notes(item.get("body"), MAX_RECENT_ENTRY_NOTES_CHARS)
            if not notes:
                continue
            seen_tags.add(tag_key)
            entry: dict = {"tag": tag, "notes": notes}
            published_at = item.get("published_at") or item.get("publishedAt")
            if isinstance(published_at, str) and published_at.strip():
                entry["publishedAt"] = published_at.strip()
            entries.append(entry)
            if len(entries) >= limit:
                break
        return entries
    except Exception as err:
        print(
            f"Warning: Could not fetch recent Windows releases for changelog ({err}).",
            file=sys.stderr,
        )
        return []


def download_url_to_file(
    url: str,
    dest_path: Path,
    max_bytes: int = MAX_WINDOWS_PACKAGE_BYTES,
    token: str | None = None,
) -> None:
    """Stream a URL to dest_path while enforcing max_bytes."""
    headers = {"User-Agent": "remote-buddy-pages"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    dest_path.parent.mkdir(parents=True, exist_ok=True)
    total = 0
    try:
        with urllib.request.urlopen(req, timeout=180) as resp, dest_path.open("wb") as out:
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                total += len(chunk)
                if total > max_bytes:
                    raise ValueError(
                        f"Download from {url} exceeded {max_bytes} bytes limit"
                    )
                out.write(chunk)
    except Exception:
        if dest_path.exists():
            dest_path.unlink()
        raise


def download_release_asset(repo: str, tag: str, asset: dict, dest_dir: Path) -> Path:
    """Download a GitHub Release asset via gh CLI with HTTPS fallback."""
    name = asset["name"]
    _validate_safe_basename(name)
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest_path = dest_dir / name

    try:
        subprocess.run(
            [
                "gh",
                "release",
                "download",
                tag,
                "--repo",
                repo,
                "--pattern",
                name,
                "--dir",
                str(dest_dir),
            ],
            capture_output=True,
            text=True,
            check=True,
            timeout=180,
        )
        if dest_path.is_file():
            return dest_path
    except (FileNotFoundError, subprocess.SubprocessError):
        if dest_path.exists():
            dest_path.unlink()

    url = asset.get("url") or f"https://github.com/{repo}/releases/download/{tag}/{name}"
    download_url_to_file(url, dest_path, max_bytes=MAX_WINDOWS_PACKAGE_BYTES)
    return dest_path


def _verify_live_arch_package(
    base: str,
    dest_dir: Path,
    tag: str,
    pkg: dict,
    trusted_asset: dict,
    arch: str,
    public_key: str | None,
    require_public_key: bool,
) -> tuple[str, int, str, dict | None, Path]:
    name = pkg.get("name") or ""
    _validate_safe_basename(name)
    if name != f"Remote_Buddy_Windows_{tag}_{arch}.zip":
        raise ValueError(f"Unexpected Windows {arch} zip name in live manifest: {name!r}")

    if pkg.get("size") is not None:
        size = int(pkg["size"])
        if size <= 0 or size > MAX_WINDOWS_PACKAGE_BYTES:
            raise ValueError(f"Live manifest Windows asset size {size} exceeds 100 MB limit")

    if trusted_asset["name"] != name:
        raise ValueError(f"Live mirror {arch} asset does not match the published Windows release")
    if pkg.get("digest") and pkg["digest"] != trusted_asset.get("digest"):
        raise ValueError(f"Live mirror {arch} digest does not match the published Windows release")

    zip_path = dest_dir / name
    download_url_to_file(f"{base}/{name}", zip_path, max_bytes=MAX_WINDOWS_PACKAGE_BYTES)
    actual_size = verify_downloaded_asset(zip_path, trusted_asset)
    signature: dict | None = None
    if pkg.get("signature") is not None:
        signature = verify_and_normalize_signature(
            pkg["signature"],
            tag,
            name,
            actual_size,
            trusted_asset["digest"],
            zip_path,
            public_key=public_key,
            is_release_asset=False,
            require_public_key=require_public_key,
        )
    return name, actual_size, trusted_asset["digest"], signature, zip_path


def stage_from_live_mirror(
    live_base_url: str,
    dest_dir: Path,
    repo: str = DEFAULT_WINDOWS_REPO,
    public_key: str | None = None,
    require_public_key: bool = False,
) -> tuple[dict, dict[str, Path]]:
    """Download and verify existing Windows release files from the live Pages mirror."""
    base = live_base_url.rstrip("/")
    dest_dir.mkdir(parents=True, exist_ok=True)
    manifest_tmp = dest_dir / "windows-latest.json"
    download_url_to_file(f"{base}/windows-latest.json", manifest_tmp, max_bytes=1024 * 1024)

    manifest = json.loads(manifest_tmp.read_text(encoding="utf-8"))
    tag = (manifest.get("tag") or "").strip()
    if not tag:
        raise ValueError("Live Windows manifest is missing tag")

    packages = manifest.get("packages") or {}
    x64_pkg = packages.get("x64") or {}
    release = fetch_release_metadata(repo, tag)
    trusted_tag, trusted_x64 = select_windows_asset(release, arch="x64")
    if trusted_tag != tag:
        raise ValueError("Live mirror does not match the published Windows release")

    trusted_arm64 = select_optional_windows_asset(release, arch="arm64")
    if ("arm64" in packages) != (trusted_arm64 is not None):
        raise ValueError("Live Windows architecture set does not match the published release")

    if require_public_key and trusted_arm64 is not None:
        require_dual_release_signatures(release, tag)

    # A live copy must not silently drop a signed update or one half of a dual release.
    expected_arches = SUPPORTED_ARCHES if trusted_arm64 else ("x64",)
    for arch in expected_arches:
        pkg = packages.get(arch)
        if not isinstance(pkg, dict) or not pkg.get("name"):
            raise ValueError(f"Invalid live Windows {arch} package")
        if require_public_key and not pkg.get("signature") and (
            trusted_arm64 or select_windows_signature_asset(release, tag, arch)
        ):
            raise ValueError(f"Missing live Windows {arch} signature")

    x64_name, x64_size, x64_digest, x64_sig, x64_path = _verify_live_arch_package(
        base, dest_dir, tag, x64_pkg, trusted_x64, "x64", public_key, require_public_key
    )
    staged_paths: dict[str, Path] = {"x64": x64_path}

    arm64_package: dict | None = None
    if trusted_arm64 is not None:
        arm64_pkg = packages["arm64"]
        a_name, a_size, a_digest, a_sig, a_path = _verify_live_arch_package(
            base, dest_dir, tag, arm64_pkg, trusted_arm64, "arm64", public_key, require_public_key
        )
        arm64_package = {"name": a_name, "size": a_size, "digest": a_digest}
        if a_sig is not None:
            arm64_package["signature"] = a_sig
        staged_paths["arm64"] = a_path

    notes = normalize_release_notes(release.get("body"))
    normalized = build_manifest(
        tag,
        x64_name,
        x64_size,
        x64_digest,
        repo=repo,
        notes=notes,
        signature=x64_sig,
        arm64_package=arm64_package,
    )
    normalized["publishedAt"] = release.get("publishedAt")
    return normalized, staged_paths


def publish_to_pages(pages_dir: Path, manifest: dict, zip_paths: Path | dict[str, Path]) -> None:
    """Publish Windows zip(s) and windows-latest.json without touching macOS or driver files."""
    downloads_dir = pages_dir / "downloads"
    downloads_dir.mkdir(parents=True, exist_ok=True)

    packages = manifest.get("packages") or {}
    if "x64" not in packages:
        raise ValueError("Manifest is missing required x64 package")
    staged_map = {"x64": zip_paths} if isinstance(zip_paths, Path) else zip_paths
    to_copy: list[tuple[str, Path]] = []
    for arch, pkg in packages.items():
        if arch not in SUPPORTED_ARCHES:
            raise ValueError(f"Unsupported Windows package architecture in manifest: {arch!r}")
        asset_name = pkg["name"]
        _validate_safe_basename(asset_name)
        if asset_name != f"Remote_Buddy_Windows_{manifest['tag']}_{arch}.zip":
            raise ValueError(f"Refusing to publish unexpected {arch} filename: {asset_name!r}")
        src = staged_map.get(arch)
        if src is None or not src.is_file():
            raise FileNotFoundError(f"Missing staged {arch} Windows package: {asset_name}")
        to_copy.append((asset_name, src))

    for existing in list(downloads_dir.iterdir()):
        if not existing.is_file():
            continue
        if existing.name == "windows-latest.json" or ASSET_NAME_RE.match(existing.name):
            existing.unlink()

    for asset_name, src in to_copy:
        shutil.copy2(src, downloads_dir / asset_name)
    manifest_path = downloads_dir / "windows-latest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def _stage_and_verify_release_arch(
    repo: str,
    release: dict,
    tag: str,
    asset: dict,
    arch: str,
    dest_dir: Path,
    effective_public_key: str | None,
    strict: bool,
) -> tuple[dict, Path]:
    zip_path = download_release_asset(repo, tag, asset, dest_dir)
    actual_size = verify_downloaded_asset(zip_path, asset)
    signature: dict | None = None
    sig_asset = select_windows_signature_asset(release, tag, arch=arch)
    if sig_asset is not None:
        sig_path = download_release_asset(repo, tag, sig_asset, dest_dir)
        sig_doc = json.loads(sig_path.read_text(encoding="utf-8"))
        signature = verify_and_normalize_signature(
            sig_doc,
            tag,
            asset["name"],
            actual_size,
            asset["digest"],
            zip_path,
            public_key=effective_public_key,
            is_release_asset=True,
            require_public_key=strict,
        )
    elif effective_public_key:
        print(
            f"Warning: Windows release {tag} ({arch}) has no sibling .sig.json asset yet; publishing unsigned manifest entry.",
            file=sys.stderr,
        )
    pkg: dict = {
        "name": asset["name"],
        "size": actual_size,
        "digest": asset["digest"],
    }
    if signature is not None:
        pkg["signature"] = signature
    return pkg, zip_path


def prepare_windows_downloads(
    pages_dir: Path,
    repo: str = DEFAULT_WINDOWS_REPO,
    live_base_url: str = DEFAULT_LIVE_BASE_URL,
    strict: bool = False,
    public_key: str | None = None,
) -> bool:
    """Mirror latest Windows release (x64, plus arm64 when published) into pages/downloads/."""
    effective_public_key = (
        public_key if public_key is not None else os.environ.get("WINDOWS_UPDATE_SIGNING_PUBLIC_KEY", "")
    ).strip() or None
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        try:
            release = fetch_release_metadata(repo)
            tag, x64_asset = select_windows_asset(release, arch="x64")
            arm64_asset = select_optional_windows_asset(release, arch="arm64")
            if strict and arm64_asset is not None:
                require_dual_release_signatures(release, tag)
            x64_pkg, x64_zip = _stage_and_verify_release_arch(
                repo, release, tag, x64_asset, "x64", work / "github", effective_public_key, strict
            )
            staged_paths: dict[str, Path] = {"x64": x64_zip}

            arm64_pkg: dict | None = None
            if arm64_asset is not None:
                arm64_pkg, arm64_zip = _stage_and_verify_release_arch(
                    repo, release, tag, arm64_asset, "arm64", work / "github", effective_public_key, strict
                )
                staged_paths["arm64"] = arm64_zip

            notes = normalize_release_notes(release.get("body"))
            recent_releases = fetch_recent_releases(repo)
            if notes and not any(
                entry.get("tag", "").lower() == tag.lower() for entry in recent_releases
            ):
                current_entry: dict = {
                    "tag": tag,
                    "notes": normalize_release_notes(
                        release.get("body"), MAX_RECENT_ENTRY_NOTES_CHARS
                    )
                    or notes,
                }
                if release.get("publishedAt"):
                    current_entry["publishedAt"] = release.get("publishedAt")
                recent_releases = [current_entry, *recent_releases][:MAX_RECENT_RELEASES]
            manifest = build_manifest(
                tag,
                x64_pkg["name"],
                x64_pkg["size"],
                x64_pkg["digest"],
                repo=repo,
                notes=notes,
                recent_releases=recent_releases,
                signature=x64_pkg.get("signature"),
                arm64_package=arm64_pkg,
            )
            manifest["publishedAt"] = release.get("publishedAt")
            publish_to_pages(pages_dir, manifest, staged_paths)
            summary = f"{x64_pkg['name']}, {x64_pkg['size']} bytes"
            if arm64_pkg is not None:
                summary += f"; {arm64_pkg['name']}, {arm64_pkg['size']} bytes"
            print(f"Mirrored Windows release {tag} ({summary}) into {pages_dir / 'downloads'}.")
            return True
        except Exception as github_err:
            print(
                f"Warning: Could not mirror Windows release from GitHub ({github_err}); trying live fallback.",
                file=sys.stderr,
            )

        try:
            manifest, staged_paths = stage_from_live_mirror(
                live_base_url,
                work / "live",
                repo=repo,
                public_key=effective_public_key,
                require_public_key=strict,
            )
            publish_to_pages(pages_dir, manifest, staged_paths)
            print(
                f"Recovered Windows release {manifest['tag']} from live Pages mirror.",
                file=sys.stderr,
            )
            return True
        except Exception as live_err:
            if strict:
                raise
            print(
                f"Warning: Windows release mirror skipped (no valid GitHub or live mirror source: {live_err}).",
                file=sys.stderr,
            )
            return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--pages-dir",
        type=Path,
        default=Path(__file__).resolve().parents[1] / "pages",
    )
    parser.add_argument("--repo", default=DEFAULT_WINDOWS_REPO)
    parser.add_argument("--live-base-url", default=DEFAULT_LIVE_BASE_URL)
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args()

    prepare_windows_downloads(
        args.pages_dir,
        repo=args.repo,
        live_base_url=args.live_base_url,
        strict=args.strict,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
