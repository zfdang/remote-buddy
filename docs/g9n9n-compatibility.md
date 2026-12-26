# G9N9N / Google ATVV 遥控器硬件版本实测汇总

- **身份字段**：对应 App「设置 → 遥控器连接 → 硬件信息」；固件（FW）、软件（SW）、硬件（HW）为三个独立字段，`—` 表示该样本未采集到对应值。
- **普通键 — `IOHID`**：HID 报告实际长度与描述符声明一致（如 `Report ID 1` 完整 3B），由 macOS 公开系统 HID 直接上送，无需额外配置。
- **普通键 — `BTLEServer 日志`**：实际报文短于描述符声明（如 `Report ID 1` 实发 1B 或 `Report ID 2` 实发 2B），进入公开 `IOHID` 前即被系统 `BTLEServer` 丢弃；需用户主动开启「蓝牙日志全键兼容」并安装仅限定 `com.apple.bluetooth` 子系统的 `.mobileconfig`（默认关闭），在内存中恢复报文。
- **语音链路**：全部走 BLE GATT 的 ATVV 协议，与普通键 HID 通道相互独立；按住说话、点按免提（`MIC_OPEN 0x0C`）与长时保活（`MIC_EXTEND 0x0E`）的实际表现取决于具体固件。

## 一、实测版本总览

> **已验证全功能样机购买参考**：`18D1:9450` / `HID 0x0110` / `A0` / `FW 26.2`（`IOHID` 14 键 + 长按/点按免提 + `MIC_EXTEND` 可超 60s），实购约 ¥15：[拼多多参考链接](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi)（卖家批次可能变动，收货后建议在 App 硬件信息核对版本并实测 >15s 录音）。

### `VID:PID = 18D1:9450`

