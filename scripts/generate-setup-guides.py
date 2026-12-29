"""Publish the Skill's guided setup with the same releases as the Pages downloads."""

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REFERENCES = ROOT / "skills/remote-buddy/references"
SITE = "https://remote.zfdang.com"


def release(downloads, filename, packages):
    manifest = json.loads((downloads / filename).read_text(encoding="utf-8"))
    tag = manifest["tag"]
    if not re.fullmatch(r"v\d+-\d+-\d+\.\d+", tag):
        raise ValueError(f"Unexpected release tag in {filename}")
    published_at = manifest.get("publishedAt")
    if not isinstance(published_at, str) or not published_at.strip():
        raise ValueError(f"Missing publishedAt in {filename}")
    try:
        parsed = datetime.fromisoformat(published_at.replace("Z", "+00:00"))
    except ValueError as error:
        raise ValueError(f"Invalid publishedAt in {filename}") from error
    if parsed.tzinfo is None:
        raise ValueError(f"Missing timezone in publishedAt for {filename}")
    date = parsed.astimezone(timezone.utc).date()
    links = []
    for arch, pattern in packages.items():
        name = manifest["packages"][arch]["name"]
        if name != pattern.format(tag=tag) or not (downloads / name).is_file():
            raise ValueError(f"Missing or mismatched {arch} installer for {tag}")
        links.append(f"[{name}]({SITE}/downloads/{name})")
    return f"{tag} ({date} UTC)", links


def generate(pages):
    downloads = pages / "downloads"
    mac, (arm, intel) = release(downloads, "latest.json", {
        "arm64": "Remote_Buddy_{tag}_macOS_arm64.pkg",
        "intel": "Remote_Buddy_{tag}_macOS_intel.pkg",
    })
    windows_manifest = json.loads((downloads / "windows-latest.json").read_text(encoding="utf-8"))
    win_spec = {"x64": "Remote_Buddy_Windows_{tag}_x64.zip"}
    has_win_arm64 = "arm64" in (windows_manifest.get("packages") or {})
    if has_win_arm64:
        win_spec["arm64"] = "Remote_Buddy_Windows_{tag}_arm64.zip"
    windows, win_links = release(downloads, "windows-latest.json", win_spec)
    if has_win_arm64:
        x64_link, win_arm64_link = win_links
        windows_section = f"- Windows 10/11 · {windows}\n  - x64 · {x64_link}\n  - ARM64 · {win_arm64_link}"
    else:
        (zip_link,) = win_links
        windows_section = f"- Windows 10/11 x64 · {windows}\n  - {zip_link}"
    for suffix, title, download_label in [
        ("", "Remote Buddy（遥控搭子）AI 安装指南", "官网下载页"),
        (".en", "Remote Buddy setup guide for AI assistants", "Official downloads"),
    ]:
        body = (REFERENCES / f"guided-setup{suffix}.md").read_text(encoding="utf-8")
        header = f"""# {title}

- macOS 14+ · {mac}
  - Apple Silicon · {arm}
  - Intel · {intel}
{windows_section}

[{download_label}]({SITE}/downloads/index{suffix}.html)

"""
        (pages / f"AI-GUIDE{suffix}.md").write_text(header + body, encoding="utf-8")


if __name__ == "__main__":
    generate(ROOT / "pages")
