# Remote Buddy

[简体中文](README.md) | **English**

Turn a remote control into a voice-input button for your computer. Press to talk, release to finish, and let your preferred input method or dictation tool enter text into the current field.

[Website](https://remote.zfdang.com/index.en.html) · [Downloads](https://github.com/zfdang/remote-buddy/releases) · [Device Guide](https://remote.zfdang.com/device_en.html) · [FAQ](https://remote.zfdang.com/faq_en.html)

This repository is the native **macOS 14 and later** edition (Apple Silicon and Intel Macs). For **Windows 10/11**, please visit the companion open-source project [Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows) (built with .NET 10 LTS C# / WPF + VB-CABLE, featuring full ATVV protocol support and button mapping for G9N9N, Xiaomi, and other remotes).

## Set up with an AI assistant

[Copy the message on the website](https://remote.zfdang.com/index.en.html#setup) or copy it below into your preferred AI chat. If your assistant cannot open the link, [download the guide](https://remote.zfdang.com/AI-GUIDE.en.md) and attach it.

```text
Help me set up Remote Buddy. Read the full guide at
https://remote.zfdang.com/AI-GUIDE.en.md
If you can’t open it, ask for the file. Don’t guess.

Report both macOS and Windows versions. Check my OS, chip and remote model. Guide me through setup, pairing, voice tests or mapping. Give one checkable step and wait for my reply each time.

I’ll handle permissions and approvals. Don’t collect or upload key histories, audio, logs, full settings or personal paths.
```

This repository also includes the [Remote Buddy Agent Skill](skills/remote-buddy/) to assist with installation, permissions, and button mapping:

```bash
npx skills add zfdang/remote-buddy --skill remote-buddy -g
```

## Screenshots

### General

<img src="pages/assets/screenshots/general-en.jpg" alt="General settings showing permissions, remote connections and Voice Buddy integration" width="640">

---

### Remote connections

<img src="pages/assets/screenshots/connection-en.jpg" alt="Connection status and microphone gain for Xiaomi Remote 2 Pro and G9N9N" width="640">

---

### Voice tool integration

<img src="pages/assets/screenshots/integration-en.jpg" alt="Voice tool integration with Voice Buddy selected" width="640">

---

### Button mapping

<img src="pages/assets/screenshots/mapping-en.jpg" alt="Default single-click, double-click and long-press actions for G9N9N across all apps" width="640">

Choose a remote and mapping scope, then click a gesture on the remote diagram to edit that button. Use ⌘F in the action browser to search across categories by name or shortcut. Simple actions such as Return or Copy take effect immediately. For custom shortcuts, sequences, fixed text, URLs and custom apps, click **Apply** to replace the existing mapping.

In an app profile, **Use Global** removes the override for that gesture. Choose **No Action** to suppress an inherited action in that app. On supported buttons, single-press passthrough suspends double and long presses. Their saved assignments resume when you turn off passthrough.

## What can it do?

- **Pick up the remote and speak.** Dictate with your preferred input method or voice tool while you lean back, step away from your desk, or speak softly into the remote. On a G9N9N, tap once to start hands-free dictation and tap again to stop. You can also hold to talk and release to stop.
- **Browse and reply one-handed.** Use the arrow keys to scroll or pass Left and Right arrows straight through in Safari or Chrome. Switch to a chat or AI app and the same button can send a message or insert a saved phrase. On supported buttons, single, double, and long presses can each do something different.
- **Find the conversation box before you speak.** Enable this for WeChat, ChatGPT, Claude, DeepSeek, Gemini, WorkBuddy, Hermes, ZCode, or the Antigravity desktop app. If you’ve already selected a text field, dictation stays there. Otherwise, Remote Buddy tries to focus the current conversation box.
- **Keep one remote at your desk and another by the couch.** The setup guide walks you through connecting a remote, choosing a voice tool, and trying a sentence. You can connect multiple remotes, and set the buttons and microphone level separately for each one.

Remote Buddy processes remote audio on your Mac. It doesn’t save recordings or transcript history or collect usage statistics. It doesn’t upload logs. Your chosen voice tool handles recognition, and its settings determine whether it goes online.

## How does it work?

```text
Remote microphone → Bluetooth audio → Remote Buddy → Virtual microphone → Input tool
Remote voice button → Remote Buddy → Voice shortcut → Text in the current field
Remote ordinary buttons → Remote Buddy → Per-app shortcuts / scroll / phrases → Active app
```

The app decodes remote audio into a virtual microphone while triggering the selected tool's voice shortcut, and maps ordinary remote buttons per frontmost app directly to shortcuts, scrolling, or common phrases. It bridges hardware and software without running its own speech-recognition model; live transcription, speed, and corrections depend on the input tool.

## How do I use it?

Download `Remote_Buddy_*.pkg` from [GitHub Releases](https://github.com/zfdang/remote-buddy/releases) or the [website download mirror](https://remote.zfdang.com/downloads/index.en.html). One installer includes both the app and its virtual microphone driver.

1. Install and open `/Applications/Remote Buddy.app`.
2. Follow the guide to grant Bluetooth, Input Monitoring, and Accessibility permissions. The app follows your system language by default; you can choose English or Chinese on the first screen.
3. Select and connect your remote, test its buttons, and wait for the driver and fixed output checks to pass. In your input tool, choose automatic microphone selection if available. Otherwise, choose **Remote Buddy Mic**. In Doubao, Auto Detect lets you alternate between keyboard and remote dictation. Remote Buddy sends remote audio to Remote Buddy Mic automatically, without an output picker or fallback to BlackHole or speakers.
4. Configure the tool's voice shortcut (`Ctrl+Shift+R` recommended by default, or `Fn`/custom shortcut) under **Integration**, then test it with the guide.
5. Focus a text field and use your remote's voice trigger: G9N9N defaults to Smart Toggle (tap once for hands-free listening and press again to stop, or normally hold for at least 0.7s to stop on release), T1 presses once to start and again to stop, and Xiaomi requires holding while speaking. Adjust the start/stop behavior for tap-based tools such as Typeless.

HID `0x011B` (`zhuhai_jieli`) units report a stop late after a quick tap. If no audio frames were decoded, a stop reported 1.0–1.5 seconds after the stream starts can still count as a hands-free tap. See the [G9N9N hardware matrix](docs/g9n9n-compatibility.md).

On the Connections page, remove an unused remote and its saved app settings. Its macOS Bluetooth pairing remains; choosing Add Device may rediscover previously removed remotes.

Configure single, double, and long presses for Xiaomi, T1, and validated G9N9N versions under **Buttons**. Use **Run Setup Guide Again** at the top of **General** settings to repeat validation. G9N9N hardware and firmware revisions vary; check **HID version** and firmware fields in **Connections**, and see the [G9N9N Hardware Matrix](https://remote.zfdang.com/g9n9n-compatibility_en.html) ([Chinese repo matrix](docs/g9n9n-compatibility.md)).

Driver installation requires administrator authorization and briefly interrupts audio; upgrades where the driver has not changed skip restarting macOS audio services. Current installers are not Apple-notarized and may be blocked by macOS. See [installation and release notes](docs/releases.md).

## Which devices are supported?

| Device & Model | Status | Voice Trigger | Voice Duration Limit | Ordinary Buttons | Purchase Link | Other Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Google Chromecast Voice Remote (G9N9N) | **Supported (recommended)** | **Varies by revision**: `0x0110 / FW 26.2` supports Tap & Hold (Smart Toggle default, ≥0.7s hold stops on release); `A3 / FW 26.5` tap-to-toggle reaches ~53.7s via capture-mode fallback (single Windows sample, [windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)) | **Varies by revision**: `0x0110 / FW 26.2` extends past 60s via `MIC_EXTEND` (3–30 min host cap, [#367](https://github.com/zfdang/remote-buddy/issues/367)); `0x011B` caps at **~60.6s** ([#280](https://github.com/zfdang/remote-buddy/issues/280)); `A3 / FW 26.5` caps at **~15s** on hold (firmware limit), ~53.7s on tap ([#370](https://github.com/zfdang/remote-buddy/issues/370) · [windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)) | **All 14 buttons**: `IOHID` on `0x0110 / FW 26.2` and `A3 / FW 26.5`; opt-in `BTLEServer` log recovery (`.mobileconfig`) on `26.7`/`26.0`/`0x011B`/`ZTKA-IR57` | ~¥15 CNY (`0x0110 / FW 26.2`), [Pinduoduo](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi) | Shared `18D1:9450` / `0x0110` IDs do not guarantee identical firmware behavior; see measured matrix on [Website](https://remote.zfdang.com/g9n9n-compatibility_en.html) · [GitHub (Chinese)](docs/g9n9n-compatibility.md) |
| Xiaomi Bluetooth Remote 2 / 2 Pro (`RC001` / `RC003`) | **Supported** | **Hold only** (hold to talk, release to stop) | **~60s** (hardware firmware limit) | **All control buttons** (single/double/long press & phrases, native HID) | 2 Pro ~¥99 CNY, [Youpin](https://www.xiaomiyoupin.com/detail?gid=183179) | `RC001` = Remote 2 (replaceable batteries), `RC003` = 2 Pro (USB-C rechargeable); identical voice and button mapping |
| T1 Air-Mouse & Keyboard Voice Remote (and compatible clones) | **Supported** | **Tap** (tested sample: press once to start, press again to stop) | **Configurable** (tested sample supports keepalive past 60s; auto-stop timeout configurable in General settings from 3–30 min, 5 min default; clone batches require individual verification) | **7 front buttons** remappable + D-pad/OK, rear QWERTY keyboard, and air mouse pass through | ~¥50 CNY, [Taobao Search](https://s.taobao.com/search?q=T1%20%E8%93%9D%E7%89%99%20%E9%A3%9E%E9%BC%A0%20%E8%AF%AD%E9%9F%B3) | Requires **direct Bluetooth** (not 2.4 GHz USB receiver); clones require individual verification; [Hardware notes](docs/t1-remote-hardware-debugging.md) (Chinese) |
| Google TV Streamer Voice Remote (GY3LE) | **Planned** | Not supported yet | — | Not supported yet | — | Adapter implementation and hardware validation pending |
| Apple Siri Remote | **Planned** | Not supported yet | — | Not supported yet | — | Adapter implementation and hardware validation pending |

See the **[Supported Remotes & Buying Guide](https://remote.zfdang.com/device_en.html)** for real photos, three-remote size comparisons, features, reference prices, and store links (see also [repo device archive](devices/supported-devices.md), Chinese). Changing the input tool to start/stop taps does not keep a pure push-to-talk remote (such as Xiaomi) recording after its physical button is released.

Unsure which remote to pick? Check the website comparison and buying guide above, or see our earlier [Xiaomi 2 Pro vs T1 Remote Comparison](devices/xiaomi-2pro-vs-t1-remote.md) (Chinese) with photos, dimensions, and voice-input differences.

The device scope is limited to these five entries. Google hardware model numbers follow [Google's regulatory documentation](https://support.google.com/product-documentation/answer/4541589?hl=en). Third-party replacements require separate validation; a seller's “compatible with G9N9N” label does not establish support.

Bluetooth pairing alone does not establish compatibility: the remote must use a supported button and audio protocol.

## Which input methods and tools can I use?

| Tool | Integration |
| --- | --- |
| [WeType / WeChat Input Method](https://z.weixin.qq.com/) | Dedicated setup entry with voice shortcut and microphone setup (prefer Auto Detect if available; otherwise Remote Buddy Mic) |
| [Doubao Input Method](https://shurufa.doubao.com/) | Dedicated setup entry with hold and tap behavior (choosing Auto Detect lets you alternate between keyboard and remote dictation) |
| [Tencent Chatterfly](https://chatterfly.tencent.com/) | Hold-to-talk only; enable global voice shortcuts, use automatic microphone selection if available (otherwise select Remote Buddy Mic), and verify with the guide |
| [Voice Buddy](https://myvoicebuddy.com/en.html) | 100% local offline AI voice input & polish tool on Apple Silicon, supporting Hold and Toggle modes with automatic microphone selection (or Remote Buddy Mic) and `Fn` trigger |
| [NetEase Bageshuo](https://bug.youdao.com/) | Dedicated setup entry with voice shortcut and microphone configuration |
| Typeless | Configure its voice shortcut and start/stop behavior |
| Wispr Flow | Configure the Push to talk shortcut. Try Auto-detect for the microphone, or select Remote Buddy Mic if needed |
| macOS Dictation | Built in, no third-party app; set the shortcut to Press 🌐 Twice. Holding the remote presses Fn twice to start, and releasing it presses Fn once to stop |
| Other voice-input tools | Configure a custom shortcut under Other Tools |

The tool must accept the virtual microphone and expose a usable voice shortcut (`Fn` or custom shortcut in Integration settings, with optional "Bypass Input Source Switching" for global-shortcut IMEs). Versions and settings vary: verify the actual behavior with the guide. A configuration entry does not mean every version has been tested.

## More information

- [FAQ & Troubleshooting](https://remote.zfdang.com/faq_en.html)
- [G9N9N Compatibility Guide](https://remote.zfdang.com/g9n9n-compatibility_en.html) ([Chinese repo notes](docs/g9n9n-compatibility.md))
- [Interface and troubleshooting](docs/interface.md)
- [Website and deployment](docs/website.md)
- [Development and builds](docs/development.md)
- [Builds and fixed signing certificates](docs/build-and-signing.md)
- [Releases and installers](docs/releases.md)
- [Architecture and scope](docs/architecture.md)
- [Privacy and testing](docs/privacy-and-testing.md)
- [Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows)
- [Source provenance](docs/provenance.md), [GPL-3.0-only license](LICENSE), [third-party notices](THIRD_PARTY_NOTICES.md)

## Download and uninstall

Download from [GitHub Releases](https://github.com/zfdang/remote-buddy/releases) or the [website download mirror](https://remote.zfdang.com/downloads/index.en.html): choose `*_macOS_arm64.pkg` for Apple Silicon or `*_macOS_intel.pkg` for Intel. Each contains the app and its **Remote Buddy Mic** driver.

To uninstall, download `Remote_Buddy_Uninstaller_*_macOS_universal.pkg` (works on both architectures) and open the package in macOS Installer. The default removes the app, driver, and your settings, logs and caches. Uncheck the personal-data removal option to retain settings and logs. Installer’s fixed **Install** button executes uninstall actions; no software is installed. Administrator authorization is required; audio briefly restarts. See [uninstallation details](docs/uninstall.md).

## References

| Project / module | Role |
| --- | --- |
| [remote-mic-app](https://github.com/HD838A/remote-mic-app) | Code foundation for remote connectivity, audio bridging, button mappings, and interface |
| [remote-bridge-hub](https://github.com/xxb26553663-star/remote-bridge-hub) | Xiaomi ATVV protocol, ADPCM decoding, and HID mapping reference |
| [vibe-mote](https://github.com/Tilkmilk/vibe-mote) | Reference for Google TV / Chromecast remote HID buttons, ATVV audio, and third-party replacement differences (Windows implementation) |
| [ATVVoice](https://github.com/b0o/ATVVoice) | Linux implementation with verified G9N9N support; ATVV negotiation, synchronization, and keepalive reference |
| [mi-remote-mapper](https://github.com/81199000/mi-remote-mapper) | macOS CoreBluetooth, HID, and virtual audio reference; not G9N9N hardware acceptance evidence |
| [mi-ao](https://github.com/fanxeon/mi-ao) | macOS ATVV decoding and capability validation reference; unverified models such as GY3LE still require hardware validation |
| [mi_remote_control](https://github.com/godarrenw/mi_remote_control) | Reference for button actions, application profiles, and troubleshooting |
| [open-voice-bridge](https://github.com/nijez/open-voice-bridge) | Reference for device capability modeling and audio-path diagnostics |
| [10RemoteHub](https://github.com/yizhixiaoheigou/10RemoteHub) | Cross-platform TV remote voice decoding (ATVV/HID mSBC/USB mic), photo key learning, and per-app mapping reference |
| [BlackHole](https://github.com/ExistentialAudio/BlackHole) v0.7.3 | Virtual microphone driver |
| [MiRemoteVoice](https://github.com/VincentKingHsu/MiRemoteVoice) | USB-transport loopback compatibility design reference |
| [Sparkle](https://github.com/sparkle-project/Sparkle) 2.10.1 | macOS in-app updates with signed combined installers |
| [codex-siri-remote](https://github.com/luobosibing2/codex-siri-remote) | Historical reference for Apple remote HID and touch behavior |
| [SiriRemoteForge](https://github.com/HOLODATA-COM/SiriRemoteForge) | Historical reference for Apple remote audio and PacketLogger formats |
| [iRemote A2854](https://github.com/DaviBaum/iRemote-A2854) | Historical reference for Apple remote diagnostics and authorization |
| [Opus](https://www.opus-codec.org/) | Codec referenced by historical Apple remote compatibility code; its dynamic library is not included in the current installer |

Historical references do not imply current Apple remote support. See the [module inventory](docs/modules.md) for internal modules and macOS frameworks, and [third-party notices](THIRD_PARTY_NOTICES.md) for versions, copyrights, and licenses.

## Community Contributors

Thanks to everyone who opened an issue or pull request and helped find problems and improve Remote Buddy (ordered by date of first contribution):

<!-- contributors:start -->
<table align="center">
  <tr>
    <td align="center" width="120"><a href="https://github.com/freeyoung"><img src="https://github.com/freeyoung.png?size=80" width="56" height="56" alt="@freeyoung" style="border-radius:50%;" /><br />@freeyoung</a></td>
    <td align="center" width="120"><a href="https://github.com/melotusme"><img src="https://github.com/melotusme.png?size=80" width="56" height="56" alt="@melotusme" style="border-radius:50%;" /><br />@melotusme</a></td>
    <td align="center" width="120"><a href="https://github.com/CRENH"><img src="https://github.com/CRENH.png?size=80" width="56" height="56" alt="@CRENH" style="border-radius:50%;" /><br />@CRENH</a></td>
    <td align="center" width="120"><a href="https://github.com/CLEVOZ"><img src="https://github.com/CLEVOZ.png?size=80" width="56" height="56" alt="@CLEVOZ" style="border-radius:50%;" /><br />@CLEVOZ</a></td>
    <td align="center" width="120"><a href="https://github.com/MrTaoSix"><img src="https://github.com/MrTaoSix.png?size=80" width="56" height="56" alt="@MrTaoSix" style="border-radius:50%;" /><br />@MrTaoSix</a></td>
    <td align="center" width="120"><a href="https://github.com/qingfengmingyue0811"><img src="https://github.com/qingfengmingyue0811.png?size=80" width="56" height="56" alt="@qingfengmingyue0811" style="border-radius:50%;" /><br />@qingfengmingyue0811</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/zxy198717"><img src="https://github.com/zxy198717.png?size=80" width="56" height="56" alt="@zxy198717" style="border-radius:50%;" /><br />@zxy198717</a></td>
    <td align="center" width="120"><a href="https://github.com/William-GitHu8"><img src="https://github.com/William-GitHu8.png?size=80" width="56" height="56" alt="@William-GitHu8" style="border-radius:50%;" /><br />@William-GitHu8</a></td>
    <td align="center" width="120"><a href="https://github.com/xingkoo"><img src="https://github.com/xingkoo.png?size=80" width="56" height="56" alt="@xingkoo" style="border-radius:50%;" /><br />@xingkoo</a></td>
    <td align="center" width="120"><a href="https://github.com/albertx2378-rgb"><img src="https://github.com/albertx2378-rgb.png?size=80" width="56" height="56" alt="@albertx2378-rgb" style="border-radius:50%;" /><br />@albertx2378-rgb</a></td>
    <td align="center" width="120"><a href="https://github.com/MasterLuu"><img src="https://github.com/MasterLuu.png?size=80" width="56" height="56" alt="@MasterLuu" style="border-radius:50%;" /><br />@MasterLuu</a></td>
    <td align="center" width="120"><a href="https://github.com/JEFFMEME"><img src="https://github.com/JEFFMEME.png?size=80" width="56" height="56" alt="@JEFFMEME" style="border-radius:50%;" /><br />@JEFFMEME</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/ipcww"><img src="https://github.com/ipcww.png?size=80" width="56" height="56" alt="@ipcww" style="border-radius:50%;" /><br />@ipcww</a></td>
    <td align="center" width="120"><a href="https://github.com/jisongkun"><img src="https://github.com/jisongkun.png?size=80" width="56" height="56" alt="@jisongkun" style="border-radius:50%;" /><br />@jisongkun</a></td>
    <td align="center" width="120"><a href="https://github.com/gbxhq"><img src="https://github.com/gbxhq.png?size=80" width="56" height="56" alt="@gbxhq" style="border-radius:50%;" /><br />@gbxhq</a></td>
    <td align="center" width="120"><a href="https://github.com/pengyanai"><img src="https://github.com/pengyanai.png?size=80" width="56" height="56" alt="@pengyanai" style="border-radius:50%;" /><br />@pengyanai</a></td>
    <td align="center" width="120"><a href="https://github.com/brightac"><img src="https://github.com/brightac.png?size=80" width="56" height="56" alt="@brightac" style="border-radius:50%;" /><br />@brightac</a></td>
    <td align="center" width="120"><a href="https://github.com/httcup"><img src="https://github.com/httcup.png?size=80" width="56" height="56" alt="@httcup" style="border-radius:50%;" /><br />@httcup</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/beargege-sz"><img src="https://github.com/beargege-sz.png?size=80" width="56" height="56" alt="@beargege-sz" style="border-radius:50%;" /><br />@beargege-sz</a></td>
    <td align="center" width="120"><a href="https://github.com/sendme365"><img src="https://github.com/sendme365.png?size=80" width="56" height="56" alt="@sendme365" style="border-radius:50%;" /><br />@sendme365</a></td>
    <td align="center" width="120"><a href="https://github.com/wavever"><img src="https://github.com/wavever.png?size=80" width="56" height="56" alt="@wavever" style="border-radius:50%;" /><br />@wavever</a></td>
    <td align="center" width="120"><a href="https://github.com/123456816-spec"><img src="https://github.com/123456816-spec.png?size=80" width="56" height="56" alt="@123456816-spec" style="border-radius:50%;" /><br />@123456816-spec</a></td>
    <td align="center" width="120"><a href="https://github.com/s010s"><img src="https://github.com/s010s.png?size=80" width="56" height="56" alt="@s010s" style="border-radius:50%;" /><br />@s010s</a></td>
    <td align="center" width="120"><a href="https://github.com/47code"><img src="https://github.com/47code.png?size=80" width="56" height="56" alt="@47code" style="border-radius:50%;" /><br />@47code</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/tomoyachen"><img src="https://github.com/tomoyachen.png?size=80" width="56" height="56" alt="@tomoyachen" style="border-radius:50%;" /><br />@tomoyachen</a></td>
    <td align="center" width="120"><a href="https://github.com/xgenonline"><img src="https://github.com/xgenonline.png?size=80" width="56" height="56" alt="@xgenonline" style="border-radius:50%;" /><br />@xgenonline</a></td>
    <td align="center" width="120"><a href="https://github.com/forsignin"><img src="https://github.com/forsignin.png?size=80" width="56" height="56" alt="@forsignin" style="border-radius:50%;" /><br />@forsignin</a></td>
    <td align="center" width="120"><a href="https://github.com/mayixp"><img src="https://github.com/mayixp.png?size=80" width="56" height="56" alt="@mayixp" style="border-radius:50%;" /><br />@mayixp</a></td>
    <td align="center" width="120"><a href="https://github.com/smalllaji"><img src="https://github.com/smalllaji.png?size=80" width="56" height="56" alt="@smalllaji" style="border-radius:50%;" /><br />@smalllaji</a></td>
    <td align="center" width="120"><a href="https://github.com/LaolongVincent"><img src="https://github.com/LaolongVincent.png?size=80" width="56" height="56" alt="@LaolongVincent" style="border-radius:50%;" /><br />@LaolongVincent</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/killlller"><img src="https://github.com/killlller.png?size=80" width="56" height="56" alt="@killlller" style="border-radius:50%;" /><br />@killlller</a></td>
    <td align="center" width="120"><a href="https://github.com/qist123"><img src="https://github.com/qist123.png?size=80" width="56" height="56" alt="@qist123" style="border-radius:50%;" /><br />@qist123</a></td>
    <td align="center" width="120"><a href="https://github.com/jialun05"><img src="https://github.com/jialun05.png?size=80" width="56" height="56" alt="@jialun05" style="border-radius:50%;" /><br />@jialun05</a></td>
    <td align="center" width="120"><a href="https://github.com/zhedian"><img src="https://github.com/zhedian.png?size=80" width="56" height="56" alt="@zhedian" style="border-radius:50%;" /><br />@zhedian</a></td>
    <td align="center" width="120"><a href="https://github.com/jerry9692"><img src="https://github.com/jerry9692.png?size=80" width="56" height="56" alt="@jerry9692" style="border-radius:50%;" /><br />@jerry9692</a></td>
    <td align="center" width="120"><a href="https://github.com/GD2021"><img src="https://github.com/GD2021.png?size=80" width="56" height="56" alt="@GD2021" style="border-radius:50%;" /><br />@GD2021</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/tmac6740"><img src="https://github.com/tmac6740.png?size=80" width="56" height="56" alt="@tmac6740" style="border-radius:50%;" /><br />@tmac6740</a></td>
    <td align="center" width="120"><a href="https://github.com/lyukaifeng0622-lgtm"><img src="https://github.com/lyukaifeng0622-lgtm.png?size=80" width="56" height="56" alt="@lyukaifeng0622-lgtm" style="border-radius:50%;" /><br />@lyukaifeng0622-lgtm</a></td>
    <td align="center" width="120"><a href="https://github.com/yuanmaos"><img src="https://github.com/yuanmaos.png?size=80" width="56" height="56" alt="@yuanmaos" style="border-radius:50%;" /><br />@yuanmaos</a></td>
    <td align="center" width="120"><a href="https://github.com/LittleRain1984"><img src="https://github.com/LittleRain1984.png?size=80" width="56" height="56" alt="@LittleRain1984" style="border-radius:50%;" /><br />@LittleRain1984</a></td>
    <td align="center" width="120"><a href="https://github.com/hszy23"><img src="https://github.com/hszy23.png?size=80" width="56" height="56" alt="@hszy23" style="border-radius:50%;" /><br />@hszy23</a></td>
    <td align="center" width="120"><a href="https://github.com/pix2ai"><img src="https://github.com/pix2ai.png?size=80" width="56" height="56" alt="@pix2ai" style="border-radius:50%;" /><br />@pix2ai</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/neowangx"><img src="https://github.com/neowangx.png?size=80" width="56" height="56" alt="@neowangx" style="border-radius:50%;" /><br />@neowangx</a></td>
    <td align="center" width="120"><a href="https://github.com/SiAgentBuild"><img src="https://github.com/SiAgentBuild.png?size=80" width="56" height="56" alt="@SiAgentBuild" style="border-radius:50%;" /><br />@SiAgentBuild</a></td>
    <td align="center" width="120"><a href="https://github.com/hfjo"><img src="https://github.com/hfjo.png?size=80" width="56" height="56" alt="@hfjo" style="border-radius:50%;" /><br />@hfjo</a></td>
    <td align="center" width="120"><a href="https://github.com/ooeasy"><img src="https://github.com/ooeasy.png?size=80" width="56" height="56" alt="@ooeasy" style="border-radius:50%;" /><br />@ooeasy</a></td>
    <td align="center" width="120"><a href="https://github.com/pszpsz"><img src="https://github.com/pszpsz.png?size=80" width="56" height="56" alt="@pszpsz" style="border-radius:50%;" /><br />@pszpsz</a></td>
    <td align="center" width="120"><a href="https://github.com/JacianLiu"><img src="https://github.com/JacianLiu.png?size=80" width="56" height="56" alt="@JacianLiu" style="border-radius:50%;" /><br />@JacianLiu</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/infniu"><img src="https://github.com/infniu.png?size=80" width="56" height="56" alt="@infniu" style="border-radius:50%;" /><br />@infniu</a></td>
    <td align="center" width="120"><a href="https://github.com/wq369641177"><img src="https://github.com/wq369641177.png?size=80" width="56" height="56" alt="@wq369641177" style="border-radius:50%;" /><br />@wq369641177</a></td>
    <td align="center" width="120"><a href="https://github.com/AndrewY-unique"><img src="https://github.com/AndrewY-unique.png?size=80" width="56" height="56" alt="@AndrewY-unique" style="border-radius:50%;" /><br />@AndrewY-unique</a></td>
    <td align="center" width="120"><a href="https://github.com/Godzillapromax"><img src="https://github.com/Godzillapromax.png?size=80" width="56" height="56" alt="@Godzillapromax" style="border-radius:50%;" /><br />@Godzillapromax</a></td>
    <td align="center" width="120"><a href="https://github.com/huoyansj"><img src="https://github.com/huoyansj.png?size=80" width="56" height="56" alt="@huoyansj" style="border-radius:50%;" /><br />@huoyansj</a></td>
    <td align="center" width="120"><a href="https://github.com/xudahua520"><img src="https://github.com/xudahua520.png?size=80" width="56" height="56" alt="@xudahua520" style="border-radius:50%;" /><br />@xudahua520</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/yinranphoto"><img src="https://github.com/yinranphoto.png?size=80" width="56" height="56" alt="@yinranphoto" style="border-radius:50%;" /><br />@yinranphoto</a></td>
    <td align="center" width="120"><a href="https://github.com/kuaner"><img src="https://github.com/kuaner.png?size=80" width="56" height="56" alt="@kuaner" style="border-radius:50%;" /><br />@kuaner</a></td>
    <td align="center" width="120"><a href="https://github.com/Jennifer830328"><img src="https://github.com/Jennifer830328.png?size=80" width="56" height="56" alt="@Jennifer830328" style="border-radius:50%;" /><br />@Jennifer830328</a></td>
    <td align="center" width="120"><a href="https://github.com/ZBoxMan"><img src="https://github.com/ZBoxMan.png?size=80" width="56" height="56" alt="@ZBoxMan" style="border-radius:50%;" /><br />@ZBoxMan</a></td>
    <td align="center" width="120"><a href="https://github.com/AJAY0524"><img src="https://github.com/AJAY0524.png?size=80" width="56" height="56" alt="@AJAY0524" style="border-radius:50%;" /><br />@AJAY0524</a></td>
    <td align="center" width="120"><a href="https://github.com/tolyer"><img src="https://github.com/tolyer.png?size=80" width="56" height="56" alt="@tolyer" style="border-radius:50%;" /><br />@tolyer</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/KHTdhl"><img src="https://github.com/KHTdhl.png?size=80" width="56" height="56" alt="@KHTdhl" style="border-radius:50%;" /><br />@KHTdhl</a></td>
    <td align="center" width="120"><a href="https://github.com/rodrigueez"><img src="https://github.com/rodrigueez.png?size=80" width="56" height="56" alt="@rodrigueez" style="border-radius:50%;" /><br />@rodrigueez</a></td>
    <td align="center" width="120"><a href="https://github.com/Roundygg"><img src="https://github.com/Roundygg.png?size=80" width="56" height="56" alt="@Roundygg" style="border-radius:50%;" /><br />@Roundygg</a></td>
    <td align="center" width="120"><a href="https://github.com/ka1er"><img src="https://github.com/ka1er.png?size=80" width="56" height="56" alt="@ka1er" style="border-radius:50%;" /><br />@ka1er</a></td>
    <td align="center" width="120"><a href="https://github.com/mac501306-gif"><img src="https://github.com/mac501306-gif.png?size=80" width="56" height="56" alt="@mac501306-gif" style="border-radius:50%;" /><br />@mac501306-gif</a></td>
    <td align="center" width="120"><a href="https://github.com/gqyan-hub"><img src="https://github.com/gqyan-hub.png?size=80" width="56" height="56" alt="@gqyan-hub" style="border-radius:50%;" /><br />@gqyan-hub</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/mimidedou"><img src="https://github.com/mimidedou.png?size=80" width="56" height="56" alt="@mimidedou" style="border-radius:50%;" /><br />@mimidedou</a></td>
    <td align="center" width="120"><a href="https://github.com/372790111z-wq"><img src="https://github.com/372790111z-wq.png?size=80" width="56" height="56" alt="@372790111z-wq" style="border-radius:50%;" /><br />@372790111z-wq</a></td>
    <td align="center" width="120"><a href="https://github.com/wq163"><img src="https://github.com/wq163.png?size=80" width="56" height="56" alt="@wq163" style="border-radius:50%;" /><br />@wq163</a></td>
    <td align="center" width="120"><a href="https://github.com/kuugared"><img src="https://github.com/kuugared.png?size=80" width="56" height="56" alt="@kuugared" style="border-radius:50%;" /><br />@kuugared</a></td>
    <td align="center" width="120"><a href="https://github.com/wetclouds"><img src="https://github.com/wetclouds.png?size=80" width="56" height="56" alt="@wetclouds" style="border-radius:50%;" /><br />@wetclouds</a></td>
    <td align="center" width="120"><a href="https://github.com/star03062022-glitch"><img src="https://github.com/star03062022-glitch.png?size=80" width="56" height="56" alt="@star03062022-glitch" style="border-radius:50%;" /><br />@star03062022-glitch</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/lynngoodman"><img src="https://github.com/lynngoodman.png?size=80" width="56" height="56" alt="@lynngoodman" style="border-radius:50%;" /><br />@lynngoodman</a></td>
    <td align="center" width="120"><a href="https://github.com/0xJingwei"><img src="https://github.com/0xJingwei.png?size=80" width="56" height="56" alt="@0xJingwei" style="border-radius:50%;" /><br />@0xJingwei</a></td>
    <td align="center" width="120"><a href="https://github.com/1024LZW"><img src="https://github.com/1024LZW.png?size=80" width="56" height="56" alt="@1024LZW" style="border-radius:50%;" /><br />@1024LZW</a></td>
    <td align="center" width="120"><a href="https://github.com/yamyeed"><img src="https://github.com/yamyeed.png?size=80" width="56" height="56" alt="@yamyeed" style="border-radius:50%;" /><br />@yamyeed</a></td>
    <td align="center" width="120"><a href="https://github.com/EdisonMu"><img src="https://github.com/EdisonMu.png?size=80" width="56" height="56" alt="@EdisonMu" style="border-radius:50%;" /><br />@EdisonMu</a></td>
    <td align="center" width="120"><a href="https://github.com/freshman09527"><img src="https://github.com/freshman09527.png?size=80" width="56" height="56" alt="@freshman09527" style="border-radius:50%;" /><br />@freshman09527</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="https://github.com/daxia0123"><img src="https://github.com/daxia0123.png?size=80" width="56" height="56" alt="@daxia0123" style="border-radius:50%;" /><br />@daxia0123</a></td>
    <td align="center" width="120"><a href="https://github.com/j93777721-tech"><img src="https://github.com/j93777721-tech.png?size=80" width="56" height="56" alt="@j93777721-tech" style="border-radius:50%;" /><br />@j93777721-tech</a></td>
    <td align="center" width="120"><a href="https://github.com/ESNAN"><img src="https://github.com/ESNAN.png?size=80" width="56" height="56" alt="@ESNAN" style="border-radius:50%;" /><br />@ESNAN</a></td>
    <td align="center" width="120"><a href="https://github.com/yjyjy15"><img src="https://github.com/yjyjy15.png?size=80" width="56" height="56" alt="@yjyjy15" style="border-radius:50%;" /><br />@yjyjy15</a></td>
  </tr>
</table>
<!-- contributors:end -->

This list is compiled from issue and pull request records. If someone is missing or you would prefer a different form of credit, please let us know in an issue.

## Trademarks and non-affiliation

Remote Buddy is an independent open-source project and is not affiliated with, endorsed by, or sponsored by **IOSPIRIT GmbH**, Apple Inc., Google LLC, Xiaomi Corporation, or Existential Audio Inc. All third-party product names, hardware models, and trademarks belong to their respective owners and are mentioned solely to describe compatibility.
