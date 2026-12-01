#!/usr/bin/env python3
import importlib.util
import json
from pathlib import Path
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

if __name__ == '__main__': unittest.main()
