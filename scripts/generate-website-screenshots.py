#!/usr/bin/env python3
"""Generate optimized screenshots for the Remote Buddy website."""
import os
from pathlib import Path
import subprocess
import tempfile
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
APP_PATH = ROOT / "dist/website-screenshots/Remote Buddy.app/Contents/MacOS/RemoteBuddy"
OUTPUT_DIR = ROOT / "pages/assets/screenshots"

SETTINGS_SECTIONS = [
    ("general", "general-1020x772.png", "general"),
    ("permissions", "permissions-1020x772.png", "permissions"),
    ("mapping", "mapping-1020x772.png", "mapping"),
    ("applicationIntegration", "applicationIntegration-1020x772.png", "application-integration"),
    ("about", "about-1020x772.png", "about"),
]

ONBOARDING_STEPS = [
    ("01-permissions.png", "wizard-permissions"),
    ("02-control-source.png", "wizard-source"),
    ("03-remote.png", "wizard-remote"),
    ("04-controls.png", "wizard-controls"),
    ("05-voice-trigger.png", "wizard-driver"),
    ("07-voice-test.png", "wizard-test"),
]

def ensure_binary() -> Path:
    print("Building current sources with CONFIGURATION=debug...")
    env = os.environ.copy()
    env["CONFIGURATION"] = "debug"
    env["APP_BUNDLE_DESTINATION"] = str(APP_PATH.parents[2])
    if "DEVELOPER_DIR" not in env and Path("/Applications/Xcode.app/Contents/Developer").exists():
        env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
    subprocess.run(["scripts/build-app.sh"], cwd=ROOT, env=env, check=True)
    return APP_PATH

def render_settings(bin_path: Path, language: str, output_tmp: Path, extra_env=None):
    env = os.environ.copy()
    env["REMOTE_BUDDY_SETTINGS_SCREENSHOT_DIR"] = str(output_tmp)
    env["REMOTE_BUDDY_SETTINGS_SCREENSHOT_REMOTE_CARDS"] = "1"
    env["REMOTE_BUDDY_SETTINGS_SCREENSHOT_CHROMECAST"] = "1"
    env["REMOTE_BUDDY_SETTINGS_SCREENSHOT_UP_TO_DATE"] = "1"
    env["REMOTE_BUDDY_SETTINGS_SCREENSHOT_LANGUAGE"] = language
    env["REMOTE_BUDDY_SETTINGS_SCREENSHOT_APPEARANCE"] = "light"
    env.update(extra_env or {})
    subprocess.run([str(bin_path)], cwd=ROOT, env=env, check=True)

def render_onboarding(bin_path: Path, language: str, output_tmp: Path, extra_env=None):
    env = os.environ.copy()
    env["REMOTE_BUDDY_ONBOARDING_SCREENSHOT_DIR"] = str(output_tmp)
    env["REMOTE_BUDDY_ONBOARDING_SCREENSHOT_LANGUAGE"] = language
    env["REMOTE_BUDDY_ONBOARDING_SCREENSHOT_APPEARANCE"] = "light"
    env["REMOTE_BUDDY_ONBOARDING_SCREENSHOT_CONTROL_SOURCE"] = "chromecast_remote"
    env["REMOTE_BUDDY_ONBOARDING_SCREENSHOT_DEVICE"] = "chromecastG9N9N"
    env["REMOTE_BUDDY_ONBOARDING_SCREENSHOT_VOICE_TOOL"] = "wispr_flow"
    env.update(extra_env or {})
    subprocess.run([str(bin_path)], cwd=ROOT, env=env, check=True)

MAX_RETINA_WIDTH = 1380


def save_jpeg(src: Path, dst: Path, max_width: int = MAX_RETINA_WIDTH):
    with Image.open(src) as img:
        icc_profile = img.info.get("icc_profile")
        rgb = img.convert("RGB")
        if rgb.width > max_width:
            target_height = round(rgb.height * max_width / rgb.width)
            rgb = rgb.resize((max_width, target_height), Image.Resampling.LANCZOS)

        save_kwargs = {
            "format": "JPEG",
            "quality": 92,
            "subsampling": 0,
            "optimize": True,
            "progressive": True,
        }
        if icc_profile:
            save_kwargs["icc_profile"] = icc_profile
        rgb.save(dst, **save_kwargs)

