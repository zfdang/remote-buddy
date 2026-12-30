#!/usr/bin/env python3
"""Generate icon resources from the supplied artwork with transparent backgrounds."""
import argparse
from pathlib import Path
from PIL import Image
import subprocess

root = Path(__file__).resolve().parent.parent
resources = root / 'Resources'
artwork = resources / 'IconArtwork'


def generate_app_icon():
    iconset = resources / 'AppIcon.iconset'
    iconset.mkdir(exist_ok=True)

    app = Image.open(artwork / 'app.png').convert('RGBA')
    app_1024 = app.resize((1024, 1024), Image.Resampling.LANCZOS)
    app_1024.save(resources / 'AppIcon.png', optimize=True, compress_level=9)
    pages_app_icon = root / 'pages' / 'assets' / 'app-icon.png'
    if pages_app_icon.parent.exists():
        app_1024.save(pages_app_icon)

    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            suffix = '@2x' if scale == 2 else ''
            icon = app.resize((size * scale, size * scale), Image.Resampling.LANCZOS)
            quantized = icon.quantize(
                colors=256,
                method=Image.Quantize.FASTOCTREE,
                dither=Image.Dither.FLOYDSTEINBERG,
            )
            quantized.save(iconset / f'icon_{size}x{size}{suffix}.png', optimize=True, compress_level=9)
    subprocess.run(['iconutil', '-c', 'icns', str(iconset), '-o', str(resources / 'AppIcon.icns')], check=True)


def generate_menu_bar_icons():
    destination = resources / 'MenuBarIcons'
    destination.mkdir(exist_ok=True)
    for source in sorted((artwork / 'MenuBar').glob('*.png')):
        with Image.open(source) as image:
            if image.mode != 'RGBA' or image.width != image.height or image.width < 44:
                raise ValueError(f'Menu bar artwork must be a square RGBA PNG at least 44 px wide: {source}')
            for scale in (1, 2):
                suffix = '@2x' if scale == 2 else ''
                size = 22 * scale
                image.resize((size, size), Image.Resampling.LANCZOS).save(destination / f'{source.stem}{suffix}.png')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--menu-bar-only', action='store_true', help='Update only the menu bar PNG resources')
    args = parser.parse_args()
    if not args.menu_bar_only:
        generate_app_icon()
    generate_menu_bar_icons()
