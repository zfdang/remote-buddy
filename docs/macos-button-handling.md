# macOS 遥控器按键捕获、独占访问与统一处理全流程

本文档是 **Remote Buddy（macOS 版）** 关于「如何监听蓝牙遥控器、如何独占/捕获按键、以及如何处理和注入目标动作」的统一架构与排障说明。

- 关于 macOS 操作系统本身的 7 层事件管线、`.cghidEventTap` 与 `.cgSessionEventTap` 机制及第三方程序监听位置，请参阅 [macOS 按键事件全链路流转与 Hook / 注入点梳理](macos-key-event-pipeline.md)。
- 关于固定自签名证书、`.pkg` 安装包与本地调试签名，请参阅 [构建与固定签名证书](build-and-signing.md)。
- 本文已合并原独占访问设计稿，作为 macOS 按键链路的单一权威文档。

---

## 1. 全链路总览与三条捕获通道

Remote Buddy 在 macOS 上通过 **三条相互补充的输入捕获通道** 接收遥控器按键，全部统一汇聚到 `HIDRemoteMonitor` 做去重、手势识别、应用作用域判断与动作注入；语音键与音频流则通过同一 BLE 连接上的 **ATVV 语音通道** 单独处理。

```mermaid
flowchart TB
    A["蓝牙遥控器物理按键"] --> B{"信号捕获通道"}
    B -->|"通道一：主路径 (.iohid)"| B1["IOKit HID 只读发现<br/>(HIDRemoteMonitor)"]
    B -->|"通道二：短包兜底 (.btleServerLog)"| B2["BTLEServer 日志恢复<br/>(BTLEServerReportLogSource)"]
    B -->|"通道三：Google 厂商键 (.gatt)"| B3["CoreBluetooth GATT 通知<br/>(D343BFC5)"]
    B -->|"语音键 / 音频流"| V["ATVV 控制 AB5E0004<br/>& 音频 AB5E0003<br/>(语音会话逻辑)"]

    B1 --> H["Remote Buddy HID Helper<br/>(root LaunchDaemon, 双向签名校验 XPC)"]
    H -->|"seize 成功"| C1["mode=seized (独占)<br/>macOS 收不到原始 HID 按键"]
    H -->|"seize 失败回退 / 策略非独占"| C2["mode=monitored (监控模式)<br/>macOS 也可能响应按键"]

    C1 --> D["统一解码为 RemoteButton + 按下/松开边沿<br/>(HIDRemoteMonitor.process)"]
    C2 --> D
    B2 -->|"100 ms 归属 + 150 ms 去重"| D
    B3 -->|"零系统副作用"| D

    C1 -->|"G10S Report 4 (鼠标帧)"| M["AirMouseEventForwarder<br/>(CGEvent + syntheticEventMarker)"]

    D --> E{"前置分流"}
    E -->|"App 切换器激活"| E1["HIDAppSwitcherCoordinator<br/>接管导航/确认/取消"]
    E -->|"mode=monitored 且满足<br/>shouldUseNativePassthrough"| E2["原生直通 (Native Passthrough)<br/>不拦截、不注入，交 macOS 原生处理"]
    E -->|"动作配置为 DirectPassthrough"| E3["直接透传 (Direct Passthrough)<br/>先拦截原生键，再由 App 发 KeyDown/Repeat/KeyUp"]
    E -->|"常规映射路径"| E4["非独占设备先 arm 事后抑制<br/>(KeyboardEventSuppressor)"]

    E4 --> F{"是否配置双击或长按？"}
    F -->|"否 (即时路径 path=raw)"| F1["立即触发 singleClick + 可选长按连发"]
    F -->|"是 (手势状态机 path=recognizer)"| F2["RemoteButtonGestureRecognizer<br/>等待 300 ms 双击 / 550 ms 长按判定"]

    F1 --> G["解析全局/应用级映射并执行<br/>(KeyboardInjector / 内部动作)"]
    F2 --> G
```

### 三条捕获通道定位与边界总表

