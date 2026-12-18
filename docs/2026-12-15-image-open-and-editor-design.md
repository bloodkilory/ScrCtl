# ScrCtl 本地图片打开与编辑增强设计方案

日期：2026-12-15

## 1. 背景与目标

ScrCtl 当前已具备截屏、滚动长图、录屏与图片标注能力，但仅面向应用内新采集的图像，尚无法直接打开磁盘上的本地图片文件，也缺少基础的几何修图能力。

本次迭代目标是让 ScrCtl 成为开箱即用的轻量 macOS 本地图片编辑工具：

1. **系统级「打开方式」集成**：在访达右键常见图片文件时，ScrCtl 稳定出现在「打开方式」列表中，同时保持系统「预览」为默认打开方式，不接管双击打开行为。
2. **常见图片格式支持**：支持打开并编辑 PNG、JPG/JPEG、WebP、HEIC/HEIF、TIFF、BMP、GIF（按首帧静态编辑）、ICO、AVIF，并正确处理手机拍照等图片的 EXIF 方向信息。
3. **编辑能力升级**：在现有标注工具（矩形、椭圆、直线、箭头、画笔、马赛克、文字）基础上，新增**交互式裁剪**与 **90° 左/右旋转**，并与标注共用同一套可回退的撤销/重做历史；同时修复文字标注输入时的黑色半透明背景块与边框问题，改为纯透明输入、仅保留光标与文字本身（截屏标注与本地图片编辑两处同步生效）。
4. **本地文件读写体验**：支持同时打开多张图片（多窗口）、菜单栏「打开图片…」与拖放打开；编辑本地文件时 `⌘S` 直接按原格式安全保存回原图，`⇧⌘S` 另存为副本（截图/贴图等无源文件来源继续走另存为）。

### 非目标与约束

- **不修改系统默认打开应用**：不调用 `NSWorkspace.setDefaultApplication`，在 `Info.plist` 中以 `LSHandlerRank = Alternate` 注册，确保不会抢占用户现有的默认图片查看器。
- **不做动图逐帧编辑**：多帧 GIF / 动图仅按首帧载入编辑；为保护原动图不被静默破坏，禁止原地覆盖多帧动图，保存时自动引导另存为副本。
- **不依赖屏幕录制权限**：通过访达「打开方式」或菜单栏「打开图片…」编辑本地图片时，无需请求屏幕录制权限；冷启动直接打开图片时，不弹出权限引导向导遮挡编辑窗口。

---

## 2. 常见格式读写边界（基于本机 macOS ImageIO 实测）

经本机 macOS ImageIO 编码器实测确认：

| 格式 | UTI | 读取 | 原格式回写 | `⌘S` 保存策略 |
|---|---|---|---|---|
| PNG | `public.png` | 支持 | 支持 | 直接原子覆盖原文件 |
| JPEG | `public.jpeg` | 支持 | 支持 | 扁平化透明通道后原子覆盖原文件（质量 0.92） |
| HEIC | `public.heic` | 支持 | 支持 | 直接原子覆盖原文件（质量 0.90） |
| TIFF | `public.tiff` | 支持 | 支持 | 直接原子覆盖原文件 |
| BMP | `com.microsoft.bmp` | 支持 | 支持 | 扁平化透明通道后原子覆盖原文件 |
| AVIF | `public.avif` | 支持 | 支持 | 直接原子覆盖原文件 |
| GIF（单帧） | `com.compuserve.gif` | 支持 | 支持 | 直接原子覆盖原文件 |
| GIF（多帧动图） | `com.compuserve.gif` | 支持（首帧） | 禁止覆盖 | 提示并自动转「另存为」（默认 PNG 副本） |
| ICO | `com.microsoft.ico` | 支持 | 仅 ≤ 256×256 | 宽高 ≤ 256 时直接覆盖；超过 256 时提示并转「另存为」 |
| WebP | `org.webmproject.webp` | 支持 | 系统不支持写入 | 提示系统编码限制并自动转「另存为」（默认 PNG 副本） |
| HEIF | `public.heif` | 支持 | 系统不支持写入 | 提示并自动转「另存为」（默认 PNG/HEIC 副本） |

