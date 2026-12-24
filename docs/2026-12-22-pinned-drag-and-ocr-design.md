# ScrCtl 贴图自由拖动与实况文字识别设计方案

日期：2026-12-22

## 1. 背景与目标

ScrCtl 当前的桌面贴图功能（`PinnedImageWindowController`）存在两个明显短板：

1. **无法自由拖动**：贴图浮窗使用 `.borderless` + `.nonactivatingPanel` 承载 SwiftUI `NSHostingView`，仅依赖 `isMovableByWindowBackground = true`；SwiftUI 视图层会拦截鼠标按下事件，且默认 `constrainFrameRect` 会把窗口卡在菜单栏与屏幕边界内，导致用户无法顺畅把贴图拖到桌面任意位置或副屏。
2. **缺少文字识别与划选复制**：贴图仅支持静态查看、缩放与整图复制，无法直接像 macOS 实况文本那样用鼠标划选并复制截图中的文字。

本次迭代目标：

1. **任意位置自由拖动（支持多显示器）**：
   - 修复贴图浮窗拖动链路，改为原生 AppKit 鼠标拖拽跟踪，支持跨屏、越过菜单栏边界及贴边/半贴边自由摆放。
   - 同时保留滚轮与触控板双指捏合缩放，且严格保持图像原始宽高比，缩放后文字识别选区与图像像素始终精准对齐。
2. **开箱即用的实况文字识别与鼠标划选复制**：
   - 贴图创建后自动在后台完成本地离线 OCR（Apple Silicon 优先使用原生 `VisionKit` `ImageAnalyzer` + `ImageAnalysisOverlayView`，不支持实况文本的机型自动回退到 `Vision` `VNRecognizeTextRequest` + 自绘选字交互层）。
   - 智能分流交互：开启识字时（默认开启），鼠标移至文字区域自动切换输入光标，支持按下划选、双击选词、三击选行、右键拷贝与 `⌘C` 复制；移至空白/非文字区域或悬停工具栏左侧拖拽把手，直接拖动移动贴图；按住 `⌥ Option` 时在任意区域（含文字区）均可直接拖动贴图。
   - 悬停工具栏提供「文字识别开关」一键切回纯拖动模式，并提供「复制全部文字」一键提取整图文字。
3. **贴合直觉的快捷键与反馈**：
   - `⌘C` 智能区分：有选中文字时复制选中文字（不关闭贴图并弹 Toast 提示）；未选中文字时复制整图。
   - `⇧⌘C` 复制全部识别文字；`⌘A` 全选识别文字；`Esc` 优先取消文字选区，无选区时关闭贴图；`⌘W` 关闭贴图；`⌘+` / `⌘-` / `⌘0` 缩放与还原 100%。
   - 双击文字按系统习惯选词，双击空白处继续复制图片。

### 非目标与约束

- **完全本地离线识别**：全部文字识别基于 macOS 系统原生 `VisionKit` / `Vision` 框架完成，不上传网络、不引入第三方模型依赖。
- **不破坏现有暗房视觉语言**：隐藏系统实况文本自带的蓝色右下角悬浮按钮，统一收口到 ScrCtl 的 Darkroom（精密暗房）悬停工具栏与连续曲率圆角（`style: .continuous` / `cornerCurve = .continuous`）。
- **保持多贴图并发独立**：支持同时在桌面固定多张贴图，每张贴图的 OCR 任务、识字开关、选区与缩放状态彼此独立；关闭贴图时立即取消未完成的后台识别任务。

---

## 2. 架构与核心模块设计

### 2.1 本地文字识别服务（`Sources/Core/ImageOCRService.swift`，新增）

- `RecognizedTextLine`：表示一行识别结果（`text: String`、`normalizedBoundingBox: CGRect`，归一化 `[0, 1]` 坐标系，左下原点，兼容 AppKit 与 Vision 坐标）。
- `PinnedImageOCRResult`：封装一次完整分析输出：
  - `visionKitAnalysis: AnyObject?`（主线程使用，实际为 `VisionKit.ImageAnalysis`）
  - `fullText: String`（完整识别文本，优先取 `ImageAnalysis.transcript`，回退路径按视觉阅读顺序拼接）
  - `lines: [RecognizedTextLine]`（供回退交互层或测试使用）
  - `hasText: Bool`
- `ImageOCRService`：
  - `preferredLocales(supported:)`：优先选取 `["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]` 中被当前系统支持的语言，确保无论 macOS 系统界面语言是英文还是中文，中英混排截图都能高精度识别。
  - `analyze(image: CGImage) async -> PinnedImageOCRResult`：
    - 当 `ImageAnalyzer.isSupported == true` 时调用 `ImageAnalyzer().analyze(image, orientation: .up, configuration: config)`；
    - 不可用或发生不支持错误时自动回退到 `recognizeTextWithVision(image:)`（`VNRecognizeTextRequest`，`.accurate`，`automaticallyDetectsLanguage = true`，`usesLanguageCorrection = true`）。
  - 同步提供 `ClipboardService.copyText(_ text: String) -> Bool`（`Sources/Core/ClipboardService.swift`），静默写入纯文本到剪贴板，不抢占前台焦点。

