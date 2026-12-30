#!/usr/bin/env python3
"""Verify deterministic Git mtime restoration and cache-marker change detection."""
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "restore_git_mtimes", Path(__file__).with_name("restore-git-mtimes.py")
)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class RestoreGitMtimesTests(unittest.TestCase):
    def setUp(self):
        self.fixture = tempfile.TemporaryDirectory()
        self.addCleanup(self.fixture.cleanup)
        self.repo = Path(self.fixture.name)
        self.git("init", "-b", "main")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.com")

    def git(self, *args, env=None):
        merged = {**os.environ, **(env or {})}
        return subprocess.check_output(["git", "-C", str(self.repo), *args], env=merged, text=True).strip()

    def commit(self, rel_path: str, content: str, timestamp: int, msg: str) -> str:
        target = self.repo / rel_path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")
        self.git("add", rel_path)
        env = {"GIT_AUTHOR_DATE": f"{timestamp} +0000", "GIT_COMMITTER_DATE": f"{timestamp} +0000"}
        self.git("commit", "-m", msg, env=env)
        return self.git("rev-parse", "HEAD")

    def test_restores_per_file_commit_timestamps(self):
        self.commit("a.swift", "let a = 1\n", 1_700_000_100, "feat: add a")
        self.commit("b.swift", "let b = 1\n", 1_700_000_200, "feat: add b")
        os.utime(self.repo / "a.swift", (1_800_000_000, 1_800_000_000))
        os.utime(self.repo / "b.swift", (1_800_000_000, 1_800_000_000))

        updated, bumped = mod.restore_mtimes(self.repo)
        self.assertEqual(updated, 2)
        self.assertEqual(bumped, 0)
        self.assertEqual(int((self.repo / "a.swift").stat().st_mtime), 1_700_000_100)
        self.assertEqual(int((self.repo / "b.swift").stat().st_mtime), 1_700_000_200)

    def test_bumps_changed_files_when_commit_timestamp_is_not_newer_than_cached_sha(self):
        self.commit("a.swift", "let a = 1\n", 1_700_000_100, "feat: add a")
        cached_sha = self.commit("b.swift", "let b = 1\n", 1_700_000_200, "feat: add b")
        # Simulate a cherry-picked / backdated change to b.swift whose committer date equals cached_sha.
        self.commit("b.swift", "let b = 2\n", 1_700_000_200, "fix: update b same second")
        marker = self.repo / ".build/.cached-git-sha"
        marker.parent.mkdir(parents=True)
        marker.write_text(f"{cached_sha}\n", encoding="utf-8")

        updated, bumped = mod.restore_mtimes(self.repo, marker_file=marker, now=1_800_000_555)
        self.assertEqual(updated, 2)
        self.assertEqual(bumped, 1)
        self.assertEqual(int((self.repo / "a.swift").stat().st_mtime), 1_700_000_100)
        self.assertEqual(int((self.repo / "b.swift").stat().st_mtime), 1_800_000_555)

    def test_write_marker_records_head(self):
        sha = self.commit("a.swift", "let a = 1\n", 1_700_000_100, "feat: add a")
        marker = self.repo / ".build/.cached-git-sha"
        written = mod.write_marker(self.repo, marker)
        self.assertEqual(written, sha)
        self.assertEqual(marker.read_text(encoding="utf-8").strip(), sha)

    def _populate_build_cache(self, cached_sha: str) -> Path:
        build_dir = self.repo / ".build"
        marker = build_dir / ".cached-git-sha"
        marker.parent.mkdir(parents=True, exist_ok=True)
        marker.write_text(f"{cached_sha}\n", encoding="utf-8")
        for triple in ("arm64-apple-macosx", "x86_64-apple-macosx"):
            for config in ("debug", "release"):
                cfg = build_dir / triple / config
                modules = cfg / "Modules"
                modules.mkdir(parents=True, exist_ok=True)
                for target in ("RemoteBuddy", "RemoteHIDHelperSupport", "RemoteBuddyTests"):
                    (cfg / f"{target}.build").mkdir(parents=True, exist_ok=True)
                    (cfg / f"{target}.build" / "dummy.swift.o").write_bytes(b"obj")
                    for ext in ("swiftmodule", "swiftdoc", "swiftsourceinfo", "abi.json"):
                        (modules / f"{target}.{ext}").write_bytes(b"mod")
        return marker

    def test_modified_source_swift_purges_only_affected_target_artifacts(self):
        self.commit("Sources/RemoteBuddy/View.swift", "let a = 1\n", 1_700_000_100, "feat: add view")
        self.commit("Sources/RemoteHIDHelperSupport/Helper.swift", "let h = 1\n", 1_700_000_110, "feat: add helper")
        cached_sha = self.commit("Tests/RemoteBuddyTests/ViewTests.swift", "let t = 1\n", 1_700_000_120, "test: add test")
        self.commit("Sources/RemoteBuddy/View.swift", "let a = 2\n", 1_700_000_200, "fix: update view")
        marker = self._populate_build_cache(cached_sha)

        purged = mod.invalidate_stale_source_targets(self.repo, marker_file=marker)
        self.assertEqual(purged, ["RemoteBuddy"])

        for triple in ("arm64-apple-macosx", "x86_64-apple-macosx"):
            for config in ("debug", "release"):
                cfg = self.repo / ".build" / triple / config
                modules = cfg / "Modules"
                self.assertFalse((cfg / "RemoteBuddy.build").exists())
                for ext in ("swiftmodule", "swiftdoc", "swiftsourceinfo", "abi.json"):
                    self.assertFalse((modules / f"RemoteBuddy.{ext}").exists())
                for kept in ("RemoteHIDHelperSupport", "RemoteBuddyTests"):
                    self.assertTrue((cfg / f"{kept}.build").is_dir())
                    self.assertTrue((modules / f"{kept}.swiftmodule").is_file())

    def test_deleted_source_swift_purges_affected_target(self):
        self.commit("Sources/RemoteBuddy/Old.swift", "let old = 1\n", 1_700_000_100, "feat: add old")
        cached_sha = self.commit("Sources/RemoteHIDHelperSupport/Helper.swift", "let h = 1\n", 1_700_000_110, "feat: add helper")
        self.git("rm", "Sources/RemoteBuddy/Old.swift")
        env = {"GIT_AUTHOR_DATE": "1700000200 +0000", "GIT_COMMITTER_DATE": "1700000200 +0000"}
        self.git("commit", "-m", "refactor: remove old", env=env)
        marker = self._populate_build_cache(cached_sha)

        purged = mod.invalidate_stale_source_targets(self.repo, marker_file=marker)
        self.assertEqual(purged, ["RemoteBuddy"])
        self.assertFalse((self.repo / ".build/arm64-apple-macosx/debug/RemoteBuddy.build").exists())
        self.assertTrue((self.repo / ".build/arm64-apple-macosx/debug/RemoteHIDHelperSupport.build").is_dir())

    def test_non_source_changes_purge_nothing(self):
        self.commit("Sources/RemoteBuddy/View.swift", "let a = 1\n", 1_700_000_100, "feat: add view")
        cached_sha = self.commit("Tests/RemoteBuddyTests/ViewTests.swift", "let t = 1\n", 1_700_000_110, "test: add test")
        self.commit("Tests/RemoteBuddyTests/ViewTests.swift", "let t = 2\n", 1_700_000_200, "test: update test")
        self.commit("Resources/en.lproj/Localizable.strings", '"k" = "v";\n', 1_700_000_210, "fix: copy")
        self.commit("pages/faq.html", "<p>faq</p>\n", 1_700_000_220, "docs: faq")
        marker = self._populate_build_cache(cached_sha)

        purged = mod.invalidate_stale_source_targets(self.repo, marker_file=marker)
        self.assertEqual(purged, [])
        self.assertTrue((self.repo / ".build/arm64-apple-macosx/debug/RemoteBuddy.build").is_dir())
        self.assertTrue((self.repo / ".build/arm64-apple-macosx/debug/RemoteBuddyTests.build").is_dir())

    def test_same_head_as_marker_purges_nothing(self):
        cached_sha = self.commit("Sources/RemoteBuddy/View.swift", "let a = 1\n", 1_700_000_100, "feat: add view")
        marker = self._populate_build_cache(cached_sha)

        purged = mod.invalidate_stale_source_targets(self.repo, marker_file=marker)
        self.assertEqual(purged, [])
        self.assertTrue((self.repo / ".build/arm64-apple-macosx/debug/RemoteBuddy.build").is_dir())

    def test_unknown_cached_sha_purges_all_source_targets_failsafe(self):
        self.commit("Sources/RemoteBuddy/View.swift", "let a = 1\n", 1_700_000_100, "feat: add view")
        self.commit("Sources/RemoteHIDHelperSupport/Helper.swift", "let h = 1\n", 1_700_000_110, "feat: add helper")
        marker = self._populate_build_cache("deadbeef" * 5)

        purged = mod.invalidate_stale_source_targets(self.repo, marker_file=marker)
        self.assertEqual(purged, ["RemoteBuddy", "RemoteHIDHelperSupport"])
        self.assertFalse((self.repo / ".build/arm64-apple-macosx/debug/RemoteBuddy.build").exists())
        self.assertFalse((self.repo / ".build/arm64-apple-macosx/debug/RemoteHIDHelperSupport.build").exists())
        self.assertTrue((self.repo / ".build/arm64-apple-macosx/debug/RemoteBuddyTests.build").is_dir())



if __name__ == "__main__":
    unittest.main()
