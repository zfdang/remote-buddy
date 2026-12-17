#!/usr/bin/env python3
import hashlib
import importlib.util
from unittest import mock
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('dependency', Path(__file__).with_name('verify-dependency-checkout.py'))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class CheckoutTests(unittest.TestCase):
    def test_only_clean_or_exact_product_patch_is_accepted(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            repo = root / 'dependency'
            repo.mkdir()
            def git(*args):
                return subprocess.check_output(['git', '-C', str(repo), *args], stderr=subprocess.DEVNULL)
            git('init')
            source = repo / 'source.c'
            source.write_text('original\n')
            git('add', 'source.c')
            git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-m', 'fixture')
            module.verify(repo)
            source.write_text('patched\n')
            patch = root / 'product.patch'
            patch.write_bytes(git('diff', '--binary'))
            module.verify(repo, patch)
            with self.assertRaises(ValueError): module.verify(repo)
            source.write_text('patched\nextra change\n')
            with self.assertRaises(ValueError): module.verify(repo, patch)
            source.write_text('patched\n')
            (repo / 'unexpected.c').write_text('untracked\n')
            with self.assertRaises(ValueError): module.verify(repo, patch)

    def test_invalid_argument_count_reports_usage_without_traceback(self):
        script = Path(__file__).with_name('verify-dependency-checkout.py')
        for arguments in [[], ['one', 'two', 'three']]:
            result = subprocess.run([sys.executable, str(script), *arguments], capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn('usage:', result.stderr.lower())
            self.assertNotIn('Traceback', result.stderr)


class SparklePinTests(unittest.TestCase):
    def test_cache_requires_full_digest_and_never_keeps_partial_downloads(self):
        spec = importlib.util.spec_from_file_location('prefetch', Path(__file__).with_name('prefetch-sparkle.py'))
        cache = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cache)
        digest = hashlib.sha256(b'sparkle').hexdigest()
        asset = {'sha256': digest.upper(), 'version': '2.10.1', 'assetID': 1}
        with tempfile.TemporaryDirectory() as directory, mock.patch.object(cache.subprocess, 'run') as run:
            root = Path(directory)
            run.side_effect = lambda *args, **kwargs: kwargs['stdout'].write(b'sparkle')
            cache.prefetch(asset, root)
            cache.prefetch(asset, root)
            self.assertEqual(run.call_count, 1)
            target, = root.iterdir()
            self.assertEqual(target.read_bytes(), b'sparkle')
            for sha in ('', digest[:10], 'g' * 64, digest + '0'):
                target.write_bytes(b'sparkle')
                with self.assertRaises(ValueError):
                    cache.prefetch(dict(asset, sha256=sha), root)
                self.assertFalse(target.exists())
            cache.prefetch(dict(asset, sha256='0' * 64), root)
            self.assertFalse(target.exists())
            run.side_effect = subprocess.CalledProcessError(1, 'gh')
            with self.assertRaises(subprocess.CalledProcessError):
                cache.prefetch(asset, root)
            self.assertFalse(list(root.iterdir()))


    def test_release_asset_manifest_matches_swiftpm_and_notice(self):
        root = Path(__file__).resolve().parent.parent
        asset = json.loads((root / 'scripts/sparkle-release-asset.json').read_text())
        pins = json.loads((root / 'Package.resolved').read_text())['pins']
        version = next(pin['state']['version'] for pin in pins if pin['identity'] == 'sparkle')
        self.assertEqual(asset['version'], version)
        self.assertIn(f'github.com/sparkle-project/Sparkle", exact: "{version}"', (root / 'Package.swift').read_text())
        self.assertIn(f'pinned Sparkle {version} distribution', (root / 'THIRD_PARTY_NOTICES.md').read_text())
        self.assertRegex(asset['sha256'], r'^[a-f0-9]{64}$')
        self.assertGreater(asset['assetID'], 0)


class BlackHolePinTests(unittest.TestCase):
    def test_pinned_revision_matches_notices_and_docs(self):
        root = Path(__file__).resolve().parent.parent
        build_driver = (root / 'scripts/build-driver.sh').read_text()
        revision_match = re.search(r'^revision=([0-9a-f]{40})$', build_driver, re.MULTILINE)
        self.assertIsNotNone(revision_match)
        sha = revision_match.group(1)

        notice_match = re.search(
            r'Existential Audio BlackHole v([0-9]+\.[0-9]+\.[0-9]+)\n\(upstream revision ([0-9a-f]{40})\)',
            build_driver,
        )
        self.assertIsNotNone(notice_match)
        version = notice_match.group(1)
        self.assertEqual(notice_match.group(2), sha)

        notices = (root / 'THIRD_PARTY_NOTICES.md').read_text()
        self.assertIn(f'BlackHole v{version}', notices)
        self.assertIn(f'Pinned source revision: `v{version}` / `{sha}`', notices)

        source_code = (root / 'docs/source-code.md').read_text()
        self.assertIn(
            f'[{sha}](https://github.com/ExistentialAudio/BlackHole/tree/{sha}), version v{version}.',
            source_code,
        )

        development = (root / 'docs/development.md').read_text()
        self.assertIn(f'BlackHole v{version} 的 {sha}', development)

        provenance = (root / 'docs/provenance.md').read_text()
        self.assertIn(f'BlackHole v{version}', provenance)

        for readme in ('README.md', 'README.en.md'):
            self.assertIn(
                f'[BlackHole](https://github.com/ExistentialAudio/BlackHole) v{version}',
                (root / readme).read_text(),
            )

        for guide in (
            'Resources/en.lproj/VirtualMicrophoneSetup.md',
            'Resources/zh-Hans.lproj/VirtualMicrophoneSetup.md',
        ):
            self.assertIn(f'BlackHole v{version}', (root / guide).read_text())

if __name__ == '__main__': unittest.main()
