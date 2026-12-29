# macOS 存储结构与合法取值

本文件仅适用于 macOS 版 Remote Buddy（配置域：`com.zfdang.remote-buddy`）。

## 一、先识别用户当前连接的遥控器（不要猜型号）

```bash
defaults read com.zfdang.remote-buddy selectedRemoteProfileID
defaults export com.zfdang.remote-buddy - | \
  plutil -extract remoteDeviceProfiles raw -o - - | base64 -D
```

在输出的 JSON 数组中找到 **与 `selectedRemoteProfileID` 相同 `id`** 的 profile，读取：

- `model`：型号标识（`rc001` / `rc003` / `chromecast_voice_remote` / `google_streamer_voice_remote` / `t1_remote` / `g10s_pro_bt`）
- `lastObservedSystemName`：系统看到的设备名（例如「小米蓝牙语音遥控器」）

按 `model` 选择对应设备文档：

| `model` | 对应文档 |
|---|---|
| `rc001` / `rc003` | `devices/xiaomi.md` |
| `chromecast_voice_remote` | `devices/chromecast-g9n9n.md` |
| `google_streamer_voice_remote` | 参考 `devices/chromecast-g9n9n.md`（差异：右下角为 `star`，无 `input`） |
| `t1_remote` | `devices/t1.md` |
| `g10s_pro_bt` | 暂无独立设备文档（可配置键：`power` / `play_pause` / `up` / `left` / `ok` / `right` / `down` / `back` / `home` / `menu` / `page_up` / `page_down` / `volume_up` / `volume_down` / `delete` / `mute`） |
| 其它 / 读不到 / 有多台设备 | **先向用户确认**（未知或多台设备不要默认按小米处理） |

如需确认遥控器当前是否在线，可配合 `system_profiler SPBluetoothDataType` 查看蓝牙连接状态。

## 二、安全读写流程（防止覆盖丢失其它遥控器或已有字段）

> `remoteDeviceProfiles` 保存**全部**遥控器的配置数组；`defaults write ... remoteDeviceProfiles -data` 会**整体替换整个数组**。严禁只构造单个 profile 或只拼装局部字段直接写入，否则会抹掉其它遥控器以及 `id`、`model`、`gainDB`、`bluetoothIdentifier` 等已有配置。

1. **备份原配置**（通过 `defaults export` 读取 `cfprefsd` 当前生效状态）：
   ```bash
   defaults export com.zfdang.remote-buddy \
     ~/Library/Preferences/com.zfdang.remote-buddy.plist.bak.$(date +%Y%m%d-%H%M%S)
   ```
2. **先退出 Remote Buddy**（避免内存中的 `AppSettings` 或 `cfprefsd` 覆盖修改）：
   ```bash
   osascript -e 'tell application "Remote Buddy" to quit'
   sleep 1
   ```
3. **读出完整数组并做最小局部修改**：
   ```bash
   defaults export com.zfdang.remote-buddy - | \
     plutil -extract remoteDeviceProfiles raw -o - - | base64 -D > /tmp/rb_profiles_before.json
   ```
   - 以 `/tmp/rb_profiles_before.json` 的**完整数组**作为修改基线 `$JSON`。
   - 仅定位 `id` 等于 `selectedRemoteProfileID` 的目标 profile，且只修改用户指定按键或 `mappings.applicationButtonProfiles[<bundleID>]` 对应条目；`apps/*.md` 中的片段**必须并入 `mappings.applicationButtonProfiles`**，不能当作整个 `mappings` 或 `remoteDeviceProfiles` 覆盖写入。
   - 完整保留数组中其它遥控器 profile 以及目标 profile 下其余已有字段（如 `id`、`model`、`gainDB`、`bluetoothIdentifier`、`seededDefaultApplicationProfiles`、已有的分应用配置等）。
4. **编码并写回完整数组**（JSON 需编码为 UTF-8 hex，**不是** base64）：
   ```bash
   HEX=$(printf '%s' "$JSON" | xxd -p | tr -d '\n')
   defaults write com.zfdang.remote-buddy remoteDeviceProfiles -data "$HEX"
   ```
