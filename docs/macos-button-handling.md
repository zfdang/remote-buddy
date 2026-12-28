# macOS 遥控器按键处理全流程文档

本文档说明 **Remote Buddy（macOS 版）** 从收到蓝牙遥控器按键信号，到决定拦截或放行、识别手势、解析应用级映射，最终向系统注入目标动作的完整处理链路。

- 关于 macOS 操作系统本身的 7 层事件管线、`.cghidEventTap` 与 `.cgSessionEventTap` 的底层机制及第三方程序监听位置，请参阅 [macOS 按键事件全链路流转与 Hook / 注入点梳理](macos-key-event-pipeline.md)。
- 本文聚焦 **Remote Buddy 自身对遥控器按键的业务与设备处理架构**，并补充与 Windows 版底层机制的差异对照，便于排查双倍触发、拦截失效、光标跳转、松手粘滞等实际问题。

---

## 1. 全链路总览

```mermaid
flowchart TB
    A["遥控器物理按键"] --> B{"输入通道"}
    B -->|"主路径"| B1["IOKit HID 报告<br/>(IOHIDManager / IOHIDDevice)"]
    B -->|"Google 专有键"| B2["BLE GATT 厂商特征通知<br/>(handleVendorGATTButtonEvent)"]
    B -->|"Google 兜底恢复"| B3["BTLEServer 日志恢复<br/>(handleBTLEServerLogReport)"]

    B1 --> C{"设备打开模式<br/>(HIDRemoteMonitor.openDevice)"}
    C -->|"seize 成功"| C1["mode=seized (独占)<br/>macOS 收不到原始 HID 按键"]
    C -->|"seize 失败或主动不独占"| C2["mode=monitored (旁听)<br/>macOS 也会同时收到原始按键"]

    C1 --> D["解码为统一 RemoteButton + 按下/松开边沿<br/>(HIDRemoteMonitor.process)"]
    C2 --> D
    B2 --> D
    B3 --> D

    D --> E{"前置分流"}
    E -->|"App 切换器激活"| E1["AppSwitcherCoordinator<br/>接管导航/确认/取消"]
    E -->|"mode=monitored 且满足<br/>shouldUseNativePassthrough"| E2["原生直通 (Native Passthrough)<br/>不拦截、不注入，由 macOS 原生处理"]
    E -->|"动作配置为 DirectPassthrough"| E3["直接透传 (Direct Passthrough)<br/>先拦截原生键，再由 App 发 KeyDown/Repeat/KeyUp"]
    E -->|"常规映射路径"| E4["非独占设备先 arm 事后抑制<br/>(KeyboardEventSuppressor)"]

    E4 --> F{"是否配置双击或长按？"}
    F -->|"否 (即时路径 path=raw)"| F1["立即触发 singleClick + 可选长按连发"]
    F -->|"是 (手势状态机 path=recognizer)"| F2["RemoteButtonGestureRecognizer<br/>等待 300ms 双击 / 550ms 长按判定"]

    F1 --> G["解析全局/应用级映射并执行<br/>(KeyboardInjector / 内部动作)"]
    F2 --> G
```

---

## 2. 设备接入与打开模式：`seize`（独占）vs `monitored`（旁听）

在 macOS 上，Remote Buddy 通过 IOKit 的 `IOHIDDeviceOpen(device, options)` 打开遥控器 HID 设备（`Sources/RemoteBuddy/Devices/HIDRemoteMonitor.DeviceMatching.swift`）：

- **`mode=seized`（独占，`kIOHIDOptionsTypeSeizeDevice`）**
  - 向内核申请独占该 HID 设备。成功后，原始 HID 报告仅送达 Remote Buddy，**macOS 系统和其他应用完全收不到原始按键**。
  - 所有按键（含普通键与系统音量/媒体键）都只走 Remote Buddy，不存在系统抢处理或双倍触发。
- **`mode=monitored`（旁听，`kIOHIDOptionsTypeNone`）**
  - 共享监听模式。Remote Buddy 读取原始 HID 报告的同时，**macOS 也会把同一个按键当成标准蓝牙键盘/媒体键处理**。
  - 在该模式下，除明确放行给系统的「原生直通」按键外，Remote Buddy 必须依赖 `KeyboardEventSuppressor`（`CGEventTap`）在会话层把系统即将产生的原生事件吞掉，再注入映射动作。