### 2.2 贴图浮窗重构（`Sources/UI/PinnedImageWindowController.swift`）

将原「SwiftUI 整页承载 + `isMovableByWindowBackground`」升级为「AppKit 原生根视图 + 实况文本叠层 + 紧凑 SwiftUI 悬停工具栏」：

```text
PinnedFloatingPanel (NSPanel: [.borderless, .nonactivatingPanel], level: .floating)
 └── PinnedImageContentView (NSView, cornerRadius = 6, cornerCurve = .continuous)
      ├── imageView (NSImageView, scaleAxesIndependently, 严格跟随等比窗口尺寸)
      ├── liveTextOverlay (VisionKit.ImageAnalysisOverlayView, trackingImageView = imageView)
      │    └─ 回退：FallbackTextSelectionView（不支持 VisionKit 机型提供框选与复制）
      ├── zoomBadgeView (缩放时短暂浮现的等宽比例提示，如 125%，不拦截事件)
      └── toolbarHost (NSHostingView<PinnedHoverToolbarView>, sizingOptions = [], 悬停显示)
```

#### 关键机制拆解

1. **自由拖动与多屏边界放开**
   - `PinnedFloatingPanel` 重写 `constrainFrameRect(_:to:)` 直接返回 `frameRect`，并设置 `hidesOnDeactivate = false`，避免系统把贴图硬卡在菜单栏下方或在切换应用时隐藏。
   - `PinnedImageContentView` 在 `mouseDown` / `mouseDragged` / `mouseUp` 中基于 `window.convertPoint(toScreen: event.locationInWindow)` 记录起点与位移，直接驱动 `window.setFrameOrigin(...)`：
     - 移动超过 `2pt` 立即进入拖拽态并切换 `.closedHand` 光标，支持跨任意主副屏与负坐标空间顺滑拖拽；
     - 未超过 `2pt` 的单击在空白处自动清空已有文字选区；
     - 双击空白处继续触发复制图片；
     - 按住 `⌥ Option` 键时，即使起点位于文字区域也直接拖动窗口。

2. **智能事件分流（文字划选 vs 窗口拖动）**
   - `PinnedImageContentView.hitTest(_:)` 按优先级路由：
     1. 命中悬停工具栏左侧 **6 点拖拽把手** → 返回 `self`，保证即使整张截图 100% 铺满密集文字，也可随时拖动；
     2. 命中悬停工具栏其余按钮区域 → 交给 `toolbarHost` 响应按钮点击；
     3. 开启识字、已完成识别且包含文字、且未按住 `⌥ Option` 时：将点转换到 `liveTextOverlay`，调用 `liveTextOverlay.hasText(at:)`（并兼顾活跃选区右键）；命中文字则返回 `liveTextOverlay`（光标变 I 型，原生支持划选、双击选词、三击选行、右键拷贝）；
     4. 其余非文字区域（或关闭识字开关 / 图像无文字）→ 返回 `self` 执行窗口拖动与空白处双击复制图片。

3. **等比缩放与选区精准对齐**
   - 修复原缩放逻辑中对宽/高分别 `max(60, ...)` 导致细长图缩小时被拉伸变形的问题：改为统一按等比缩放范围 `[minScale, 3.0]` 计算 `newSize`，始终维持精确的 `logicalSize` 宽高比。
   - `PinnedImageContentView.layout()` 同步更新 `imageView.frame`、`liveTextOverlay.frame`，并调用 `liveTextOverlay.setContentsRectNeedsUpdate()`；同时实现 `ImageAnalysisOverlayViewDelegate.contentsRect(for:)` 返回单位矩形 `(0, 0, 1, 1)`，确保任意缩放比例下文字热区与高亮选区像素级贴合。
   - 支持滚轮缩放、触控板双指捏合（`magnify(with:)`）及 `⌘+` / `⌘-` / `⌘0` 快捷键。

4. **悬停工具栏与右键菜单**
   - 悬停工具栏（顶部右侧，连续曲率圆角 `DarkroomTheme.panelRadius`）：
     - 常规宽度（`>= 204pt`）：`[拖拽把手] [识字开关] [复制全部文字] | [编辑] [保存] [复制图片并关闭] [关闭]`
     - 极窄贴图（`< 204pt`）：自动切换紧凑形态保留核心按钮（`[识字开关] [复制全部文字] [复制图片并关闭] [关闭]`），其余动作可在右键菜单调用，缩放放大后自动展开完整工具栏。
   - 右键菜单：
     - 在文字区域右键时通过 `overlayView(_:updatedMenuFor:for:at:)` 保留系统原生「拷贝 / 全选 / 查询 / 翻译」，并在分隔线后追加贴图动作（复制全部文字、复制图片、开启/关闭划选文字、还原 100% 大小、进入编辑、保存图片、关闭贴图）；
     - 在空白区域右键时通过 `menu(for:)` 展示同一套贴图快捷菜单。

