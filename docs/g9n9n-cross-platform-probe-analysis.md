# 同机跨平台实测分析：Google G9N9N 在 macOS 与 Windows 下的 HID、BTLEServer 与 ETW 行为对照

本文基于 **2026-12-05 同日采集的两份 `probe_schema=2` 诊断报告**，以同一台 **Google Chromecast Voice Remote（G9N9N，VID `18D1` / PID `9450`，`HID 0x0110`，DIS 型号 `A0` / 固件 `26.2` / 硬件 `PVT/MP`）** 为样本，对照分析同一物理遥控器在 **macOS** 与 **Windows** 蓝牙／HID 协议栈下的真实行为差异，并整理双平台兼容所需的 **HID / BTLEServer / ETW** 三条采集路径设计与远程适配决策流程（SOP）。

> **实测样本来源**：
> - **macOS 样本**：[zfdang/remote-buddy#367](https://github.com/zfdang/remote-buddy/issues/367) — `v26-12-05.1123 (1123)` on macOS `15.8.3` (`24H241`, `arm64`)，同时开启了 `IOHID` 与 `BTLEServer` 日志捕获（`btle_log_profile_status=installed`）。
> - **Windows 样本**：[zfdang/remote-buddy-windows#98](https://github.com/zfdang/remote-buddy-windows/issues/98) — `v26-12-05.338` on Windows 11 (`Microsoft Windows NT 10.0.26100.0`, `x64`, `is_administrator=true`, `bthport_registry_configured=true`)，同时开启了 Direct HID / Raw Input、窗口键盘监听与 BthPort ETW Event 402 捕获。

---

## 一、两份报告的硬件身份、GATT 布局与 HID 描述符对照

### 1. 基础身份与系统视图差异

| 对比维度 | macOS 实测报告（#367） | Windows 11 实测报告（`#98` / `v26-12-05.338`） | 结论与差异说明 |
| --- | --- | --- | --- |
| BLE 广播名 | `Chromecast Remote` | `Chromecast Remote` | 同一外设 |
| 蓝牙标识 / 地址 | 外设 UUID `C6886092-8EE1-8420-1A95-1F624DE8A337` | `ble_address=0x4754514CA28D`、`container_id=214c9c6c-f98c-589b-8b1d-586954933a37` | 两端分别使用 CoreBluetooth 本地 UUID 与蓝牙 MAC / ContainerID |
| DIS 设备信息（`180A`） | 厂商 `Google Inc.`、型号 `A0`、固件 `26.2`、硬件 `PVT/MP`、软件 `26.2`、`PnP 18D1:9450 v0x0110`（`01 D1 18 50 94 10 01`） | 完全一致（另列出 `2A25` / `2A23` / `2A2A` 句柄 `0x0009`..`0x0019`） | 硬件与固件身份 100% 相同 |
| 电量（`2A19`） | `94%`（`0x5E`） | `100%`（`0x64`） | 正常电量读数 |
| GATT 吞吐能力 | `max_write_without_response_bytes=244`、`max_write_with_response_bytes=512` | `gatt_max_pdu_bytes=247`（含 3 字节 ATT 头，即单包载荷上限 `244B`） | 空口 MTU 一致（`247 - 3 = 244`） |
| 枚举到的 GATT 服务数 | **8 个**（`01BF`、`180A`、`180F`、`54534542-...`、`AB5E0001-...`、`D343BFC0-...`、`FE59`、`FF01`） | **10 个**（在 macOS 8 个之上多出 `1800` 句柄 `0x0001` 与 `1812` 句柄 `0x001F`；`1812` 特征数为空） | CoreBluetooth 自动屏蔽 GAP（`1800`）与 HOGP（`1812`）；WinRT 会列出 `1812` 服务本身，但 Windows HOGP 驱动独占导致 `1812` 内部特征无法读取 |
| ATVV 语音服务（`AB5E0001`） | TX=`AB5E0002`、Audio=`AB5E0003`、Control=`AB5E0004`<br>`GET_CAPS`: `0A 01 00 00 03 03` → `0B 01 00 02 03 00 A0 00 00` | 完全一致；WinRT 还额外暴露声明句柄：服务 `0x0038`、TX `0x0039`、Audio `0x003B`、Control `0x003E` | ATVV v1.0、16 kHz IMA-ADPCM（`codecs=0x02`）、`frame_size=160`、`interaction=0x03` |
| HID 集合 / 描述符可见性 | `primary_usage_page=0x0C`、`primary_usage=0x01`、`max_input_report_bytes=3`、可读完整 `report_descriptor_hex` | `product_name=HID 18D1:9450`、`collections=0x000C/0x0001(3B)`、`report_descriptor_hex=unavailable` | 两端 HID 驱动均识别为 **Consumer Control，最大输入报告 3 字节（含 Report ID）** |

### 2. HID Report Descriptor 逐字节拆解（macOS 抓出，Windows 同值）

macOS 探针通过 `IOHIDDeviceGetProperty(..., kIOHIDReportDescriptorKey)` 读取到完整描述符（共 58 字节）：

```text
05 0C 09 01 A1 01       // Usage Page (Consumer 0x0C), Usage (Consumer Control 0x01), Collection (Application)
85 01                   // Report ID (1)
0A 9E 01                //   Usage #1  = 0x019E (Power / AL Terminal Lock)
09 CD                   //   Usage #2  = 0x00CD (Play/Pause)
09 42                   //   Usage #3  = 0x0042 (Menu Up)
09 43                   //   Usage #4  = 0x0043 (Menu Down)
09 44                   //   Usage #5  = 0x0044 (Menu Left)
09 45                   //   Usage #6  = 0x0045 (Menu Right)
09 41                   //   Usage #7  = 0x0041 (Menu Pick / OK)
09 E2                   //   Usage #8  = 0x00E2 (Mute)
0A 21 02                //   Usage #9  = 0x0221 (AC Search)
0A 23 02                //   Usage #10 = 0x0223 (AC Home)
0A 24 02                //   Usage #11 = 0x0224 (AC Back)
09 E9                   //   Usage #12 = 0x00E9 (Volume Increment)
09 EA                   //   Usage #13 = 0x00EA (Volume Decrement)
09 77                   //   Usage #14 = 0x0077 (YouTube)
09 78                   //   Usage #15 = 0x0078 (Netflix)
09 79                   //   Usage #16 = 0x0079 (Custom)
09 89                   //   Usage #17 = 0x0089 (Media Select / Input)
15 01                   //   Logical Minimum (1)
25 11                   //   Logical Maximum (17 / 0x11)
95 02                   //   Report Count (2)    ← 描述符声明：每帧仅 2 个槽位
75 08                   //   Report Size (8)     ← 每个槽位 8 bit
81 00                   //   Input (Data, Array) ← 不含 Report ID 共 2 字节；加上 Report ID 1 共 3 字节
C0                      // End Collection
```

也就是说，**遥控器自己申报的 Report ID 1 规范长度是 2 字节（含 Report ID 头共 3 字节）**。这一点在 macOS 的 `max_input_report_bytes=3` 与 Windows 的 `collections=0x000C/0x0001(3B)` 上完全一致。

---

## 二、核心实证：同一个电源键揭示“空口 8 字节 vs 描述符 2 字节”的真相

### 1. 同按键双平台原文对比

macOS #367 在测试 **电源键（`power`）** 时恰好同时录到了公开 `IOHID` 与系统底层 `BTLEServer` 日志：

```text
// macOS (#367) — 同一物理按压的 HID 交付与 BTLEServer 原始载荷对照
BUTTON id=power status=captured hid_events=8 macos_key_events=0 btle_log_events=2
  HID      +645ms REPORT id=1 bytes=3 hex=01 01 00
  HID      +666ms VALUE  id=1 page=0x0C usage=0x19E val=1
  HID      +795ms REPORT id=1 bytes=3 hex=01 00 00
  HID      +806ms VALUE  id=1 page=0x0C usage=0x19E val=0
  BTLE_LOG +677ms REPORT id=1 bytes=8 hex=01 00 00 00 00 00 00 00
  BTLE_LOG +816ms REPORT id=1 bytes=8 hex=00 00 00 00 00 00 00 00
```

同一只遥控器在 Windows 11（[#98](https://github.com/zfdang/remote-buddy-windows/issues/98)）上按同一颗电源键，BthPort ETW（`acl=0x0801`，ATT `attr=0x0029`）抓到的原始通知字节如下：

```text
// Windows 11 (#98, v26-12-05.338) — ETW Event 402 原始 ATT 通知
BUTTON id=power status=captured hid_events=0 win_key_events=0 etw_events=4
  ETW +22407ms REPORT opcode=0x1B attr=0x0029 bytes=8 hex=01 00 00 00 00 00 00 00
  ETW +22610ms REPORT opcode=0x1B attr=0x0029 bytes=8 hex=00 00 00 00 00 00 00 00
```

这组对照直接证实了两件关键事实：

1. **不是 Windows 擅自把它解析成 8 字节，而是该固件空口发出的原始 GATT 通知本身就是 8 字节**（`01 00 00 00 00 00 00 00` 按下、`00 00 00 00 00 00 00 00` 松开）。
2. **两个操作系统的 HID-over-GATT 驱动对“超长报文”的处理截然不同**：

```text
[遥控器固件 ATT Notification: attr=0x0029, len=8, 01 00 00 00 00 00 00 00]
   │  (HID 描述符声明 Report ID 1 不含 ID 仅 2 字节，含 ID 共 3 字节)
   │
   ├──▶ macOS Bluetooth 栈 (BTLEServer + IOHID)
   │      · 若 actual < declared (如 26.7 的 1B < 2B、0x011B 的 2B < 3B)：长度不足 → 直接丢弃
   │      · 若 actual >= declared (本机 26.2 的 8B >= 2B)：截断尾部多余 6 个 0x00，补 Report ID 01
   │      └──▶ 公开 IOHID 回调收到 3 字节：01 01 00（按下）/ 01 00 00（松开）
   │
   └──▶ Windows Bluetooth 栈 (BthPort.sys → WUDFHost hidovergatt.dll → HidClass)
          · hidovergatt 对输入报告做严格长度匹配（实际 8B != 描述符声明 2B）
          ├──▶ 用户态 Direct HID / WM_INPUT Raw Input / 窗口键：0 事件 (hid_events=0, win_key_events=0)
          └──▶ BthPort ETW Event 402 (位于 HidOverGatt 之前)：完整收到原始 8 字节 01 00 00 00 00 00 00 00
```

### 2. 全按键跨平台报文对照表（14 颗实体普通键）

> 注：两份报告均确认该款遥控器不存在独立的 `menu` 按键（macOS 标为 `status=skipped` [PR #368 后已更名 `not_present`]，Windows 标为 `status=not_present`）。

| 按键 | macOS `IOHID` 报告 (`id=1`, `3B`) | macOS 解码 Consumer Usage | macOS 系统媒体键 (`MACOS_KEY`) | Windows ETW `attr=0x0029` (`8B`) | Windows 原生 HID (`direct_hid` / `raw_input`) |
| --- | --- | --- | --- | --- | --- |
| `ok` | `01 07 00` | `0x0C/0x41` | 无 | `07 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `up` | `01 03 00` | `0x0C/0x42` | 无 | `03 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `down` | `01 04 00` | `0x0C/0x43` | 无 | `04 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `left` | `01 05 00` | `0x0C/0x44` | 无 | `05 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `right` | `01 06 00` | `0x0C/0x45` | 无 | `06 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `back` | `01 0B 00` | `0x0C/0x224` | 无 | `0B 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `home` | `01 0A 00` | `0x0C/0x223` | 无 | `0A 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `volume_up` | `01 0C 00` | `0x0C/0xE9` | `VolumeUp` (`nx=0`, down/up) | `0C 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `volume_down` | `01 0D 00` | `0x0C/0xEA` | `VolumeDown` (`nx=1`, down/up) | `0D 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `mute` | `01 08 00` | `0x0C/0xE2` | `Mute` (`nx=7`, down/up) | `08 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `power` | `01 01 00` *(BTLE: `01 00..00`)* | `0x0C/0x19E` | 无 | `01 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `YouTube` | *(未在 #367 自定义录入，描述符索引 `0x0E`)* | `0x0C/0x77` | — | `0E 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `Netflix` | *(未在 #367 自定义录入，描述符索引 `0x0F`)* | `0x0C/0x78` | — | `0F 00 00 00 00 00 00 00` | 无（`0` 事件） |
| `信源键 (Input)` | *(未在 #367 自定义录入，描述符索引 `0x11`)* | `0x0C/0x89` | — | `11 00 00 00 00 00 00 00` | 无（`0` 事件） |
| **全松开** | `01 00 00` *(BTLE: `00 00..00`)* | `0`（所有 `val=0`） | `Volume/Mute up` | `00 00 00 00 00 00 00 00` | 无（`0` 事件） |

### 3. Windows ETW 同时揭露的 GATT 句柄规律与并发干扰包

Windows 探针日志还暴露了两个对 ETW / 底层过滤器非常关键的细节：

1. **WinRT `AttributeHandle` 是声明句柄，ATT Notification（`0x1B`）线上带的是值句柄 `h + 1`**：
   - `[GATT_SERVICES]` 中：`AB5E0003`（ATVV Audio）`handle=0x003B`、`AB5E0004`（ATVV Control）`handle=0x003E`、`2A19`（Battery）`handle=0x001C`。
   - 实际 ETW 收到通知时的句柄：`AB5E0004` 的 `00 02`（`AUDIO_STOP`）出现在 **`attr=0x003F`**（`0x003E + 1`）；按下 `mute` 期间恰好触发一次电量上报 `hex=64`（100%），出现在 **`attr=0x001D`**（`0x001C + 1`）。
   - 因此在 ETW 捕获中排除非 HID 特征（尤其是 ATVV Audio `0x003B`）时，**必须同时排除声明句柄 `h` 与值句柄 `(ushort)(h + 1)`**，否则 `0x003C` 上的音频帧仍会透传。
2. **按键与 ATVV `00 02` 控制包会伴随出现**：
   - 在 Windows 普通键捕获日志中，每次按普通键前 `~100–200 ms` 内常伴随一条来自 `attr=0x003F` 的 `00 02`（`AUDIO_STOP`），而生产环境的 `ChromecastEtwReceiver` 通过锁定 `0x1812` 区间 + 排除 ATVV 控制句柄 + 要求 2 字节索引首字节 `>= 1`，彻底避免了把 `00 02` 误认为 `Play/Pause` 或污染按键状态机。

---

## 三、ATVV 语音链路跨平台对比与探针判读注意点

### 1. 三种语音模式双平台实测对照

| 语音测试模式 | macOS 实测（#367） | Windows 实测（`#98` / `v26-12-05.338`） | 协议真相与解读 |
| --- | --- | --- | --- |
| **`tap_mode`（轻按一下就松手）** | `control_only_no_audio`（连按两次：`04 03 02 4E` + `08` → 主机发 `0C 00` → 回 `04 00 02 00`，但松手极快、在音频到达前即发 `00 02`，`audio_packets=0`） | 单次短按同样 **仅收到 2 包（320B）后设备立即自发 `00 02`**：第 1 次 `+1328ms` 收包、`+1343ms` 发 `00 02`；间隔约 `2.5s` 后第 2 次在 `+3984..4000ms` 再收 2 包并发 `00 02`。 | 固件物理语音键本身是 **Hold-to-Talk（松手发 `AUDIO_STOP 00 02`）**；若松手在首包音频前发生（如 macOS #367 仅 ~120ms），音频包为 0；若多按了几十毫秒，会有少量（2 包）音频后立刻停止。 |
| **`hold_mode`（按住说话，松手停止）** | `supported`：`audio_packets=152`（`24,320 B`），`3021 ms`，帧长 `160 B`，松手发 `00 02` | `supported`：`audio_packets=124`（`19,840 B`），`2453 ms`，帧长 `160 B`，松手发 `00 02` | 两端表现完全一致，稳定输出 16 kHz IMA-ADPCM 160B 帧。 |
| **`host_initiated_mic_open`（主机主动 `0C 00` 开麦）** | `supported`：`audio_packets=209`（`33,440 B`），`4164 ms`，不按键持续推流，主机发 `0D 00` (`MIC_CLOSE`) 收尾 | `supported`：`audio_packets=105`（`16,800 B`），`2094 ms`，不按键持续推流，主机发 `0D 00` (`MIC_CLOSE`) 收尾 | 两端完全支持主机主动 `MIC_OPEN`，这正是 G9N9N 默认「智能切换（短按免提）」成立的协议前提。 |

### 2. 从 Windows 样本暴露的 `tap_mode` 评估边界

在 Windows 原始样本中，测试者在 `tap_mode` 下连续轻点两次，每段都在发了 2 个音频包后立即被设备发出的 `00 02` 截断，但由于代码早期按 `LastPacket - FirstPacket`（`4000 - 1328 = 2672 ms >= 900 ms`）计算时长，日志一度误判为 `tap_mode_result=supported`。

- **正确口径**：`tap_mode` 必须按**最长连续音频段**（`MaxContinuousStreamDurationMilliseconds`——遇到 `AUDIO_START`/`AUDIO_STOP` 或包间隔 `> 500 ms` 即切分新段）判定是否 `>= 900 ms`。macOS 与 Windows 的新遥控器检测向导均应遵循这一规则，才能把“短按两下均在松手时立即断流”正确识别为 `stops_immediately_on_release`（或 `control_only_no_audio`），避免误判设备固件自带免提模式。

---

## 四、要在两个版本下都能正确处理，该怎么处理？

将语音与普通按键拆开看，双平台的整体策略非常清晰：

- **ATVV 语音链路（两平台一致）**：无论是 macOS 还是 Windows，以及无论 G9N9N 是 `26.2`、`26.7`、`26.0` 还是 `0x011B`，语音键与麦克风流**全部走公开 BLE GATT**（macOS `CoreBluetooth` / Windows `WinRT BluetoothLEDevice`），直接读写 `AB5E0001` 服务的 `0002 / 0003 / 0004`。**语音通道与 HID / BTLEServer / ETW 完全解耦**，不依赖任何系统 HID 描述符或日志提权。
- **普通按键采集（三条路径按系统与报文特征分层协作）**：

| 采集路径 | 适用平台 | 能处理的固件特征 | 对本机 `26.2` (8B 载荷 / 3B 描述符) 的表现 | 权限与系统依赖 | 关键工程护栏 |
| --- | --- | --- | --- | --- | --- |
| **1. 原生 HID**<br>macOS: `IOHIDManager`<br>Windows: Direct HID + `WM_INPUT` | 双平台 | • macOS：`actual >= declared`（包括本机 `26.2` 8B 与合规 2B）<br>• Windows：严格 `actual == declared`（小米 `RC003` 标准键、T1 等） | • **macOS：主力且唯一启用**（免配置全键可用）<br>• **Windows：0 事件**（`HidOverGatt` 因 8B ≠ 2B 拦截） | • macOS：仅需输入监控授权<br>• Windows：无需管理员权限 | macOS 对已确认为原生 `.full` 的设备**禁止走 `BTLEServer` 日志分支**，防止重复触发。 |
| **2. `BTLEServer` 统一日志恢复**<br>`.mobileconfig` + `/usr/bin/log stream` | 仅 macOS | `actual < declared` 的短报文批次（`26.7` 1B、`26.0` 单键、`0x011B` 2B） | • macOS 原生已可用，无需开启<br>• 若用户在探针或同时有他机开启了日志，本机 8B 上报需与 `IOHID` 跨来源去重 | 默认关闭（strict opt-in）；无需 root/SIP，但需用户手动安装限定 `com.apple.bluetooth` 的 `.mobileconfig` | 100 ms `bluetoothd` 派发关联、多外设污染校验、`<private>` 实时暂停、按 `(reportID, usages)` 150 ms 跨来源去重；绝不落盘原始字节。 |
| **3. BthPort ETW 捕获**<br>ETW Provider `8a1f9517-...` Event 402 | 仅 Windows | 所有被 `HidOverGatt` 吞掉或非标准编码的 BLE 按键（本机 8B、`26.2` 2B、`26.7` 1B、`0x011B` 2/3B、小米返回/音量） | **Windows 主力路径**：直接从 `0x0029` 读取 8 字节 `[idx, 0..0]`，14 键与松开全量命中 | 需要管理员权限（及写入一次 BthPort 注册表关闭 ACL 载荷脱敏） | 随机 UUID 探针绑定 ACL、`0x1812` 句柄范围白名单、排除非 HID 特征的 `h` 与 `h+1`、首次命中 `0x0029` 锁定、>16B 载荷脱敏为 `<omitted>`。 |

### 各路径具体落地要点

#### 1. 原生 HID 路径（双平台第一优先级）

- **macOS**：保持“**能走 `IOHID` 的设备绝不绕道 `BTLEServer` 日志**”原则。对于本机 `26.2` 这类超长报告设备，macOS 系统已经在内核／守护进程层帮我们把 `01 00 00 00 00 00 00 00` 裁剪成了合规的 3 字节 `01 01 00`，应用层 `G9N9NProtocol.usages(reportID: 1, data: ...)` 开箱即用，也是体验最好、最稳定的方案。
- **Windows**：对兼容标准 HID 长度的遥控器（如小米 `RC003` 大部分键、T1-Remote）优先使用无需提权的 `WM_INPUT` Raw Input + Direct `FileStream` HID 读取；但只要固件像本机 `26.2`（发 8B、声明 2B）或 `26.7`（发 1B、声明 2B）或 `0x011B`（发 2B、声明 3B）那样在 ATT 长度上不满足描述符，Windows `HidOverGatt` 都会拦截，此时必须交由第 3 条 ETW 路径处理。

#### 2. macOS `BTLEServer` 日志恢复路径（`.mobileconfig`，专治短包）

- **适用边界**：针对 macOS `BTLEServer` 丢弃短包的批次（`26.7` / `26.0` / `0x011B`），详见 [G9N9N 蓝牙日志按键恢复设计文档](g9n9n-btleserver-log-recovery-design.md)。
- **为什么需要“按 `(reportID, decodedUsages)` 跨来源去重”**：从本文 #367 日志可以直观看到，开启蓝牙日志时，同一颗 `power` 键上同时来了 `IOHID`（3 字节 `01 01 00`）和 `BTLE_LOG`（8 字节 `01 00 00 00 00 00 00 00`）。生产路径除了通过“原生 `.full` 禁止进入日志分支”从源头隔离，在切换态（如 `26.7` 双键组合既进 `IOHID` 又进 `BTLE_LOG`）还依赖解码后在 150 ms 窗口内按 `(reportID, usages)` 归一化去重。
- **对 macOS `payloadOnly` 解码器的前瞻提醒**：目前 macOS 生产代码 `G9N9NProtocol.usages(..., payloadOnly: true)` 在 `usesIndexedConsumerLayout` 分支限制 Report ID 1 的 `payloadOnly` 长度为 `1` 或 `2` 字节；对本机 `26.2` 因为走原生 `IOHID` 毫无影响。但如果未来遇到**某些系统环境或固件变体同样发 8 字节但也被 `IOHID` 拦截**而不得不依赖 `BTLEServer` 日志恢复时，只需允许 `payloadOnly` 在 Report 1 接受 8 字节 `[idx, 0, ..., 0]`（与 Windows `Indexed8Byte` 对齐）即可。

#### 3. Windows BthPort ETW 路径（G9N9N 全批次主力方案）

- **统一解码多长度载荷**：在 Windows 侧（见 [G9N9NProtocol.cs](https://github.com/zfdang/remote-buddy-windows/blob/main/src/RemoteBuddy.Core/Protocols/G9N9NProtocol.cs) 与 `ChromecastEtwReceiver`），ETW 接收器直接解析 ATT Notification `0x1B` 的原始载荷，同时兼容 `Indexed1Byte`（`26.7`）、`Indexed2Byte`（`26.2` 规范 2B，强制首字节 `>= 1` 避开 ATVV `00 02`）、`Indexed8Byte`（本机 `0x0029` 8B）以及 `ConsumerUsage2Byte`/`3Byte`（`0x011B`）。
- **四层隔离保障不误判音频与电量**：
  1. 连接时用随机 GATT 查询（`GetGattServicesForUuidAsync(marker, Uncached)`）把临时 ACL 句柄绑定到目标物理设备（同时处理 Win10 省略 `AclSent` 时的入站特征回退关联）；
  2. 利用 WinRT 发现的 `0x1812` 服务起始句柄划分 HID 区间（找不到时白名单 `0x0029` / `0x0046`）；
  3. 显式排除非 HID 特征（尤其是 ATVV Audio `0003` 与 Control `0004`）的**声明句柄 `h` 与值句柄 `h + 1`**；
  4. 按键超过 16 字节的 ATT 通知在 ETW 捕获入口即对载荷置为 `<omitted>`（仅保留长度），确保私有特性上传音频帧时绝不会进入任何诊断日志。

---

## 五、根据「检测新遥控器」报告完成远程适配的决策 SOP

后续用户通过 **关于 → 检测新遥控器** 提交双平台或单平台 `probe_schema=2` 报告时，可按以下 5 步快速定位如何适配：

1. **看 `[BLE_IDENTITY]` 与 `[GATT_SERVICES]`**：确认 VID:PID、`0x2A26` 固件版本、`0x2A50` HID 版本，以及是否存在标准 HID（`1812`）与语音服务（`AB5E0001` 或自定义 Notify 特征）。
2. **比对 `[HID_DEVICE]` / `[IOHID_DEVICE]` 中的 `report_descriptor_hex` 或 `collections` 字节数**：记住 **macOS 截短不丢、只丢过短；Windows 只要实际字节数 ≠ 描述符声明就丢**。当 Windows `hid_events=0` 时，不要急着怀疑硬件坏了，直接看 ETW 行的 `bytes=` 与描述符声明长度的差值。
3. **检查 `[BUTTON_CAPTURE]` 中的真实键码来源与特征句柄**：
   - 若 macOS `HID` / Windows `direct_hid` / `raw_input` 有完整按下与松开，优先走**原生 HID**；
   - 若 macOS 仅 `BTLE_LOG` 有包（或单键 `hid_events=0`），检查长度并纳入 **`BTLEServer` 日志恢复**；
   - 若 Windows 仅 `ETW` 有包，记录下按键所在的 `attr=0xXXXX`（注意那是**值句柄**，比 WinRT `GATT_SERVICES` 中的声明句柄大 `1`）以及排除音频／电量通知的值句柄（防止 `00 02` 或电量值撞码）。
4. **验证 `[VOICE_MODE_DETECTION]` 的三个模式**：优先看 `tap_mode` 的**最长连续音频段时长**（`audio_max_burst_ms`）和 `hold_mode` 的 `frame_size` / `codecs` / `AUDIO_STOP` 行为，再结合 `host_initiated_mic_open` 是否收到持续音频判断能否做「智能切换（短按补发 `MIC_OPEN` 免提）」。
5. **交叉复核（若同时具备 macOS 与 Windows 日志）**：用 macOS 报告补齐 Windows `AccessDenied` 拿不到的 `report_descriptor_hex`（确定每个字节的 Usage 语义与官方长度），再用 Windows ETW（或 macOS PacketLogger / `BTLE_LOG`）拿到未被操作系统裁剪的**空口完整原始字节**，两份合起来就能在不接触实机的情况下 100% 还原遥控器协议。

---

## 相关文档

- [G9N9N 语音与按键使用指南](g9n9n-compatibility.md)
- [G9N9N 真机验证与调试历史](g9n9n-hardware-debugging.md)
- [G9N9N 全批次蓝牙日志描述文件（`.mobileconfig`）按键恢复设计文档](g9n9n-btleserver-log-recovery-design.md)
- [Remote Buddy for Windows — G9N9N 多版本兼容性与诊断日志指南](https://github.com/zfdang/remote-buddy-windows/blob/main/docs/g9n9n-compatibility.md)