在「遥控器连接」右侧设备信息的「按键输入来源」中，系统 HID 会标注本次连接的「独占访问」或「非独占访问」。蓝牙已连接但尚未打开对应 HID 设备时，不标注访问方式。蓝牙日志恢复和电视控制键（GATT）等其他来源单独列出。G9N9N 的电视控制键包括电源、信源、静音、音量加和音量减。收到其中任一按键的 GATT 通知后，连接页就会标注该来源。

- 黄色信息图标表示以非独占方式打开，未发生独占请求失败。例如 T1 和 G10S Pro BT 需要保留飞鼠功能。
- 黄色警告三角表示本次独占请求失败，已回退到非独占访问。将鼠标停在三角或旁边的文字上，可根据系统返回的错误查看权限或设备占用排查步骤。仅凭这一状态无法确认冲突原因。

### 2.1 各型号遥控器的独占策略

不同遥控器的策略定义在各自的 `RemoteDescriptor` 中（经由 `RemoteCatalog.allowsHIDSeizure(for:)` 查询）：

| 遥控器系列 | `allowsHIDSeizure` | 默认打开策略 | 原因说明 |
| :--- | :---: | :--- | :--- |
| **Google Chromecast（G9N9N） / Streamer（GY3LE）** | `true` | 优先 `seize`，失败回退 `monitored` | 纯遥控器，无需向系统保留键盘或鼠标通道；部分专有键（YouTube / Netflix / Input / Star 等）走专属 HID 报告或 BLE GATT，系统本来也不识别 |
| **小米（RC001 / RC003）** | `true` | 优先 `seize`，失败回退 `monitored` | 纯遥控器；`seize` 成功时所有按键均由 App 接管，不会透传给系统 |
| **T1 遥控器** | `false` | 固定 `monitored` | 背面自带**全尺寸 QWERTY 键盘**和**飞鼠（Air Mouse）**，与正面遥控键共用同一 HID 设备；若独占整台设备，背面打字与飞鼠会全部失效 |
| **G10S Pro BT** | `false` | 固定 `monitored` | 自带**飞鼠（Air Mouse，Report 4 直通）**并挂在同一 HID 设备上；若独占整台设备，飞鼠光标与点击会失效 |

### 2.2 为什么 `seize` 会失败？

即使 `allowsHIDSeizure == true`，调用 `IOHIDDeviceOpen(device, kIOHIDOptionsTypeSeizeDevice)` 仍可能返回非 `kIOReturnSuccess`，常见错误码：

