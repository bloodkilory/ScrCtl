<p align="center"><img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" alt="ScrCtl icon"></p>
<h1 align="center">ScrCtl</h1>
<p align="center"><b>原生轻量 macOS 截图、标注、滚动长图与录屏工具。</b><br>Native macOS screenshot, annotation, scrolling capture, and screen recording utility.</p>
<p align="center">
<img src="https://img.shields.io/badge/macOS-15%2B-111827?logo=apple&logoColor=white" alt="macOS 15+">
<img src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-06b6d4" alt="Universal binary">
<img src="https://img.shields.io/badge/Swift-6%20Native-f97316?logo=swift&logoColor=white" alt="Native Swift">
<a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-8b5cf6" alt="MIT License"></a>
</p>
<p align="center"><a href="#功能亮点">功能亮点</a> · <a href="#安装">安装</a> · <a href="#快捷键">快捷键</a> · <a href="#权限说明">权限说明</a> · <a href="#从源码构建">从源码构建</a></p>

---

ScrCtl 是一款常驻 macOS 菜单栏的原生截屏与录屏应用，采用 Swift + AppKit / SwiftUI 构建，无 Electron 依赖。支持瞬时冻结多屏截图、无遮挡窗口取景、自由标注、滚动长图拼接、桌面贴图、区域/窗口录屏（MP4 / GIF）以及本地图片快速编辑。

**v1.0.0 首个正式版**：完整包含截图、标注、滚动长图、贴图、MP4 / GIF 录屏与本地图片编辑能力；截图操作栏智能外置停靠并支持拖拽挪位与绘制自动隐藏，画笔采用温和曲线平滑保留自然手绘感。[下载正式版](https://github.com/bloodkilory/ScrCtl/releases/tag/v1.0.0)

## 功能亮点

- **瞬时冻结截图与窗口取景**：按下快捷键立即冻结多显示器画面；窗口模式自动识别悬停窗口，并后台截取不被遮挡的干净窗口画面。
- **不挡画面的悬浮操作栏**：
  - 优先停靠在截图框外（依次尝试选区下方 → 上方 → 右外侧 → 左外侧 → 紧凑外置），尽量避免侵入截图内容。
  - 全屏或大窗口截图被迫落入框内时，**开始划线、拉选框会自动淡出隐藏，松手立即恢复**；操作栏左侧带拖拽抓手，可随时拖到任意位置，双击抓手一键复位。
- **自然顺手的标注体验**：
  - 支持矩形、椭圆、直线、箭头、画笔、实时马赛克与纯透明无底框文字标注。
  - **温和曲线平滑**：画笔仅过滤鼠标/触控板抖动并平滑折角，保留手绘轮廓、拐角与起终点，不强行替换成死板几何图形。
  - **无极滑块与智能匹配**：按当前画布大小自动匹配默认笔触粗细和字号，同时支持无极滑块拖动、滚轮微调与一键恢复自动推荐。
- **滚动长图与桌面贴图**：框选区域后一键启动滚动截图，自动拼接长图并进入编辑器；截图与编辑结果均可一键贴图置顶在桌面上随时对照。
- **轻量录屏（MP4 & GIF）**：选区过程不冻结实时桌面；支持「社交标准（1080p）」与「高清画质（1440p）」两档压缩、系统声音采集以及 GIF 静止帧合并（超时自动无缝改存 MP4），停止录制后自动复制文件到剪贴板，可直接粘贴发送。
- **本地图片快速编辑**：集成到访达「打开方式」（不抢占默认预览应用），支持多窗口与拖放打开 PNG / JPG / WebP / HEIC / TIFF / BMP / GIF（首帧）/ ICO / AVIF，提供交互式裁剪、90° 旋转、标注及统一撤销重做。

## 安装

**系统要求：macOS 15.0 及以上**，DMG 内含 Apple Silicon 与 Intel 通用二进制。

1. 前往 **[Releases](https://github.com/bloodkilory/ScrCtl/releases/latest)** 页面下载 `ScrCtl-1.0.0-macOS-universal.dmg`。
2. 打开 DMG，将 **ScrCtl.app** 拖入 **Applications** 文件夹。
3. 从「应用程序」启动 ScrCtl，应用将常驻顶部菜单栏。

**首次打开提示无法验证开发者？** 当前社区构建使用 ad-hoc 签名，尚未经过 Apple Developer ID 公证。首次尝试打开后，在 **系统设置 → 隐私与安全性 → 仍要打开** 中允许运行即可，无需关闭 Gatekeeper。

下载后可对照 Release 中的 `SHA256SUMS.txt` 校验文件完整性：

```sh
shasum -a 256 ~/Downloads/ScrCtl-1.0.0-macOS-universal.dmg
```

## 快捷键

所有全局快捷键均可在菜单栏 **偏好设置与快捷键…** 中自定义。

### 全局操作

| 默认快捷键 | 功能 | 说明 |
| --- | --- | --- |
| `⇧⌘A` | 范围截图 | 冻结屏幕后拖选任意范围，支持标注与滚动长图 |
| `⇧⌘W` | 窗口选择截图 | 悬停识别窗口，单击选定并获取无遮挡画面 |
| `⇧⌘D` | 范围录屏 | 不冻结桌面，拖选区域录制 MP4 或 GIF |
| `⇧⌘Z` | 窗口选择录屏 | 选择实时窗口录制视频并自动复制文件 |

### 截图与图片编辑内常用快捷键

| 快捷键 | 作用 |
| --- | --- |
| `Enter` / `⌘C` | 完成标注并复制到剪贴板（录屏中按 `Enter` 停止并保存） |
| `⌘S` | 保存图片（本地文件直接安全覆盖原图，截图走另存为） |
| `⇧⌘S` | 另存为副本（图片编辑窗口） |
| `⌘Z` / `⇧⌘Z` | 撤销 / 重做 |
| `⌘L` / `⌘R` | 向左 / 向右旋转 90°（图片编辑窗口） |
| `[` / `]` | 微调当前笔触粗细或文字字号（图片编辑窗口） |
| `⌘+` / `⌘-` / `⌘0` | 放大 / 缩小 / 适应窗口（图片编辑窗口） |
| `Esc` | 退出当前操作或取消截图/录屏 |

## 权限说明

首次启动时可按内置的「权限检查与引导」逐项开启：

- **屏幕录制（必需）**：用于多屏冻结截屏、窗口取景、滚动长图与区域/窗口录屏。
- **辅助功能（推荐）**：用于增强跨应用窗口识别与快捷操作响应。
- **输入监控 / 麦克风（可选）**：分别用于辅助滚动监听与录屏麦克风解说。

仅通过访达「打开方式」或菜单栏「打开图片编辑…」编辑本地图片时，不依赖屏幕录制权限。

## 从源码构建

需要 macOS 15+ 与 Xcode 16+（若修改 `project.yml`，可配合 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 重新生成工程）。

```sh
# 运行全部单元测试
xcodebuild test -project ScrCtl.xcodeproj -scheme ScrCtl -derivedDataPath build.noindex -destination 'platform=macOS,arch=arm64'

# 编译 Release 并安装到 /Applications/ScrCtl.app
./Scripts/deploy_to_applications.sh

# 打包 Universal DMG 与 SHA256SUMS.txt（输出到 dist/）
./Scripts/package_release_dmg.sh 1.0.0
```

## 开源许可

本项目采用 [MIT License](LICENSE) 开源。