> 覆盖原图统一采用「先写入同目录临时文件，成功后再原子替换原文件」策略，避免写入中断导致原图损坏。

---

## 3. 核心架构与模块设计

### 3.1 系统文件关联与外部打开入口

1. **Bundle 声明（同步维护 `project.yml` 与 `Resources/Info.plist`）**
   - 在 `CFBundleDocumentTypes` 中注册上述 10 种常见图片 UTI，统一设置：
     - `CFBundleTypeRole`: `Editor`
     - `LSHandlerRank`: `Alternate`
   - 部署脚本 `Scripts/deploy_to_applications.sh` 已内置 `lsregister -f -R -trusted /Applications/ScrCtl.app`，安装新版后自动刷新 Launch Services 缓存。

2. **应用生命周期接入（`Sources/App/AppDelegate.swift`）**
   - 实现 `application(_ application: NSApplication, open urls: [URL])`。
   - 处理冷启动时序：若 `application(_:open:)` 先于 `applicationDidFinishLaunching` 触发，将 URL 暂存至 `pendingOpenURLs`；启动完成时若有待打开文件，直接打开对应编辑窗口并激活应用，且跳过本次自动弹出权限引导向导。
   - 支持一次性打开多张图片文件；过滤不支持或不可读路径并弹出 Toast 错误提示。

3. **其他打开入口**
   - **状态栏菜单**（`StatusBarController.swift`）：新增「打开图片编辑…」菜单项，弹出支持多选常见图片格式的 `NSOpenPanel`。
   - **窗口拖放**：任意编辑窗口注册 `.fileURL` 拖放接收，拖入图片文件即可在独立窗口中打开。
   - **快捷键**：编辑窗口获得焦点时按 `⌘O` 亦可打开图片选择器。

### 3.2 图片加载、变换与保存服务

1. **`Sources/Core/ImageFileService.swift`（新增）**
   - `LoadedImageFile`：封装 `url`、归一化正向的 `CGImage`、`sourceUTType`、`frameCount`、`isAnimated`、`pixelSize`。
   - `loadImage(from url: URL) throws -> LoadedImageFile`：
     - 通过 `CGImageSource` 读取主图与 `kCGImagePropertyOrientation`；
     - 若 EXIF 方向不为 `.up`（值为 2–8），在加载阶段完成像素级正向归一化，避免后续标注、裁剪坐标与视觉方向不一致。
   - `ImageOutputFormat`：支持导出格式枚举（PNG、JPEG、HEIC、TIFF、BMP、AVIF、单帧 GIF、小尺寸 ICO），提供文件扩展名、显示名与可写性判定。
   - `canOverwriteInPlace(file:currentPixelSize:)`：依据原格式、是否多帧、ICO 尺寸上限判断是否允许直接覆盖回原文件。

2. **`Sources/Core/ImageTransformService.swift`（新增）**
   - `rotate90(_ image: CGImage, direction: RotationDirection) -> CGImage?`：像素级无损 90° 左旋/右旋，宽高精确互换，保留原有色彩空间与透明通道。
   - `crop(_ image: CGImage, to pixelRect: CGRect) -> CGImage?`：按像素边界精确裁剪（自动钳位到图像范围，保证最小尺寸 ≥ 8×8 px）。

3. **`Sources/Core/FileSaveService.swift`（扩展）**
   - 保留现有 `writePNG` / `pngData` / `saveImageWithPanel` 签名兼容调用方。
   - 新增 `writeImage(_ image: CGImage, to url: URL, format: ImageOutputFormat, atomically: Bool = true) throws`：
     - 针对 JPEG / BMP 等无透明通道格式，按需先将透明像素合成到白底无 Alpha 位图，避免暗色伪影或编码警告；
     - 原子写入采用同目录临时文件 + `FileManager.default.replaceItemAt`。
   - 新增 `saveImageAsWithPanel(_ image: CGImage, defaultDirectory: URL, suggestedBaseName: String, preferredFormat: ImageOutputFormat)`：
     - 在 `NSSavePanel` 底部附带简洁的格式选择控件（PNG / JPEG / HEIC / TIFF / BMP / AVIF），切换格式时自动更新文件名后缀。

### 3.3 统一坐标系统、裁剪/旋转与历史撤销栈

