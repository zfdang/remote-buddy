# 移植来源和许可

迁入日期：2026年10月11日。

上游： https://github.com/HD838A/remote-mic-app

本地迁入基线：`cae2a23804506538c31003d14ec3239379da66c1`。本次读取其已提交的 Sources 和 Resources；未复制 `.git`、未提交的 `.omc`、私有包、发布凭据或原产品受限图标及遥控器照片。

代码保留原作者及第三方版权。本次修改包括独立产品命名与 Bundle ID、移除原品牌资产、切断统计与回眸执行路径、停用日志上传和上游服务接入、简化公开构建、独立驱动身份与原创图标。原始声明保存在 upstream-copyright.md 和 upstream-logo-license.md；其中原仓库相对链接仅作为历史来源记录，不是本仓库的链接。

源码按 GPL-3.0-only 发布。第三方清单保留原始来源信息，应结合实际发行内容阅读。未构建的 Apple 扩展与私有适配器不代表本产品已经支持相关设备。

每个发行版必须同时提供对应 App 源码、构建和安装脚本，以及实际分发驱动的 BlackHole v0.7.3 源码、device-usb.patch 和必要许可文本，不能只发布此仓库的链接而遗漏驱动源码。Sparkle 采用 MIT；其打包组件还包括单独许可，需随完整框架保留许可。BlackHole 与其他 GPL 来源按相应要求处理。

程序图标和菜单栏图标基于项目原创素材（与上游同名的 `Resources/AppIcon.png` / `Resources/AppIcon.icns` 为本项目重新创作并随源码按 `GPL-3.0-only` 授权的全新资产），由 `scripts/generate-icons.py` 生成，未使用原品牌图形。

设置向导截图位于 `Resources/Onboarding`，包括从上游继承的图片以及本项目重新截取或生成的微信、豆包、网易叭哥说与 Voice Buddy 浅色图片；保留上游图片的来源归属，不把全部现有截图都归为上游素材。未使用其受限 App Logo 或遥控器产品照片。小米遥控器图是基于本项目按键布局参考生成的无品牌写实渲染；GY3LE 与 Siri Remote 使用原创 SVG 示意图及 PNG 缩略图。G9N9N 使用项目维护者提供的实物照片，抠去背景后保存为 `Resources/ChromecastG9N9NPhoto.png`，机身下方增加了“Remote Buddy / 遥控搭子”文字。设备页的 `g9n9j-in-hand.jpg`、`mi-vs-g9n9n.jpg` 和 `mi-vs-g9n9n-birdview.jpg` 也由项目维护者实际拍摄并提供，未取自厂商产品图库。`scripts/generate-remote-layout-reference.swift` 仅生成小米布局参考，不覆盖成品；按键位置与映射连线共用归一化坐标。提示词及维护说明见 [artwork.md](artwork.md) 与 [示意图说明](../Resources/RemoteIllustrations/README.md)。构建及安装包检查会验证截图与示意图完整性。

网页 `pages/assets/screenshots` 的中英文界面与向导 JPEG 截图已由 `scripts/generate-website-screenshots.py` 统一从当前源码的 Debug App 渲染生成（`1380px` 宽度，4:4:4 高质量 JPEG）；设备选择截图同步展示 GY3LE 和 Siri Remote 尚不支持。渲染使用隔离设置与示例设备、权限及驱动状态，不读取个人设置；G9N9N 按键页展示型号默认映射及适用应用栏，向导语音热键页展示当前默认热键 `Ctrl (^) + Shift (⇧) + R`。渲染画面用于说明界面，不构成硬件或语音验收证据。

中文官网的 `connection-zh.jpg` 来自维护者于 2026-11-29 提供的截图，展示实机连接的 G9N9N（HID 0x0110，固件 26.2）。

腾讯Chatterfly 的两张浅色向导截图由维护者于 2026-11-18 提供，分别展示语音快捷键与全局可用设置、Remote Buddy Mic 选择。设置截图裁去含商标与账号的侧栏，最长边不超过 1600 像素，以压缩 JPEG 保存；深色界面回退到同一浅色截图。

豆包和微信输入法的两张选麦截图由维护者于 2026-11-29 提供，裁取设置区域，保留原图中标出的「自动检测」和 Remote Buddy Mic。

Typeless 的中英文快捷键设置与选麦设置共四张浅色截图由维护者于 2026-11-29 提供，最长边缩放至 1600 像素以压缩 JPEG 保存（`typeless-settings-{zh,en}-light.jpg` 与 `typeless-input-microphone-{zh,en}-light.jpg`），深色界面回退到对应语言的浅色截图。

Wispr Flow 的快捷键与选麦截图由维护者于 2026-11-30 提供，保留原图标注，最长边不超过 1600 像素，以压缩 JPEG 保存（`wispr-flow-settings-light.jpg` 与 `wispr-flow-input-microphone-light.jpg`）。中英文向导在浅色和深色界面共用这两张英文截图。

2026-11-30 更新了官网的中英文界面与向导截图。`integration-{zh,en}.jpg` 和 `wizard-tool-{zh,en}.jpg` 从当前 Remote Buddy 源码渲染，展示选中 Wispr Flow 的设置页和快捷键指引。

2026-12-03 将中英文 README 的界面预览更新为维护者提供的四张完整窗口截图（保留 macOS 窗口边框与圆角，不裁切，等比缩放至 1280×969 像素）：`readme-general.jpg`、`readme-connection.jpg`（展示实机连接的 G9N9N，HID 0x0110，固件 26.2）、`readme-integration.jpg`（展示当前工具为微信输入法）与 `readme-mapping.jpg`（展示 G9N9N 的 Chrome 应用预设）。

2026-11-29 版中文官网使用了维护者提供的按键映射截图，展示 G9N9N 的 Chrome 应用预设。

2026-12-18 更新了官网和两份 README 的界面预览。中英文 README 各自引用同语言的官网截图，替换了原先共用的四张独立截图。`scripts/generate-website-screenshots.py` 从当前 macOS 应用源码渲染 1380 × 1044 像素的截图，使用示例设备和权限状态。设置和向导选用 Voice Buddy（语音搭子），按键映射展示 G9N9N 的全局默认配置。
