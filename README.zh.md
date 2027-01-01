<p align="center"><img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" alt="ScrCtl macOS 截图与录屏工具图标"></p>
<h1 align="center">ScrCtl</h1>
<p align="center"><b>免费开源的原生 macOS 截图、离线实况识字、触控板签名、标注、滚动长图、桌面贴图与录屏工具</b><br>Free &amp; open-source native macOS screenshot, offline Live Text OCR, trackpad signature, annotation, scrolling capture, pin &amp; screen recorder (MP4 / GIF).</p>
<p align="center">
<img src="https://img.shields.io/badge/macOS-15%2B-111827?logo=apple&logoColor=white" alt="macOS 15+">
<img src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-06b6d4" alt="Universal binary">
<img src="https://img.shields.io/badge/Swift-6%20Native-f97316?logo=swift&logoColor=white" alt="Native Swift">
<a href="https://github.com/bloodkilory/ScrCtl/releases/latest"><img src="https://img.shields.io/badge/Release-v1.2.0-F59E0B" alt="Latest Release v1.2.0"></a>
<a href="https://github.com/jaywcjlove/awesome-mac/blob/master/README-zh.md#%E6%88%AA%E5%9B%BE%E5%B7%A5%E5%85%B7"><img src="https://img.shields.io/badge/Awesome%20Mac-Featured-fc60a8?logo=awesomelists&logoColor=white" alt="Featured in Awesome Mac"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-8b5cf6" alt="MIT License"></a>
</p>
<p align="center"><a href="README.md">English</a> · <a href="README.zh.md">中文</a> · <a href="https://bloodkilory.github.io/ScrCtl/zh/">项目主页</a> · <a href="#真机界面预览">真机截图</a> · <a href="#安装">安装下载</a> · <a href="#功能亮点">功能亮点</a> · <a href="#常见问题">常见问题</a> · <a href="#支持项目">请喝咖啡</a></p>
<p align="center">
<a href="https://bloodkilo.gumroad.com/l/scrctl-coffee"><img src="docs/assets/btn-coffee-zh.png" height="54" alt="在 Gumroad 请作者喝杯咖啡（$3+）"></a>
</p>

<p align="center">
<a href="docs/assets/screenshot-capture.png"><img src="docs/assets/screenshot-capture.png" width="840" alt="ScrCtl 真机界面 — 冻结截图、温和曲线平滑标注、外置悬浮操作栏与离线实况选字"></a>
<br><sub>macOS 真机实拍：多屏瞬时冻结截图 · 温和曲线平滑标注 · 外置智能操作栏 · 离线实况识字与克制悬浮提示</sub>
</p>

---

**ScrCtl** 是一款常驻 macOS 菜单栏的**免费开源（MIT）**原生截屏、识字、标注与录屏软件，完全采用 Swift 6 + AppKit / SwiftUI、系统原生 `ScreenCaptureKit` 与离线 `VisionKit` 构建，无 Electron、无订阅、无遥测追踪。

如果你在寻找一款比 macOS 系统自带截图更顺手，或希望用免费开源方案替代 **Shottr、CleanShot X、Snipaste** 的日常截图与录屏工作流，ScrCtl 将**多屏冻结截图、无遮挡窗口取景、离线实况文字识别（截图页 / 贴图 / 编辑器均支持直接划选复制）、触控板手写签名与多签名管理、矢量标注与马赛克、分页文档滚动长图拼接、可跨屏自由拖动的桌面贴图、MP4 / GIF 录屏**以及**本地图片多窗口编辑**集成在仅约 3.0 MB 的轻量通用安装包内。