def integration_variants():
    section = {"REMOTE_BUDDY_SETTINGS_SCREENSHOT_SECTION": "applicationIntegration"}
    return [
        ("permission-missing", dict(section, REMOTE_BUDDY_SETTINGS_SCREENSHOT_PERMISSIONS="missing")),
        ("preparing", dict(section, REMOTE_BUDDY_SETTINGS_SCREENSHOT_INTEGRATION_STATUS="preparing")),
        ("preserved", dict(section, REMOTE_BUDDY_SETTINGS_SCREENSHOT_INTEGRATION_STATUS="preserved")),
    ]

def main():
    bin_path = ensure_binary()
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    for lang_code, lang_suffix in [("zh-Hans", "zh"), ("en", "en")]:
        with tempfile.TemporaryDirectory() as tmp_settings_dir, \
             tempfile.TemporaryDirectory() as tmp_onboarding_dir:
            print(f"Rendering {lang_code} settings screenshots...")
            render_settings(bin_path, lang_code, Path(tmp_settings_dir))
            for _, raw_filename, target_id in SETTINGS_SECTIONS:
                source_file = Path(tmp_settings_dir) / raw_filename
                if lang_suffix == "zh" and target_id == "mapping":
                    continue
                target_file = OUTPUT_DIR / f"{target_id}-{lang_suffix}.jpg"
                print(f"Saving {target_file.name}...")
                save_jpeg(source_file, target_file)

            # Keep the maintainer's Chinese connection and mapping captures.
            section_overrides = [
                ("mapping", "mapping", 1050, "0", "1", ""),
                ("connection", "connection", 960, "1", "1", ""),
                ("commonPhrases", "phrases", 772, "1", "0", ""),
                ("integration", "integration", 772, "1", "1", "voice_buddy"),
            ]
            for section, target_id, height, cards, chromecast, voice_tool in section_overrides:
                if lang_suffix == "zh" and section in {"connection", "mapping"}:
                    continue
                overrides = {
                    "REMOTE_BUDDY_SETTINGS_SCREENSHOT_SECTION": section,
                    "REMOTE_BUDDY_SETTINGS_SCREENSHOT_REMOTE_CARDS": cards,
                    "REMOTE_BUDDY_SETTINGS_SCREENSHOT_CHROMECAST": chromecast,
                    "REMOTE_BUDDY_SETTINGS_SCREENSHOT_SIZE": f"1020x{height}",
                }
                if voice_tool:
                    overrides["REMOTE_BUDDY_SETTINGS_SCREENSHOT_VOICE_TOOL"] = voice_tool
                render_settings(bin_path, lang_code, Path(tmp_settings_dir), overrides)
                raw_png = Path(tmp_settings_dir) / f"{section}-1020x{height}.png"
                save_jpeg(raw_png, OUTPUT_DIR / f"{target_id}-{lang_suffix}.jpg")

            for variant, overrides in integration_variants():
                render_settings(bin_path, lang_code, Path(tmp_settings_dir), overrides)
                save_jpeg(Path(tmp_settings_dir) / "applicationIntegration-1020x772.png",
                          OUTPUT_DIR / f"application-integration-{variant}-{lang_suffix}.jpg")

            print(f"Rendering {lang_code} onboarding screenshots...")
            render_onboarding(bin_path, lang_code, Path(tmp_onboarding_dir))
            for raw_filename, target_id in ONBOARDING_STEPS:
                source_file = Path(tmp_onboarding_dir) / raw_filename
                target_file = OUTPUT_DIR / f"{target_id}-{lang_suffix}.jpg"
                print(f"Saving {target_file.name}...")
                save_jpeg(source_file, target_file)

            # Leave room for the full tool list and the Wispr Flow shortcut guide.
            render_onboarding(bin_path, lang_code, Path(tmp_onboarding_dir), {
                "REMOTE_BUDDY_ONBOARDING_SCREENSHOT_SIZE": "1120x1050",
                "REMOTE_BUDDY_ONBOARDING_SCREENSHOT_GUIDE_STEP": "1",
            })
            save_jpeg(Path(tmp_onboarding_dir) / "06-voice-tool.png",
                      OUTPUT_DIR / f"wizard-tool-{lang_suffix}.jpg")

    print("Screenshots generation complete!")

if __name__ == "__main__":
    main()