5. **重启、读回对比差异并校验日志**：
   ```bash
   open -a "Remote Buddy"
   sleep 2
   defaults export com.zfdang.remote-buddy - | \
     plutil -extract remoteDeviceProfiles raw -o - - | base64 -D > /tmp/rb_profiles_after.json
   diff -u <(jq -S . /tmp/rb_profiles_before.json) <(jq -S . /tmp/rb_profiles_after.json)
   grep -n "SETTINGS decode_failed" ~/Library/Logs/RemoteBuddy/*.log 2>/dev/null | tail -n 5
   ```
   确认 `diff` 中只有预期变更且其它遥控器与无关字段完整保留。若日志出现 `SETTINGS decode_failed` 或非预期变更，先退出 Remote Buddy，再执行 `defaults import com.zfdang.remote-buddy <备份文件>` 恢复（不要直接 `cp` 覆盖 plist 文件，以免被 `cfprefsd` 内存缓存覆写）并修正 JSON。

## 三、查询目标应用的 Bundle ID（配置分应用覆盖用）

```bash
mdls -name kMDItemCFBundleIdentifier -r "/Applications/<AppName>.app"
```

## 四、主要 UserDefaults 键

- `remoteDeviceProfiles`：`[{id, model, mappings, gainDB, ...}]`，按 `selectedRemoteProfileID` 选中设备
- `buttonMappings`：仅在没有选中设备时使用（一般直接改选中 profile 下的 `mappings`）
- `customApplicationProfiles`：`[{id, displayName, bundleIdentifier, applicationPath, focusStrategy}]`
- `catalogApplicationIntegrations`：对象字典，键为内置目录应用标识（`weChat`、`antigravity`、`chatGPT`、`claude`、`deepSeek`、`workBuddy`、`hermes`；`chatGPT` 同时匹配 `com.openai.codex` 与 `com.openai.chat`），值为 `{focusMode, customFocusTarget?, nativeVoice}`。未写入某应用条目时使用默认值（聚焦默认 `builtIn` 开启，原生语音默认关闭；其中 `antigravity` 预填 `⌃M`、`chatGPT` 预填 `⇧⌘D`、`workBuddy` 预填 `⌘D`）。
- `customApplicationIntegrations`：用户手动添加的应用集成数组，每项为 `{id, displayName, bundleIdentifier, applicationPath, focusMode, target?, nativeVoice}`。新增条目默认 `focusMode` 为 `custom`（待录制目标，`target` 为 `null` 时运行时不执行聚焦），`nativeVoice.isEnabled` 默认 `false`。
  - `focusMode`：`"off"` / `"builtIn"` / `"custom"`（用户手动添加的应用仅允许 `"off"` 或 `"custom"`，`"builtIn"` 会归一化为 `"off"`）。
  - `customFocusTarget` / `target`：`CustomIntegrationInputTarget` 编码（`accessibility` 或 `windowCoordinate`），与 `nativeVoice` 相互独立。
  - `nativeVoice`：`{isEnabled, shortcut?, gestureMode}`，其中 `gestureMode` 为 `"toggle"` / `"hold"`，`shortcut` 为 `{keyCode, modifierFlagsRawValue, keyLabel}`；`isEnabled` 为 `true` 且存在合法 `shortcut` 时才生效。
  - 聚焦与原生语音彼此独立：关闭聚焦不会关闭原生语音，开启“全部开启聚焦”也不会自动开启原生语音。

## 五、`mappings` 字段结构

```text
buttonBindings:              { 按钮: 动作字符串 }
buttonShortcuts:             { 按钮: {keyCode, modifierFlagsRawValue, keyLabel} }
secondaryButtonBindings:     { 按钮: { 触发: ConfiguredButtonAction } }
applicationButtonProfiles:   { bundleID: { name, buttons: { 按钮: { 触发: ConfiguredButtonAction } } } }
buttonApplicationProfileIDs: { 按钮: 自定义APP的UUID }   // 可选，配合 action=openCustomApplication
buttonURLs:                  { 按钮: url字符串 }         // 可选，配合 action=openURL
buttonPhraseTexts:           { 按钮: 短语文本 }          // 可选，配合 action=textSnippet
buttonPassthroughKeyCodes:   { 按钮: macOS键码 }         // 可选，配合 action=direct_passthrough
```