1. **修复缩放与标注坐标解耦**
   - `AnnotationCanvasView` 引入独立的 `referenceSize`（当前底图对应的固定逻辑画布尺寸，不再随 `zoomScale` 变动）与 `zoomScale`（仅用于视图展示缩放）。
   - 绘制和鼠标输入统一在 `referenceSize` 与视图显示坐标间按 `zoomScale` 换算；导出合成时固定使用 `referenceSize`。
   - 效果：用户随时切换 25%–200% 或“适应窗口”缩放，已画标注与底图始终严丝合缝，绝不错位；超大图（如 4000×3000 照片）打开时按合理的逻辑画布基准显示，画笔粗细和字号保持自然视觉比例。

2. **统一历史栈（`Sources/Annotation/ImageEditorHistory.swift`，新增）**
   - 将标注步进与几何变换（裁剪、90° 旋转）合并到统一历史管理：
     - 常规标注操作仍直接追加至当前 `AnnotationDocument`，零拷贝、低内存；
     - 执行 **90° 旋转** 或 **应用裁剪** 前：若当前存在标注，先高清合成为当前画面像素，再执行旋转/裁剪；同时把变换前的完整状态 `(baseImage, document, referenceSize)` 作为一个历史节点入栈（几何快照上限保留最近 15 步以控制内存）。
     - 按 `⌘Z` 撤销时：若当前有标注则先逐笔撤销标注；当前无标注时自动回退到上一个几何变换前状态（同时恢复变换前的底图与全部独立标注）；`⇧⌘Z` 重做完全对称。
   - 追踪 `isDirty`（是否相对上次保存/载入存在改动），用于更新窗口修改标记与关闭保护。

3. **交互式裁剪视图（`Sources/UI/ImageCropOverlayView.swift`，新增）**
   - 叠放在 `AnnotationCanvasView` 之上，仅在激活裁剪工具时启用交互。
   - 默认框选全图范围，支持：
     - 拖拽四角与四边共 8 个手柄自由调整选区（按比例锁定时保持宽高比）；
     - 拖拽选区内部平移裁剪框；
     - 裁剪框外暗房遮罩 + 框内三分构图辅助线 + 实时像素尺寸角标；
     - 所有控制面板与标签统一使用连续曲率圆角（SwiftUI `style: .continuous` / AppKit `cornerCurve = .continuous`）。
   - 工具栏下方子条在裁剪模式时切换为裁剪控制条：
     - 比例预设：`自由`、`1:1`、`4:3`、`16:9`；
     - 动作按钮：`重置`、`取消 (Esc)`、`应用裁剪 (Enter)`；双击裁剪框亦可快速应用。

4. **文字标注纯透明输入修复（`Sources/Annotation/AnnotationCanvasView.swift`）**
   - 去掉 `beginTextEditing(at:)` 中 `NSScrollView` 的半透明黑色背景（`drawsBackground = false`、`backgroundColor = .clear`、`contentView.drawsBackground = false`）与琥珀色边框（`borderWidth = 0`），仅保留文字内容与清晰光标，达到输入态与提交后所见即所得。
   - 输入框字号与位置随 `zoomScale` 同步缩放，确保在任意缩放比例下输入文字不偏移、提交后字号完全一致；实时截屏标注和本地图片编辑共用 `AnnotationCanvasView`，两处同时修复。

### 3.4 多窗口编辑器与工具栏升级

1. **多窗口管理（`Sources/UI/ScreenshotEditorWindowController.swift`）**
   - 将单窗口状态拆分为独立的 `ImageEditorSessionWindow` 实例，原 `ScreenshotEditorWindowController` 升级为多窗口协调器：
     - 保留原有 `present(image:title:onCompleteCopy:onCompleteSave:onCompletePin:)` 方法，兼容滚动长图与贴图编辑；
     - 新增 `openFile(_ file: LoadedImageFile, ...)`：若同一 `standardizedFileURL` 已在某个编辑窗口打开，直接激活该窗口；否则新建编辑窗口并做轻微错位排布（cascade）。
   - 窗口关闭保护：本地文件窗口存在未保存修改（`isDirty == true`）且用户点击关闭 / `⌘W` / 取消按钮时，弹出三项确认对话框（保存 / 不保存 / 取消）；点击绿色勾「复制并关闭」或「贴图置顶」保持高效无弹窗流。

