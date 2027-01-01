#!/usr/bin/env python3
"""Check every screenshot used by setup is included in an app resource directory."""
import plistlib
import re
import struct
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
resources = Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'Resources'
# Check declarations before plist parsing, which silently collapses duplicate keys.
for strings in sorted(resources.glob('*.lproj/Localizable.strings')):
    keys = re.findall(r'^\s*"([^"\n]+)"\s*=', strings.read_text(), re.MULTILINE)
    seen = set()
    for key in keys:
        assert key not in seen, f'Duplicate localization key {key}: {strings}'
        seen.add(key)
app_sources = root / 'Sources/RemoteBuddy'
assert list((app_sources / 'Onboarding').rglob('*.swift')), 'No onboarding sources found; resource checks cannot be skipped'
setup_sources = sorted(app_sources.rglob('*.swift'))
source = '\n'.join(path.read_text() for path in setup_sources)

# Verify that all statically referenced localization keys exist in every strings file.
referenced_keys = set()
referenced_keys.update(re.findall(r'titleKey:\s*"([\w\.-]+)"', source))
referenced_keys.update(re.findall(r'detailKey:\s*"([\w\.-]+)"', source))
referenced_keys.update(re.findall(r'localization\.text\("([\w\.-]+)"\)', source))
referenced_keys.update(re.findall(r'snapshot\.text\(\s*"([\w\.-]+)"', source))
referenced_keys.update(re.findall(r'LocalizedMessage\(\s*"([\w\.-]+)"', source))
PLACEHOLDER_RE = re.compile(
    r'%(?:\d+\$)?[+#0\- ]*(?:\d+)?(?:\.\d+)?(?:ll|l|hh|h|z|t|j)?[@dDuUxXoOfeEgGcCsSp]'
)
localized_entries_by_lang = {}
for strings in sorted(resources.glob('*.lproj/Localizable.strings')):
    entries = {
        match.group(1): match.group(2)
        for match in re.finditer(
            r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;',
            strings.read_text(),
            re.MULTILINE,
        )
    }
    keys = set(entries)
    missing = [k for k in sorted(referenced_keys) if k not in keys]
    assert not missing, f'Missing referenced localization keys in {strings}: {missing}'
    localized_entries_by_lang[strings.parent.name] = entries

langs = sorted(localized_entries_by_lang)
assert len(langs) >= 2, f'Expected multiple Localizable.strings languages, got: {langs}'
base_lang, base_entries = langs[0], localized_entries_by_lang[langs[0]]
for lang, entries in localized_entries_by_lang.items():
    if lang == base_lang:
        continue
    only_base = sorted(set(base_entries) - set(entries))
    only_lang = sorted(set(entries) - set(base_entries))
    assert not only_base and not only_lang, (
        f'Localization key mismatch between {base_lang} and {lang}: '
        f'only_{base_lang}={only_base}, only_{lang}={only_lang}'
    )
    for key in sorted(base_entries):
        base_placeholders = sorted(PLACEHOLDER_RE.findall(base_entries[key].replace('%%', '')))
        lang_placeholders = sorted(PLACEHOLDER_RE.findall(entries[key].replace('%%', '')))
        assert base_placeholders == lang_placeholders, (
            f'Localization placeholder mismatch for {key} between {base_lang} '
            f'({base_placeholders}) and {lang} ({lang_placeholders})'
        )

names = set(re.findall(r'\.screenshot\("([\w-]+)"\)', source))
names.update(re.findall(r'onboardingGuideScreenshot\(\s*resourceName: "([\w-]+)"', source))
voice_tool_sources = sorted((app_sources / 'VoiceTools/Tools').glob('*.swift'))
assert voice_tool_sources, 'No voice tool descriptor sources found'
voice_tools_source = '\n'.join(path.read_text() for path in voice_tool_sources)
names.update(re.findall(r'resourceName:\s*"([\w-]+)"', voice_tools_source))
names.update(re.findall(r'microphoneGuideScreenshotResourceName:\s*"([\w-]+)"', voice_tools_source))
assert names, 'No onboarding screenshot resources found'
files = []
def image_path(name, appearance):
    return next((path for extension in ('jpg', 'jpeg', 'png')
                 if (path := resources / 'Onboarding' / f'{name}-{appearance}.{extension}').exists()), None)

def dimensions(path):
    data = path.read_bytes()
    if path.suffix == '.png':
        assert data[:8] == b'\x89PNG\r\n\x1a\n' and len(data) >= 24, f'Invalid PNG: {path}'
        return struct.unpack('>II', data[16:24])
    assert data[:2] == b'\xff\xd8', f'Invalid JPEG: {path}'
    offset = 2
    while offset < len(data):
        assert data[offset] == 0xff, f'Invalid JPEG marker: {path}'
        while offset < len(data) and data[offset] == 0xff:
            offset += 1
        assert offset < len(data), f'Truncated JPEG: {path}'
        marker = data[offset]
        offset += 1
        if marker in (0xda, 0xd9):
            break
        if marker == 0x01 or 0xd0 <= marker <= 0xd8:
            continue
        assert offset + 2 <= len(data), f'Truncated JPEG: {path}'
        length = struct.unpack('>H', data[offset:offset + 2])[0]
        assert length >= 2 and offset + length <= len(data), f'Invalid JPEG segment: {path}'
        if marker in (0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf):
            assert length >= 8, f'Truncated JPEG frame: {path}'
            height, width = struct.unpack('>HH', data[offset + 3:offset + 7])
            return width, height
        offset += length
    raise AssertionError(f'JPEG has no image dimensions: {path}')