**v1.2.0 正式发布**：已通过 **Apple Developer ID 签名与公证（Notarized）**，原生支持 Apple Silicon（M1 / M2 / M3 / M4）与 Intel 双架构；新增**触控板 1:1 绝对坐标手写签名（支持中文多笔画抬指续笔、`Shift` 悬停精准瞄准、`Enter / Esc` 键盘保存、多签名本地管理与无损等比缩放）**，并重构**分页文档滚动长图拼接引擎**（修复微信文档预览、PDF、Word/WPS 等带大块页尾留白与深色侧边栏页面的跨页拼接断层），并已被 [Awesome Mac](https://github.com/jaywcjlove/awesome-mac/blob/master/README-zh.md#%E6%88%AA%E5%9B%BE%E5%B7%A5%E5%85%B7) 收录。[下载 v1.2.0 安装包](https://github.com/bloodkilory/ScrCtl/releases/latest) · [查看在线主页](https://bloodkilory.github.io/ScrCtl/zh/) · [English Documentation](README.md)

## 真机界面预览

以下均为 macOS 真机实拍界面，完整呈现触控板手写签名、截图、MP4 / GIF 录屏、桌面贴图实况选字与本地图片编辑体验：

<table>
  <tr>
    <td colspan="2" valign="top">
      <a href="docs/assets/screenshot-signature.png"><img src="docs/assets/screenshot-signature.png" alt="ScrCtl 原生触控板 1:1 手写签名面板、多签名库操作栏与高清矢量落签"></a>
      <br><b>原生触控板 1:1 手写签名与多签名库（v1.2.0 新增）</b><br>
      <sub>画板虚线框与 Mac 物理触控板 1:1 绝对坐标对应，支持多笔画抬指续笔、按住 <code>Shift</code> 悬停精准瞄准与 <code>Enter / Esc</code> 键盘保存；多签名本地复用，落签后四角手柄无损等比矢量缩放。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-recording.png"><img src="docs/assets/screenshot-recording.png" alt="ScrCtl 实时区域录屏选区与 MP4/GIF 预备操作条"></a>
      <br><b>实时区域 / 窗口录屏（MP4 &amp; GIF）</b><br>
      <sub>选区不冻结实时桌面，预备条一键切换 MP4 / GIF、1080p 社交标准 / 1440p 高清画质与系统声音，按钮配克制悬浮提示。</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-recording-active.png"><img src="docs/assets/screenshot-recording-active.png" alt="ScrCtl 录屏进行中边界红框与实时计时悬浮控制条"></a>
      <br><b>录屏进行中悬浮控制条</b><br>
      <sub>清晰红框标记录制范围，底部轻量悬浮条实时计时；按 <code>Enter</code> 立即结束保存并自动复制视频文件到剪贴板。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-pin-ocr.png"><img src="docs/assets/screenshot-pin-ocr.png" alt="ScrCtl 桌面贴图自由拖动与 Apple VisionKit 离线实况划选文字"></a>
      <br><b>桌面贴图自由拖动 + 离线实况选字</b><br>
      <sub>Pin 到桌面后跨多屏任意拖动摆放；直接鼠标划选图片文字按 <code>⌘C</code> 复制，或点 <code>⇧⌘C</code> 一键提取全文。</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-editor.png"><img src="docs/assets/screenshot-editor.png" alt="ScrCtl 本地图片与长截图多窗口编辑界面"></a>
      <br><b>本地图片 &amp; 长截图多窗口编辑</b><br>
      <sub>独立深色暗房窗口支持裁剪、90° 旋转、矢量标注、打码与同步实况识字；<code>⌘S</code> 安全覆写原图，<code>⇧⌘S</code> 另存副本。</sub>
    </td>
  </tr>
</table>

## 功能亮点

- **瞬时冻结多屏截图与无遮挡窗口取景**：按下快捷键立即冻结多显示器画面，轻松定格悬停菜单与瞬态界面；窗口模式自动高亮悬停窗口，并在后台抓取不被其他窗口遮挡的干净画面。
- **离线实况文字识别（Live Text OCR）**：基于系统原生 `VisionKit`（含 `Vision` 自动兜底），全程本地离线识别中英文，**无需联网**：
  - **三端均可直接鼠标划选**：无论是在**截图完成后的选区页面**、**Pin 到桌面的贴图窗口**，还是**本地图片 / 长截图编辑器**中，均可直接用鼠标拖选任意文字并按 `⌘C` 复制（未选文字时 `⌘C` 自动回退为复制图片），按 `⇧⌘C` 一键复制全部文字，按 `⌘A` 全选识别文字。
  - **标注与选字无缝协同**：未选中标注工具时自由划选文字；切换任意画笔/形状工具立即进入标注，互不抢鼠标事件。
- **不挡画面的智能悬浮操作栏与克制悬浮提示**：
  - 自动按 **选区下方 → 上方 → 右外侧 → 左外侧 → 紧凑外置** 的顺序优先将操作栏放在截图框外，最大限度减少遮挡。
  - 全屏或最大化窗口截图被迫落入框内时，**按下鼠标划线或拉选框即自动淡出隐藏，松手立即恢复**；操作栏最左侧提供拖拽抓手，可随时拖到屏幕任意角落，双击抓手一键复位。
  - 所有工具栏按钮均配备克制小巧的暗房风格悬浮说明与快捷键徽标（自动避开屏幕边缘与二级样式栏）。
- **顺手的标注工具与温和曲线平滑**：
  - 内置矩形、椭圆、直线、箭头、画笔、实时像素马赛克与纯透明无底框文字输入（原生兼容中文输入法）。
  - **Shottr 风格温和曲线平滑**：画笔松手仅滤除鼠标/触控板抖动并轻度顺滑曲线，忠实保留手绘圈、下划线、方框与打勾的自然轮廓和拐角，不强行替换成死板几何图形。
  - **无极滑块与智能笔触匹配**：根据截图或图片尺寸自动匹配默认笔触粗细和文字字号，同时支持无极滑块拖动、鼠标滚轮微调与一键恢复自动推荐。
- **原生触控板手写签名与多签名管理（v1.2.0 新增）**：
  - **1:1 物理触控板坐标映射与自由续笔**：直接识别 Mac 触控板手指滑动轨迹生成带笔锋轻重的矢量签名，画板虚线框与物理触控板 1:1 对应，内置 4×2 淡灰参考线与抬指落点锚标，天然支持中文姓名多笔画抬指续写，免疫轻点误触；按住 `Shift` 可悬停瞄准笔画交点后松手无缝落墨，写完直接按 `Enter` 或 `Esc` 键盘保存，同时兼容「鼠标手写」兜底。
  - **多签名本地管理与无损缩放**：支持本地保存多个常用签名、随时切换/删除；插入时自动落在当前可见视口中央（长截图翻到第二页签字直接出现在眼前），支持拖拽挪位、四角手柄严格等比高清矢量缩放、独立墨色记忆与完整撤销/重做。
- **分页文档滚动长图拼接与自由拖动桌面贴图**：框选长页面区域后点击滚动按钮，滚动鼠标即可自动实时拼接长图并进入编辑；全新垂直梯度纹理匹配与页边距感知固定栏引擎，稳定跨越 `.docx` / PDF / WPS 等分页留白与页间黑缝，并在 Retina 2x 下提供 1 像素级精校；截图或编辑结果一键 Pin 到桌面置顶显示，**支持跨多显示器任意位置拖动摆放**、滚轮 25%–300% 等比缩放、双击复制图片，以及直接划选复制文字。
- **实时区域 / 窗口录屏（MP4 & GIF）**：录屏选区不冻结实时桌面；内置「社交标准（1080p）」与「高清画质（1440p）」两档 H.264 压缩预设、系统声音录制以及 GIF 静止帧自动合并（超时自动无缝改存 MP4）；停止录屏后自动复制文件到剪贴板，可直接粘贴到微信、飞书、Slack 等聊天软件。
- **轻量本地图片编辑**：集成到访达右键「打开方式」（不抢占系统默认「预览」），支持多窗口与拖放打开 PNG / JPG / WebP / HEIC / TIFF / BMP / GIF（首帧）/ ICO / AVIF，自动处理 EXIF 方向，支持交互式裁剪、90° 旋转、标注、实时识字与统一撤销/重做。

## 与常见 macOS 截图工具的定位对照

| 能力 | ScrCtl | macOS 自带截图 | 常见商业 / 闭源工具（如 CleanShot X / Shottr / Snipaste） |
| --- | --- | --- | --- |
| 开源与授权 | **免费开源（MIT）** | 系统内置闭源 | 闭源，部分高级功能需付费或订阅 |
| 原生体积与技术栈 | Swift 6 + AppKit / ScreenCaptureKit / VisionKit（DMG 约 3.0 MB） | 系统原生 | 原生或跨端，体积与策略各异 |
| 多屏冻结截图 + 标注 + 马赛克 | **支持（外置操作栏 + 绘制自动隐藏 + 温和曲线平滑）** | 仅基础标注 | 多数支持基础标注 |
| 原生触控板手写签名与多签名库 | **支持（1:1 绝对坐标续笔 + `Shift` 悬停瞄准 + 多签名无损缩放）** | 仅系统「预览」支持 | 极少内置 |
| 离线实况选字 / OCR 提取文字 | **支持（截图页 / 贴图 / 编辑器均支持直接划选）** | 仅系统「预览」内支持 | 部分付费版或单独工具支持 |
| 滚动长图拼接 | 支持 | 不支持 | 部分付费版或特定工具支持 |
| 桌面贴图置顶与跨屏自由拖动 | **支持（自由拖动 + 缩放 + 划选文字）** | 不支持 | 需单独使用贴图工具或商业套件 |
| 区域 / 窗口录屏（MP4 + GIF） | 支持（自动压缩并复制文件） | 仅录 MOV，不支持 GIF | 仅部分商业套件集成 |
| 本地图片打开 / 裁剪 / 旋转编辑 | 支持（访达「打开方式」多窗口） | 需另开「预览」 | 多数聚焦截图本身 |

## 安装

**系统要求：macOS 15.0 及以上**，DMG 内含 Apple Silicon（M 系列芯片）与 Intel 通用二进制。

1. 前往 **[Releases](https://github.com/bloodkilory/ScrCtl/releases/latest)** 页面下载 `ScrCtl-1.2.0-macOS-universal.dmg`（已通过 Apple Developer ID 签名与公证）。
2. 打开 DMG，将 **ScrCtl.app** 拖入 **Applications** 文件夹。
3. 从「应用程序」启动 ScrCtl，应用将常驻顶部菜单栏。

下载后可对照 Release 中的 `SHA256SUMS.txt` 校验安装包完整性：

```sh
shasum -a 256 ~/Downloads/ScrCtl-1.2.0-macOS-universal.dmg
```

## 快捷键

所有全局快捷键均可在菜单栏 **偏好设置与快捷键…** 中自由修改。

### 全局操作

| 默认快捷键 | 功能 | 说明 |
| --- | --- | --- |
| `⇧⌘A` | 范围截图 | 冻结屏幕后拖选任意范围，支持标注、贴图与滚动长图 |
| `⇧⌘W` | 窗口选择截图 | 悬停识别窗口，单击选定并获取无遮挡干净画面 |
| `⇧⌘D` | 范围录屏 | 不冻结桌面，拖选区域录制 MP4 或 GIF |
| `⇧⌘Z` | 窗口选择录屏 | 选择实时窗口录制视频并自动复制文件到剪贴板 |

### 截图、桌面贴图与图片编辑内常用快捷键

| 快捷键 | 作用 |
| --- | --- |
| `⌘C` | 智能复制：有划选文字时仅复制文字，否则复制图片到剪贴板 |
| `⇧⌘C` | 一键复制图中全部识别文字（离线 OCR） |
| `⌘A` | 全选图中已识别文字 |
| `Enter` | 完成标注并复制图片到剪贴板（录屏中按 `Enter` 停止并保存） |
| `⌘S` | 保存图片（本地文件直接安全覆盖原图，截图走另存为） |
| `⇧⌘S` | 另存为副本（图片编辑窗口） |
| `⌘Z` / `⇧⌘Z` | 撤销 / 重做 |
| `⌘L` / `⌘R` | 向左 / 向右旋转 90°（图片编辑窗口） |
| `[` / `]` | 微调当前笔触粗细或文字字号（图片编辑窗口） |
| `⌘+` / `⌘-` / `⌘0` | 放大 / 缩小 / 恢复缩放（贴图与图片编辑窗口） |
| `Shift`（触控板签名） | 悬停瞄准笔画交点而不落墨，松手无缝续笔 |
| `Esc` | 清空文字选区、退出当前操作或取消截图/录屏 |

## 权限说明

首次启动时可按内置的「权限检查与引导」逐项开启：

- **屏幕录制（必需）**：用于多屏冻结截屏、窗口取景、滚动长图与区域/窗口录屏。
- **辅助功能（推荐）**：用于增强跨应用窗口识别与快捷操作响应。
- **输入监控 / 麦克风（可选）**：分别用于辅助滚动监听与录屏麦克风解说。

仅通过访达「打开方式」或菜单栏「打开图片编辑…」编辑本地图片时，不依赖屏幕录制权限。

## 常见问题

### 首次打开会触发 Gatekeeper“无法验证开发者”提示吗？

从 `v1.1.0` 起，官方 Release 安装包均已使用 **Apple Developer ID 证书签名并完成 Apple 公证（Notarized）**，下载后直接拖入「应用程序」即可运行。如果你是从源码本地无证书自行编译，首次打开时可在 **系统设置 → 隐私与安全性 → 仍要打开** 中放行。

### 如何用 Mac 触控板给截图或合同文档手写签名？

在截图操作栏或本地图片编辑器中点击**签名**图标，再点 **+ 新建签名**。画板虚线框与 Mac 物理触控板 1:1 绝对坐标对应，支持中文姓名多笔画抬指续写，按住 `Shift` 可悬停瞄准落点后松手落墨，写完直接按 `Enter` 或 `Esc` 键盘保存进本地签名库；落签后可自由拖动并用四角手柄无损等比缩放。

### 如何在 Mac 上截取滚动长图？

按 `⇧⌘A`（范围截图）或 `⇧⌘W`（窗口截图）选定需要截取的滚动区域后，点击悬浮操作栏中的**滚动截图**图标，然后匀速向下滚动目标窗口，ScrCtl 会实时拼接画面；完成后按 `Esc` 即可自动进入编辑器进行标注、复制或保存。

### 全屏截图时，操作栏挡住要标注的内容怎么办？

ScrCtl 会优先将操作栏放在截图框外部；当全屏或最大化窗口四周确实没有空间时，你可以按住操作栏最左侧的点阵抓手将它拖到任意不挡事的位置（双击抓手复位）。此外，在选区内按下鼠标划线或拉选框时，位于框内的操作栏会自动淡出隐藏，松手立即恢复。

### 如何录屏导出 GIF 并直接粘贴到微信或飞书？

按 `⇧⌘D`（范围录屏）或 `⇧⌘Z`（窗口录屏）选好区域后，在下方预备条切换格式为 **GIF**（或 **MP4**）并点击「开始录制」。录完按 `Enter` 停止后，ScrCtl 会自动压缩合并静止帧并将文件复制到剪贴板，切到聊天框直接按 `⌘V` 即可发送。

### 支持 Apple Silicon 和 Intel Mac 吗？

支持。Release 提供的 `ScrCtl-1.2.0-macOS-universal.dmg` 为 `arm64` + `x86_64` 通用二进制，兼容 Apple Silicon（M1 / M2 / M3 / M4）与 Intel Mac（需 macOS 15.0 及以上）。

## 从源码构建

需要 macOS 15+ 与 Xcode 16+（若修改 `project.yml`，可配合 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 重新生成工程）。

```sh
# 运行全部单元测试
xcodebuild test -project ScrCtl.xcodeproj -scheme ScrCtl -derivedDataPath build.noindex -destination 'platform=macOS,arch=arm64'

# 编译 Release 并安装到 /Applications/ScrCtl.app
./Scripts/deploy_to_applications.sh

# 打包 Universal DMG 与 SHA256SUMS.txt（输出到 dist/）
./Scripts/package_release_dmg.sh 1.2.0
```

## 更新动态

新版本发布、演示短片与其他小工具动态：[Bluesky](https://bsky.app/profile/miravalebuilds.bsky.social) · [YouTube](https://www.youtube.com/@miravalebuilds)

## 支持项目

ScrCtl 坚持**免费开源（MIT）**、无订阅、无遥测追踪，且所有官方安装包均自费通过 **Apple Developer ID 签名与公证**，确保下载后开箱即用。

如果 ScrCtl 帮你在日常截图、识字或录屏中省下了时间，欢迎在 [Gumroad 请我喝杯咖啡](https://bloodkilo.gumroad.com/l/scrctl-coffee)（提供 3 / 5 / 10 美元档位并支持自定义金额，支持信用卡与 Apple Pay）。你的自愿赞赏将用于分摊每年 99 美元的 Apple 开发者年费与持续维护更新；点一颗 Star 或推荐给朋友同样是最好的鼓励！

<p>
<a href="https://bloodkilo.gumroad.com/l/scrctl-coffee"><img src="docs/assets/btn-coffee-zh.png" height="54" alt="在 Gumroad 请作者喝杯咖啡（$3+）"></a>
</p>

## 开源许可

本项目采用 [MIT License](LICENSE) 开源。
