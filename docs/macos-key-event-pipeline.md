# macOS 按键事件全链路流转与 Hook / 注入点梳理

本文档从 macOS 系统底层硬件到应用层文本输入，完整梳理一次键盘/遥控器按键事件的 **7 层流转路径**、每一层的 **Hook（拦截/监听）机制**、**第三方程序常见监听位置**，以及 **Remote Buddy 当前的拦截与模拟发送位置**，便于定位快捷键不触发、输入法不响应、修饰键粘滞等跨层问题。

---

## 1. 全景总览：macOS 按键事件 7 层管线

```mermaid
flowchart TB
    L1["Layer 1: 硬件与驱动层<br/>物理键盘 / BLE HID 遥控器 / DriverKit 虚拟 HID (如 Karabiner)"]
    L2["Layer 2: IOKit HID 设备接入层<br/>IOHIDDevice / IOHIDManager (支持 Seize 独占截断)"]
    L3["Layer 3: HID Event System 层 (hidd)<br/>IOHIDEventSystem · UserKeyMapping (hidutil)"]
    L4A["Layer 4a: WindowServer — kCGHIDEventTap (.cghidEventTap)<br/>更新 .hidSystemState 快照"]
    L4B["Layer 4b: WindowServer — kCGSessionEventTap (.cgSessionEventTap)<br/>更新 .combinedSessionState · 会话级路由"]
    L4C["Layer 4c: WindowServer — kCGAnnotatedSessionEventTap<br/>附带目标 PID 注解 · 分发到进程队列"]
    L5["Layer 5: 系统热键与全局热键层<br/>Symbolic HotKeys (Dock/Mission Control) · Carbon RegisterEventHotKey"]
    L6["Layer 6: AppKit / Cocoa 与输入法层<br/>NSEvent Monitor · NSApplication/NSWindow · TSM/IMK 输入法"]
    L7["Layer 7: 应用视图与业务层<br/>NSResponder keyDown · NSTextInputClient · Chromium/Electron 渲染进程"]

    L1 --> L2 --> L3 --> L4A --> L4B --> L4C --> L5 --> L6 --> L7

    RB_IN1["Remote Buddy 监听/独占:<br/>HIDRemoteMonitor (IOHIDManager)"] -.-> L2
    RB_IN2["Remote Buddy 重映射:<br/>RemoteHIDKeyMapper (UserKeyMapping)"] -.-> L3
    RB_IN3["Remote Buddy 抑制/录制:<br/>KeyboardEventSuppressor / ShortcutCaptureMonitor"] -.-> L4B
    RB_IN4["Remote Buddy 观察:<br/>PreferredInputSourceMonitor (NSEvent Global)"] -.-> L6

    RB_OUT1["Remote Buddy 注入 (.cghidEventTap):<br/>语音快捷键 / 单键 / 独立修饰键 / 媒体键 / 滚轮 / AppSwitcher"] ==> L4A
    RB_OUT2["Remote Buddy 注入 (.cgSessionEventTap):<br/>ShortcutEventSequence (带修饰键的普通/预设组合快捷键)"] ==> L4B
```

> **核心传播规则（单向下游传递）**：  
> 在管线位置 $X$ 注入的合成事件，**只会流经 $X$ 及其下游各层**，位于 $X$ 上游的监听者永远看不到该事件。例如：投递到 `.cgSessionEventTap`（Layer 4b）的事件，挂在 `.cghidEventTap`（Layer 4a）上的监听者完全无法收到。

---

## 2. 逐层详解与 Hook 点

### Layer 1：硬件与驱动层（Kernel / DriverKit）

- **职责**：物理键盘、蓝牙/USB HID 遥控器通过硬件中断或 BLE GATT Report 向内核提交原始 HID 报文（`Usage Page` + `Usage ID` + 字节数组）。
- **系统组件**：`IOHIDFamily`、蓝牙/USB 传输驱动、`DriverKit`（`IOUserHIDDevice` / `IOUserHIDEventService`）。
- **Hook / 注入能力**：
  - 第三方只能通过 Apple 签名的 **DriverKit 系统扩展** 创建虚拟 HID 键盘（例如 Karabiner-Elements 的 VirtualHIDKeyboard）。
  - 从此层发出的事件在系统看来与真实物理键盘**完全等价**，会完整走过后续全部 6 层（包括更新真实硬件态、触发底层 HID 监听、绕过部分对合成事件的过滤）。

