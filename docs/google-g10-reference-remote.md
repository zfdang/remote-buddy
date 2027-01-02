# Google TV G10 Reference Remote（公版参考设计）

![Google TV G10 Reference Remote](../Resources/GoogleTVG10Illustration.png)

- 网页兼容总览：[中文版](../pages/g10-compatibility.html) · [English](../pages/g10-compatibility_en.html)
- 原始参考图：[assets/google-tv-g10.jpg](../assets/google-tv-g10.jpg)
- 官方参考设计页面：[TW Electronics — Google TV G10/G20](https://www.twelectronics.co.uk/g10-g20) · [Ohsung Electronics — Google TV 产品目录](https://ohsungec.com/document/business_googleTV)
- 生态与型号线索：[AndroidTVBox G10/G20 介绍](https://androidtvbox.eu/g10-g20-google-tv-reference-design-remote-controls-android-tv/) · [Android TV Guide — Ohsung 遥控器型号整理](https://sites.google.com/view/droid-tv/other/remotes/ohsung-electronics)
- 实机探测来源：[zfdang/remote-buddy#624](https://github.com/zfdang/remote-buddy/issues/624)

## 1. 官方参考设计定位与供应链分工

**Google G10 Reference Design** 是面向 Android TV / Google TV 电视盒子、电视棒厂商的标准化量产参考设计遥控器。**TW Electronics** 与 **Ohsung Electronics** 提供的是可直接品牌定制的成熟交钥匙方案，包含现成外壳模具、集成软件与认证固件、多国射频认证以及可申请的工程测试样品，因此 G10 不仅出现在 onn.、MECOOL 等零售品牌中，也被全球各地的运营商与流媒体盒子 OEM 广泛采用。

### 供应链与角色分工

| 机构 | 角色 |
| --- | --- |
| **Google** | 定义 Android TV / Google TV 参考设计规范与认证生态 |
| **TW Electronics**（英国） | 参考设计方案提供方（对外提供 G10/G20 规格书与样品） |
| **Ohsung Electronics**（韩国） | 遥控器生产制造合作方（Bluetooth SIG Company ID `0x0957`）；通过[官方 Google TV 产品目录](https://ohsungec.com/document/business_googleTV)提供产品资料、工程尺寸图与测试样品申请（官网：[ohsungec.com](https://www.ohsungec.com/)，`webadmin@ohsunghq.co.kr`，`+82-2-6718-7420`） |
| **Telink Semiconductor** | Google 指定蓝牙芯片（**Telink 8271**）与认证固件合作方 |

### G10 官方规格

依据 [TW Electronics 官方 G10/G20 参考设计页面](https://www.twelectronics.co.uk/g10-g20) 与 [Ohsung Electronics 官方 Google TV 产品目录](https://ohsungec.com/document/business_googleTV)：

| 项目 | G10 系列 |
| --- | --- |
| 定位设备 | 电视棒、紧凑型流媒体盒子 |
| 按键数量 | **22 键**（21 个正面普通键 + 1 个语音键） |
| 通信与语音 | Bluetooth BLE + 通用红外（Universal IR）+ 按住语音（Hold-to-Talk） |
| 蓝牙芯片 | Google 指定的 **Telink 8271** |
| 固件 | Google 联合 Telink 开发的认证固件 |
| 标准外壳配色 | Rock Candy（浅灰白）、Dark Anthracite（深炭灰） |
| 机身尺寸 | **140.2 × 38 × 17 mm** |
| 全球射频认证 | USA、Europe、South Korea、Mexico、Japan、New Zealand、Australia、South Africa、Canada、India、Brazil |
| Remote Buddy 支持 | **已支持**（按硬件批次验证，详见第 3 节） |

> 补充说明：虽然 TW Electronics 的 G10 参考设计规格书标注使用 **Telink 8271**，但 Google 也批准了其他超低功耗蓝牙 SoC（如 Atmosic）用于 Android TV 遥控器（见 [BusinessWire 报道](https://www.businesswire.com/news/home/20230608005089/en/Atmosics-Extremely-Low-Power-SoC-Approved-for-Google-Android-TV-Remote-Controls)）。因此，即使外壳相同，不同 OEM 批次仍须按实机日志逐一验证。

### 外观配色与官方尺寸图

| Rock Candy（浅灰白） | Dark Anthracite（深炭灰） |
| --- | --- |
| ![Google TV G10 Rock Candy 尺寸图](../pages/assets/devices/g10-dimensions-rock-candy.png) | ![Google TV G10 Dark Anthracite 尺寸图](../pages/assets/devices/g10-dimensions-dark-anthracite.png) |
| [Ohsung 官方工程原图](https://ohsungec.com/assets/images/business/googleTV_dimensions_G10_CANDY.png) | [Ohsung 官方工程原图](https://ohsungec.com/assets/images/business/googleTV_dimensions_G10_DARK.png) |

### G10 与 G20 区别及 Ohsung Google TV 产品线

**请勿将 G20 与 G10 混淆**：G10 为紧凑型 **22 键短款**（21 个可映射正面普通键 + 1 个语音键，`140.2 × 38 × 17 mm`），而 G20 为带数字键与更多功能键的 **38 键长款**（`183.5 × 38 × 17 mm`）。此外，Ohsung 官方目录还陆续推出了 G11、G31、G32 等后续 Google TV 参考设计系列：

| 型号 | 定位与特点 | 尺寸 / 按键 | 时间线 | Remote Buddy 对应关系 |
| --- | --- | --- | --- | --- |
| **G10** | 标准短款，Rock Candy / Dark Anthracite 两色，两节 AAA 电池 | `140.2 × 38 × 17 mm` / 22 键（21 普通键 + 1 语音键） | 2021 | **本文与当前 G10 适配目标**（按实机批次验证） |
| **G20** | 标准长款，带数字键及更多功能键，同样提供双色 | `183.5 × 38 × 17 mm` / 38 键 | 2021 | **不同型号，勿与 G10 混淆**（如 Andrino Android TV、MECOOL KM9 / KM2 Plus Deluxe / KT2 等长款遥控器） |
| **G11** | 后续 Google TV 遥控器系列 | — | 2024 已公开展示 | 尚未实测 |
| **G31** | 太阳能遥控器 | — | 2024 已公开展示 | 尚未实测 |
| **G32** | 新一代室内光伏遥控器，采用 Epishine 室内光伏技术，免换传统一次性电池 | — | 2025 发布 | 尚未实测 |

> **重要命名区分**：**Google TV G10（22 键短款）**是本文所述的 Google 官方公版遥控器；**Google TV G20（38 键长款）**为同系列长款带数字键参考设计，布局与按键数量均不同；而 **G10S Pro BT**（蓝牙名 `G10_REMOTE`）是带 6 轴陀螺仪与背光的第三方飞鼠遥控器。三者硬件、布局与/或协议均不同，Remote Buddy 中已严格隔离 G10 与 G10S Pro BT 的候选名与身份识别。

## 2. 哪些型号的遥控器属于 G10（可能可直接兼容使用）

由于 TW Electronics 与 Ohsung Electronics 将 Google G10 作为标准化交钥匙参考设计供应给全球众多电视盒子、电视棒与运营商厂商，下面这些产品配套的遥控器均基于同一套 G10 公版平台，**可能可以直接配合 Remote Buddy 使用**。不同厂商通常只定制底部 4 颗快捷应用键的丝印，保留一致的外形与 Consumer HID Usage（`0x0077`–`0x007A`）；实际到手后仍建议在「硬件信息」与 **New Remote Probe** 中核对 `VID:PID` 和固件批次。

### 已确认采用 G10 公版的厂商

| 厂商 / 品牌 | 地区 | 代表产品 | 说明（含底部 4 颗快捷键丝印线索） |
| --- | --- | --- | --- |
| **onn.**（Walmart） | 美国 | onn. 4K Streaming Box、4K Plus、4K Pro 等 | 最常见、最具代表性的零售 G10 设备之一；另见采用 Disney+、Paramount+ 快捷键的白色新款变体，需进一步确认硬件/固件版本是否一致 |
| **Homatics** | 全球 / 欧洲 | GD1 / GD2、Box R 4K Plus 等 | 黑白两色，圆形导航布局，底部 4 颗快捷键可定制（含 Rocket 键），有独立零售遥控器 |
| **MECOOL** | 全球 | KM2、KD3 等 | KM2 快捷键：Netflix / Prime Video / YouTube / Google Play；曾单独零售 G10 公版遥控器（注意 KM9、KM2 Plus Deluxe、KT2 等 38 键带数字键型号为 **G20**，勿混淆） |
| **Anker Nebula** | 全球 / 日本 | Nebula 4K Streaming Dongle | 底部快捷键：YouTube / Netflix / Prime Video / Disney+ |
| **Youin** | 西班牙 / 欧洲 | You-Box TV 4K（`EN1040K` / Engel `MD1040K`） | 底部快捷键：Netflix / Prime Video / YouTube / Google Play；采用标准 G10 公版方案 |
| **Dish TV** | 新西兰 | SmartVU Dongle / SV12HD 等 | 底部快捷键：Netflix / Prime Video / YouTube / Freeview；新西兰运营商产品，Ohsung Electronics 制造 |
| **YAY** | 欧洲 | YAY TV Box / YAY GO PRO | 底部快捷键：Netflix / Prime Video / YouTube / Google Play；Ohsung Electronics 制造 |
| **Botech** | 土耳其 | Wzone | 底部快捷键：YouTube / Netflix / Prime Video / Google Play；Ohsung Electronics 制造（本项目已验证 `V1` 样机贴纸 `BOT-V1White.4039` 即属此白色批次） |

### 公开外观与零售变体参考（用于外观比对，非兼容性背书）

- **Google G10 公版黑白基准**：[TW Electronics G10/G20](https://www.twelectronics.co.uk/g10-g20)、[Ohsung Google TV 目录](https://ohsungec.com/document/business_googleTV)、[BusinessWire Atmosic 报道](https://www.businesswire.com/news/home/20230608005089/en/Atmosics-Extremely-Low-Power-SoC-Approved-for-Google-Android-TV-Remote-Controls)
- **Homatics G10 独立零售与黑白实拍**：[Kuul Homatics GD1/GD2 G10（Rocket 键）](https://www.kuul.co.uk/genuine-homatics-gd1-gd2-google-tv-voice-remote-control-g10-rocket-button.html)、[CoreELEC Homatics Box R 4K Plus 讨论帖](https://discourse.coreelec.org/t/homatics-box-r-4k-plus/19596?page=2)
- **onn. 白色新款变体（待核验固件）**：[eBay onn. 4K 白色款（Disney+ / Paramount+ 快捷键）](https://www.ebay.com/itm/205631254908)
- **中国 OEM 工厂 onn 风格黑白两色款**：[Labratek Made-in-China 产品页](https://labratek.en.made-in-china.com/product/RwdAaDkUHZpQ/China-Voice-Onn-TV-Remote-Controller-for-Onn-Android-TV-4K-UHD-Stick-TV-Box-Compatible-with-Google-Voice.html)（快捷键组合可定制，需实机核验是否为 Google G10 认证固件）

> **线索提示**：TW Electronics 官网展示的合作客户/品牌图片仅代表其合作关系，**不代表这些品牌的所有遥控器都采用 G10**。

### 切勿混淆或暂不宜直接归类为标准 G10 的产品

- **Andrino Android TV / MECOOL 38 键长款（KM9、KM2 Plus Deluxe、KT2）**：属于 **G20**（38 键长款），非 G10。
- **Acer 4K UHD Google TV Box**：外观接近，但增加了 Live TV 按键，暂不能直接认定为标准 G10。
- **XGIMI**：新款 Google TV 投影仪遥控器外形非常接近 G10，需按具体型号与硬件日志进一步核实。
- **Nokia**：曾推出布局接近的 Android TV 遥控器，但按键与设计有改动，不宜直接归类为标准 G10。

### 后续兼容设备排查方向

扩展 Remote Buddy 的 G10 兼容清单时，重点不应只停留在寻找外观相似的遥控器，而是定位**使用同一套 Google G10 认证固件与 BLE 协议**的 OEM 型号：

1. **Ohsung 客户产品目录与社区整理**：参考 [Android TV Guide — Ohsung Electronics](https://sites.google.com/view/droid-tv/other/remotes/ohsung-electronics) 等资料追踪真实出货型号。
2. **海外运营商定制设备**：关注不同国家运营商配套的 Android TV / Google TV 机顶盒与电视棒。
3. **中国 OEM 工厂白牌方案**：筛选声称兼容 Google / onn 的 G10 风格白牌遥控器，但必须经实机探测确认固件与协议一致。
4. **认证与拆机反向追踪**：通过 **FCC ID**、**Bluetooth SIG** 认证记录、拆机资料与遥控器背面/电池仓贴纸型号反向锁定批次，再配合应用内 **New Remote Probe** 完成实机验证。

> **选购与排障提示**：能通过外观辨认为 G10 公版造型，不代表内部固件完全相同。连接 Mac 后请在「设置 → 遥控器连接 → 硬件信息」中核对 `VID:PID`、`HID 版本` 与固件号。若遇到其他批次，请通过应用内 **New Remote Probe** 将探测日志连同清晰的正面与电池仓照片一并提交至 GitHub Issues，以便我们补充兼容记录。

## 3. 已验证支持的硬件版本（Issue #624）

> **批次差异说明**：`0x0957` 为代工厂 Ohsung Electronics 的 Bluetooth SIG Company ID，PID 与蓝牙广播名随 OEM 批次而异；未在下列记录中的批次需通过 **New Remote Probe** 提交实机日志验证后再放行适配。

### BLE / DIS 身份与 GATT 服务

| 字段 | 实测值 |
| --- | --- |
| 型号标识（本项目） | `V1`（`google_tv_g10`） |
| BLE 广播名 | `B21` |
| PnP ID (`2A50`) | `0957:0006`（`version=0x0001`，原始字节 `01 57 09 06 00 01 00`） |
| Manufacturer (`2A29`) | `H1` |
| Model Number (`2A24`) | `1.0.0` |
| Firmware Revision (`2A26`) | `1836_HRM2302_230728X` |
| Hardware Revision (`2A27`) | `V1.0` |
| Software Revision (`2A28`) | `V1.24` |
| Battery (`2A19`) | 仅 `read`（不支持 `notify`，`0x58` = 88%） |
| 供电 | 两节 AAA 电池（已测 V1 样机实拍确认） |

### 电池仓实拍与硬件版本辨别

打开电池仓查看内部贴纸与 PCB 特征，是快速区分 G10 硬件批次与 OEM 版本的便捷手段：

![Google TV G10 V1 电池仓实拍（BOT-V1White.4039）](../pages/assets/devices/g10-battery-bay.jpg)

- **供电规格**：两节 AAA 电池。
- **PCB 特征**：绿色 PCB，印有 `BATTERY` 丝印与 5 个居中测试焊盘。
- **仓内贴纸**：`BOT-V1White.4039` / `H42309010081`（Botech 白色 OEM 批次）。

枚举到的 GATT 服务（CoreBluetooth 视角，5 个）：

1. `180A` — Device Information Service
2. `180F` — Battery Service（`2A19` 仅 `read`，主程序按轮询策略读取）
3. `AB5E0001-5A21-4F05-BC7D-AF01F617B664` — ATVV v1.0 语音服务（`AB5E0002` write/writeNoResp、`AB5E0003` read/notify、`AB5E0004` read/write/notify）
4. `D343BFC0-5A21-4F05-BC7D-AF01F617B664` — Google TV Control 厂商服务（`D343BFC5` notify）
5. `0917FE11-5D37-816D-8000-00805F9B34FB` — 厂商扩展服务

## 4. 159 字节 HID Report Descriptor 与 21 键映射

### Report Descriptor 结构

| Report ID | 用途页 / 集合 | 声明长度 | 实测用途 |
| --- | --- | --- | --- |
| `1` | Consumer Control (`0x0C` / `0x01`) | 16-bit Consumer Usage + 8-bit Button（3B payload） | 19 颗正面按键正常上报（带 report ID 共 4B） |
| `2` | Keyboard (`0x01` / `0x06`) | 6 字节键盘数组 | **固件行为**：音量±发送 3B Consumer 载荷到此 ID，被 macOS 丢弃 |
| `3` | Mouse (`0x01` / `0x02`) | X/Y + 5 按键 | 未使用 / 忽略 |
| `4` | Vendor (`0xFF01` / `0x01`) | 80B Input / 1B Output | 忽略 |

### 完整 21 键 Consumer Usage 映射

| 按键 | Usage (hex) | Report ID | 实测 `REPORT` hex | macOS IOHID | Remote Buddy 枚举 |
| --- | --- | --- | --- | --- | --- |
| Power（电源） | `0x0030` | 1 | `01 30 00 00` | 正常 | `.power` |
| Input（信源） | `0x01BB` | 1 | `01 BB 01 00` | 正常 | `.input` |
| Bookmark（书签） | `0x022A` | 1 | `01 2A 02 00` | 正常 | `.bookmark` |
| Settings（设置） | `0x0096` | 1 | `01 96 00 00` | 正常 | `.settings` |
| OK（确认） | `0x0041` | 1 | `01 41 00 00` | 正常 | `.ok` |
| Up（上） | `0x0042` | 1 | `01 42 00 00` | 正常 | `.up` |
| Down（下） | `0x0043` | 1 | `01 43 00 00` | 正常 | `.down` |
| Left（左） | `0x0044` | 1 | `01 44 00 00` | 正常 | `.left` |
| Right（右） | `0x0045` | 1 | `01 45 00 00` | 正常 | `.right` |
| Back（返回） | `0x0224` | 1 | `01 24 02 00` | 正常 | `.back` |
| Home（主页） | `0x0223` | 1 | `01 23 02 00` | 正常 | `.home` |
| TV | `0x008D` | 1 | `01 8D 00 00` | 正常 | `.tv` |
| Volume+（音量加） | `0x0080` | **2（错长）** | `80 00 00`（3B，无 ID） | **被丢弃** | `.volumeUp` |
| Volume−（音量减） | `0x0081` | **2（错长）** | `81 00 00`（3B，无 ID） | **被丢弃** | `.volumeDown` |
| Mute（静音） | `0x00E2` | 1 | `01 E2 00 00` | 正常 | `.mute` |
| Channel+（频道加） | `0x009C` | 1 | `01 9C 00 00` | 正常 | `.channelUp` |
| Channel−（频道减） | `0x009D` | 1 | `01 9D 00 00` | 正常 | `.channelDown` |
| YouTube | `0x0077` | 1 | `01 77 00 00` | 正常 | `.youtube` |
| Netflix | `0x0078` | 1 | `01 78 00 00` | 正常 | `.netflix` |
| Prime Video | `0x0079` | 1 | `01 79 00 00` | 正常 | `.primeVideo` |
| Google Play | `0x007A` | 1 | `01 7A 00 00` | 正常 | `.googlePlay` |

## 5. macOS 音量±键接入机制（厂商 GATT `D343BFC5` + 可选 `BTLEServer` 日志兜底）

### 原因
固件 `1836_HRM2302_230728X` 将音量±键作为 **3 字节 Consumer payload**（`80 00 00` / `81 00 00`，松开为 `00 00 00`）发送到 **`Report ID 2`**。由于 HID 描述符把 `Report ID 2` 声明为 6 字节 Keyboard 报告，macOS `BTLEServer` 在送达 `IOHIDDevice` 前将其丢弃，应用层仅靠 IOHID 无法收到音量±键。

实测 `B21`（V1）同时通过公开 CoreBluetooth 厂商 GATT 服务 `D343BFC0` / `D343BFC5` 原生上报 `volume_up`、`volume_down`、`mute` 与 `input`，因此 **V1 无需安装 `.mobileconfig` 即可正常接收音量±键**；但 `B21` 的 `mute` 存在双通道镜像行为——按下时同时发 `D343BFC5` GATT 与 `IOHID Report ID 1`（`01 E2 00 00`），而有时仅通过 GATT 发送松开。

### 接入与兜底策略
1. **默认路径（V1 实测可用）**：其余 19 颗按键通过 Remote Buddy HID Helper 独占打开；`volume_up`、`volume_down`、`mute`、`input` 通过 `D343BFC0` / `D343BFC5` 厂商 GATT 原生接收，无需安装 `.mobileconfig`。
2. **双通道松开清理**：在 `.googleTVG10` 上，当 `D343BFC5` GATT 收到按键松开时，会同步清除 `hidActiveUsages` 与 `GoogleTVG10HIDAdapter` 中同键的镜像按住状态，防止 `B21` 漏发 `IOHID` 静音松开包导致卡死或误触发长按。
3. **可选 `BTLEServer` 日志兜底（默认关闭）**：为兼容未来可能缺少 `D343BFC5` 的其他 G10 批次，启用并安装 `.mobileconfig` 后，`BTLEServerReportLog.Attributor` 仅对已配置的 Google TV G10 外设放行 `Report ID 2` 的 3 字节精确载荷（`80 00 00`、`81 00 00`、`00 00 00`），并执行 100 ms `bluetoothd` 派发关联、描述符校验与多外设污点检查。
4. **严格隔离防双触发**：`BTLEServerReportLog.Attributor` 与 `GoogleTVG10Protocol` 双重过滤掉 G10 的 `Report ID 1` 日志，确保原生 IOHID 按键绝不重复触发。
5. **独立按键状态跟踪**：`GoogleTVG10HIDAdapter` 复用按 `reportID` 隔离的 `T1ReportUsageState`，`Report ID 2` 音量键释放不会误清 `Report ID 1` 的按住状态。

## 6. ATVV v1.0 语音协议行为

- **能力协商**：主机发送 `0A 01 00 00 03 03`，设备应答 `0B 01 00 01 03 00 14 00 00`
  - `version = 1.0` (`0x0100`)
  - `codecs = 0x01`（8 kHz IMA-ADPCM）
  - `interaction = 0x03`（按住说话）
  - `frame_size = 20` 字节（`raw_adpcm` 无帧头）
- **实测三种交互（#624）**：
  - 短按（tap）：设备上报 `04 03 01 01` → 12 包 20B 音频 → 松开立刻发 `00 02`（`AUDIO_STOP`）
  - 按住（hold）：设备上报 `04 03 02 02` → 连续 20B 音频 → 松开发 `00 02`
  - 主机主动开麦（host open）：主机下发 `0C 00` → 22 ms 内收到 `04 00 01 00` → 持续 20B 音频 → 主机下发 `0D 00` 停止
- **运行时策略**：Remote Buddy 将 Google TV G10 接入原生 ATVV v1.0 **按住说话（Hold-to-Talk）** 与 **智能切换（Smart Toggle）**（与 G9N9N / GY3LE 一致），并支持 `0C 01` Capture 模式回退。

### macOS 真机实测限制（#624 后续）

- **无 `AUDIO_SYNC (0x0A)` 导致直流漂移**：该固件推流期间不发 `AUDIO_SYNC`，未去直流时会漂移顶死到 `-32768`（`tail_rms=32768`）。已在 `BluetoothRemoteBridge.VoiceSession.swift`（`7d6a5630`）中为 `.googleTVG10` 启用一阶 `removeDC` 直流阻断滤波消除饱和。
- **`15 ms` 连接间隔下仅约 2/3 速率**：macOS `bluetoothd` 协商参数为 `interval = 15.00 ms, CELength = 4`，`B21` 在实测的 527 个连接事件中有 526 个严格仅发 2 包 × 20 B（整体约 `132–134 包/秒` / `2,640–2,680 B/s`，而 8 kHz 4-bit ADPCM 需 `200 包/秒` / `4,000 B/s`）。离线拼接 WAV 音高正常、可清晰识别；但实时喂给虚拟麦克风时每 15 ms 仅收约 10 ms 音频，会出现周期性约 5 ms 静音欠载（~67 Hz 断续），导致豆包等实时语音输入识别异常。
- **不支持软件切 16 kHz**：实测发送仅声明 16 kHz 的 `GET_CAPS`（`0A 01 00 00 02 03` 与 `0A 01 00 00 02 01`）仍固定回复 `codecs=0x01`（8 kHz），随后发送 `MIC_OPEN`（`0C 00`）会被 `0C FF 02` 拒绝（`audio_packets=0`）。
- **选购结论**：`V1` 批次（`0957:0006` / `B21` / `1836_HRM2302_230728X`）**不推荐用于 macOS 语音输入**，已移除原购买链接。