- **`kIOReturnNotPrivileged`（`-536870207`，`0xe00002c1`）** 表示系统拒绝了独占请求。[#574](https://github.com/zfdang/remote-buddy/issues/574) 中的常规输入权限检查均已通过，仅凭此错误码还无法确定被拒绝的具体原因。
- **`kIOReturnExclusiveAccess`**：设备已被 Karabiner-Elements 等其他底层工具独占。

`seize` 失败后，`HIDRemoteMonitor.openDevice` 会自动降级用 `kIOHIDOptionsTypeNone` 打开，进入 `mode=monitored`，并在日志中记录 `HID CONNECTED mode=monitored seize_error_domain=io_return seize_error_code=...`。

---

## 3. 输入来源与按键解码

`HIDRemoteMonitor` 支持三类按键输入来源，并统一解码为 `RemoteButton` 集合与按下/松开边沿（`HID EDGE pressed=... released=...`）：

1. **IOKit HID 报告（主路径，`.iohid`）**
   - 由协议适配器（小米 / Google ATVV / T1 / G10S Pro BT）解析原始字节流。
   - 若同时启用了 Manager 回调与 Device 回调，会通过 `HIDReportDeduplicationCache` 去重。
2. **厂商 BLE GATT 通知（`.gatt`）**
   - 例如 G9N9N 的厂商特征键。该路径不经过 macOS 原生 HID 键盘栈，因此**不会触发**系统原生键，也无需 `armNativeSuppression`。
3. **BTLEServer 日志恢复（`.btleServerLog`）**
   - 仅用于部分 Google 遥控器在特殊模式下的兜底恢复；同样不产生原生 HID 事件，且在 150 ms 窗口内与 `.iohid` 去重（`isDuplicateGoogleReport`）。

---

## 4. 按键决策与两种「直通」机制

当按键按下进入 `HIDRemoteMonitor.process(usages:)`（`Sources/RemoteBuddy/Devices/HIDRemoteMonitor.ReportParsingAndUsage.swift`）后，按以下顺序分流：

### 4.1 捕获前台应用作用域
- 若按键正处于手势追踪中（例如等待双击第二击），复用已捕获的 `capturedApplicationScopes[button]`；否则读取当前前台应用的 Bundle ID。
- 后续动作执行与长按连发都会校验当前前台应用是否已切换（`allowsDeliveryInCurrentFrontmostApplication` / `allowsRepeatInCurrentFrontmostApplication`），防止跨应用误触发。

### 4.2 原生直通（Native Passthrough）vs 直接透传（Direct Passthrough）

代码中存在两种名称相近但语义完全不同的「直通」：

| 对比项 | 原生直通（`shouldUseNativePassthrough`） | 直接透传（`ButtonAction.directPassthrough`） |
| :--- | :--- | :--- |
| **定位** | 仅用于 `mode=monitored` 的**底层放行优化** | 用户可在映射页为方向键 + OK 主动选择的**动作类型** |
| **如何工作** | **不抑制原生事件，也不注入新事件**，完全由 macOS 原生消化 | **先按常规方式拦截原生键**，再由 App 自己发送 `KeyDown` + 定时器连发 + `KeyUp` |
| **手势支持** | 单击保持默认，未设置双击，长按保持持续连发，并通过应用覆盖检查 | 强制锁定仅单击，绕过手势识别以获得零延迟按住体验（如视频快进、游戏、PPT） |
| **核心代码** | `HIDRemoteMonitor.shouldUseNativePassthrough` | `HIDRemoteMonitor.ReportParsingAndUsage.swift:489-513` |
| **适用按键** | 左、右、音量加、音量减（见第 6 节） | `RemoteButton.directPassthroughButtons`（`up`、`down`、`left`、`right`、`ok`） |

### 4.3 安全门控（`mappingDeliveryIsSafe`）
- 定义：`activeDeviceIsSeized || nativeSuppressionAvailable()`（`.gatt` 通道除外）。
- 当设备处于 `mode=monitored` 且 `KeyboardEventSuppressor` 未就绪或被系统超时禁用时，Remote Buddy 会暂停动作注入（`pauseForUnavailableNativeFilter`），避免「既没拦住原生键、又叠加注入映射动作」造成双重误操作。

---

## 5. 手势识别、长按连发与防卡键兜底

核心时间常量定义在 `Sources/RemoteBuddy/Devices/HIDRemoteScheduler.swift`（`HIDRemoteTiming`）：

| 常量 | 数值 | 作用 |
| :--- | :---: | :--- |
| `doubleClickMilliseconds` | `300 ms` | 双击判定窗口 |
| `longPressMilliseconds` | `550 ms` | 长按判定阈值 |
| `repeatStartMilliseconds` | `350 ms` | 长按连发首次延迟 |
| `repeatIntervalMilliseconds` | `100 ms`（`deleteBackward` 为 `50 ms`） | 连发间隔 |
| `stableReleaseMilliseconds` | `600 ms` | 不可连发按键的去抖释放窗口 |
| `missingReleaseTimeoutMilliseconds` | `8,000 ms` | 丢松手包时的超时自动释放 |
| `maximumContinuousHoldMilliseconds` | `60,000 ms`（`deleteBackward` 为 `15,000 ms`） | 连续按住的硬上限熔断（`hard_ceiling`） |

- **即时路径（`path=raw`）**：当该键未配置双击，且未配置独立长按动作（或长按配置为 `repeatSingleClick`）时，按下瞬间立刻执行 `singleClick`，并在 350 ms 后启动连发定时器。
- **手势状态机路径（`path=recognizer`）**：一旦配置了双击或独立长按，按下事件进入 `RemoteButtonGestureRecognizer`，由定时器与松手边沿共同裁决触发 `singleClick`、`doubleClick` 或 `longPress`。
- **断连/失包兜底**：设备断开或 8 秒未收到松手报告时，`clearTransientInputState` / `synthesizeReleaseState` 会取消所有连发定时器、清理手势状态，并对处于直通或原生直通状态的键盘键补发 `keyUp`（已过滤 `.systemKey`，避免对系统媒体键误发普通键抬起）。

---

## 6. 事后抑制（`KeyboardEventSuppressor`）与已知限制

当设备处于 `mode=monitored` 且不走原生直通时，`HIDRemoteMonitor` 会在按下和松开边沿调用 `armNativeSuppression(button:edge:)`，由 `KeyboardEventSuppressor`（`Sources/RemoteBuddy/Input/KeyboardEventSuppressor.swift`）执行事后吞噬：

1. **Tap 位置与监听掩码**：
   - 挂载在 `.cgSessionEventTap`（`.headInsertEventTap`，`.defaultTap`），监听 `keyDown`、`keyUp` 及 `systemDefined`（rawValue `14`）。
2. **匹配与放行规则**：
   - 先检查 `KeyboardInjector.isSyntheticEvent(event)`（校验 `.eventSourceUserData` 是否为 `syntheticEventMarker` 或 `orderedVoiceEventMarker`），自家合成事件直接放行，避免自拦截。
   - 对非合成事件提取 `RemoteNativeEvent`（键盘键码或经 `SystemKeyEventDecoder` 解析的 `NSSystemDefined` subtype 8 `data1`），与 `arm` 写入的 `pendingEvents`（180 ms 有效期）及 `suppressedDowns` 匹配；命中则返回 `nil` 吞掉事件，并记录 `HID FILTER suppressed`。
3. **已知限制（参考 Issue #574）**：
   - 在 `mode=monitored` 下，普通键盘键（如方向键 `key126`、回车 `key36`、Home `key115` 等）可被 `.cgSessionEventTap` 正常吞掉。
   - [#574](https://github.com/zfdang/remote-buddy/issues/574) 中，RC003 在监听模式下仍触发了系统音量调节，日志未显示过滤器拦截 `sys0` / `sys1`。此时再注入一次音量键会让单击调节两格。
   - 对符合第 4.2 节条件的音量键，按下、长按连发和松开均交由 macOS 处理。独占设备仍由应用发送音量动作。改键或配置独立手势后仍依赖事件过滤，系统原生音量动作可能同时生效。

---

## 7. 动作注入（`KeyboardInjector`）

不同 `ButtonAction` 最终由 `Sources/RemoteBuddy/Input/KeyboardInjector.swift` 与 `KeyboardInjector.Events.swift` 投递给系统：

| 动作类别 | 核心实现 | 投递 Tap | 关键特征与注意点 |
| :--- | :--- | :--- | :--- |
| **无修饰单键**（Enter / Esc / 方向键等） | `KeyboardInjector.postKey` | `.cghidEventTap` | 使用 `.privateState` 事件源，发送前执行 `flushPendingReleaseIfNeeded()` 与 `clearPhantomHIDModifiersIfNeeded()` |
| **带修饰键的组合快捷键** | `ShortcutEventSequence.send` / 可选 `HIDCompatibleShortcutSession` | 默认 `.cgSessionEventTap`（HID 兼容模式走 `.cghidEventTap`） | 避免默认污染 `.hidSystemState`；HID 兼容模式用于需被 `.cghidEventTap` 上游监听的工具（如部分输入法全局快捷键） |
| **系统音量 / 媒体键** | `KeyboardInjector.postSystemKey` | `.cghidEventTap` | 构造 `NSEvent.otherEvent(with: .systemDefined, subtype: 8, ...)` 的 down + up 对并打上 `syntheticEventMarker` |
| **向上 / 向下滚动** | `KeyboardInjector.postScrollWheel` | `.cghidEventTap` | 固定 `units: .line`、`wheel1: ±3`，用 `CGWindowListCopyWindowInfo` 取前台进程最大 `layer == 0` 窗口的中心点作为 `event.location`。由于投递在 `.cghidEventTap`，**光标会被移到窗口中心**；且容易受第三方鼠标平滑滚动工具（Mos、LinearMouse 等）拦截 |
| **应用切换器（`⌘Tab`）** | `AppSwitcherSession` | `.cghidEventTap` | 跨按键周期保持 Command / Option 按下态，释放时排除自有修饰键防粘滞 |
| **语音快捷键 / 独立语音键** | `HeldVoiceShortcut` / `postVoiceKeyState` | `.cghidEventTap` | 使用 `orderedVoiceEventMarker` (`0x5849_4156`)，按住与松开分离，退出后启动幽灵修饰键巡检（`startPostVoicePhantomModifierSweep`） |
| **App 内部动作**（常用语面板等） | `onInternalAction` | 不注入系统事件 | 直接在 Remote Buddy 进程内处理 |

> **HUD 成功提示规则**：`ConfiguredButtonAction.showsActionSuccessFeedback`（`Sources/RemoteBuddy/UI/ActionFeedback.swift:725-739`）对高频连续动作（如 `.scrollUp`、`.scrollDown`、方向键、音量键等）显式返回 `false`，因此即便提示范围设为「全部显示」，这些动作的日志仍会显示 `presentation=disabled_success` 且不弹 HUD。

---

## 8. macOS 与 Windows 按键处理架构对比

| 维度 | macOS（`remote-buddy`） | Windows（`remote-buddy-windows`） |
| :--- | :--- | :--- |
| **底层拦截机制** | 应用层 IOKit `IOHIDDeviceOpen`（整设备 `seize` 或 `monitored`）+ `CGEventTap` 事后吞噬 | **WUDF 过滤驱动（`RemoteBuddyHidTap.dll`）**在 HID 报告进入 Windows 输入栈之前按字节拦截 |
| **拦截粒度** | 整设备级（`seize` 会一并截断同设备的飞鼠/背面键盘） | 报告/按键级（驱动可只吞改键报告，同时把飞鼠或未映射按键原样放行给系统） |
| **原生直通（`NativePassthrough`）** | `mode=monitored` 下的必要机制：避免既没拦住又重复注入 | 驱动层已精确决定吞/放行，应用层不需要该分支 |
| **直接透传（`DirectPassthrough`）** | 方向键 + OK 截断后由 App 发 `KeyDown` + 定时器连发 + `KeyUp` | 与 macOS 对齐（`MainViewModel.DirectPassthrough.cs`） |
| **系统音量键隔离** | `seize` 成功时完全隔离；监听模式下若系统音量键未被拦截，默认映射通过原生直通避免重复注入 | 驱动层直接吞掉原始 HID 报告，不存在漏给系统导致的双倍调节 |

---

## 9. 诊断日志关键字速查

排查按键问题时，在会话日志中按以下关键字从上到下追踪即可定位具体阶段：

| 日志关键字 | 含义与排查要点 |
| :--- | :--- |
| `HID PERMISSIONS input=... accessibility=... post_event=...` | 确认三项系统权限是否全部为 `true` |
| `HID CONNECTED mode=seized` / `mode=monitored` | 确认是否独占成功；若为 `monitored`，检查 `seize_error_code` 或 `reason=..._passthrough` |
| `HID REPORT raw ...` / `HID REPORT accepted ...` | 确认硬件报文是否送达 App、是否被协议适配器正确解码 |
| `HID EDGE pressed=... released=...` | 确认按下与松开边沿是否配对（排查粘滞或丢松手包） |
| `HID FILTER arm events=...` / `HID FILTER suppressed event=...` | 仅在 `monitored` 模式出现；若只有 `arm` 没有 `suppressed`，说明原生事件未被 `.cgSessionEventTap` 吞掉 |
| `HID NATIVE PASSTHROUGH button=...` | 该按键走了原生直通，由 macOS 自行处理 |
| `HID DIRECT PASSTHROUGH press/release ...` | 该按键走了用户配置的直接透传路径 |
| `HID GESTURE button=... trigger=... path=raw\|recognizer` | 确认触发的是单击、双击还是长按，以及是否经过手势状态机 |
| `HID BUTTON button=... trigger=... action=...` | 确认最终分发的目标动作 |
| `MAPPED KEY EVENT` / `SHORTCUT SEQUENCE` | 确认实际发给 WindowServer 的 `key_code` 与 `modifier_flags` |
| `ACTION FEEDBACK ... result=... presentation=...` | 确认动作执行耗时、结果与 HUD 提示是否被预期抑制（`disabled_success`） |