| 通道 | 捕获层与机制 | 适用遥控器 / 按键 | 会触发 macOS 原生按键吗？ | 权限 / 前提条件 | 核心源码入口 |
| :--- | :--- | :--- | :---: | :--- | :--- |
| **一、系统 HID + 特权助手（`.iohid`）** | `IOHIDManager` 只读发现 → `Remote Buddy HID Helper` 经 `IOHIDDeviceOpen` 读取/独占 | G9N9N、GY3LE、小米 RC001/RC003、G10S Pro BT、T1 及用户显式绑定的兼容 BLE 遥控器 | `seized`：**不会**<br>`monitored`：**可能** | `.pkg` 安装 Helper + 给 Helper 授「输入监控」；G10S 独占另需主程序「辅助功能」 | [RemoteHIDHelperClient.swift](../Sources/RemoteBuddy/Devices/RemoteHIDHelperClient.swift)<br>[main.swift](../Sources/RemoteBuddyHIDHelper/main.swift)<br>[HIDRemoteMonitor.DeviceMatching.swift](../Sources/RemoteBuddy/Devices/HIDRemoteMonitor.DeviceMatching.swift) |
| **二、`BTLEServer` 蓝牙日志恢复（`.btleServerLog`）** | `/usr/bin/log stream` 捕获 macOS `BTLEServer` 丢弃前打印的短包载荷 | 部分在进入 IOHID 前就被丢弃的 Chromecast G9N9N 短包及 ZTKA-IR57 紧凑短包 | **不会**（从未进入 IOHID） | **默认关闭**；需用户手动安装 `com.apple.bluetooth` 日志描述文件并开启开关 | [BTLEServerReportLog.swift](../Sources/RemoteBuddy/Devices/BTLEServerReportLog.swift) |
| **三、Google 厂商 BLE GATT（`.gatt`）** | CoreBluetooth 订阅厂商服务 `D343BFC0` / 特征 `D343BFC5` 的 3 字节通知 | 曾在电视上配置过 CEC/IR 的 G9N9N / Google TV G10（`0957:0006`）电视控制键（音量±、静音、电源、信源） | **不会**（不走 HID 键盘栈） | 主程序蓝牙权限与已建立的 BLE 连接 | [G9N9NProtocol.swift](../Sources/RemoteBuddy/Remotes/Google/G9N9NProtocol.swift)<br>[BridgeAppModel.BluetoothVoice.swift](../Sources/RemoteBuddy/Devices/BridgeAppModel.BluetoothVoice.swift) |

---

## 2. 通道一：系统 HID 与特权助手（`Remote Buddy HID Helper`，`.iohid`）

### 2.1 为什么必须引入独立的 root Helper？

对非键盘类接口（如 G9N9N 的 `0C/01` 媒体控制接口），普通用户进程只要有「输入监控」权限就能直接独占。但对 macOS `IOHIDFamily` 判定为**键盘或复合外设（主用途 `01/06`）**的接口，内核在 `IOHIDDeviceOpen(..., kIOHIDOptionsTypeSeizeDevice)` 时会**同时检查**：
1. 进程具备 **root 权限**（或第三方无法获取的 Apple 私有 entitlement）；
2. 进程已获得 TCC **「输入监控」授权**（root 也不能绕过 TCC）。

