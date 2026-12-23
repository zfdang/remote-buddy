# Probe 检测到的遥控器登记台账

本文件按**用户报告**登记通过「检测新遥控器」向导采集到的遥控器信息。每条记录直接链接到对应的 issue，可从结论回到原始 probe 日志与讨论。数据来自 probe 报告的 `Device Summary` 与 `[BLE_IDENTITY]` 段，未提交 probe 报告的型号不进入本表。

型号结论与接入方式见 [G9N9N 批次对照表](g9n9n-compatibility.md#一实测版本总览)，小米 `RC001/RC003` 见 [支持设备清单](../devices/supported-devices.md)；本表只负责「哪份报告、看到什么、结论是什么」的对应关系。

## 有完整 probe 报告

| 报告 | 采集时间 / 版本 | 设备身份 | 按键 | 语音 | 结论 |
| --- | --- | --- | --- | --- | --- |
| [#367 — Chromecast Remote](https://github.com/zfdang/remote-buddy/issues/367) | 2026-12-05T10:55:02Z / build 1123 / macOS 15.8.3 arm64 | 广播名 `Chromecast Remote`，`Google Inc.`，`2A24=A0`，固件 `26.2`，硬件 `PVT/MP`，`2A50=18D1:9450 version=0x0110` | captured=11，not_present=1，no_response=0；Report ID 1 3B 索引格式 | `tap=control_only_no_audio`、`hold=supported`、`host_open=supported`；16 kHz ATVV（codec `0x02`） | `IOHID` 全键 + ATVV（`0x0110 / 26.2`） |
| [#374 — Google TV Remote（ZTKA-IR57）](https://github.com/zfdang/remote-buddy/issues/374) | 2026-12-06T10:34:06Z / build 1118 / macOS 26.6.2 arm64 | 广播名 `Google TV Remote`，`2A24=ZTKA-IR57`，固件 `V3.4.2.1`，硬件 `PVT`，软件 `V1.04`，`2A50=18D1:9451 version=0x0105` | Report ID `2` 紧凑 2 字节码 `01`–`0D`，音量走 Report ID `1` 6 字节；14 键全覆盖 | 8 kHz IMA-ADPCM / 134 字节帧（含 6 字节帧头）；三种语音模式均成功 | `ZTKA-IR57`（`FW V3.4.2.1`），已按 G9N9N 协议路径适配（[PR #376](https://github.com/zfdang/remote-buddy/pull/376)，`BTLEServer` 日志 + 8 kHz ATVV），真机验收中 |
| [windows#118 — Chromecast Remote（A3 / 26.0）](https://github.com/zfdang/remote-buddy-windows/issues/118) | 2026-12-08T15:28:44Z / Windows `v26-12-08.351` / Windows 11 26100 x64 | 广播名 `Chromecast Remote`（韩国产），`Google Inc.`，`2A24=A3`，固件 `26.0`，硬件 `CR PVT/MP`，`2A50=18D1:9450 version=0x0110` | 实测 `主页` 键经 ETW `attr=0x0046` 上报 1 字节 `0A` / `00`；其余按键待测 | ATVV v1.0 `frame_size=240` / 16 kHz；跳过 `0x08` 直接发送 `04 03 02 <sid> -> 00 02`（短按 `tap_mode` 松手即停）；`hold_mode` 正常（124 包 / 3703 ms）；`host_open` 正常（129 包 / 3843 ms） | G9N9N `A3 / 26.0`，已双端适配直接 `AudioStart (0x04)` 智能切换（[PR #402](https://github.com/zfdang/remote-buddy/pull/402)），全键与真机验收中 |
| [#492 — Chromecast Remote（A0 / 26.6-GLOBAL）](https://github.com/zfdang/remote-buddy/issues/492) | 2026-12-19 / `v26-12-19.1194` / macOS 27.3 arm64 | 广播名 `Chromecast Remote`，`Google Inc.`，`2A24=A0`，固件 `26.6`，硬件 `PVT/MP`，软件 `26.6-GLOBAL`，`2A50=18D1:9450 version=0x0110` | 12 键均由 `BTLEServer` 日志捕获，Report ID `1` 实发 1B 短包（声明 3B） | ATVV v1.0 16 kHz / 160B；`hold` 102 包/3120 ms（~32.37 包/秒）、`host_open (0C 00)` 71 包/2176 ms（~32.17 包/秒），`0A 02` 帧号按 ~50 帧/秒递增，独立 CoreBluetooth 客户端可复现 | `A0 / 26.6-GLOBAL`：1B 短包 + macOS `15ms` 间隔下丢约 1/3 音频帧，人声断续（不推荐） |
| [#512 — G10S Pro BT](https://github.com/zfdang/remote-buddy/issues/512) | 2026-12-22T11:10:22Z / `v26-12-22.1204` (build 1204) / macOS 15.8.4 arm64 | 广播名 `G10_REMOTE`，`2A29=shenzhen_xingwei`，`2A24=hid_mouse`，固件/硬件/软件均 `0.0.1`，`2A50=620A:0407 version=none`，`battery_2A19=111%`（原始报告非法电量值） | `captured=17`，`no_response=0`，`not_present=0`，`extra=5`；Report ID `1` 9 字节键盘 / `2` 3 字节 Consumer / `3` 2 字节电源 / `4` 5 字节飞鼠；`back`、`home`、`PageUp`、`Delete`、`飞鼠键` 无 macOS 键事件，其余 12 键均捕获到 macOS 键事件 | ATVV v1.0，codec `0x02`，interaction `0x03`，`frame_size=128` / 16 kHz；`tap=supported`（272 包/4350 ms）、`hold=supported`（335 包/5324 ms）、`host_open=supported`（394 包/6311 ms），均由主机 `0D xx` 停止 | `G10S Pro BT / 620A:0407 / FW 0.0.1`：完整 probe 台账，HID 全键（含飞鼠）+ ATVV 三种语音模式均出音频 |
| [#524 — 小米蓝牙遥控器2Pro RC003](https://github.com/zfdang/remote-buddy/issues/524) | 2026-12-23T10:17:14Z / `v26-12-23.1209` (build 1209) / macOS 15.8.4 arm64 | 广播名 `小米蓝牙语音遥控器`，`2A29=MIOM`，`2A24=RC003`，固件 `2671`，硬件 `V2.0`，软件 `A.7.0.6`，`2A50=2717:32B8 version=0x00A4`，电池 `60%` | `captured=12`，`not_present=1`（`mute`），`no_response=0`，`extra=1`（`TV键`）；Report ID `1` 7 字节 `01 00 00 <usage> 00 00 00`；`back` 与 `TV键` 无 macOS 键事件，其余 10 键均捕获到 macOS 键事件 | ATVV v1.0，codec `0x02`，interaction `0x03`，`frame_size=120` / 16 kHz；`tap=stops_immediately_on_release`（3 包/150 ms，松手即 `00 02`）、`hold=supported`（259 包/3931 ms）、`host_open=control_only_no_audio`（`0C 00` 仅回 `04 00 02 00`，无音频包） | `RC003 / 2717:32B8 / FW 2671`：已支持机型完整 probe 台账；`tap` 仅 150 ms 不可作持续语音输入，`hold` 正常，`host_open` 不出音频，与「仅长按」结论一致 |

## 已知无音频流 / 缺键样本

以下样机已通过维护者本地实机探测与底层蓝牙抓包验证，无法支持语音音频或缺少全部按键码，保留作为协议边界对照：

### `18D1:9451 / 0x0105 / ZTKA-IR57 / FW 26.5`（GY3LE 外观，无 ATVV 音频流样本）

![该样本电池仓 PCB 丝印（可见 Google Mode:GY3LE 与同侧叠印的两个 AAA 1.5V + 标识）](images/gy3le-clone-ztka-ir57-battery-pcb.jpg)

| 维度 | 实测结果（2026-12-08 / build 1125–1126 / macOS 15.8.3 arm64） |
| --- | --- |
| **外观与硬件标识** | GY3LE 外观（右下角带星号键，非 G9N9N 外观）；电池仓绿板丝印拼写 `Google Mode:GY3LE`、`Pkwy.Mountain View.CA`，同侧叠印两枚 `AAA 1.5V +` 极性标识；蓝牙公开地址前缀 `00:4F:08` |
| **BLE / DIS 身份** | 广播名 `Google TV Remote`，`2A29=Google Inc.`，`2A24=ZTKA-IR57`，`2A25=25091QUH1000GO`，`2A26=26.5`，`2A27=PVT`，`2A28=V1.02`，`2A2A=FE 00 experimental`，`2A50=18D1:9451 version=0x0105` |
| **HID 与按键表现** | 描述符首集合声明为 Keyboard（`0x01:0x06`，默认会被 Karabiner-Elements 独占抢占返回 `-536870203`）；Report ID `2` 仅列 13 个 Usage 却声明 `Logical Maximum = 15`。放行 Karabiner 后，方向 / OK / 返回 / 主页 / YouTube / Netflix 共 9 键通过 `IOHID` 正常上报；音量+ / 音量- / 静音 / 电源 / 星号共 5 键按下无 BLE 按下码，仅在松手发全零清零包（`01 00 00 00 00 00 00` / `02 00 00`） |
| **语音（ATVV）表现** | 仅响应标准 6 字节 `GET_CAPS`（`0A 01 00 00 03 03`）并返回非常规 10 字节 `CAPS_RESP`（`0B 01 00 02 03 00 F0 01 00 1A`，16 kHz / `frame_size=240`）；按语音键时遥控器指示灯闪烁，但 `AB5E0004` 仅在松手/点按发 `00 02`（`AUDIO_STOP, reason=0x02`），无 `0x04` / `0x08` 亦无音频包；主动写入 `0C 00`、`0C 00 02`、`0C 03`、`0C 01` 及监听 `18030002` / `FED6` / `FED8` 均无响应 |
| **结论** | **不支持**：5 键无按下码且无 ATVV 音频流；虽同报 `2A24=ZTKA-IR57`，但与 [#374](https://github.com/zfdang/remote-buddy/issues/374)（`FW V3.4.2.1`）的报文与语音行为完全不同，不能仅凭 `2A24` 推断行为 |

## 仅有 Device Summary（无完整 probe 日志）

| 报告 | 采集时间 / 版本 | 设备身份 | 按键 | 语音 | 结论 |
| --- | --- | --- | --- | --- | --- |
| [#378 — Chromecast Remote](https://github.com/zfdang/remote-buddy/issues/378) | 2026-12-06 / build 1120 / macOS 27.2.1 arm64 | 广播名 `Chromecast Remote`，`18D1:9450`，固件 `0.0.1` | captured=12，no_response=0，not_present=0，extra=0 | `tap=control_only_no_audio`、`hold=supported`、`host_open=supported`；ATVV v1.0 codec `0x02` | issue 未提供完整 probe 日志，`2A24` 与 HID 版本未知，暂不能归到具体批次 |

## 相关但未提交 probe 报告的批次

这些报告提供了硬件信息与实测现象，但**不是 probe 报告**，仅作旁证：

| 报告 | 设备身份 | 实测要点 |
| --- | --- | --- |
| [#370 — A3 / 固件 26.5](https://github.com/zfdang/remote-buddy/issues/370) | `18D1:9450`，型号 `A3`，`0x0110`，固件 `26.5`，软件 `26.5-GLOBAL`，硬件 `CR PVT/MP` | 两位用户四组对照已确认：按住说话有约 **15 秒**固件硬上限（14.77–15.0 秒），结束帧均为遥控器 `00 02`；`MIC_EXTEND`（不发 / 5 秒 / `0E FF` / `0E 00`）无法续期。`MIC_OPEN` 无响应指 playback `0C 00`；加入 capture-mode `0C 01` 回退后，[windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122) 实测点按免提持续 **53.7 秒**（Windows 单样本），普通按键通过 `IOHID` 上报，详见 [实测汇总](g9n9n-compatibility.md#一实测版本总览) |
| [#365 — GY3LE](https://github.com/zfdang/remote-buddy/issues/365) | `18D1:9451`，广播名 `Google TV Remote` | 用户自报 VID/PID 与广播名，无 probe、无受控抓包，按键与语音格式均未实测 |
| [#377 — Windows Home 键](https://github.com/zfdang/remote-buddy/issues/377) | `18D1:9450`，HID `0x011B`（`zhuhai_jieli`） | `home` 键映射显示桌面时系统 `VK_BROWSER_HOME` 同时打开浏览器首页；附 `app.log`，非 probe 报告 |

## 收到新报告时

1. 在本表登记 issue 链接、probe 的 `Device Summary` 与 `[BLE_IDENTITY]` 字段。
2. 有完整 probe 日志的，核对按键报文形状与语音格式，在 [批次对照表](g9n9n-compatibility.md#一实测版本总览) 更新对应批次或新增一行。
3. 只有 Device Summary 的，先归入「仅有摘要」区，等完整日志再定型号。
4. 结论有变化时保留原始报告链接，不要删除历史记录。