2. **工具栏扩展（`Sources/UI/FloatingToolbarView.swift`）**
   - `ToolbarViewModel` 新增开关 `showImageTransformTools: Bool = false`（仅编辑窗口为 `true`，实时截屏蒙层 `FreezeCaptureOverlayController` 保持 `false`，不改变截屏工具栏尺寸与既有测试预期）。
   - 编辑窗口工具栏布局：
     - `[裁剪] [左旋90°] [右旋90°] | [矩形 椭圆 直线 箭头 画笔 马赛克 文字] | [撤销] [重做] [保存] [另存为] [贴图] [关闭] [复制并完成]`
     - 本地文件模式：保存按钮 tooltip 为「保存原图 (⌘S)」，旁置「另存为 (⇧⌘S)」按钮；非文件模式隐藏多余的另存为按钮，保存按钮直接走另存为。
   - 快捷键（仅对当前焦点编辑窗口生效，文本输入态自动放行常规输入）：
     - `⌘S`：保存原图（或非文件/不可回写格式走另存为）
     - `⇧⌘S`：另存为
     - `⌘Z` / `⇧⌘Z`：撤销 / 重做
     - `⌘L` / `⌘R`：向左 / 向右旋转 90°
     - `⌘+` / `⌘-` / `⌘0`：放大 / 缩小 / 适应窗口
     - `⌘O`：打开新图片
     - `⌘W`：关闭当前窗口
     - `⌘C` / `Enter`：裁剪模式下 `Enter` 应用裁剪；常规模式下复制最终图到剪贴板并关闭
     - `Esc`：依次退出裁剪模式 → 取消当前标注工具 → 关闭窗口

3. **底部状态栏优化**
   - 显示格式徽标（文件模式，如 `PNG` / `JPG` / `WEBP`）、当前像素尺寸（如 `1920 × 1080 px`）、修改状态指示（`未保存` / `已保存`）、多帧动图提示（如适用），以及缩放切换菜单（`适应`、25%、50%、75%、100%、150%、200%）。

---

## 4. 验证与验收计划

1. **单元测试（`Tests/ScrCtlTests/`）**
   - `ImageFileServiceTests`：覆盖 PNG/JPEG/HEIC/TIFF/BMP/AVIF/GIF/ICO 读写、EXIF 方向 1–8 归一化、WebP/多帧 GIF/大尺寸 ICO 覆盖保护判定、原子覆盖写入不丢数据。
   - `ImageTransformServiceTests`：覆盖 90° 左旋/右旋像素精度与四次旋转还原、裁剪区域像素精度与边界钳位。
   - `ImageEditorHistoryTests`：覆盖「标注 → 旋转 → 标注 → 裁剪 → 连续撤销 → 连续重做」全链路状态一致性与 `isDirty` 追踪。
   - 回归运行全部现有测试（`ToolbarAndPermissionTests`、`AnnotationModelsTests`、`LiveOverlayInteractionTests` 等），确保零回归。
2. **构建与本机安装验证**
   - 通过 `xcodegen generate` 同步工程，运行 `xcodebuild test` 与 `./Scripts/deploy_to_applications.sh` 部署至 `/Applications/ScrCtl.app`。
   - 校验 `/Applications/ScrCtl.app/Contents/Info.plist` 中的 `CFBundleDocumentTypes` 与 Launch Services 注册结果：验证系统常见图片默认打开方式仍为系统「预览」，且 `ScrCtl.app` 出现在这些图片格式的候选打开应用列表中。
3. **本机实机交互验证（仅使用临时测试图片）**
   - 在临时目录生成 PNG / JPEG / WebP 测试图，通过 `open -a /Applications/ScrCtl.app <tmp.png>` 模拟访达「打开方式」拉起应用（含冷启动和热启动多图）；
   - 使用 GUI 实机验证编辑窗口打开、旋转、裁剪、标注、`⌘S` 覆盖保存回原图（核对磁盘像素与尺寸变化）、WebP 触发另存为保护，以及截图主流程无异常。
