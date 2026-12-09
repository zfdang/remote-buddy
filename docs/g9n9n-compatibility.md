# G9N9N 语音与按键使用指南

更新日期：2026-12-09。本文以一张表汇总所有已知 G9N9N / Google ATVV 遥控器批次的身份字段与真实行为。市面上的遥控器即使 VID/PID 同为 `18D1:9450`、型号同报 `A0`，甚至连 HID 版本同为 `0x0110`，普通按键报文与 ATVV 语音行为也可能完全不同——**只看型号、VID/PID 或 HID 版本都会误判**。

表格字段与 App「设置 → 遥控器连接 → 硬件信息」一一对应。**固件版本、软件版本、硬件版本是三个独立字段**；标「未记录」表示该批次的用户报告没有采集到该项，不代表数值不存在。Remote Buddy 通过两种**普通键接入模式**支持已知批次：**IOHID 模式**（按键由 macOS 公开系统 HID 直接上送，免配置即插即用）与 **BTLEServer 模式**（单键短报文被系统 `BTLEServer` 丢弃，需可选蓝牙日志描述文件 `.mobileconfig`、默认关闭，在内存中恢复报文）。模式只取决于遥控器实际发出的报文格式，与它是 Google 原装还是第三方兼容方案（杰理、泰凌微）无关。

## 批次对照表（收到 probe 报告时先对照此表）

本表以「关于 → 检测新遥控器」向导的探测结果为起点，并**进一步补充 probe 报告本身不包含的信息**——它是 [Probe 检测遥控器台账](probe-detected-remotes.md) 的超集：身份字段（制造商 / 型号 / 固件 / 软件 / 硬件 / VID:PID / HID）、普通键探测计数（`captured` / `no_response` / `not_present`）、语音键探测（`tap` / `hold` / `host_open`）来自 probe 的 `Device Summary`；**长时录音上限（如 `A3 / 26.5` 约 15 秒、`0x011B` 约 60 秒）不在 probe 探测范围内**，来自后续长按实测，单列在最后两列；支持结论与已知问题则是综合判断。标「未探测」表示该批次没有提交 probe 报告，仅有硬件调试或 issue 日志证据。