light_only_names = {
    'doubao-menu', 'doubao-settings', 'doubao-input-microphone',
    'weixin-input-menu', 'weixin-input-settings', 'weixin-input-microphone',
    'voicebuddy-setting-fn', 'voicebuddy-setting-mic',
    'chatterfly-settings', 'chatterfly-input-microphone',
    'typeless-settings', 'typeless-input-microphone',
    'wispr-flow-settings', 'wispr-flow-input-microphone',
    'macos-dictation-enable', 'macos-dictation-shortcut', 'macos-dictation-microphone',
}
for name in sorted(names):
    light = image_path(name, 'light')
    if light is not None:
        files.append(light)
        dark = image_path(name, 'dark')
        # New local captures are light only; the view falls back to that real capture.
        if dark is not None or name not in light_only_names:
            assert dark is not None, f'Missing dark screenshot: {name}'
            files.append(dark)
        continue
    localized_lights = [image_path(f'{name}-{lang}', 'light') for lang in ('zh', 'en')]
    assert all(path is not None for path in localized_lights), f'Missing light screenshot: {name}'
    files.extend(localized_lights)
    for lang in ('zh', 'en'):
        dark = image_path(f'{name}-{lang}', 'dark')
        if dark is not None or name not in light_only_names:
            assert dark is not None, f'Missing dark screenshot: {name}-{lang}'
            files.append(dark)
# Product catalog and button-mapping resources are required even while adapters remain planned.
catalog = (app_sources / 'Devices/RemoteSetupDevice.swift').read_text()
remote_descriptor_sources = sorted((app_sources / 'Remotes').rglob('*.swift'))
assert remote_descriptor_sources, 'No remote descriptor sources found'
device_catalog = '\n'.join(path.read_text() for path in remote_descriptor_sources)
illustrations = set(re.findall(r'return "(\w+(?:Illustration|Photo))"', catalog))
illustrations.update(re.findall(r'"(\w+(?:Illustration|Photo))"', device_catalog))
assert illustrations, 'No product catalog illustrations found'
files.extend(resources / f'{name}.png' for name in sorted(illustrations))
for path in files:
    width, height = dimensions(path)
    assert width > 0 and height > 0, f'Empty image: {path}'

# Palette quantization produces vertical bands across the Xiaomi metal gradient.
if resources.resolve() == (root / 'Resources').resolve():
    original = (root / 'assets/XiaomiRemoteIllustration.png').read_bytes()
    for copy in (resources / 'XiaomiRemoteIllustration.png', root / 'pages/assets/devices/xiaomi.png'):
        assert copy.read_bytes() == original, f'Expected original Xiaomi artwork: {copy}'

    thumb = root / 'pages/assets/devices/xiaomi-thumb.png'
    assert dimensions(thumb) == (165, 336) and thumb.read_bytes()[24:26] == bytes([8, 6]), \
        'Expected an 8-bit RGBA Xiaomi thumbnail at twice the homepage display height'
    for page in ('index.html', 'index.en.html'):
        assert 'assets/devices/xiaomi-thumb.png" width="165" height="336"' in (root / 'pages' / page).read_text(), page

profile_path = resources / 'Profiles' / 'RemoteBuddy-BluetoothLogging.mobileconfig'
assert profile_path.is_file(), f'Missing logging profile: {profile_path}'
profile_plist = plistlib.loads(profile_path.read_bytes())
assert profile_plist.get('PayloadType') == 'Configuration', f'Invalid PayloadType in {profile_path}'
assert profile_plist.get('PayloadRemovalDisallowed') is False, f'Profile must be removable: {profile_path}'
logging_payloads = [
    item for item in profile_plist.get('PayloadContent', [])
    if isinstance(item, dict) and item.get('PayloadType') == 'com.apple.system.logging'
]
assert len(logging_payloads) == 1, f'Expected one logging payload in {profile_path}'
logging_payload = logging_payloads[0]
assert not logging_payload.get('System', {}).get('Enable-Private-Data'), (
    f'Profile must not enable global System.Enable-Private-Data: {profile_path}'
)
bt_options = logging_payload.get('Subsystems', {}).get('com.apple.bluetooth', {}).get('DEFAULT-OPTIONS', {})
assert bt_options.get('Enable-Private-Data') is True, (
    f'Profile must enable Enable-Private-Data for com.apple.bluetooth: {profile_path}'
)
assert bt_options.get('Level', {}).get('Enable') == 'Debug', (
    f'Profile must enable Debug level for com.apple.bluetooth: {profile_path}'
)
assert 'Persist' not in bt_options.get('Level', {}), (
    f'Profile must not force persistent disk logging: {profile_path}'
)

print(f'Verified {len(files)} setup and device images and 1 logging profile in {resources}')