| HID | Model / FW / SW / HW | 厂商 / 广播名 | 普通键 | 长按语音 | 点按免提 | 时长上限 | 报文与协议备注 | 来源 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `0x0110` | `A0` / `26.2` / `26.2` / `PVT/MP` | `Google Inc.` / `Chromecast Remote` | `IOHID`（14 键） | 支持 | 支持 | **>60s**（`MIC_EXTEND` 有效，主机 3–30 min 保护） | Report ID `1` 完整 3B；16 kHz (`0x02`) / 160B 帧；probe `captured=11, no_response=0, not_present=1` | [#367](https://github.com/zfdang/remote-buddy/issues/367) · [windows#98](https://github.com/zfdang/remote-buddy-windows/issues/98) · [抓包记录](g9n9n-hardware-debugging.md) |
| `0x0110` | `A3` / `26.5` / `26.5-GLOBAL` / `CR PVT/MP` | `Google Inc.` / `—` | `IOHID`（单键可用，未逐键 probe） | 支持（**~15s** 硬上限） | **支持**（点按免提，需 capture-mode `0C 01` 回退） | 长按 **~15s**（14.77–15.0s）；点按免提 **53.7s**（Windows 单样本，见下） | Report ID `1` 索引格式；长按到上限由设备发 `00 02` 终止、`MIC_EXTEND` 无效；点按时 playback `0C 00` 无 `AUDIO_START`，回退 capture `0C 01` 后开麦成功（[windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)） | [#370](https://github.com/zfdang/remote-buddy/issues/370) · [windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122) |
| `0x0110` | `A3` / `26.0` / `—` / `CR PVT/MP` | `Google Inc.` / `Chromecast Remote` | `BTLEServer 日志` / Windows ETW（已测 `home`，余键待测） | 支持 | 支持 | 待测 | ETW `attr=0x0046` 实测 `home` 1B (`0A`/`00`)；16 kHz / 240B 帧；短按跳过 `0x08` 直接发 `04 03 02 <sid> → 00 02` | [windows#118](https://github.com/zfdang/remote-buddy-windows/issues/118) · [PR #402](https://github.com/zfdang/remote-buddy/pull/402) |
| `0x0110` | `—` / `26.0` / `—` / `CR PVT/MP` | `Google Inc.` / `Chromecast Remote` | `BTLEServer 日志`（14 键） | 支持 | 支持 | 待测 | `MaxInputReportSize=3B`，单键事件未送达公开 `IOHID`（未抓 BLE 原始包） | [#256](https://github.com/zfdang/remote-buddy/issues/256) · [调试记录](g9n9n-hardware-debugging.md) |
| `—` | `A0` / `26.7` / `—` / `—` | `Google Inc.` / `—` | `BTLEServer 日志`（14 键） | 支持 | 支持 | 待测 | Report ID `1` 声明 3B，实发单键/松开仅 1B (`03`/`00`) 被 `BTLEServer` 丢弃 | [PacketLogger 抓包](g9n9n-hardware-debugging.md) |
| `0x0110` | `A0` / `26.6` / `26.6-GLOBAL` / `PVT/MP` | `Google Inc.` / `Chromecast Remote` | `BTLEServer 日志`（12 键实测） | 异常（~32.4 帧/秒，丢约 1/3 帧） | 异常（`0C 00` 可开麦，同样 ~32.2 帧/秒） | 待测 | Report ID `1` 声明 3B、实发 1B 短包；ATVV v1.0 16 kHz / 160B 帧，编码端 `0A 02` 帧号按 ~50 帧/秒递增，但 macOS `ci=12 (15ms)` 下实收间隔卡在 ~30.05 ms（~32–33 帧/秒），人声断续失真，独立 CoreBluetooth 客户端可复现（不推荐） | [#492](https://github.com/zfdang/remote-buddy/issues/492) |
| `0x0110` | `A0` / `26.7` / `26.7-GLOBAL` / `PVT/MP` | `Google Inc.` / `Chromecast Remote` | `BTLEServer 日志`（14 键，macOS）/ Windows ETW（1B 短包，`attr=0x0046`） | 支持 | 批次/平台差异：macOS 样本支持（`0C 00`）；Windows 样本**不支持**（`0C 0F FF`） | 待测 | 16 kHz (`0x02`) / 160B 帧；Windows 样本 4 种主机 `MIC_OPEN`（`0C 00` / `0C 00 02` / `0C 03` / `0C 01`）均返回 `0C 0F FF`；macOS 样本接受 `0C 00`（应答 `04 00 02 00`），且在主机 `MIC_CLOSE` 后下一按仅上报 `0x08`，未应答约 3s 后上报 `0C 01 0F`（见下） | [windows#169](https://github.com/zfdang/remote-buddy-windows/issues/169) · [#551](https://github.com/zfdang/remote-buddy/issues/551) |
| `0x011B` | `HID_MOUSE` / `0.0.1` / `0.0.1` / `CR PVT/MP0.0.1` | `zhuhai_jieli` / `—` | `BTLEServer 日志`（14 键） | 支持 | 支持 | **~60.6s**（`MIC_EXTEND` 无效，断流 4s 后自动 `MIC_CLOSE` 收尾） | Report ID `2` 声明 3B、实发 2B 小端 16-bit (`42 00`/`00 00`) 全部被丢弃；首包 `351–364ms`，短按延迟 `1.28–1.30s` 停流；约 60.6s 静默断流无 `AUDIO_STOP`，由通用 4 秒无音频包看门狗自动发送 `MIC_CLOSE` 结束会话；Windows Raw Input 下 `home` 触发 `VK_BROWSER_HOME (0xAC)` | [brightac#7](https://github.com/brightac/remote-buddy/issues/7) · [#280](https://github.com/zfdang/remote-buddy/issues/280) · [#377](https://github.com/zfdang/remote-buddy/issues/377) |
| `—` | `—` / `0.0.1` / `—` / `—` | `—` / `Chromecast Remote` | probe 12 键（通道未记录） | 支持（probe） | 待实测（probe `host_open` 通过） | 待测 | 16 kHz (`0x02`)；仅有 Device Summary，缺少 `2A24`、HID 版本与完整日志 | [#378](https://github.com/zfdang/remote-buddy/issues/378) |

### `VID:PID = 18D1:9451`

| HID | Model / FW / SW / HW | 厂商 / 广播名 | 普通键 | 长按语音 | 点按免提 | 时长上限 | 报文与协议备注 | 来源 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `0x0105` | `ZTKA-IR57` / `V3.4.2.1` / `V1.04` / `PVT` | `—` / `Google TV Remote` | `BTLEServer 日志`（14 键） | 支持 | 支持 | 待测 | G9N9N 外观（罕见非标准批次）；无公开 `IOHIDDevice`，Report ID `2` 为 2B 紧凑码 `01`–`0D`、音量走 Report ID `1` (6B)；8 kHz IMA-ADPCM / 134B 帧（升采样至 16 kHz），#374 用户已实测可用；因采样率仅 8 kHz 且非标准批次，不推荐新购 | [#374](https://github.com/zfdang/remote-buddy/issues/374) · [PR #376](https://github.com/zfdang/remote-buddy/pull/376) |

## 二、协议与实测补充

- **`A3 / 26.5` 长按 15 秒上限对照**：[#370](https://github.com/zfdang/remote-buddy/issues/370) 中两位用户完成四组 `MIC_EXTEND` 对照（不发、每 5s、`0E FF`、`0E 00`），均在 14.77–15.0s 收到设备发出的 `00 02` (`AUDIO_STOP`)。这确认的是**按住说话**路径的固件硬上限，`MIC_EXTEND` 无法续期。
- **`A3 / 26.5` 点按免提可用（Windows 实测）**：此前判断点按免提不可用，依据是 [#370](https://github.com/zfdang/remote-buddy/issues/370) 中 playback 模式 `MIC_OPEN (0C 00)` 无应答。加入 capture-mode 回退后（macOS [#409](https://github.com/zfdang/remote-buddy/pull/409)、Windows [windows#121](https://github.com/zfdang/remote-buddy-windows/pull/121)），[windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122) 在 Windows 11 / `v26-12-09.353` 实测：短按松手时 `0C 00` 无 `AUDIO_START`，自动回退 `0C 01` 成功开麦，免提持续约 **53.7s** 且第二次点按正常停麦。前提：仅一轮成功样本，并已关闭当前电源计划的 USB 选择性暂停（关闭前一次测试在 8.4s 时 USB 蓝牙适配器掉线，13s 后自动重连）。因此本批次**点按免提可支持较长语音**，但按住说话仍受 ~15s 固件上限约束，且 macOS 端尚无对应复测；需要单次 >15s 的连续按住时仍建议退换已验证的 `A0 / 26.2` 批次。
- **`A0 / 26.6-GLOBAL` macOS 下 ATVV 掉帧至 ~32 帧/秒**：[#492](https://github.com/zfdang/remote-buddy/issues/492) 在 macOS 27.3（Apple Silicon）上提交了完整 Probe 及退出 Remote Buddy 后的独立 CoreBluetooth 对照实验。该固件普通键为 Report ID `1` 1B 短包（需 `BTLEServer` 日志恢复）；ATVV 协商为 16 kHz / 160B 帧，同步帧 `0A 02` 的大端 16 位帧号按正常 ~50 帧/秒递增（900 ms 增长 47 帧），但在 `ci=12 (LEHID-15ms)` 下主机实收间隔中位数死锁在 ~30.05 ms（长按 102 包 / 3120 ms ≈ 32.37 包/秒，主机 `0C 00` 开麦 71 包 / 2176 ms ≈ 32.17 包/秒），约 1/3 帧丢失导致人声断续失真，不推荐新购。
- **`A0 / 26.7-GLOBAL` 拒绝主机主动开麦**：[windows#169](https://github.com/zfdang/remote-buddy-windows/issues/169) 在 Windows 11 Build `26300` 上提交的完整 Probe 显示，该固件物理按住语音正常（直发 `04 03 02 <sid>`，16 kHz / 160B 帧，65 包音频），但 4 轮主机主动 `MIC_OPEN` 测试（覆盖 `0C 00`、`0C 00 02`、`0C 03`、`0C 01`）全部收到 `0C 0F FF`（`MIC_OPEN_ERROR`）且无音频，不支持点按免提，不推荐新购。
- **`A0 / 26.7-GLOBAL` macOS 点按免提与 `0x08` 应答超时**：[#551](https://github.com/zfdang/remote-buddy/issues/551) 在 macOS 27.2.1 上的样机接受 `0C 00` 主机开麦（应答 `04 00 02 00`），与上条 Windows 样本不同。主机用 `MIC_CLOSE` 结束一轮后，该固件下一次按键只上报 `0x08`、不再发 `04 03`，由主机 `MIC_OPEN` 开流，再按一次同样只上报 `0x08`。`0x08` 若未得到 `MIC_OPEN` / `MIC_CLOSE` 应答，固件约 3 秒后上报 `0C 01 0F`（10 次样本中 8 次距最后一个未应答的 `0x08` 为 2.93–3.24s，其余 2 次紧随断连重连），与 `MIC_EXTEND` 无关。因此由 `0x08` 开启的会话直接按免提处理，下一次 `0x08` 即停麦。
- **`0x011B` 延迟停止与 60 秒上限**：[#280](https://github.com/zfdang/remote-buddy/issues/280) 实测快速短按时硬件在松手后 1.28–1.30s 才上报停止且期间无音频样本，当前按 1.0–1.5s 零音频窗口识别短按并触发 `MIC_OPEN` 免提；连续录音约 60.6s 静默断流且无 `AUDIO_STOP`（`MIC_EXTEND` 仍无效），应用不做特殊续传，断流后由全型号通用的 4 秒无音频包看门狗自动发送 `MIC_CLOSE` 结束会话。
- **`18D1:9451` 型号识别边界**：代码按 `2A24` 型号字符串分派——`ZTKA-IR57` 走 G9N9N 路径（用于 [#374](https://github.com/zfdang/remote-buddy/issues/374) 的 `FW V3.4.2.1` 罕见 G9N9N 外观批次），其余值或读取失败走 `google_streamer_voice_remote`（日志 `BLE MODEL fallback=google_streamer_voice_remote`）。其他外观的非标准/仿制样本不在本表收录范围，相关公开调研见 [GY3LE 公开资料与适配证据](gy3le-public-research.md)。

---

关联文档：[真机抓包与调试历史](g9n9n-hardware-debugging.md) · [蓝牙日志按键恢复设计](g9n9n-btleserver-log-recovery-design.md) · [macOS vs Windows 同机对照](g9n9n-cross-platform-probe-analysis.md) · [Probe 检测台账](probe-detected-remotes.md)