| 批次（报告） | 制造商 / 型号 / 广播名 | 固件 · 软件 · 硬件 · VID:PID · HID 版本 | 普通键探测（Buttons） | 语音键探测（Voice Tests） | 点按免提（tap） | 长时录音上限（probe 外实测） | 支持结果与已知问题 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **`0x0110 / 26.2`** IOHID 模式批次（[#367](https://github.com/zfdang/remote-buddy/issues/367) · [windows#98](https://github.com/zfdang/remote-buddy-windows/issues/98)） | 制造商 `Google Inc.`<br>型号 `A0`<br>广播名 `Chromecast Remote` | 固件 `26.2` · 软件 `26.2`<br>硬件 `PVT/MP`<br>VID/PID `18D1:9450`<br>HID 版本 `0x0110` | **captured=11, no_response=0, not_present=1, extra=0**；Report ID `1` 完整 3 字节索引格式 → **IOHID 模式**（即插即用） | `tap=control_only_no_audio`、`hold=supported`、`host_open=supported`；ATVV v1.0 `codec 0x02`、`interaction 0x03` | **支持**智能切换（tap 探测无音频，靠智能切换重开免提） | **可突破 60 秒**：`MIC_EXTEND` 有效，持续至主机 3–30 分钟保护上限（默认 5 分钟） | **完全支持，优先推荐**；14 键单击/双击/长按/连发/常用语全部可用 |
| **`A3 / 26.5`**（[#370](https://github.com/zfdang/remote-buddy/issues/370)，测试日志） | 制造商 `Google Inc.`<br>型号 `A3`<br>广播名 未记录 | 固件 `26.5` · 软件 `26.5-GLOBAL`<br>硬件 `CR PVT/MP`<br>VID/PID `18D1:9450`<br>HID 版本 `0x0110` | **未探测**（无 probe 报告）；用户报告单键可用，Report ID `1` 原生索引式 → **IOHID 模式** | **未探测**；实测按住说话约 **15 秒**固件硬上限，遥控器发 `00 02` 结束 | **不支持**：`MIC_OPEN` 无响应，智能切换 `reopen_timeout` / `aborted` | **约 15 秒固件硬上限**（实测 14.77–15.0 秒）；`MIC_EXTEND` 不发/5 秒/`0E FF`/`0E 00` 均无效 | **按键可用、语音受限**；建议退换 `0x0110 / 26.2`。暂用时设纯「按住说话」、每段 ≤15 秒 |
| **`26.7`** 短报文批次 | 制造商 `Google Inc.`<br>型号 `A0`<br>广播名 未记录 | 固件 `26.7` · 软件 未记录<br>硬件 未记录<br>VID/PID `18D1:9450`<br>HID 版本 未记录 | **未探测**；抓包确认单键仅 1 字节（`03`/`00`）被 `BTLEServer` 丢弃 → **BTLEServer 模式** | **未探测**；ATVV 语音可用 | **支持**智能切换 | **待验证**：`MIC_EXTEND` 能否突破 60 秒无长时实测 | **完全支持（需描述文件）**：安装内置 `.mobileconfig` 后解锁 14 键 |
| **`26.0 / CR PVT/MP`**（[#256](https://github.com/zfdang/remote-buddy/issues/256)） | 制造商 `Google Inc.`<br>型号 未记录<br>广播名 `Chromecast Remote` | 固件 `26.0` · 软件 未记录<br>硬件 `CR PVT/MP`<br>VID/PID `18D1:9450`<br>HID 版本 `0x0110` | **未探测**；最大输入报告 3 字节，公开 `IOHID` 仅收到双键组合 → **BTLEServer 模式** | **未探测**；ATVV 语音可用 | **支持**智能切换 | **待验证** | **完全支持（需描述文件）**；同为 `HID 0x0110` 但单键不可用，须结合固件与向导实测判断 |
| **`A3 / 26.0`** 韩国产（[windows#118](https://github.com/zfdang/remote-buddy-windows/issues/118)） | 制造商 `Google Inc.`<br>型号 `A3`<br>广播名 `Chromecast Remote` | 固件 `26.0` · 软件 未记录<br>硬件 `CR PVT/MP`<br>VID/PID `18D1:9450`<br>HID 版本 `0x0110` | Windows probe：主页键 ETW `attr=0x0046` 报 1 字节 `0A`/`00`，其余待测 → **BTLEServer 模式** | Windows probe：跳过 `0x08` 直接 `0x04`；`hold` 124 包 / 3703 ms、`host_open` 129 包 / 3843 ms | **支持**：智能切换双路径已适配 | **待验证** | **待真机验收**；与 `A3 / 26.5` 型号相同但固件不同，行为不可互推 |
| **`0x011B`** 杰理兼容款（[#7](https://github.com/brightac/remote-buddy/issues/7) · [#280](https://github.com/zfdang/remote-buddy/issues/280)） | 制造商 `zhuhai_jieli`<br>型号 `HID_MOUSE`<br>广播名 未记录 | 固件 `0.0.1` · 软件 `0.0.1`<br>硬件 `CR PVT/MP0.0.1`<br>VID/PID `18D1:9450`<br>HID 版本 `0x011B` | **未探测**；Report ID `2` 仅发 2 字节（`42 00`/`00 00`）被 `BTLEServer` 丢弃 → **BTLEServer 模式** | **未探测**；首包音频约 `351–364 ms`，快速短按延迟 1.28–1.30 秒才报停止 | **支持**智能切换（延迟停止按 1.0–1.5 秒零音频窗口判定） | **有，约 60.6 秒**静默断流且无 `AUDIO_STOP`，`MIC_EXTEND` 无效 | **按键完全支持，语音约 60 秒上限**；当前版本未实现主机端分段重开 |
| **`ZTKA-IR57`** 泰凌微兼容款（[#374](https://github.com/zfdang/remote-buddy/issues/374)） | 制造商 未记录<br>型号 `ZTKA-IR57`<br>广播名 `Google TV Remote` | 固件 `V3.4.2.1` · 软件 `V1.04`<br>硬件 `PVT`<br>VID/PID `18D1:9451`<br>HID 版本 `0x0105` | probe **14 键全覆盖**；Report ID `2` 紧凑 2 字节 `01`–`0D`，音量走 Report ID `1`；无公开 `IOHIDDevice` → **BTLEServer 模式** | probe 三种语音模式均成功；8 kHz IMA-ADPCM / 134 字节帧，升采样至 16 kHz | **支持**（probe 验证） | **待验证** | **待真机验收**；全键手感与 8 kHz 音质待实测 |
| **高仿 GY3LE 外壳**（反例，[Probe 台账](probe-detected-remotes.md)） | 制造商 `Google Inc.`<br>型号 `ZTKA-IR57`（仿）<br>广播名 `Google TV Remote` | 固件 `26.5` · 软件 `V1.02`<br>硬件 `PVT`<br>VID/PID `18D1:9451`<br>HID 版本 `0x0105` | 9 键走 IOHID 模式正常；音量+/−、静音、电源、星号共 5 键无蓝牙按下码，仅松手发全零清零包 | 语音键无 `0x04`/`0x08` 亦无音频包，主动写 `MIC_OPEN` 无响应 | **不支持** | **不适用**（无法出流） | **不支持（反例/避坑样机）**；与 #374 型号字符串相同但行为不同，不能仅凭型号判定 |
| **`#378`** 兼容款（[#378](https://github.com/zfdang/remote-buddy/issues/378)） | 制造商 未记录<br>型号 未记录<br>广播名 `Chromecast Remote` | 固件 `0.0.1` · 软件 未记录<br>硬件 未记录<br>VID/PID `18D1:9450`<br>HID 版本 未记录 | **captured=12, no_response=0, not_present=0, extra=0**；报文格式未记录（仅 Device Summary） | `tap=control_only_no_audio`、`hold=supported`、`host_open=supported`；ATVV v1.0 `codec 0x02` | 未实测 | **待验证** | **暂无法归到具体批次**；issue 未提供完整 probe 日志，型号与 HID 版本未知 |

> **读表说明**
>
> - **批次名与字段名**：批次名列中的 `0x0110`、`0x011B`、`0x0105` 是 **HID 版本**（设备上报的十六进制版本号），`26.2`、`26.7`、`26.0`、`26.5` 是**固件版本**，`A0` / `A3` / `ZTKA-IR57` 是**型号**，`CR PVT/MP` / `PVT/MP` 是**硬件版本**；各字段的完整值在「固件 · 软件 · 硬件 · VID:PID · HID 版本」列逐一标注，批次名只是便于检索的简写。
> - **普通键接入模式**：表中「**IOHID 模式**」指按键由 macOS 公开系统 HID 直接上送，免配置即插即用；「**BTLEServer 模式**」需在添加设备向导中开启「蓝牙日志全键兼容」并手动安装内置 `.mobileconfig`，未安装时仅语音可用。应用默认完全不读取系统日志，仅在用户主动开启、设备完成 HID 指纹绑定且静态检测确认描述文件已安装（`.installed`）后，才启动仅限定 `com.apple.bluetooth` 子系统的内存日志流；状态未知、未安装或检测到已归属的 `<private>` 脱敏报告时保持停止/立即暂停，直到用户点击「重新检测」。技术边界见 [G9N9N 蓝牙日志按键恢复设计文档](g9n9n-btleserver-log-recovery-design.md)。
> - **点按免提与 60 秒上限**：智能切换（点按免提）与 60 秒保活是两项独立能力，需分别看表中两列；`0x0110 / 26.2` 两项都可用，`A3 / 26.5` 点按免提不可用且更早断流，`0x011B` 点按可用但受约 60 秒上限。
> - **型号识别边界**：代码以遥控器上报的型号字符串（probe 报告里的 `model_number_2A24`）做默认区分——型号 `ZTKA-IR57` 判为 `.chromecastVoiceRemote`，`18D1:9451` 且型号为其他值判为 `.googleStreamerVoiceRemote`（GY3LE），型号读取失败会回退成 GY3LE（日志 `BLE MODEL fallback=google_streamer_voice_remote reason=...`，此时按键全失效优先怀疑该路径）。但高仿 GY3LE 同样上报 `ZTKA-IR57`，因此不能仅凭型号判定，需以实际按键与语音测试为准。小米 RC001/RC003、T1-Remote 与 Apple Siri Remote 属于其他协议族，不在本表范围。
> - **已知问题（Windows）**：HID `0x011B` 兼容款的 Home 键映射为显示桌面／任务视图时，系统原生 `VK_BROWSER_HOME 0xAC` 会同时打开浏览器首页（见 [#377](https://github.com/zfdang/remote-buddy/issues/377)）。这是 Raw Input 旁路监听不拦截原生按键所致，不属于按键映射失效。

## 选购与实测

- 本次验证的完全支持样机（`0x0110 / 固件 26.2`，IOHID 模式免配置）由项目维护者实际购买并验证，[拼多多参考链接（实购约 ¥15）](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi)。不同批次卖家的固件与硬件修订可能随时变更，仍以上手实测为准。
- 同为 `HID 0x0110` 不等于同样支持：选购和收货时用 App 硬件信息核对固件、软件、硬件三个版本，并以一段超过 15 秒的按住录音验证；`A3 / 26.5-GLOBAL`（`CR PVT/MP`）按住说话仅约 15 秒且点按免提不可用（[#370](https://github.com/zfdang/remote-buddy/issues/370)）。
- 完整型号、实拍外观、三款尺寸对比、按键说明与购买入口见[官网设备与选购指南](https://remote.zfdang.com/device.html)。

[完整支持与非标批次真机记录](g9n9n-hardware-debugging.md) · [同机跨平台实测分析（macOS vs Windows）](g9n9n-cross-platform-probe-analysis.md) · [Probe 检测遥控器台账](probe-detected-remotes.md)