参考 Apple 开源代码：[键盘判定](https://github.com/apple-oss-distributions/IOHIDFamily/blob/main/IOHIDFamily/IOHIDLibUserClient.cpp#L484-L487) 与 [独占权限检查](https://github.com/apple-oss-distributions/IOHIDFamily/blob/main/IOHIDFamily/IOHIDLibUserClient.cpp#L700-L724)。

在 [小米 RC003 #574](https://github.com/zfdang/remote-buddy/issues/574) 中，普通进程监控模式下系统与应用各调一次音量；[#577](https://github.com/zfdang/remote-buddy/pull/577) 虽通过原生直通解决了默认音量键的双倍调节，但改键或设为「不执行」时系统仍可能响应原键。

**macOS 15.8.4 实机验证结果**：

| 实验条件 | `IOHIDDeviceOpen(Seize)` 结果 | 结论 |
| :--- | :--- | :--- |
| RC003（`2717:32B8`），普通用户进程（#574 日志） | `-536870207`（`0xe00002c1` `kIOReturnNotPrivileged`） | 权限不足被内核拒绝（待设备在线时补测 helper 实机效果） |
| G10S Pro BT（`620A:0407`，`01/06`，`is_keyboard=true, is_pointing=true`），`uid=501` + 已授输入监控 | `-536870207`（`0xe00002c1` `kIOReturnNotPrivileged`） | 符合 Apple 对键盘类接口的特权检查 |
| 同一 G10S，临时 `uid=0` 进程但**未授输入监控** | `-536870174`（`0xe00002e2` `kIOReturnNotPermitted`） | root 无法绕过 TCC 输入监控授权 |
| 通过 `.pkg` 安装固定自签名（`68D4550C...`）的 `Remote Buddy HID Helper.app`（`/Library/LaunchDaemons`），手动加入「输入监控」并重启后，普通用户主程序经双向签名校验 XPC 独占 G10S | **`0`（`kIOReturnSuccess`）**，音量/静音/方向键系统完全无响应 | **无需 Apple Developer ID，单一 root helper 路径端到端成立** |
| 固定自签名 `.pkg` 从 `26.12.29 (1253)` 覆盖升级到 `99.0.1 (99.0.1)` | 未触碰系统设置，`listen_access` 仍为 `granted(0)`，无 `sudo` XPC 独占直接返回 `0` | **同一固定自签名证书下 `.pkg` 升级不掉权限** |

> **为什么使用 `.pkg` + `/Library/LaunchDaemons` 而不是 `SMAppService.daemon`？**
> `SMAppService.daemon` 对第三方签名与 BTM（Background Task Management）校验更严格，与当前无 Apple Developer ID 的固定自签名分发不兼容；借鉴 Karabiner-Elements 的方案，通过 `.pkg` 安装至 `/Library/Application Support/RemoteBuddy/` 并由 `/Library/LaunchDaemons/` 的 `MachServices` 按需拉起，实测升级后权限稳定保留。

### 2.2 单一路径、进程分工与四层安全边界

- **单一打开路径**：主程序 `HIDRemoteMonitor` 不再直接调用 `IOHIDDeviceOpen`，仅保留只读 `IOHIDManager` 做热插拔发现与元数据读取；所有 HID 接口的打开、读取和释放统一经由 `Remote Buddy HID Helper.app`（`com.zfdang.remote-buddy.hid-helper`，`root:wheel`）。
- **按需运行**：Helper 由 `/Library/LaunchDaemons/com.zfdang.remote-buddy.hid-helper.plist` 通过 `MachServices` 按需拉起；客户端在无活动会话、无待处理请求且无权限操作时于 **3 分钟（180 秒）后主动断开 XPC**，Helper 在最后一个客户端断开 **5 秒后自动退出**。
- **职责拆分**：
  - **主程序**（普通用户权限）：设备选择、协议解析、手势与按键映射、`CGEvent` 飞鼠转发、UI 状态展示。
  - **HID Helper**（极简 root 守护进程）：仅打开、读取并转发允许范围内的遥控器原始 HID 报文，以及释放接口。
- **四层安全边界**：
  1. **双向固定证书指纹校验**：客户端与服务端均通过 `NSXPCConnection.setCodeSigningRequirement` 绑定项目固定发布证书叶指纹（`identifier "..." and certificate leaf = H"<sha1>"`）。
  2. **活跃控制台用户校验**：Helper 通过 `SCDynamicStore` 通知缓存并监听当前图形会话用户（`SCDynamicStoreCopyConsoleUser`），不仅在接收连接与打开接口时校验客户端 `effectiveUserIdentifier`，也在转发报告前和后台看门狗中独立检测会话切换；一旦切换用户，立即释放旧用户的所有独占接口，防止后台用户抢占前台遥控器。
  3. **设备范围筛选**：静态列表按 VID/PID 允许 G10S/T1（`620A:0407`）、小米 RC001/RC003（`2717:32B8`）、G9N9N（`18D1:9450`）、GY3LE（`18D1:9451`）；同时放行主程序通过 `compatibleHIDBinding` 显式授权且非零 VID/PID、传输类型为 `Bluetooth Low Energy` 的自定义绑定设备。硬拦截 `0x0000`、`0x05AC`、`0x004C` 及 `SPI` / `FIFO` / `AID`（排除常见 Apple 内置键盘与触控板，但同 VID/PID 的多台外设仍需配合主程序指纹归属）。
  4. **最小能力、协议握手与防卡死看门狗**：禁止命令执行、快捷键注入和通用 HID 写入；仅在内存中传递实时报告，不保存按键历史。协议校验 `protocolVersion = 6`——**每条新 XPC 连接在首次 `openInterface` 前必须完成版本握手**；关键 XPC 请求均带超时（`ping` / `restart` 3 s，`openInterface` 4 s，`requestAccess` 5 s），超时后主动失效该代连接并清理 pending 状态；主程序主线程每 2 s 发送一次 `heartbeat`，Helper 独立看门狗队列发现超过 6 s 无心跳即强制释放该客户端的所有独占接口；设备归属表拒绝其他存活客户端抢占（返回 `owned_by_other_session`）；`SequenceTracker` 发现序号缺口时立即释放接口并复位状态以防卡键。

### 2.3 各型号接入策略与 G10S 飞鼠转发

设备策略定义在 `RemoteDescriptor`（经 `RemoteCatalog.allowsHIDSeizure(for:)` 查询）与 `HIDRemoteMonitor.shouldAttemptSeizure(for:outputReady:)` 中：

| 遥控器系列 | `VID:PID` | 默认打开策略 | 说明 |
| :--- | :--- | :--- | :--- |
| **Chromecast G9N9N / Streamer GY3LE** | `18D1:9450` / `18D1:9451` | 经 Helper 独占，失败回退 Helper 监控 | 纯遥控器，无需向系统保留键盘或鼠标通道 |
| **小米 RC001 / RC003** | `2717:32B8` | 经 Helper 独占，失败回退 Helper 监控 | 独占成功后可彻底拦截改键或「不执行」的系统音量副作用 |
| **G10S Pro BT** | `620A:0407` | **输出就绪时经 Helper 独占**，否则监控 | 独占前同时检查主程序「辅助功能」与 `PostEvent` 注入权限（参考 Karabiner `device_grabber.hpp`），运行期失权立即释放；独占期间由主程序转发飞鼠（Report 4） |
| **T1 遥控器** | `620A:0407` | 暂固定经 Helper 监控 | 背面带全尺寸 QWERTY 键盘与飞鼠，待正面/背面/修饰键/飞鼠全部验收后再开放独占 |
| **兼容克隆型号（`compatibleHIDBinding`）** | 用户绑定 BLE ID | 经 Helper 接入 | 仅放行主程序显式传入且传输类型为 `Bluetooth Low Energy` 的已绑定 VID/PID |

**G10S 的 OK 键与飞鼠处理**（独占成功后不因飞鼠开关重新打开设备）：

实测切换 F 键时未观察到独立开关报文，由硬件决定 OK 发送键盘回车还是鼠标左键，因此不能用「长时间未移动」推断飞鼠已关闭（否则静止瞄准后首次点击会丢失或误发回车）。

| 观测到的报文 | 独占时的处理 |
| :--- | :--- |
| `01 00 00 28 00 00 00 00 00` | 普通 OK 键，走现有映射与手势管线 |
| `04 00 03 02 00` | `G10SProBTProtocol.decodeMouseReport` 解析有符号相对位移，写入 `.mouseEventDeltaX` / `.mouseEventDeltaY` 后经 `CGEvent` 转发移动 |
| `04 01 00 00 00` | 左键按下时按系统双击间隔与 5 pt 距离维护 `.mouseEventClickState`（支持双击/三击），按住移动按 `leftMouseDragged` 处理 |
| `04 00 00 00 00` | 仅在上一帧左键按下时发送松开；断连、复位或停止时由 `airMouseForwarder.releaseAllButtons()` 兜底补发 |

`AirMouseEventForwarder`（[AirMouseEventForwarder.swift](../Sources/RemoteBuddy/Devices/AirMouseEventForwarder.swift)）发送的 `CGEvent` 均打上 `syntheticEventMarker`，防止自身事件被再次拦截；缓存显示器边界与 `CGEventSource` 避免逐帧枚举，并在快速连续帧间维护光标起点一致性；断连或释放时即便左键未按下也完整重置点击计数与位置，防止跨会话误判双击。监控模式下绝不重复转发。

### 2.4 探测提升、独占失败回退与断连自愈

1. **探测提升**：发现阶段先经 Helper 以 `exclusive: false` 打开。`promoteProbedDeviceOutcome` 提升为活跃设备时，若允许独占且输出就绪则保留探测会话并在后台异步请求独占，暂存首次按下（及切换期间观察到的松开边沿），待新会话正式生效后再重放，避免丢键或卡键；若保持监控模式，则调用 `helperClient.updateSessionHandlers(...)` 同步重新绑定指向 `activeHelperEntryID` 的报文与断连回调。
2. **独占失败自动回退与多接口候选选择**：`activateDevice` 请求独占时，若返回 `kIOReturnExclusiveAccess`、`kIOReturnBusy` 或 `kIOReturnNotPrivileged`（且 `helper_message` 不是 `device_not_in_allowlist`、`inactive_console_user` 或 `owned_by_other_session`），自动经 Helper 回退尝试一次 `exclusive: false` 共享监控，保留 #577 的监控模式保护并在「遥控器连接」展示黄色警告三角；若当前接口最终打开失败，则记入 `failedActivationEntryIDs` 并继续尝试同一设备的其他匹配候选接口。返回 `kIOReturnNotPermitted` 则提示为 Helper 授权「输入监控」。
3. **常见 `IOReturn` 返回值排查**：

| 系统返回值 | 含义与建议检查 |
| :--- | :--- |
| `kIOReturnNotPermitted`（`0xe00002e2`） | Helper 未在「系统设置 → 隐私与安全性 → 输入监控」中获批或授权后尚未重启生效；到「权限与麦克风」刷新并重启 Helper。 |
| `kIOReturnNotPrivileged`（`0xe00002c1`） | 独占权限被拒（正常经过 root Helper 不应出现；若发生会回退监控模式并记录 `helper_message` 与 `daemon_access`）。 |
| `kIOReturnExclusiveAccess` / `kIOReturnBusy` | 设备忙或已被其他工具独占（如 Karabiner-Elements）。回退至监控模式，可暂停对方对该遥控器的接管后重连。 |
| 其他错误 | 核对日志中的 `helper_message`、`daemon_access` 与原始 `result` 错误码。 |

4. **断连与升级自愈**：
   - 主程序崩溃或退出时，Helper 通过 XPC `interruptionHandler` / `invalidationHandler` 立即释放独占，并在无活跃连接 5 秒后自动退出。
   - `.pkg` 覆盖升级或 Helper 重启导致主程序收到 `xpc_interrupted` 时，`HIDRemoteMonitor.handleActiveHelperDisconnect()` 会标记 `onMonitoringInterrupted?()`，并按 `[500, 1000, 1500, 2000, 3000, 5000] ms` 退避重枚举 `IOHIDManagerCopyDevices` 重新绑定已连接遥控器；同时 `BridgeAppModel.refreshHIDHelperStatus` 在检测到 Helper 从未就绪转为就绪时调用 `applyHIDSettings(forceRestartMonitors: true)` 强制重建监听，避免重启 App。

### 2.5 部署、升级、授权体验与本地开发

- **部署与升级**：Sparkle 分发组合 `.pkg`，同步更新主程序、虚拟麦克风驱动和 Helper。`scripts/hid-helper-package/postinstall` 仅在根卷（`/`）操作系统服务，依次执行 bundle 完整性校验、清理 `com.apple.quarantine`、`chown root:wheel` 以及带重试的 `launchctl bootstrap`；卸载脚本一并 `bootout` 并清理 plist 与 Helper bundle。若 `protocolVersion` 不匹配，UI 会显式提示重装。
- **授权与老用户升级引导**：「设置 → 权限与麦克风」展示 Helper 状态卡片与拖拽授权浮窗（自动轮询带 6 秒重启冷却，避免触发 `launchd` 限流；手动刷新支持立即重启检测）。老用户升级后若已有配置好的遥控器且 Helper 尚未授权或未安装，应用启动时会主动提示并直达权限页。
- **本地开发调试**：普通 `scripts/build-app.sh` 为 ad-hoc 签名，无法通过固定证书 XPC 校验；真机调试 HID 按键请使用 `python3 scripts/build-local-signed.py --with-hid-helper`（详见 [build-and-signing.md](build-and-signing.md)）。

---

## 3. 通道二：`BTLEServer` 蓝牙日志恢复（`.btleServerLog`）

### 3.1 为什么 HID Helper 独占无法替代它？

部分 Chromecast G9N9N 硬件/固件批次发送的 BLE HID 报文长度**短于其 HID 描述符声明**，例如：
- `0x011B` 批次发送 2 字节 Report 2（描述符要求 3 字节）；
- 固件 `26.7` 发送 1 字节 Report 1（描述符要求 2 字节）；
- 部分 ZTKA-IR57 紧凑短包。

**关键边界**：macOS 系统进程 `BTLEServer` 在把报告交给 **IOHID 层之前**，就会校验长度并直接丢弃这些短包，仅在统一日志中打印 `Updated input report for ID #...`。`Remote Buddy HID Helper` 位于 IOHID 层，因此**同样收不到被 `BTLEServer` 提前丢弃的报文**；这部分按键仍然只能依赖蓝牙日志恢复通道。

### 3.2 工作机制、隐私归属与去重

实现位于 [BTLEServerReportLog.swift](../Sources/RemoteBuddy/Devices/BTLEServerReportLog.swift)：

1. **严格 opt-in**：默认关闭。仅在用户手动安装 `com.apple.bluetooth` 日志描述文件并显式开启开关后，才启动 `/usr/bin/log stream` 过滤 `subsystem == "com.apple.bluetooth"` 下的 `BTLEServer` 报告行与 `bluetoothd` 的 GATT 派发行。
2. **100 ms 归属关联与污染检查**：因为 `BTLEServer` 日志行本身不包含外设 UUID，`BTLEServerReportLog.Attributor` 利用 `bluetoothd` 派发日志与 `BTLEServer` 报告行之间不超过 **100 ms**（`attributionWindow = 0.1`）的时间窗口，配合 G9N9N/ZTKA-IR57 短包形态校验（`isValidG9N9NShortReport`）与多外设污染检查（taint check），严格归属到已配置的 G9N9N 外设。
3. **跨来源去重与纯蓝牙兜底**：
   - 若设备同时有 `.iohid` 与 `.btleServerLog` 上报，会在 **150 ms** 窗口内通过 `isDuplicateGoogleReport` 去重。
   - 若某台设备在 macOS 上完全没有暴露 `IOHIDDevice`，经 `handleBluetoothOnlyBTLEServerLogReport` 直接注入统一管线。
   - 该通道的按键从未进入 IOHID，不会触发 macOS 原生行为，也无需 `KeyboardEventSuppressor`。
4. **脱敏检测**：若检测到系统日志载荷被 `<private>` 脱敏（例如描述文件被移除或失效），应用会暂停恢复并提示用户重新检查描述文件状态。

---

## 4. 通道三：Google 厂商 BLE GATT 通道（`.gatt` 与 ATVV 语音）

### 4.1 电视控制键的厂商通知

当 Chromecast G9N9N 遥控器此前在电视上配置过 CEC/IR 控制时，部分电视控制键不再通过标准 HID（`0x1812`）上报，而是通过 Google 私有 BLE GATT 通知上报（[G9N9NProtocol.swift](../Sources/RemoteBuddy/Remotes/Google/G9N9NProtocol.swift)）：

- **Service UUID**：`D343BFC0-5A21-4F05-BC7D-AF01F617B664`
- **Notify Characteristic UUID**：`D343BFC5-5A21-4F05-BC7D-AF01F617B664`
- **帧格式**（`parseVendorTVKeyNotification`）：固定 **3 字节** `[state, 0x00, androidKeyCode]`，其中 `state` 为 `0x00`（按下）或 `0x01`（松开）。

| `androidKeyCode` | 映射到的 `RemoteButton` |
| :---: | :--- |
| `0x18` | `.volumeUp`（音量加） |
| `0x19` | `.volumeDown`（音量减） |
| `0x1A` | `.power`（电源） |
| `0xA4` | `.mute`（静音） |
| `0xB2` | `.input`（信源） |

### 4.2 路由方式与零系统副作用

- CoreBluetooth 收到通知后回调 [BridgeAppModel.BluetoothVoice.swift](../Sources/RemoteBuddy/Devices/BridgeAppModel.BluetoothVoice.swift)，优先路由到该设备已绑定的 `hidMonitors` 或 `btleLogMonitors`，若两者均不存在则按需创建独立的 `vendorGATTMonitors`，再调用 `handleVendorGATTButtonEvent(_:isDown:model:)` 汇入统一管线。
- `.gatt` 路径**完全不经过 macOS HID 键盘栈**，因此不会触发系统默认动作，也不受 HID 独占状态影响，也无需启用 `KeyboardEventSuppressor`。
- 在 [A0、固件 26.2 的逐键实测](g9n9n-hardware-debugging.md#普通按键) 中，14 个普通按键均通过系统 HID 上报；支持解析厂商 GATT 通知不代表每台设备都会使用它。

### 4.3 与 ATVV 语音通道的边界

同一条 BLE 连接上的 ATVV 控制特征（`AB5E0004`）和音频特征（`AB5E0003`）专门承载语音键按下/松手通知与压缩音频流（按住说话 / 智能点按），由语音会话模块单独管理，不进入普通按键映射表。其他型号可能采用不同触发方式，例如 G10S Pro BT 亦可通过 HID 搜索键回调请求开麦。

---

## 5. 统一按键决策、两种「直通」与手势防卡键

三条捕获通道的按键最终都在 `HIDRemoteMonitor.process(usages:)`（[HIDRemoteMonitor.ReportParsingAndUsage.swift](../Sources/RemoteBuddy/Devices/HIDRemoteMonitor.ReportParsingAndUsage.swift)）中汇合。内部将活跃按键按来源分离保存在 `hidActiveUsages`、`btleLogActiveUsages` 与 `gattActiveUsages` 中并合并计算按下/松开边沿（`HID EDGE pressed=... released=...`），同时记录每个按键的来源供详情弹窗展示。

### 5.1 捕获前台应用作用域
- 若按键正处于手势追踪中（例如等待双击第二击），复用已捕获的 `capturedApplicationScopes[button]`；否则读取当前前台应用 Bundle ID。
- 后续动作执行与长按连发均会校验前台应用是否已切换（`allowsDeliveryInCurrentFrontmostApplication` / `allowsRepeatInCurrentFrontmostApplication`），防止跨应用误触发。

### 5.2 原生直通（Native Passthrough）vs 直接透传（Direct Passthrough）

| 对比项 | 原生直通（`shouldUseNativePassthrough`） | 直接透传（`ButtonAction.directPassthrough`） |
| :--- | :--- | :--- |
| **定位** | 仅用于 `mode=monitored` 的**底层放行优化** | 用户可在映射页为方向键 + OK 主动选择的**动作类型** |
| **如何工作** | **不抑制原生事件，也不注入新事件**，完全交由 macOS 原生处理 | **先拦截原生键**（独占直接隔绝，监控模式先 arm 抑制），再由 App 发送 `KeyDown` + 定时器连发 + `KeyUp` |
| **手势支持** | 单击保持默认、未设双击、长按保持持续连发，并通过应用覆盖检查 | 强制锁定仅单击，绕过手势识别以获得零延迟按住体验（如快进、游戏、PPT） |
| **适用按键** | 左、右、音量加、音量减（音量键仅检查当前前台应用覆盖，解决 #577 监控模式双倍音量） | `RemoteButton.directPassthroughButtons`（`up`、`down`、`left`、`right`、`ok`） |

### 5.3 安全门控（`mappingDeliveryIsSafe`）
- 定义：`activeDeviceIsSeized || nativeSuppressionAvailable()`（`.gatt` 与 `.btleServerLog` 等不产生原生键的通道除外）。
- 当设备处于 `mode=monitored` 且 `KeyboardEventSuppressor` 未就绪或被系统超时禁用时，暂停动作注入（`pauseForUnavailableNativeFilter`），避免「既没拦住原生键、又叠加注入映射动作」导致双重触发。

### 5.4 手势识别、长按连发与防卡键兜底

核心常量定义在 `HIDRemoteTiming`（[HIDRemoteScheduler.swift](../Sources/RemoteBuddy/Devices/HIDRemoteScheduler.swift)）：

| 常量 | 数值 | 作用 |
| :--- | :---: | :--- |
| `doubleClickMilliseconds` | `300 ms` | 双击判定窗口 |
| `longPressMilliseconds` | `550 ms` | 长按判定阈值 |
| `repeatStartMilliseconds` | `350 ms` | 长按连发首次延迟 |
| `repeatIntervalMilliseconds` | `100 ms`（`deleteBackward` 为 `50 ms`） | 连发间隔 |
| `stableReleaseMilliseconds` | `600 ms` | 不可连发按键的去抖释放窗口 |
| `missingReleaseTimeoutMilliseconds` | `8,000 ms` | 丢松手包时的超时自动释放 |
| `maximumContinuousHoldMilliseconds` | `60,000 ms`（`deleteBackward` 为 `15,000 ms`） | 连续按住的硬上限熔断（`hard_ceiling`） |

- **即时路径（`path=raw`）**：未配置双击且未配置独立长按（或长按为 `repeatSingleClick`）时，按下立刻执行 `singleClick`，350 ms 后启动连发。
- **手势状态机路径（`path=recognizer`）**：配置了双击或独立长按时，进入 `RemoteButtonGestureRecognizer` 由定时器与松手边沿共同裁决 `singleClick` / `doubleClick` / `longPress`。
- **断连/失包兜底**：断连、停止或 8 秒未收到松手包时，取消所有定时器、清空手势状态，并对处于直通或原生直通的键盘键补发 `keyUp`（过滤 `.systemKey`），同时释放飞鼠左键。

---

## 6. 事后抑制（`KeyboardEventSuppressor`）与监控模式已知限制

**仅在 `mode=monitored`（例如 T1、未授辅助功能权限的 G10S、或独占被抢占回退时）生效**；独占成功时 macOS 根本收不到原始 HID 报文，不依赖事后抑制。

1. **挂载位置**：`.cgSessionEventTap`（`.headInsertEventTap`，`.defaultTap`），监听 `keyDown`、`keyUp` 及 `systemDefined`（rawValue `14`）。实现见 [KeyboardEventSuppressor.swift](../Sources/RemoteBuddy/Input/KeyboardEventSuppressor.swift)。
2. **匹配与放行**：
   - 先通过 `KeyboardInjector.isSyntheticEvent(event)`（校验 `syntheticEventMarker` / `orderedVoiceEventMarker`）放行自家合成事件，避免自拦截。
   - 非合成事件提取 `RemoteNativeEvent`（键码或 `SystemKeyEventDecoder` 解析的 `NSSystemDefined` subtype 8 `data1`），与 `arm` 写入的 `pendingEvents`（180 ms 有效期）及 `suppressedDowns` 匹配；命中则吞掉并记录 `HID FILTER suppressed`。
3. **监控模式已知限制（#574 / #577）**：
   - 普通键盘键在监控模式下可正常被 `.cgSessionEventTap` 吞掉，但部分系统音量键（`sys0` / `sys1`）在监控模式下可能仍被系统响应。
   - 符合第 5.2 节条件的默认音量键在监控模式下交由 macOS 原生直通（日志出现 `HID NATIVE PASSTHROUGH button=volume_up|volume_down`），避免重复调节；若用户改键或配置了独立手势，仍建议依赖 Helper 独占来彻底屏蔽系统原键。

---

## 7. 动作注入（`KeyboardInjector`）

不同 `ButtonAction` 最终由 [KeyboardInjector.swift](../Sources/RemoteBuddy/Input/KeyboardInjector.swift) 与 `KeyboardInjector.Events.swift` 投递给系统：

| 动作类别 | 核心实现 | 投递 Tap | 关键特征与注意点 |
| :--- | :--- | :--- | :--- |
| **无修饰单键**（Enter / Esc / 方向键等） | `KeyboardInjector.postKey` | `.cghidEventTap` | 使用 `.privateState` 事件源，发送前执行 `flushPendingReleaseIfNeeded()` 与 `clearPhantomHIDModifiersIfNeeded()` |
| **带修饰键的组合快捷键** | `ShortcutEventSequence.send` / 可选 `HIDCompatibleShortcutSession` | 默认 `.cgSessionEventTap`（HID 兼容模式走 `.cghidEventTap`） | 避免默认污染 `.hidSystemState`；HID 兼容模式用于需被 `.cghidEventTap` 上游监听的工具 |
| **系统音量 / 媒体键** | `KeyboardInjector.postSystemKey` | `.cghidEventTap` | 构造 `NSEvent.otherEvent(with: .systemDefined, subtype: 8, ...)` down + up 对并打上 `syntheticEventMarker` |
| **向上 / 向下滚动当前窗口** | `KeyboardInjector.postScrollWheel` | `.cghidEventTap` | 沿用原有滚动动作，按前后顺序选择前台应用首个可见的普通窗口，滚动位置为窗口中心。无法取得窗口时保留事件原有位置。 |
| **向上 / 向下滚动当前鼠标位置** | `KeyboardInjector.postScrollWheel` | `.cghidEventTap` | 保留鼠标位置，适合滚动侧栏。两种目标均使用 `units: .line`、`wheel1: ±3`，实际滚动距离可能受平滑滚动工具影响。 |
| **应用切换器（`⌘Tab`）** | `AppSwitcherSession` | `.cghidEventTap` | 跨按键周期保持 Command / Option 按下态，释放时排除自有修饰键防粘滞 |
| **语音快捷键 / 独立语音键** | `HeldVoiceShortcut` / `postVoiceKeyState` | `.cghidEventTap` | 使用 `orderedVoiceEventMarker`（`0x5849_4156`），按住与松开分离，退出后启动幽灵修饰键巡检 |
| **App 内部动作**（常用语面板等） | `onInternalAction` | 不注入系统事件 | 直接在 Remote Buddy 进程内处理 |

> **HUD 成功提示规则**：`ConfiguredButtonAction.showsActionSuccessFeedback` 对高频连续动作（滚动、方向键、音量键等）显式返回 `false`，日志会显示 `presentation=disabled_success` 且不弹 HUD。

---

## 8. 从「遥控器连接」查看按键来源与访问模式

在「遥控器连接」右侧的设备信息中，点击「按键接入方式」行末的 **查看按键详情**，可查看本次连接中每个键实际走过的来源（**查看期间按键仍会执行原有动作**）。详情仅在内存中保存并在断连后清空，语音键单独处理不列入普通按键表。

| 详情里看到的来源 | 含义 |
| :--- | :--- |
| 系统 HID | 经 `Remote Buddy HID Helper` 从 macOS IOHID 接口收到报文 |
| 蓝牙设备通知（GATT） | 经 Google 厂商 GATT 特征 `D343BFC5` 收到（不经 HID 栈） |
| 蓝牙日志恢复 | 经用户已启用的 `BTLEServer` 日志恢复通道收到 |
| 尚未检测到 | 本次连接尚未收到该键的可识别按下报告 |

| 系统 HID 的访问方式 | 对按键的影响 | 需要做什么 |
| :--- | :--- | :--- |
| **系统 HID（独占访问）** | Helper 已独占接管该接口，改键或「不执行」都不会漏给系统 | 通常无需处理 |
| **系统 HID（监控模式）+ 黄色信息图标** | 按策略未尝试独占（如 T1，或未授辅助功能权限的 G10S），macOS 也可能响应按键 | 点击图标了解影响；G10S 授予主程序「辅助功能」后会自动切到独占 |
| **系统 HID（监控模式）+ 黄色警告三角** | 独占请求失败并已回退到 Helper 侧共享监控（常见于设备被 Karabiner 等抢占） | 点击黄色三角查看原因，暂停冲突工具对该遥控器的接管后重连 |

---

## 9. macOS 与 Windows 按键处理架构对比

| 维度 | macOS（`remote-buddy`） | Windows（`remote-buddy-windows`） |
| :--- | :--- | :--- |
| **底层拦截机制** | 特权 `Remote Buddy HID Helper` 整接口独占（`seize`）+ 监控模式回退时用 `CGEventTap` 事后吞噬 | **WUDF 过滤驱动（`RemoteBuddyHidTap.dll`）**在报告进入输入栈前按字节拦截 |
| **拦截粒度** | 整 HID 接口级（G10S 独占后由主程序解析 Report 4 转发飞鼠） | 报告/按键级（驱动可只吞改键报告并放行飞鼠或未映射键） |
| **原生直通（`NativePassthrough`）** | 仅监控模式回退时启用，避免系统与 App 重复调音量 | 驱动层已精确吞/放行，不需要该分支 |
| **直接透传（`DirectPassthrough`）** | 方向键 + OK 截断后由 App 发 `KeyDown` + 定时器连发 + `KeyUp` | 与 macOS 对齐 |
| **系统音量键隔离** | 经 Helper 独占成功后完全隔离；监控模式回退时靠原生直通避免双倍调节 | 驱动层直接吞掉原始 HID 报告，无漏给系统的双倍调节 |

---

## 10. 诊断日志关键字速查

排查按键问题时，在会话日志（`~/Library/Logs/RemoteBuddy/`）中按以下关键字从上到下追踪即可定位具体阶段：

| 日志关键字 | 含义与排查要点 |
| :--- | :--- |
| `HID PERMISSIONS input=... accessibility=... post_event=...` | 确认三项主程序权限状态 |
| `HID HELPER transitioned_ready=true recovery=apply_settings` | Helper 从未就绪切到就绪，主程序强制重建监听 |
| `HID HELPER xpc_interrupted` / `reconnect_scheduled` / `reconnect_rebind` | Helper 断开（如 `.pkg` 升级重启）与自动退避重连过程 |
| `HID HELPER seize_fallback_to_monitored` | 独占失败并自动回退到 Helper 侧共享监控（附 `seize_error_code`、`helper_message`、`daemon_access`） |
| `HID HELPER sequence_gap` / `stale_report` | XPC 序号缺口（触发释放防卡键）或丢弃乱序/重复帧 |
| `HID CONNECTED mode=seized source=helper` / `mode=monitored source=helper` | 确认最终接入模式、设备 VID/PID 与描述符信息 |
| `HID REPORT raw ...` / `HID REPORT accepted ...` | 确认原始报文是否到达主程序及解码结果 |
| `HID GATT button=... down=...` | Google 厂商 GATT 电视控制键通知已进入管线 |
| `HID BTLE_LOG report_unrouted ...` | `BTLEServer` 恢复报文未能唯一归属（检查是否未绑定或多设备同时按键） |
| `HID EDGE pressed=... released=...` | 确认按下与松开边沿配对（排查粘滞或丢松手包） |
| `HID FILTER arm events=...` / `HID FILTER suppressed event=...` | 仅监控模式出现；确认 `.cgSessionEventTap` 是否吞掉原生键 |
| `HID NATIVE PASSTHROUGH button=...` | 按键走了监控模式原生直通，由 macOS 自行处理 |
| `HID DIRECT PASSTHROUGH press/release ...` | 按键走了用户配置的直接透传路径 |
| `HID GESTURE button=... trigger=... path=raw\|recognizer` | 确认触发的是单击、双击还是长按及所走路径 |
| `HID BUTTON button=... trigger=... action=...` | 确认最终分发的目标动作 |
| `MAPPED KEY EVENT` / `SHORTCUT SEQUENCE` | 确认发给 WindowServer 的 `key_code` 与 `modifier_flags` |
| `ACTION FEEDBACK ... result=... presentation=...` | 确认执行耗时、结果与 HUD 提示是否被预期抑制（`disabled_success`） |