### Layer 2：IOKit HID 设备接入层（`IOHIDManager` / `IOHIDDevice`）

- **职责**：用户态应用通过 `IOHIDManager` 枚举 HID 设备并接收原始 HID Report / Value 回调。
- **权限要求**：**输入监控（Input Monitoring）**。
- **Hook 点**：
  - **共享监听（`kIOHIDOptionsTypeNone`）**：旁路只读观察原始报文，不影响系统继续处理该按键。
  - **独占截断（`kIOHIDOptionsTypeSeizeDevice`）**：打开设备时申请独占后，该设备的 HID 报告仅发给独占进程，**不再流向 Layer 3（`IOHIDEventSystem`）与 WindowServer**。
- **特点**：此处看到的是最原始的 HID Usage（如 `0x07/0x3E` 表示 F5、`0x0C/0x0221` 表示 AC Search），尚未经过 macOS 键位映射或键盘布局翻译。

### Layer 3：HID Event System 转换与重映射层（`IOHIDEventSystem` / `hidd`）

- **职责**：
  - `hidd` 守护进程将原始 HID 报文封装为 `IOHIDEvent`。
  - 应用设备级与全局级 **`UserKeyMapping`** 键位重映射表（与命令行工具 `hidutil property --set '{"UserKeyMapping":...}'` 同一机制）。
  - 处理部分极底层的硬件系统事件（如电源键、Caps Lock、Fn 修饰键初始状态）。
- **Hook 点**：
  - `IOHIDServiceClientSetProperty(service, "UserKeyMapping", ...)`：按设备将某个 HID Usage 重映射到另一个 Usage，或映射到 `0x0` 静默丢弃。
  - 无需辅助功能权限，但属于系统服务属性写入，进程异常退出不会自动回滚（需自行持久化恢复日志）。

### Layer 4：WindowServer 事件管线与 CGEventTap（CoreGraphics / SkyLight）

WindowServer 将 `IOHIDEvent` 转换为 `CGEvent`（分配 macOS 虚拟键码 `CGKeyCode`、修饰键位图 `CGEventFlags`、键盘布局字符、自增时间戳等），并按固定顺序经过 **3 个官方 Event Tap 节点**：

| 节点 | API 常量 | 位置与职责 | 投递副作用 |
| :--- | :--- | :--- | :--- |
| **4a. HID 入口** | `.cghidEventTap` | HID 事件进入 WindowServer 的第一站，早于会话路由与系统快捷键识别 | 投递 `.flagsChanged` 会修改 **`.hidSystemState`** 快照（`CGEventSource.flagsState(.hidSystemState)` 与 `keyState`） |
| **4b. 会话入口** | `.cgSessionEventTap` | 事件归属当前登录用户会话，进入会话事件流 | 更新 **`.combinedSessionState`**，**不会**写入 `.hidSystemState`，也**不会**被 `.cghidEventTap` 看到 |
| **4c. 注解后入口** | `.cgAnnotatedSessionEventTap` | WindowServer 已完成目标进程（PID）匹配与注解，即将送入目标进程队列 | 更贴近具体目标进程；此层也支持按 PID 监听（`CGEvent.tapCreateForPid`）与定向投递（`CGEvent.postToPid`） |

**Layer 4 的核心 Hook 参数与约束**：
- **插槽顺序**：同一 Tap 点内支持 `.headInsertEventTap`（排在前面）与 `.tailAppendEventTap`（排在后面）。
- **拦截 vs 只读**：
  - `.defaultTap`：可修改事件或返回 `nil` 吞掉事件，需要 **辅助功能（Accessibility）** 权限（部分场景同时要求输入监控权限）。
  - `.listenOnly`：只读观察，不能修改或拦截，需要 **输入监控（Input Monitoring）** 权限。
