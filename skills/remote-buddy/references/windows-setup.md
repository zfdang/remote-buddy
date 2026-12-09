# Windows 安装、权限与环境配置

Windows 10/11 使用同源开源项目 **[Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows)**（基于 .NET 10 LTS C# / WPF + VB-CABLE 构建，支持 ATVV 协议与 G9N9N / 小米遥控器等设备按键映射）。

## 一、环境检查与安装

### 1. 检查基础运行环境（PowerShell）

```powershell
# 检查系统架构与版本
[System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
(Get-CimInstance Win32_OperatingSystem).Caption

# 检查是否已安装 .NET 10 Desktop Runtime
dotnet --list-runtimes 2>$null | Select-String "WindowsDesktop.App 10"

# 检查是否已安装 VB-CABLE 虚拟音频设备
Get-PnpDevice -Class AudioEndpoint -Status OK 2>$null |
  Where-Object { $_.FriendlyName -match "CABLE" } |
  Select-Object FriendlyName, Status
```

### 2. 下载与安装步骤

1. **安装虚拟麦克风驱动（VB-CABLE）**：
   - 若上方未检测到 `CABLE Input` / `CABLE Output`，引导用户安装 VB-CABLE（需要管理员 UAC 授权，安装后建议重启或重新检查音频设备）。
2. **安装 .NET 10 Desktop Runtime**（如安装包未自包含运行时且本机未安装）。
3. **下载 Remote Buddy for Windows**：
   - 前往 `https://github.com/zfdang/remote-buddy-windows/releases` 下载最新版本并安装/解压运行。

---

## 二、Windows 权限与系统设置

Windows 无需像 macOS 那样逐项授予 TCC 辅助功能/输入监控权限，但需确认以下几项系统设置：

| 检查项 | 说明 | 快速打开命令（PowerShell / Win+R） |
|---|---|---|
| **蓝牙配对** | 先在 Windows 蓝牙设置中完成遥控器配对（配对组合键见 `devices/<设备>.md`） | `Start-Process ms-settings:bluetooth` |
| **麦克风隐私权限** | 确保「允许桌面应用访问你的麦克风」已开启，否则输入法无法接收虚拟麦克风音频 | `Start-Process ms-settings:privacy-microphone` |
| **声音输入/输出设备** | 确认 VB-CABLE 未被禁用，且系统默认扬声器未被意外改成 `CABLE Input` | `Start-Process ms-settings:sound` |

### 权限与拦截排障

1. **UAC 提权问题（管理员窗口无响应）**：
   - 在 Windows 上，如果当前前台窗口是以「管理员身份」运行的（例如管理员终端/任务管理器），普通权限运行的 Remote Buddy 发送模拟按键会被 UIPI 拦截。需要控制管理员窗口时，应以管理员权限运行 Remote Buddy。
2. **SmartScreen 拦截**：
   - 开源安装包若触发 Windows Defender SmartScreen，点击「更多信息 → 仍要运行」继续。
3. **输入法音频源**：
   - 在语音输入工具中选择 **CABLE Output (VB-Audio Virtual Cable)**（或自动检测，视工具支持情况而定），不要把系统默认播放设备长期留在 `CABLE Input` 上以免电脑没声音。

---

## 三、按键映射与分应用配置

- 推荐的按键分配逻辑（全局基线 + 各设备物理键位差异 + 分应用覆盖思路）可直接参考本 Skill 的 `mappings/default.md`、`devices/` 和 `apps/`。
- **跨平台快捷键差异注意**：
  - macOS 的 `Command (⌘)` 组合键在 Windows 上通常对应 `Ctrl`（例如 `Cmd+W` → `Ctrl+W`、`Cmd+N` → `Ctrl+N`、`Cmd+Shift+I` → `Ctrl+Shift+I`）。
  - macOS 的 `CFBundleIdentifier` 在 Windows 上对应目标应用的可执行文件名/进程名（如 `WeChat.exe`、`Claude.exe`、`chrome.exe`）。
- **配置方式**：
  - `references/macos-mapping-schema.md` 仅适用于 macOS 版的 `UserDefaults` plist 存储；在 Windows 端请直接在 Remote Buddy for Windows 设置界面的「按键映射」中按推荐方案配置，或对照 Windows 仓库当前的配置文件格式进行编辑。
