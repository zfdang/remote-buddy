import json
from pathlib import Path
import re
import runpy
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent
generate = runpy.run_path(str(SCRIPTS / "generate-setup-guides.py"))["generate"]
mac_manifest = runpy.run_path(str(SCRIPTS / "verify-pages-update-feeds.py"))["write_latest_manifest"]


class SetupGuidesTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.pages = Path(temp.name)
        self.downloads = self.pages / "downloads"
        mac_manifest(self.pages, {
            "tagName": "v26-11-20.301",
            "publishedAt": "2026-11-21T01:00:00Z",
            "assets": [{"name": "Remote_Buddy_Uninstaller_v26-11-20.301_macOS_universal.pkg"}],
        })
        self.windows = self.downloads / "windows-latest.json"
        self.windows.write_text(json.dumps({
            "tag": "v26-11-23.17",
            "publishedAt": "2026-11-25T15:12:19Z",
            "packages": {"x64": {"name": "Remote_Buddy_Windows_v26-11-23.17_x64.zip"}},
        }))
        for path in (self.windows, self.downloads / "latest.json"):
            for package in json.loads(path.read_text())["packages"].values():
                (self.downloads / package["name"]).touch()

    def test_guides_use_staged_downloads_and_localized_skill(self):
        generate(self.pages)
        for suffix in ("", ".en"):
            guide = (self.pages / f"AI-GUIDE{suffix}.md").read_text()
            self.assertIn("v26-11-20.301 (2026-11-21 UTC)", guide)
            self.assertIn("v26-11-23.17 (2026-11-25 UTC)", guide)
            self.assertNotIn("Uninstaller", guide)
            links = re.findall(r"https://remote\.zfdang\.com/downloads/([^/)]+\.(?:pkg|zip))\)", guide)
            self.assertEqual(len(set(links)), 3)
            self.assertNotIn("_arm64.zip", guide)
            self.assertTrue(all((self.downloads / name).is_file() for name in links))
            body = ROOT / f"skills/remote-buddy/references/guided-setup{suffix}.md"
            self.assertTrue(guide.endswith(body.read_text()))
            self.assertIn(f"downloads/index{suffix}.html", guide)

    def test_missing_or_wrong_version_installer_blocks_generation(self):
        name = self.downloads / "Remote_Buddy_Windows_v26-11-23.17_x64.zip"
        name.unlink()
        with self.assertRaises(ValueError):
            generate(self.pages)
        name.touch()
        self.windows.write_text(self.windows.read_text().replace(".17", ".18", 1))
        with self.assertRaises(ValueError):
            generate(self.pages)
        self.assertFalse((self.pages / "AI-GUIDE.md").exists())

    def test_readme_and_site_share_the_same_prompt(self):
        for suffix in ("", ".en"):
            home = (ROOT / f"pages/index{suffix}.html").read_text()
            readme = (ROOT / f"README{suffix}.md").read_text()
            prompt = re.search(r'<textarea id="setup-prompt"[^>]*>(.*?)</textarea>', home, re.S)[1]
            self.assertIn(f"https://remote.zfdang.com/AI-GUIDE{suffix}.md", prompt)
            self.assertIn(f"```text\n{prompt}\n```", readme)
            self.assertIn(f'href="AI-GUIDE{suffix}.md" download', home)

    def test_missing_or_invalid_publication_time_identifies_manifest(self):
        for path in (self.windows, self.downloads / "latest.json"):
            original = path.read_text()
            manifest = json.loads(original)
            del manifest["publishedAt"]
            for fields in (
                {}, {"publishedAt": None}, {"publishedAt": ""}, {"publishedAt": " "},
                {"publishedAt": 42}, {"publishedAt": "not-a-date"},
            ):
                with self.subTest(filename=path.name, fields=fields):
                    path.write_text(json.dumps({**manifest, **fields}))
                    with self.assertRaisesRegex(ValueError, rf"publishedAt.*{re.escape(path.name)}"):
                        generate(self.pages)
            path.write_text(original)

    def test_guides_accept_iso_timestamps_with_fractional_seconds_and_offsets(self):
        latest_path = self.downloads / "latest.json"
        latest = json.loads(latest_path.read_text())
        latest["publishedAt"] = "2026-11-21T01:02:03.123Z"
        latest_path.write_text(json.dumps(latest))

        windows = json.loads(self.windows.read_text())
        windows["publishedAt"] = "2026-11-25T23:59:59+00:00"
        self.windows.write_text(json.dumps(windows))

        generate(self.pages)
        guide = (self.pages / "AI-GUIDE.md").read_text()
        self.assertIn("v26-11-20.301 (2026-11-21 UTC)", guide)
        self.assertIn("v26-11-23.17 (2026-11-25 UTC)", guide)

        windows["publishedAt"] = "2026-11-25T23:59:59"
        self.windows.write_text(json.dumps(windows))
        with self.assertRaises(ValueError):
            generate(self.pages)

    def test_guides_include_windows_arm64_when_present_and_block_missing_file(self):
        windows = json.loads(self.windows.read_text())
        arm64_name = "Remote_Buddy_Windows_v26-11-23.17_arm64.zip"
        windows["packages"]["arm64"] = {"name": arm64_name}
        self.windows.write_text(json.dumps(windows))

        with self.assertRaises(ValueError):
            generate(self.pages)

        (self.downloads / arm64_name).touch()
        generate(self.pages)
        for suffix in ("", ".en"):
            guide = (self.pages / f"AI-GUIDE{suffix}.md").read_text()
            self.assertIn(f"Windows 10/11 x64 · [Remote_Buddy_Windows_v26-11-23.17_x64.zip](https://remote.zfdang.com/downloads/Remote_Buddy_Windows_v26-11-23.17_x64.zip)", guide)
            self.assertIn(f"Windows 11 ARM64 · [{arm64_name}](https://remote.zfdang.com/downloads/{arm64_name})", guide)
            links = re.findall(r"https://remote\.zfdang\.com/downloads/([^/)]+\.(?:pkg|zip))\)", guide)
            self.assertEqual(len(set(links)), 4)


if __name__ == "__main__":
    unittest.main()