- **超时熔断**：如果 Tap 回调阻塞过久，WindowServer 会向回调发送 `.tapDisabledByTimeout` 并自动禁用该 Tap。
- **Secure Input（安全输入保护）**：当密码框、终端启用 Secure Keyboard Entry 或锁屏激活 `EnableSecureEventInput()` 时，其他进程在 CGEventTap 上将收不到键盘事件，避免窃取密码。
- **事件来源标识**：
  - `CGEventSourceStateID` 决定事件携带的状态源上下文（`.privateState` 独立不继承系统状态；`.hidSystemState` 反映硬件/HID 态；`.combinedSessionState` 反映会话合成态）。
  - 开发者常通过 `event.setIntegerValueField(.eventSourceUserData, value: ...)` 给自家合成事件打标记，避免被自己的 Tap 递归拦截。

### Layer 5：系统热键与全局热键层

事件流过 WindowServer 会话管线时，会在送达普通 App 之前被系统级与全局热键消费：

1. **Symbolic HotKeys（系统符号热键）**：
   - 如 Mission Control（`⌃↑`）、切换桌面（`⌃←` / `⌃→`）、Spotlight（`⌘Space`）、截屏（`⌘⇧5`）、切换输入法等。
   - 由 WindowServer / Dock / SystemUIServer 直接拦截。注意：方向键/功能键触发系统符号热键时，WindowServer 还会校验键固有标志位（如 `.maskSecondaryFn | .maskNumericPad`）。
2. **媒体与系统功能键（`NSSystemDefined` subtype 8）**：
   - 音量加减、静音、亮度、播放/暂停等，通过 `CGEventType(rawValue: 14)`（system-defined）分发。
3. **Carbon Global HotKey（`RegisterEventHotKey`）**：
   - macOS 历史悠久但至今仍广泛使用的全局热键注册机制（HIToolbox / Carbon）。
   - **最大特点**：**不需要**辅助功能或输入监控权限即可注册全局组合键；但 Secure Input 激活时通常失效，且不支持单独修饰键或复杂手势。

### Layer 6：AppKit / Cocoa 与输入法层（`NSEvent` → TSM / IMK）

未被系统全局热键消费的事件通过 Mach Port 投递到前台进程主线程 RunLoop，由 AppKit 封装为 `NSEvent`：

1. **全局只读监听器（`NSEvent.addGlobalMonitorForEvents`）**：
   - 供**非前台进程**只读观察其他 App 的按键/修饰键事件（不能拦截/修改，需辅助功能权限，受 Secure Input 限制）。
2. **进程内局部监听器（`NSEvent.addLocalMonitorForEvents`）**：
   - 供**当前前台进程**在 `NSApplication.sendEvent(_:)` 前拦截或改写本应用事件。
3. **窗口与菜单快捷键路由**：
   - `NSApplication.sendEvent(_:)` → `NSWindow.sendEvent(_:)` → `performKeyEquivalent(_:)`（菜单栏快捷键如 `⌘C` / `⌘V` / `⌘W` / `⌘Q` 在此优先匹配）。
4. **TSM（Text Services Manager）与 IMK（InputMethodKit）**：
   - 未被菜单消费的按键进入 `NSResponder.interpretKeyEvents(_:)`，经由 TSM 转发给当前激活的输入法进程（`IMKInputController`）。
   - 输入法在此完成拼音组词、死键组合（如 ABC 输入法下 `⌥` + `a` → `à`）、候选框交互，最终回调应用的 `NSTextInputClient.insertText(_:replacementRange:)` 上屏。

### Layer 7：应用视图与业务逻辑层

- **原生 AppKit 应用**：`NSResponder.keyDown(with:)` / `keyUp(with:)` / `flagsChanged(with:)`、`NSTextView` / `NSTextField`。
- **Chromium / Electron / WebView 应用**（如 Chrome、VS Code、Antigravity、微信部分界面）：
  - 原生壳进程（`RenderWidgetHostViewMac`）接收 `NSEvent` 与 `NSTextInputClient` 回调；
  - 再跨进程 IPC 发送给渲染进程，触发网页/编辑器的 `keydown` / `beforeinput` / `input` / `keyup` 事件。

