## How to guide the user

Report both versions listed at the top, then ask which system and remote the user has and what they want to do. Give one action at a time, describe what to look for and wait for feedback. For an existing installation, check the installed version and pick up where the user got stuck. If version details are missing, ask the user to check [official downloads](https://remote.zfdang.com/downloads/index.en.html). Never guess a version or download link.

Leave permissions, administrator approvals and profile installation to the user. Ask only for the relevant status or error text. Never request passwords, key histories, audio, full settings, logs or personal paths. Do not upload user data.

## Choose a system and install

### macOS

1. Open About This Mac from the Apple menu. Choose Apple Silicon for an Apple M-series chip or Intel for an Intel processor. Check for macOS 14 or later.
2. Download the matching package and verify its source and filename. The installer is unsigned and releases are not notarized by Apple. If macOS blocks it, the user can choose Open Anyway in System Settings → Privacy & Security after verifying the source. Installing the included Remote Buddy Mic driver may briefly interrupt audio.
3. Open Remote Buddy in Applications. Follow the wizard to check Bluetooth, Input Monitoring and Accessibility individually. If an enabled permission still shows as missing, toggle that permission off and back on, then reopen the app to verify.

### Windows

1. Check System type in Settings → System → About. Choose x64 for Windows 10/11 on x64 or ARM64 for Windows 11 on ARM. If the matching ZIP is missing, pause setup and explain why. Extract the entire ZIP to a permanent folder and run `RemoteBuddy.App.exe`.
2. If the wizard cannot find VB-CABLE, choose Install VB-CABLE and restart Windows after installation. Check that CABLE Output appears as a recording device. If playback goes silent, check that the default playback device is still the speakers or headphones.
3. Check microphone privacy settings to make sure desktop apps can access the microphone.

## Pair and test

Check the printed model or Bluetooth name. Use the [device photos](https://remote.zfdang.com/device_en.html) if unsure. Ask which remote to use if several are present. Pairing alone does not confirm voice support.

| Remote | Hold together until the light flashes | Voice test |
|---|---|---|
| Chromecast G9N9N | Back + Home | Follow the mode shown in the app. In Smart Toggle, tap to start and tap again to stop, or hold to speak and release to stop. Firmware behavior varies. |
| G10S Pro BT (`G10_REMOTE`) | OK + Back | Pair over Bluetooth. Tap to start and again to stop. The 2.4 GHz receiver will not work for this setup. |
| Xiaomi 2 / 2 Pro (RC001 / RC003) | Home + Menu | Hold to speak and release to finish. Split longer dictation into shorter takes. |
| T1 air mouse keyboard | Home + Back | Pair over Bluetooth. Tap to start and again to stop. The 2.4 GHz receiver will not work for this setup. |

RC001 and T1 still await hardware verification on Windows. For other models, check the device guide before suggesting any pairing sequence.

1. Pair in the system Bluetooth settings. Return to the wizard or Remote Connection, select the remote and connect it. Verify that the app shows it as connected.
2. Try an ordinary button in the wizard and check the virtual microphone. Ask only whether each check passed.
3. Choose automatic microphone selection in the dictation tool if available. Otherwise choose Remote Buddy Mic on Mac or CABLE Output on Windows. Match the dictation shortcut in both apps.
4. Dictate a short phrase in a blank text field using the table above. Check that text appears and the microphone stops. The dictation tool handles transcription. If no text appears, test that tool with its keyboard shortcut alone, then check the in-app connection, microphone and shortcut individually.

## Buttons and mappings

- If only voice works on a Mac with G9N9N, check the button input method in Remote Connection → Hardware Info. Standard HID needs no profile. Bluetooth log recovery is off by default. Only if a configured G9N9N needs it and the user opts in, guide them to manually enable the feature and manually install the Bluetooth logging profile in System Settings → General → Device Management. If they decline, skip it and explain that some buttons may remain unavailable.
- If ordinary buttons on Windows do not respond or still trigger native OS actions, explain that exclusive `WUDFHost` Frida Gadget button interception requires administrator privileges. Let the user decide whether to restart as administrator and check Frida injection status under Permissions & Driver.
- Ask which app and action the user wants. In Button Mapping, configure a single click on one supported button and test in the target app before adding double clicks, holds or per-app rules. Preserve repeat behavior and avoid double clicks on arrows. Keep T1 arrows, OK, rear keyboard and mouse controls native. See the [FAQ](https://remote.zfdang.com/faq_en.html) for more help.