5. **无激活浮窗键盘快捷键**
   - `PinnedFloatingPanel` 在 `sendEvent` 收到鼠标按下时 `orderFront(nil)` 并 `makeKey()`；
   - 重写 `performKeyEquivalent(with:)` 与 `keyDown(with:)`，显式处理 `⌘C`（智能复制选中文字 / 图片）、`⇧⌘C`（复制全部文字）、`⌘A`（全选识别文字）、`Esc`（先清选区再关窗口）、`⌘W`、`⌘+`/`⌘-`/`⌘0`，不依赖主菜单栏（`LSUIElement = true` 下同样稳定可用）。

---

## 3. 截屏完成页与图片编辑窗口直接选字扩展

将 `VisionKit` (`ImageAnalysisOverlayView`) + `Vision` 回退层抽离为统一组件 `Sources/UI/LiveTextSelectionOverlayView.swift`，同步接入全部三类图像展示页面：

1. **桌面贴图浮窗（`PinnedImageWindowController`）**：自由跨屏拖动、无边缘卡死、自动识字、悬停工具栏拖拽把手与识字开关。
2. **截屏框选完成页（`FreezeCaptureOverlayController` / `FreezeOverlayCanvasView`）**：
   - 框选区域或单击选中窗口进入 `.selected` 态（及后台无遮挡窗口图就绪）后，自动在后台对选区图像执行离线 OCR；调整选区大小或移动选区时自动取消旧任务并在松手后重新识别。
   - 未启用标注工具（`activeTool == nil`）时，鼠标移到选区内文字区域直接变为输入光标并支持划选、双击选词、右键拷贝与 `⌘C` 复制（保持截屏界面开启，并在 `.screenSaver + 1` 窗口层级弹出复制成功 Toast，不被截屏蒙层遮挡）；拖动手柄、拖动空白区域或按住 `⌥ Option` 依然正常缩放/移动选区。
   - 一旦点击任意标注工具（矩形、椭圆、直线、箭头、画笔、马赛克、文字），自动暂停文字选区并清掉高亮，标注流畅不冲突；取消标注工具后自动恢复直接选字。
   - 识别到文字时，浮动工具栏自动亮出「复制全部文字 (`⇧⌘C`)」图标按钮（无文字时不占工具栏宽度）。
   - `Esc` 在存在文字选区时优先取消选区，无选区时按原逻辑关闭截屏；`⌘C` 有选字时复制文字、无选字时照常复制截图并关闭；`⌘A` 全选识别文字。
3. **滚动长图 / 本地图片编辑窗口（`ScreenshotEditorWindowController`）**：
   - 打开图片、滚动长图或贴图进入编辑后自动后台识字；执行 90° 旋转、裁剪或几何撤销/重做后自动重新识字；任意缩放比例（25%–300%）下文字热区同步对齐。
   - 未选标注工具且未处于裁剪模式时，可直接在画布上划选复制文字；`⌘C` / `⇧⌘C` / `⌘A` / `Esc` 与工具栏「复制全部文字」行为与截屏页完全一致。

---

## 4. 工程配置与调用接入

1. **`project.yml`**：在 `ScrCtl` 目标依赖新增 `VisionKit.framework` 与 `Vision.framework`，执行 `xcodegen generate` 同步 Xcode 工程。
2. **`Sources/UI/ToastHUDController.swift`**：支持按需指定 `level: NSWindow.Level`（默认 `.floating`），截屏完成页复制文字时使用 `.screenSaver + 1` 确保 Toast 悬浮在全屏截屏蒙层之上。
3. **`Sources/App/AppDelegate.swift`**：在 `pinImage(_:atAppKitRect:)` 与 `startFrozenScreenshot(mode:)` 中接入 `onCopyText` 回调，统一给出轻量字数预览 Toast 提示。

---

## 5. 验证与验收计划

1. **单元测试（`Tests/ScrCtlTests/PinnedImageAndOCRTests.swift`，新增）**：
   - `ImageOCRService` 中英文合成文字图识别准确性与首选语言过滤验证；
   - `PinnedImageWindowController` 自由拖动（负坐标/跨屏/突破菜单栏）、等比缩放对齐、智能分流、快捷键与多贴图独立性验证；
   - `FreezeOverlayCanvasView` 截屏框选完成后的直接选字命中、标注工具让位、移动/缩放选区重跑、`⌘C` / `⇧⌘C` / `⌘A` / `Esc` 智能分流验证；
   - `ScreenshotEditorWindowController` 自动识字、缩放对齐、工具/裁剪互斥与文字提取验证。
   - 全量回归既有测试套件，确保零回归。
2. **构建签名与本机部署**：
   - 执行 `./Scripts/deploy_to_applications.sh`（使用本机稳定 Apple Development 证书签名，替换 `/Applications/ScrCtl.app` 并启动）。
3. **本机实机交互验收**：
   - 使用临时生成的中英文混排测试图片实机验证编辑器窗口、贴图浮窗（拖动、缩放、鼠标划选复制、复制全部文字、开关识字）以及截屏主流程。