---

## 3. 第三方程序通常在哪里监听按键？

不同软件对监听层的选择，直接决定了它能否收到某一种方式模拟发出的快捷键：

| 程序类型 | 典型例子 | 常见监听位置 | 是否需特殊权限 | 能否收到 `.cghidEventTap` 注入 | 能否收到 `.cgSessionEventTap` 注入 | 能否收到 DriverKit 虚拟 HID |
| :--- | :--- | :--- | :--- | :---: | :---: | :---: |
| **底层改键 / 宏工具** | Karabiner-Elements | Layer 1–2（DriverKit / `IOHIDManager` Seize） | 系统扩展 / 输入监控 | ❌ | ❌ | ✅（若监听该虚拟设备） |
| **输入法全局快捷键 / 语音工具** | 豆包输入法、微信输入法、部分听写工具 | **Layer 4a（`.cghidEventTap`）** 为主；少数用 Carbon HotKey | 辅助功能或输入监控 | **✅**（部分还敏感于按住时长） | **❌（若挂在 HID Tap）** | ✅ |
| **输入法常规打字与死键** | 系统拼音、ABC、微信/豆包打字上屏 | Layer 6（TSM / IMK） | 无 | ✅ | ✅ | ✅ |
| **效率启动器 / 窗口管理** | Raycast、Alfred、BetterTouchTool、Hammerspoon | Layer 5（`RegisterEventHotKey`）或 Layer 4a/4b（`CGEventTap`） | Carbon 无；Tap 需权限 | ✅ | 视 Tap 位置而定 | ✅ |
| **系统快捷键 / 窗口切换** | Mission Control、Spotlight、Dock `⌘Tab` | Layer 4b–5（WindowServer / Symbolic HotKeys） | 系统内置 | ✅ | ✅（但需正确固有 flags） | ✅ |
| **普通桌面应用快捷键** | TextEdit、Safari、VS Code、终端的 `⌘C`/`⌘V` 等 | Layer 6–7（`performKeyEquivalent:` / `NSResponder`） | 无 | ✅ | ✅ | ✅ |

> **典型现象对照（如 Issue #449）**：  
> 同一个遥控器发送 `⌥` 或 `⌃⇧J` 到 `.cgSessionEventTap` 时：
> - ABC 输入法的死键（`⌥` + `a` → `à`）在 **Layer 6（TSM）** 处理，处于下游，所以**成功**；
> - 豆包输入法的「文字整理」全局快捷键挂在 **Layer 4a（`.cghidEventTap`）**，处于上游，所以**完全收不到**；改投递到 `.cghidEventTap` 后立即可以触发。

---

## 4. Remote Buddy 中的全部 Hook 点与注入位置

### 4.1 Remote Buddy 的监听 / 拦截 Hook 点

| 所在层级 | 模块 / 文件 | 机制与参数 | 用途 |
| :--- | :--- | :--- | :--- |
| **Layer 2** | `HIDRemoteMonitor` (`Sources/RemoteBuddy/Devices/HIDRemoteMonitor.swift`) | `IOHIDManager`（输入报告回调 + 对支持的遥控器 Seize 独占） | 读取遥控器原始按键与松手事件；Seize 后阻止原生 HID 按键直达系统 |
| **Layer 3** | `RemoteHIDKeyMapper` (`Sources/RemoteBuddy/Input/RemoteHIDKeyMapper.swift`) | `IOHIDEventSystemClient` 写入设备 `UserKeyMapping` | 将部分遥控器原生电源键重映射为 F20 防休眠，或将原生语音键映射为 Fn / `0x0` 静默丢弃 |
| **Layer 4b** | `KeyboardEventSuppressor` (`Sources/RemoteBuddy/Input/KeyboardEventSuppressor.swift`) | `CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap)` | 对无法 Seize 的设备，抑制遥控器原生键透传到前台 App；通过 `KeyboardInjector.isSyntheticEvent` 放行自家合成事件 |
| **Layer 4b** | `ShortcutCaptureMonitor` (`Sources/RemoteBuddy/Input/ShortcutCaptureMonitor.swift`) | `CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap)` | 设置界面录制用户自定义快捷键（拦截 `keyDown` / `flagsChanged`） |
| **Layer 6** | `PreferredInputSourceMonitor` (`Sources/RemoteBuddy/Integrations/PreferredInputSourceMonitor.swift`) | `NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged)` | 只读观察用户修饰键行为以辅助输入源偏好逻辑 |

