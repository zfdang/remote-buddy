#!/usr/bin/env python3
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest import mock


def load_module():
    path = Path(__file__).with_name("prepare-pages-windows-downloads.py")
    spec = importlib.util.spec_from_file_location("windows_downloads", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


win = load_module()


class WindowsDownloadsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.tag = "v26-11-23.110"
        self.payload = b"windows-portable-zip-bytes"
        self.digest = "sha256:" + hashlib.sha256(self.payload).hexdigest()
        self.release = {
            "tagName": self.tag,
            "publishedAt": "2026-11-24T14:00:00Z",
            "assets": [
                {"name": "checksums.txt", "size": 120},
                {
                    "name": f"Remote_Buddy_Windows_{self.tag}_x64.zip",
                    "size": len(self.payload),
                    "digest": self.digest,
                    "url": f"https://github.com/zfdang/remote-buddy-windows/releases/download/{self.tag}/Remote_Buddy_Windows_{self.tag}_x64.zip",
                },
            ],
        }

    def test_select_windows_asset_chooses_exact_tag_match_and_rejects_oversized(self):
        tag, asset = win.select_windows_asset(self.release)
        self.assertEqual(tag, self.tag)
        self.assertEqual(asset["name"], f"Remote_Buddy_Windows_{self.tag}_x64.zip")

        with self.assertRaises(ValueError):
            win.select_windows_asset({"tagName": self.tag, "assets": [{"name": "other.txt", "size": 10}]})

        oversized = {
            "tagName": self.tag,
            "assets": [
                {
                    "name": f"Remote_Buddy_Windows_{self.tag}_x64.zip",
                    "size": win.MAX_WINDOWS_PACKAGE_BYTES + 1,
                }
            ],
        }
        with self.assertRaisesRegex(ValueError, "100 MB limit"):
            win.select_windows_asset(oversized)

    def test_verify_downloaded_asset_checks_size_and_digest(self):
        zip_path = self.root / f"Remote_Buddy_Windows_{self.tag}_x64.zip"
        zip_path.write_bytes(self.payload)
        asset = self.release["assets"][1]

        self.assertEqual(win.verify_downloaded_asset(zip_path, asset), len(self.payload))

        with self.assertRaisesRegex(ValueError, "Size mismatch"):
            win.verify_downloaded_asset(zip_path, {**asset, "size": len(self.payload) + 1})

        with self.assertRaisesRegex(ValueError, "Missing SHA-256"):
            win.verify_downloaded_asset(zip_path, {"name": zip_path.name})

        bad_digest = "sha256:" + ("0" * 64)
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            win.verify_downloaded_asset(zip_path, {**asset, "digest": bad_digest})

        oversized_path = self.root / "oversized.zip"
        with oversized_path.open("wb") as handle:
            handle.seek(win.MAX_WINDOWS_PACKAGE_BYTES)
            handle.write(b"\0")
        with self.assertRaisesRegex(ValueError, "100 MB limit"):
            win.verify_downloaded_asset(oversized_path, {"name": oversized_path.name})

    def test_publish_to_pages_replaces_stale_windows_zip_and_preserves_drivers_and_macos(self):
        pages_dir = self.root / "pages"
        downloads_dir = pages_dir / "downloads"
        drivers_dir = downloads_dir / "drivers"
        drivers_dir.mkdir(parents=True)

        driver_zip = drivers_dir / "VBCABLE_Driver_Pack46.zip"
        driver_zip.write_bytes(b"vbcable-pack46")
        macos_pkg = downloads_dir / "Remote_Buddy_v26-11-23.960_macOS_arm64.pkg"
        macos_pkg.write_bytes(b"macos-pkg")
        macos_manifest = downloads_dir / "latest.json"
        macos_manifest.write_text('{"tag":"v26-11-23.960"}\n', encoding="utf-8")
        stale_win_zip = downloads_dir / "Remote_Buddy_Windows_v26-11-22.001_x64.zip"
        stale_win_zip.write_bytes(b"stale-zip")

        staged_zip = self.root / f"Remote_Buddy_Windows_{self.tag}_x64.zip"
        staged_zip.write_bytes(self.payload)
        manifest = win.build_manifest(self.tag, staged_zip.name, len(self.payload), self.digest)

        win.publish_to_pages(pages_dir, manifest, staged_zip)

        self.assertFalse(stale_win_zip.exists())
        self.assertEqual((downloads_dir / staged_zip.name).read_bytes(), self.payload)
        self.assertEqual(driver_zip.read_bytes(), b"vbcable-pack46")
        self.assertEqual(macos_pkg.read_bytes(), b"macos-pkg")
        self.assertTrue(macos_manifest.is_file())

        written = json.loads((downloads_dir / "windows-latest.json").read_text(encoding="utf-8"))
        self.assertEqual(written["tag"], self.tag)
        self.assertEqual(written["packages"]["x64"]["name"], staged_zip.name)
        self.assertEqual(written["packages"]["x64"]["size"], len(self.payload))

        self.assertEqual(written["packages"]["x64"]["digest"], self.digest)

    def test_live_mirror_requires_independent_release_digest(self):
        name = self.release["assets"][1]["name"]
        manifest = win.build_manifest(self.tag, name, len(self.payload), self.digest)
        payload = self.payload

        def download(url, path, **kwargs):
            path.write_bytes(json.dumps(manifest).encode() if url.endswith(".json") else payload)

        with mock.patch.object(win, "download_url_to_file", side_effect=download), \
             mock.patch.object(win, "fetch_release_metadata", return_value=self.release) as metadata:
            restored, _ = win.stage_from_live_mirror("https://example.invalid", self.root)
            self.assertEqual(restored, {**manifest, "publishedAt": self.release["publishedAt"]})
            metadata.assert_called_once_with(win.DEFAULT_WINDOWS_REPO, self.tag)
            payload = bytes(len(self.payload))
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                win.stage_from_live_mirror("https://example.invalid", self.root)
            manifest["packages"]["x64"]["digest"] = "sha256:" + hashlib.sha256(payload).hexdigest()
            with self.assertRaisesRegex(ValueError, "digest does not match"):
                win.stage_from_live_mirror("https://example.invalid", self.root)

    def test_prepare_windows_downloads_fallback_and_strict_modes(self):
        pages_dir = self.root / "pages"
        live_zip = self.root / f"Remote_Buddy_Windows_{self.tag}_x64.zip"
        live_zip.write_bytes(self.payload)
        live_manifest = win.build_manifest(self.tag, live_zip.name, len(self.payload), self.digest)

        with mock.patch.object(win, "fetch_release_metadata", side_effect=RuntimeError("gh down")), \
             mock.patch.object(win, "stage_from_live_mirror", return_value=(live_manifest, live_zip)):
            ok = win.prepare_windows_downloads(pages_dir, strict=False)
            self.assertTrue(ok)
            self.assertTrue((pages_dir / "downloads" / live_zip.name).is_file())
            self.assertTrue((pages_dir / "downloads" / "windows-latest.json").is_file())

        with mock.patch.object(win, "fetch_release_metadata", side_effect=RuntimeError("gh down")), \
             mock.patch.object(win, "stage_from_live_mirror", side_effect=RuntimeError("live down")):
            self.assertFalse(win.prepare_windows_downloads(self.root / "pages2", strict=False))
            with self.assertRaises(RuntimeError):
                win.prepare_windows_downloads(self.root / "pages3", strict=True)

    def test_normalize_release_notes_handles_structured_legacy_and_truncation(self):
        structured = (
            r"- [修复] render \<input\> & \[value\] ([abc1234](https://github.com/zfdang/remote-buddy-windows/commit/abc1234))"
            "\n\n"
            "[查看完整变化](https://github.com/zfdang/remote-buddy-windows/compare/v26-12-25.531...v26-12-25.538)\n"
        )
        self.assertEqual(
            win.normalize_release_notes(structured),
            "- [修复] render <input> & [value] (abc1234)",
        )

        legacy = (
            "Remote Buddy for Windows automated release v26-12-25.538.\n\n"
            "## What's Changed\n"
            "* fix(app): prevent stall by @zfdang in https://github.com/zfdang/remote-buddy-windows/pull/217\n\n"
            "**Full Changelog**: https://github.com/zfdang/remote-buddy-windows/compare/v26-12-25.531...v26-12-25.538\n"
        )
        self.assertEqual(
            win.normalize_release_notes(legacy),
            "- fix(app): prevent stall (#217)",
        )

        self.assertIsNone(
            win.normalize_release_notes(
                "Remote Buddy for Windows automated release v26-12-25.538.\n## What's Changed\n"
            )
        )
        truncated = win.normalize_release_notes("- " + ("a" * 50), max_chars=20)
        self.assertIsNotNone(truncated)
        self.assertLessEqual(len(truncated), 20)
        self.assertTrue(truncated.endswith("…"))

    def test_build_manifest_omits_empty_notes_and_includes_populated_entries(self):
        base = win.build_manifest(self.tag, "Remote_Buddy_Windows_v26-11-23.110_x64.zip", 10, self.digest)
        self.assertNotIn("notes", base)
        self.assertNotIn("recentReleases", base)

        recent = [{"tag": self.tag, "publishedAt": "2026-11-24T14:00:00Z", "notes": "- [新增] test"}]
        with_notes = win.build_manifest(
            self.tag,
            "Remote_Buddy_Windows_v26-11-23.110_x64.zip",
            10,
            self.digest,
            notes="- [新增] test",
            recent_releases=recent,
        )
        self.assertEqual(with_notes["notes"], "- [新增] test")
        self.assertEqual(with_notes["recentReleases"], recent)

    def test_fetch_recent_releases_filters_invalid_entries_and_degrades_gracefully(self):
        payload = json.dumps([
            {"tag_name": "v26-12-25.538", "draft": False, "prerelease": False, "published_at": "2026-12-25T11:05:37Z", "body": "- [修复] latest"},
            {"tag_name": "v26-12-25.537", "draft": True, "prerelease": False, "body": "- draft"},
            {"tag_name": "v26-12-25.536", "draft": False, "prerelease": True, "body": "- pre"},
            {"tag_name": "bad-tag", "draft": False, "prerelease": False, "body": "- bad"},
            {"tag_name": "v26-12-25.531", "draft": False, "prerelease": False, "published_at": "2026-12-25T05:04:02Z", "body": "- [新增] earlier"},
        ])
        mock_proc = mock.Mock(stdout=payload)
        with mock.patch.object(win.subprocess, "run", return_value=mock_proc):
            recent = win.fetch_recent_releases(win.DEFAULT_WINDOWS_REPO)
        self.assertEqual([r["tag"] for r in recent], ["v26-12-25.538", "v26-12-25.531"])

        with mock.patch.object(win.subprocess, "run", side_effect=OSError("gh missing")), \
             mock.patch.object(win.urllib.request, "urlopen", side_effect=OSError("offline")):
            self.assertEqual(win.fetch_recent_releases(win.DEFAULT_WINDOWS_REPO), [])

    def test_prepare_windows_downloads_writes_notes_and_recent_releases(self):
        pages_dir = self.root / "pages-notes"
        staged_zip = self.root / self.release["assets"][1]["name"]
        staged_zip.write_bytes(self.payload)
        release_with_body = {
            **self.release,
            "body": "- [修复] latest change ([1111111](https://github.com/zfdang/remote-buddy-windows/commit/1111111))",
        }
        recent_payload = [
            {
                "tag": "v26-11-22.109",
                "publishedAt": "2026-11-22T10:00:00Z",
                "notes": "- [新增] previous change (2222222)",
            }
        ]
        with mock.patch.object(win, "fetch_release_metadata", return_value=release_with_body), \
             mock.patch.object(win, "download_release_asset", return_value=staged_zip), \
             mock.patch.object(win, "fetch_recent_releases", return_value=recent_payload):
            self.assertTrue(win.prepare_windows_downloads(pages_dir, strict=True))

        written = json.loads((pages_dir / "downloads" / "windows-latest.json").read_text(encoding="utf-8"))
        self.assertEqual(written["notes"], "- [修复] latest change (1111111)")
        self.assertEqual([r["tag"] for r in written["recentReleases"]], [self.tag, "v26-11-22.109"])


if __name__ == "__main__":
    unittest.main()
