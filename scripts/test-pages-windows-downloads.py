#!/usr/bin/env python3
import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock
import zipfile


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

    def test_partial_or_wrong_version_arm_release_is_rejected(self):
        for name in (f"Remote_Buddy_Windows_{self.tag}_arm64.sig.json",
                     "Remote_Buddy_Windows_v26-11-22.99_arm64.zip"):
            release = {**self.release, "assets": [*self.release["assets"], {"name": name}]}
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "arm64"):
                win.select_optional_windows_asset(release, "arm64")

    def test_dual_release_requires_both_signatures_before_download(self):
        for missing in win.SUPPORTED_ARCHES:
            assets = [*self.release["assets"], {"name": f"Remote_Buddy_Windows_{self.tag}_arm64.zip"}]
            assets.extend({"name": f"Remote_Buddy_Windows_{self.tag}_{arch}.sig.json"}
                          for arch in win.SUPPORTED_ARCHES if arch != missing)
            release = {**self.release, "assets": assets}
            with (
                self.subTest(missing=missing),
                mock.patch.object(win, "fetch_release_metadata", return_value=release),
                mock.patch.object(win, "download_release_asset") as download,
                mock.patch.object(win, "stage_from_live_mirror", side_effect=RuntimeError("live unavailable")),
                self.assertRaisesRegex(RuntimeError, "live unavailable"),
            ):
                win.prepare_windows_downloads(self.root, strict=True)
            download.assert_not_called()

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

    def _create_signed_windows_bundle(self, exe_bytes: bytes = b"fake-exe", dll_bytes: bytes = b"fake-dll"):
        key_dir = self.root / "keys"
        key_dir.mkdir(exist_ok=True)
        priv_pem = key_dir / "priv.pem"
        pub_der = key_dir / "pub.der"
        subprocess.run(
            ["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", str(priv_pem)],
            check=True,
            capture_output=True,
        )
        subprocess.run(
            ["openssl", "pkey", "-in", str(priv_pem), "-pubout", "-outform", "DER", "-out", str(pub_der)],
            check=True,
            capture_output=True,
        )
        pub_b64 = base64.b64encode(pub_der.read_bytes()).decode("ascii")

        zip_name = f"Remote_Buddy_Windows_{self.tag}_x64.zip"
        zip_path = self.root / zip_name
        with zipfile.ZipFile(zip_path, "w") as archive:
            archive.writestr("RemoteBuddy.App.exe", exe_bytes)
            archive.writestr("RemoteBuddyHidTap.dll", dll_bytes)
        zip_bytes = zip_path.read_bytes()
        zip_sha = hashlib.sha256(zip_bytes).hexdigest()
        files = {
            "RemoteBuddy.App.exe": hashlib.sha256(exe_bytes).hexdigest(),
            "RemoteBuddyHidTap.dll": hashlib.sha256(dll_bytes).hexdigest(),
        }
        payload = win.build_canonical_update_signature_payload(
            "v1", self.tag, zip_name, len(zip_bytes), zip_sha, files
        )
        payload_path = key_dir / "payload.txt"
        sig_der = key_dir / "sig.der"
        payload_path.write_bytes(payload)
        subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", str(priv_pem), "-out", str(sig_der), str(payload_path)],
            check=True,
            capture_output=True,
        )
        sig_b64 = base64.b64encode(sig_der.read_bytes()).decode("ascii")
        sig_doc = {
            "version": 1,
            "algorithm": "ecdsa-p256-sha256",
            "keyId": "v1",
            "tag": self.tag,
            "package": {"name": zip_name, "size": len(zip_bytes), "sha256": zip_sha},
            "files": files,
            "signature": sig_b64,
        }
        sig_path = self.root / f"Remote_Buddy_Windows_{self.tag}_x64.sig.json"
        sig_path.write_text(json.dumps(sig_doc), encoding="utf-8")
        return pub_b64, zip_path, f"sha256:{zip_sha}", sig_path, sig_doc

    def test_prepare_windows_downloads_verifies_and_embeds_ecdsa_signature(self):
        pub_b64, zip_path, digest, sig_path, sig_doc = self._create_signed_windows_bundle()
        release = {
            "tagName": self.tag,
            "publishedAt": "2026-12-28T00:00:00Z",
            "assets": [
                {
                    "name": zip_path.name,
                    "size": zip_path.stat().st_size,
                    "digest": digest,
                },
                {
                    "name": sig_path.name,
                    "size": sig_path.stat().st_size,
                },
            ],
        }

        def fake_download(repo, tag, asset, dest_dir):
            return zip_path if asset["name"] == zip_path.name else sig_path

        pages_dir = self.root / "pages-signed"
        with mock.patch.object(win, "fetch_release_metadata", return_value=release), \
             mock.patch.object(win, "download_release_asset", side_effect=fake_download), \
             mock.patch.object(win, "fetch_recent_releases", return_value=[]):
            self.assertTrue(win.prepare_windows_downloads(pages_dir, strict=True, public_key=pub_b64))

        written = json.loads((pages_dir / "downloads" / "windows-latest.json").read_text(encoding="utf-8"))
        embedded_sig = written["packages"]["x64"]["signature"]
        self.assertEqual(embedded_sig["version"], 1)
        self.assertEqual(embedded_sig["algorithm"], "ecdsa-p256-sha256")
        self.assertEqual(embedded_sig["keyId"], "v1")
        self.assertEqual(embedded_sig["files"], sig_doc["files"])
        self.assertEqual(embedded_sig["value"], sig_doc["signature"])

        # Missing public key must fail when require_public_key=True (strict mode).
        with self.assertRaisesRegex(ValueError, "WINDOWS_UPDATE_SIGNING_PUBLIC_KEY is required"):
            win.verify_and_normalize_signature(
                sig_doc,
                self.tag,
                zip_path.name,
                zip_path.stat().st_size,
                digest,
                zip_path,
                public_key=None,
                require_public_key=True,
            )

        # Tampered signature must fail verification.
        bad_doc = {**sig_doc, "signature": base64.b64encode(b"not-a-valid-der-sig").decode("ascii")}
        with self.assertRaisesRegex(ValueError, "verification failed"):
            win.verify_and_normalize_signature(
                bad_doc, self.tag, zip_path.name, zip_path.stat().st_size, digest, zip_path, public_key=pub_b64
            )

        # Tampered DLL inside ZIP must fail verification even before ECDSA check.
        tampered_zip = self.root / "tampered.zip"
        with zipfile.ZipFile(tampered_zip, "w") as archive:
            archive.writestr("RemoteBuddy.App.exe", b"fake-exe")
            archive.writestr("RemoteBuddyHidTap.dll", b"evil-dll")
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch for RemoteBuddyHidTap.dll"):
            win.verify_and_normalize_signature(
                sig_doc, self.tag, zip_path.name, zip_path.stat().st_size, digest, tampered_zip, public_key=pub_b64
            )

    def test_live_mirror_preserves_and_verifies_embedded_signature(self):
        pub_b64, zip_path, digest, _, sig_doc = self._create_signed_windows_bundle()
        manifest_sig = {
            "version": 1,
            "algorithm": "ecdsa-p256-sha256",
            "keyId": "v1",
            "files": sig_doc["files"],
            "value": sig_doc["signature"],
        }
        manifest = win.build_manifest(
            self.tag, zip_path.name, zip_path.stat().st_size, digest, signature=manifest_sig
        )
        release = {
            "tagName": self.tag,
            "publishedAt": "2026-12-28T00:00:00Z",
            "assets": [
                {"name": zip_path.name, "size": zip_path.stat().st_size, "digest": digest},
            ],
        }
        zip_bytes = zip_path.read_bytes()

        def download(url, path, **kwargs):
            path.write_bytes(json.dumps(manifest).encode() if url.endswith(".json") else zip_bytes)

        with mock.patch.object(win, "download_url_to_file", side_effect=download), \
             mock.patch.object(win, "fetch_release_metadata", return_value=release):
            restored, _ = win.stage_from_live_mirror(
                "https://example.invalid", self.root / "live-ok", public_key=pub_b64
            )
            self.assertEqual(restored["packages"]["x64"]["signature"], manifest_sig)

            manifest["packages"]["x64"]["signature"]["value"] = base64.b64encode(b"bad").decode("ascii")
            with self.assertRaisesRegex(ValueError, "verification failed"):
                win.stage_from_live_mirror(
                    "https://example.invalid", self.root / "live-bad", public_key=pub_b64
                )

    def _create_signed_windows_bundle_for_arch(
        self, arch: str, priv_pem: Path, exe_bytes: bytes, dll_bytes: bytes
    ):
        zip_name = f"Remote_Buddy_Windows_{self.tag}_{arch}.zip"
        zip_path = self.root / zip_name
        with zipfile.ZipFile(zip_path, "w") as archive:
            archive.writestr("RemoteBuddy.App.exe", exe_bytes)
            archive.writestr("RemoteBuddyHidTap.dll", dll_bytes)
        zip_bytes = zip_path.read_bytes()
        zip_sha = hashlib.sha256(zip_bytes).hexdigest()
        files = {
            "RemoteBuddy.App.exe": hashlib.sha256(exe_bytes).hexdigest(),
            "RemoteBuddyHidTap.dll": hashlib.sha256(dll_bytes).hexdigest(),
        }
        payload = win.build_canonical_update_signature_payload(
            "v1", self.tag, zip_name, len(zip_bytes), zip_sha, files
        )
        payload_path = self.root / f"payload-{arch}.txt"
        sig_der = self.root / f"sig-{arch}.der"
        payload_path.write_bytes(payload)
        subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", str(priv_pem), "-out", str(sig_der), str(payload_path)],
            check=True,
            capture_output=True,
        )
        sig_b64 = base64.b64encode(sig_der.read_bytes()).decode("ascii")
        sig_doc = {
            "version": 1,
            "algorithm": "ecdsa-p256-sha256",
            "keyId": "v1",
            "tag": self.tag,
            "package": {"name": zip_name, "size": len(zip_bytes), "sha256": zip_sha},
            "files": files,
            "signature": sig_b64,
        }
        sig_path = self.root / f"Remote_Buddy_Windows_{self.tag}_{arch}.sig.json"
        sig_path.write_text(json.dumps(sig_doc), encoding="utf-8")
        return zip_path, f"sha256:{zip_sha}", sig_path, sig_doc

    def test_prepare_windows_downloads_mirrors_dual_arch_and_cleans_stale_arm64(self):
        key_dir = self.root / "dual-keys"
        key_dir.mkdir(exist_ok=True)
        priv_pem = key_dir / "priv.pem"
        pub_der = key_dir / "pub.der"
        subprocess.run(
            ["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", str(priv_pem)],
            check=True,
            capture_output=True,
        )
        subprocess.run(
            ["openssl", "pkey", "-in", str(priv_pem), "-pubout", "-outform", "DER", "-out", str(pub_der)],
            check=True,
            capture_output=True,
        )
        pub_b64 = base64.b64encode(pub_der.read_bytes()).decode("ascii")

        x64_zip, x64_digest, x64_sig, x64_doc = self._create_signed_windows_bundle_for_arch(
            "x64", priv_pem, b"x64-exe", b"x64-dll"
        )
        arm_zip, arm_digest, arm_sig, arm_doc = self._create_signed_windows_bundle_for_arch(
            "arm64", priv_pem, b"arm64-exe", b"arm64-dll"
        )
        release = {
            "tagName": self.tag,
            "publishedAt": "2026-12-29T15:00:00Z",
            "assets": [
                {"name": x64_zip.name, "size": x64_zip.stat().st_size, "digest": x64_digest},
                {"name": x64_sig.name, "size": x64_sig.stat().st_size},
                {"name": arm_zip.name, "size": arm_zip.stat().st_size, "digest": arm_digest},
                {"name": arm_sig.name, "size": arm_sig.stat().st_size},
            ],
        }
        paths_by_name = {
            x64_zip.name: x64_zip,
            x64_sig.name: x64_sig,
            arm_zip.name: arm_zip,
            arm_sig.name: arm_sig,
        }

        pages_dir = self.root / "pages-dual"
        downloads_dir = pages_dir / "downloads"
        downloads_dir.mkdir(parents=True)
        stale_x64 = downloads_dir / "Remote_Buddy_Windows_v26-11-22.001_x64.zip"
        stale_arm = downloads_dir / "Remote_Buddy_Windows_v26-11-22.001_arm64.zip"
        stale_x64.write_bytes(b"old-x64")
        stale_arm.write_bytes(b"old-arm64")

        with mock.patch.object(win, "fetch_release_metadata", return_value=release), \
             mock.patch.object(win, "download_release_asset", side_effect=lambda _r, _t, a, _d: paths_by_name[a["name"]]), \
             mock.patch.object(win, "fetch_recent_releases", return_value=[]):
            self.assertTrue(win.prepare_windows_downloads(pages_dir, strict=True, public_key=pub_b64))

        self.assertFalse(stale_x64.exists())
        self.assertFalse(stale_arm.exists())
        self.assertEqual((downloads_dir / x64_zip.name).read_bytes(), x64_zip.read_bytes())
        self.assertEqual((downloads_dir / arm_zip.name).read_bytes(), arm_zip.read_bytes())

        written = json.loads((downloads_dir / "windows-latest.json").read_text(encoding="utf-8"))
        self.assertEqual(set(written["packages"].keys()), {"x64", "arm64"})
        self.assertEqual(written["packages"]["x64"]["digest"], x64_digest)
        self.assertEqual(written["packages"]["x64"]["signature"]["files"], x64_doc["files"])
        self.assertEqual(written["packages"]["arm64"]["digest"], arm_digest)
        self.assertEqual(written["packages"]["arm64"]["signature"]["files"], arm_doc["files"])

    def test_live_mirror_recovers_dual_arch_packages(self):
        key_dir = self.root / "live-dual-keys"
        key_dir.mkdir(exist_ok=True)
        priv_pem = key_dir / "priv.pem"
        pub_der = key_dir / "pub.der"
        subprocess.run(
            ["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", str(priv_pem)],
            check=True,
            capture_output=True,
        )
        subprocess.run(
            ["openssl", "pkey", "-in", str(priv_pem), "-pubout", "-outform", "DER", "-out", str(pub_der)],
            check=True,
            capture_output=True,
        )
        pub_b64 = base64.b64encode(pub_der.read_bytes()).decode("ascii")

        x64_zip, x64_digest, _, x64_doc = self._create_signed_windows_bundle_for_arch(
            "x64", priv_pem, b"x64-exe", b"x64-dll"
        )
        arm_zip, arm_digest, _, arm_doc = self._create_signed_windows_bundle_for_arch(
            "arm64", priv_pem, b"arm64-exe", b"arm64-dll"
        )
        x64_sig = {"version": 1, "algorithm": "ecdsa-p256-sha256", "keyId": "v1", "files": x64_doc["files"], "value": x64_doc["signature"]}
        arm_sig = {"version": 1, "algorithm": "ecdsa-p256-sha256", "keyId": "v1", "files": arm_doc["files"], "value": arm_doc["signature"]}
        arm_pkg = {"name": arm_zip.name, "size": arm_zip.stat().st_size, "digest": arm_digest, "signature": arm_sig}
        manifest = win.build_manifest(
            self.tag, x64_zip.name, x64_zip.stat().st_size, x64_digest, signature=x64_sig, arm64_package=arm_pkg
        )
        release = {
            "tagName": self.tag,
            "publishedAt": "2026-12-29T15:00:00Z",
            "assets": [
                {"name": x64_zip.name, "size": x64_zip.stat().st_size, "digest": x64_digest},
                {"name": arm_zip.name, "size": arm_zip.stat().st_size, "digest": arm_digest},
            ],
        }
        signature_assets = [
            {"name": f"Remote_Buddy_Windows_{self.tag}_{arch}.sig.json"}
            for arch in win.SUPPORTED_ARCHES
        ]
        release["assets"].extend(signature_assets)
        blobs = {
            x64_zip.name: x64_zip.read_bytes(),
            arm_zip.name: arm_zip.read_bytes(),
        }

        def download(url, path, **kwargs):
            if url.endswith(".json"):
                path.write_bytes(json.dumps(manifest).encode("utf-8"))
            else:
                name = url.rsplit("/", 1)[-1]
                path.write_bytes(blobs[name])

        with mock.patch.object(win, "download_url_to_file", side_effect=download), \
             mock.patch.object(win, "fetch_release_metadata", return_value=release):
            restored, staged = win.stage_from_live_mirror(
                "https://example.invalid", self.root / "live-dual", public_key=pub_b64, require_public_key=True
            )
            self.assertEqual(set(staged.keys()), {"x64", "arm64"})
            self.assertEqual(restored["packages"]["arm64"]["signature"], arm_sig)

            for arch, asset in zip(win.SUPPORTED_ARCHES, signature_assets):
                release["assets"].remove(asset)
                with self.assertRaisesRegex(ValueError, f"Missing Windows {arch} signature for dual release"):
                    win.stage_from_live_mirror(
                        "https://example.invalid", self.root / "missing-sidecar",
                        public_key=pub_b64, require_public_key=True,
                    )
                release["assets"].append(asset)

            for arch in win.SUPPORTED_ARCHES:
                pkg = manifest["packages"][arch]
                signature = pkg.pop("signature")
                with self.assertRaisesRegex(ValueError, f"Missing live Windows {arch} signature"):
                    win.stage_from_live_mirror(
                        "https://example.invalid", self.root / "unsigned", public_key=pub_b64, require_public_key=True
                    )
                pkg["signature"] = signature

            del manifest["packages"]["arm64"]
            with self.assertRaisesRegex(ValueError, "architecture set"):
                win.stage_from_live_mirror(
                    "https://example.invalid", self.root / "incomplete", public_key=pub_b64, require_public_key=True
                )


if __name__ == "__main__":
    unittest.main()