### 4.2 Remote Buddy 的模拟发送（注入）位置

| 场景 | 模块 / 函数 | 投递位置（Tap） | Event Marker | 修饰键与时序特征 |
| :--- | :--- | :--- | :--- | :--- |
| **语音自定义快捷键** | `HeldVoiceShortcut` + `KeyboardInjector.postVoiceShortcutState` (`KeyboardInjector.Events.swift`) | **`.cghidEventTap`** | `orderedVoiceEventMarker` (`0x5849_4156`) | 按住/松开分离（有真实按住时长）；发送前已用 `excludingOwned` + `unconfirmedReleasedModifiers` 过滤自身污染的 HID 快照，post 时传 `hardwareFlags: { [] }` |
| **独立语音键**（Fn / 独立修饰键等） | `KeyboardInjector.postVoiceKeyState` (`KeyboardInjector.Events.swift`) | **`.cghidEventTap`** | `orderedVoiceEventMarker` (`0x5849_4156`) | 按住/松开分离；`makeMarkedKeyEvent` 自动排除自身 keyCode 对应的修饰键位 |
| **普通无修饰单键**（Enter / Esc / 方向键等） | `KeyboardInjector.postKey` 无 flags 分支 (`KeyboardInjector.Events.swift`) | **`.cghidEventTap`** | `syntheticEventMarker` (`0x5849_414F`) | 连续发送 `keyDown` + `keyUp` |
| **独立修饰键自定义快捷键** | `KeyboardInjector.postKeyState` (`KeyboardInjector.Events.swift`) | **`.cghidEventTap`** | `syntheticEventMarker` (`0x5849_414F`) | 发送 `.flagsChanged` down + up，带 `StandaloneModifierReleaseRecovery` 恢复 |
| **应用切换器（`⌘Tab`）** | `AppSwitcherSession` + `postOwnedKeyState` (`KeyboardInjector.AppSwitcherSession.swift`) | **`.cghidEventTap`** | `syntheticEventMarker` (`0x5849_414F`) | 跨事件周期按住 Command / Option，释放时带 `excludingOwnedModifiers` |
| **滚轮 / 媒体键 / 聚焦点击 / 幽灵修饰键清理** | `postScrollWheel` / `postSystemKey` / `postAccessibilityFocusClick` / `clearPhantomHIDModifierKeys` | **`.cghidEventTap`** | `syntheticEventMarker` (`0x5849_414F`) | 各自构造对应 `CGEvent` 并直接投递到 HID Tap |
| **带修饰键的组合快捷键**（预设如 `⌘C`/`⌘V` 及普通按键自定义组合快捷键如 `⌃⇧J`） | **`ShortcutEventSequence.send` + `ShortcutEventSequence.post`** (`ShortcutEventSequence.swift`) | **`.cgSessionEventTap`** | `syntheticEventMarker` (`0x5849_414F`) | **全仓库唯一投递在 `.cgSessionEventTap` 的路径**；在单次同步加锁调用中以 0 ms 间隔连发 modifier down → key down → key up → modifier up |

---

## 5. 关键工程权衡：`.cghidEventTap` vs `.cgSessionEventTap`

为什么不能简单地把所有注入都无脑改成 `.cghidEventTap`，或者全部改成 `.cgSessionEventTap`？核心矛盾集中在以下 4 点：