- `ConfiguredButtonAction`：`{ action, shortcut?, applicationProfileID?, urlString?, phraseText?, passthroughKeyCode? }`
- 触发类型（`ButtonTrigger`）：`singleClick` / `doubleClick` / `longPress`
- 合法按钮名（`RemoteButton`）：
  - 通用 / 小米 12 键：`power` `up` `down` `left` `right` `ok` `back` `home` `menu` `tv` `volume_up` `volume_down`
  - 媒体扩展键：`mute` `play_pause`
  - Chromecast / Google TV 专有键：`youtube` `netflix` `input` `star`

## 六、合法 `ButtonAction` 取值

- **基础与编辑**：`disabled` `returnKey` `shiftReturn` `commandReturn` `escape` `space` `tab` `deleteBackward` `commandDelete` `commandCopy` `commandPaste` `commandCut` `commandSelectAll` `commandUndo` `commandRedo` `commandFind` `commandSave` `commandRefresh` `nextTab` `previousTab` `commandMinimize` `commandClose` `commandQuit`
- **方向与滚动**：`arrowUp` `arrowDown` `arrowLeft` `arrowRight` `scrollUp` `scrollDown` `direct_passthrough`（仅支持 `up/down/left/right/ok` 单击）
- **系统与媒体**：`appSwitcher` `missionControl` `showDesktop` `notificationCenter` `spotlight` `spaceLeft` `spaceRight` `lockScreen` `screenshot` `contextMenu` `playPause` `previousCommandLeft` `nextCommandRight` `volumeUp` `volumeDown` `volumeMute` `brightnessUp` `brightnessDown`
- **常用语与自定义**：`openCommonPhrases` `textSnippet`（需 `phraseText`）`customShortcut`（需 `shortcut`）`openURL`（需 `urlString`）`toggleTemporaryVoiceShortcut`（循环切换向导已验证的语音集成模式，无需录入快捷键） `repeatSingleClick`（仅 `longPress`）
- **应用启动**：`openCustomApplication`（需 `applicationProfileID`），以及内置预设如 `openRemoteBuddy` `openClaude` `openChatGPT` `openCodex` `openCursor` `openVSCode` `openXcode` `openZed` `openGhostty` `openITerm2` `openTerminal` `openChrome` `openSafari` `openWeChat` `openWeCom` `openFeishu` `openDingTalk` `openSlack` `openFinder` 等。

## 七、修饰键 `modifierFlagsRawValue`（按需相加）

- `Command` = `1048576`
- `Shift` = `131072`
- `Control` = `262144`
- `Option` = `524288`
- `Fn` = `8388608`

例：`Cmd+Shift` = `1179648`，`Ctrl` = `262144`。

## 八、常用 `keyCode`

- 控制键：Return `36` · Tab `48` · Esc `53` · Delete `51` · Space `49`
- 方向键：左 `123` · 右 `124` · 下 `125` · 上 `126`
- 常用字符：J `38` · R `15` · C `8` · O `31` · G `5` · M `46` · I `34` · D `2` · N `45` · W `13` · `[` `33` · `]` `30` · `/` `44` · `1` `18`（Shift+1=`!`）· `2` `19`（Shift+2=`@`）

## 九、自定义快捷键示例

Ctrl+J（终端换行）：
```json
{"action":"customShortcut","shortcut":{"keyCode":38,"modifierFlagsRawValue":262144,"keyLabel":"^j"}}
```

菜单长按输入 `!`：
```json
{"longPress":{"action":"customShortcut","shortcut":{"keyCode":18,"modifierFlagsRawValue":131072,"keyLabel":"!"}}}
```