### 5.1 上游可见性（兼容性）
- **`.cghidEventTap` 覆盖面更广**：能被挂在 `.cghidEventTap` 的输入法、全局热键工具、以及所有下游 App 看到。
- **`.cgSessionEventTap` 会漏掉 HID 级监听者**：对普通 App（Layer 6–7）和系统热键（Layer 5）通常有效，但无法触发监听在 `.cghidEventTap` 的工具（如豆包输入法全局快捷键、微信输入法语音快捷键）。

### 5.2 `.hidSystemState` 污染与修饰键粘滞（核心隐患）
- 向 `.cghidEventTap` 投递修饰键 `.flagsChanged` 后，macOS 会把该合成修饰键写入系统级 **`.hidSystemState`** 快照。
- 如果释放阶段又去实时读取 `CGEventSource.flagsState(.hidSystemState)` 并与释放事件 `union`（例如 `ShortcutEventSequence.emit()` 里的逻辑，本意是不清掉用户中途物理按下的修饰键），就会**把刚刚自己合成按下的修饰键误判为物理按下**，重新混回 `up` 事件，造成修饰键永久粘滞（卡住 Ctrl / Shift / Command）。
- **解法对比**：
  - `ShortcutEventSequence` 原本采取的是**规避策略**：投递到 `.cgSessionEventTap`，从而不污染 `.hidSystemState`。
  - `HeldVoiceShortcut` 采取的是**隔离+校验策略**：投递到 `.cghidEventTap`，但在读取硬件修饰键时使用 `ShortcutEventSequence.hardwareFlags(observed, excludingOwned:)` 扣除自身持有和刚释放未消退的修饰键（`unconfirmedReleasedModifiers`），并配合 `KeyboardHardwareModifierPolicy.current()`（校验 `keyState` + 左右设备侧位）和 `clearPhantomHIDModifiersIfNeeded()` 兜底清理。

### 5.3 主键按住时长（Timing）
- 真实人类敲击快捷键时，主键 `keyDown` 到 `keyUp` 通常有 50–120 ms 的间隔；而同步循环发键的间隔常小于 0.1 ms。
- 某些监听端存在去抖、轮询、异步状态切换或跨进程 IPC 同步，0 ms 瞬发会导致漏触发（Issue #449 对照测试中，`.cghidEventTap` 在 0 ms 下成功率 1/2，延长至 ~90 ms 后为 2/2）。
- 若引入按住时长，必须避免在主线程或同步锁内阻塞 sleep，应采用异步串行调度并正确处理快速连按与状态清理。

### 5.4 `CGEventSource` 的选择
- **`.privateState`**：事件自带干净的私有状态源，不自动混入全局其他修饰键，适合精确控制每一次 `flags`（`ShortcutEventSequence`、`KeyboardInjector.markedKeySource` 均采用此模式）。
- **`.hidSystemState` / `.combinedSessionState`**：容易隐式继承系统里残留的修饰键或导航键 `Fn` 装饰位，在组合键注入中容易引发意外串键。

---

## 6. 排查按键不生效问题的快速检查清单

当某个快捷键或按键映射在特定应用中失效时，可以按从下到上的顺序定位：

1. **确认是否到达 Layer 2–3**：看 Remote Buddy 日志是否收到 HID 按键事件（确认 Seize / `UserKeyMapping` / 蓝牙连接正常）。
2. **确认是否被 Secure Input 拦截**：检查当时焦点是否在密码框或启用了安全输入的终端中。
3. **确认投递层级是否高于目标监听层**：
   - 目标在普通 App 菜单/编辑框（Layer 6–7）→ `.cgSessionEventTap` 与 `.cghidEventTap` 都能到；
   - 目标是输入法或全局工具的全局热键（常在 Layer 4a）→ 必须从 **`.cghidEventTap`**（或更底层的 DriverKit 虚拟 HID）注入。
4. **确认修饰键 Flags 与时序**：
   - 检查左右设备侧位（device-dependent modifier bits）与固有键位标志（如方向键的 `Fn | NumericPad`）；
   - 检查是否因 0 ms 瞬发过快导致目标程序漏检；
   - 检查发送后 `.hidSystemState` 是否出现幽灵修饰键粘滞。
