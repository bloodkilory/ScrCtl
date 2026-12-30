# ScrCtl 滚动长图拼接修复与触控板签名工具设计方案

日期：2026-12-30

## 1. 背景与目标

本次更新同步解决一个真实文档滚动截屏根因问题，并在标注与图片编辑工具中新增原生触控板签名能力：

1. **修复分页文档与留白区域滚动长图拼接失效**：
   - 在微信文档预览（`.docx`）、PDF 预览、Word/WPS 及带深色侧边留白的分页文档窗口中，原 `ImageStitcher` 在翻越页面底部大块纯白留白与分页黑缝时容易中断拼接，导致第二页内容无法拼入长图。
   - 根因有三类：
     1. 原模板区仅在可视区底部 3 倍带宽范围内查找，遇到页尾大面积留白或分页间隙时模板退化为纯白，进而提前命中极小位移（`shift = 2`）被全重叠校验拒绝，或误匹配到远处空白区域造成错拼/高度失控；
     2. 原固定顶/底栏检测（`detectStickyMargins`）在整宽上以 `rowDynamicRange` 判定细节，导致深色侧边栏与纯白纸张的静态竖向边缘被误判为“有细节的固定栏”，或在 Retina 2x 抽样边界处把真实的深色顶/底栏误裁掉；
     3. 单点模板匹配与未加权全重叠校验对大留白文档不稳健，且 `verticalStride == 2` 时缺少 1 像素级精校。
2. **编辑器与截屏工具栏新增触控板签名工具**：
   - 直接识别 Mac 触控板手指滑动轨迹生成手写签名（类似 macOS「预览」触控板签名体验，无需重压触控板，支持中文姓名多笔画抬指续写，并兼容鼠标手写兜底）；
   - 支持本地持久化保存多个签名，可随时浏览、切换、新建与删除；
   - 选中签名放置到图片画布后，支持拖拽移动、四角手柄等比缩放（高清矢量无损缩放）、实时切换墨色与笔触粗细、撤销/重做及全分辨率导出。

---

## 2. 滚动长图拼接引擎改进（`Sources/Capture/ImageStitcher.swift`）

1. **按垂直梯度度量有效行纹理（`computeRowVerticalTextures`）**：
   - 仅利用垂直方向的逐行变化量（相邻 1–2 行平均差值）评估每一行对垂直滚动位移的信息量；
   - 静态竖向边线（深色侧边栏与白纸交界、竖向分隔线）和纯白/纯黑留白行得分自然归零，文本行、分页黑缝、图片与水平分隔线得分显著。
2. **页边距感知的固定顶/底栏识别（`detectStickyMargins`）**：
   - 先基于画面中部活跃列区分静态侧边栏与滚动内容列；
   - 对顶/底静止行向内裁掉与正文无缝融合的空白页边距，同时跨 1–3 行边界与全宽控件细节复核，既不把文档留白误当固定栏，也不会在 2x Retina 抗锯齿边界处把真实标题栏/状态栏误裁掉。
3. **多锚点分布候选 + 全局纹理行粗扫 + 全重叠双指标验证**：
   - 在整个可滚区域内选取最底部纹理锚点（保障大跨度快速滚动）与最多 4 个高纹理分布锚点（避开页尾留白），叠加基于纹理行采样的全局粗扫，收集全部合理候选位移；
   - 对每个候选位移在完整活跃列上联合计算 `fullMAD`（全重叠平均差）与 `texturedMAD`（仅统计纹理行并要求前后两帧重叠区均包含足够有效纹理行，杜绝空白匹配空白的误判），并与零位移基线对比择优。
4. **Retina `verticalStride == 2` 原生 1 像素精校（`refineFullResolutionShift`）**：
   - 在选定粗位移后，对最丰富纹理带提取 1:1 垂直分辨率条带，在 `±1 px` 邻域内精校，消除长图累积 1px 偏移。

---

## 3. 触控板签名工具架构设计

### 3.1 矢量签名模型与多签名持久化（`Sources/Annotation/SignatureStore.swift`，新增）

- `SignaturePoint`（`x: CGFloat`, `y: CGFloat`, `widthFactor: CGFloat`）：归一化 `[0, 1]` 坐标（左上角原点）与基于笔速的粗细权重（`0.55...1.30`），自然呈现起笔/收笔与行笔轻重变化。
- `SignatureStroke`：包含多点的单笔画结构，支持单点顿笔（如中文“点”画）。
- `SavedSignature`（`Identifiable, Codable, Equatable, Sendable`）：
  - 字段：`id: UUID`、`createdAt: Date`、`strokes: [SignatureStroke]`、`aspectRatio: CGFloat`。
  - 提供 `SavedSignature.makeNormalized(from:canvasAspect:)`：对原始轨迹执行保角轻柔平滑、计算紧密外接框、按自然宽高比归一化到 `[0, 1] × [0, 1]`。
- `SignatureLibraryStore`（`@MainActor @Observable`）：
  - 默认以原子写入持久化到 `~/Library/Application Support/ScrCtl/signatures.json`，同时支持构造注入自定义路径供测试隔离；
  - 管理签名列表（按最近创建/使用排序）、当前选中签名 ID、新增与删除。

### 3.2 标注模型与矢量渲染扩展（`AnnotationModels.swift`、`AnnotationRenderer.swift`）

- `AnnotationTool` 新增 `case signature`（标题「签名」，SF Symbol `signature`），开启颜色盘与笔触粗细滑块。
- 新增 `PlacedSignature` 结构体（`id`、`signatureID`、`strokes`、`rect`、`color`、`strokeWidth`）及 `AnnotationItem.signature(PlacedSignature)`。
  - 将矢量笔画内嵌快照到已放置项，即使后续在签名库中删除该模板，画布上已签名的内容与撤销/重做历史仍完整不受影响。
- `AnnotationDocument` 扩展 `HistoryStep` 支持 `replaceAt(index:previous:replacement:)` 与 `removeAt(index:item:)`，使签名的移动、缩放、改色与删除均与 `ImageEditorHistory` 的撤销/重做及 `isDirty` 状态无缝同步。
- `AnnotationRenderer.renderSignature`：按 `placed.rect` 与 `placed.strokeWidth`（随尺寸自适应并叠加笔速粗细系数）在 `CGContext` 中直接渲染平滑矢量路径，无论缩放多大或在 2x/4K/长图导出时均保持锐利边缘。

### 3.3 触控板轨迹采集面板（`Sources/UI/TrackpadSignaturePanelController.swift`，新增）

- 采用 Darkroom 暗房风格独立浮窗（`480 × 416` pt，白纸画板 `448 × 256` pt，贴近 MacBook 物理触控板 `~1.6:1` 比例，连续曲率圆角 `DarkroomTheme.panelRadius`），支持按调用场景设置窗口层级（编辑器窗口 `.floating`，截屏蒙层 `.screenSaver + 1`）。
- 核心采集视图 `TrackpadSignatureCaptureView: NSView` 与纯状态机 `handleTrackpadTouches`：
  - 对画板与面板根容器均启用 `allowedTouchTypes = [.indirect]`、`wantsRestingTouches = true`，并在采集态下通过面板级局部事件监听（`NSEvent.addLocalMonitorForEvents`）直接按 `touches(matching: .any, in: nil)` 接收触控板手势事件，不依赖指针命中检测；
  - **1:1 绝对触控板坐标映射与防误触机制**：
    - `trackpadProjectionRect` 与 `mapTrackpadNormalizedPoint` 共用同一投影矩形，并在白纸画板内明确绘出与物理触控板 1:1 对应的虚线框、四角标尺、4×2 淡灰定位辅助线及框内签名基线；
    - 采集态自动吞掉 `leftMouseDown`/`leftMouseUp`/滚轮/压感等事件，彻底免疫 macOS「轻点来点按（`Clicking = 1`）」及短笔画轻点导致采集中断的问题；同时忽略点击开始画板时的初始手指残余触摸（`ignoreTouchesUntilFreshBegan`），防止起笔串线；
    - 智能防掌触与边缘兼容：多指中若存在非静止写字手指则自动滤除边缘手掌静止触摸，单指触碰边缘（macOS `TrackpadHandResting = 1` 标为 `isResting`）仍正常识别，保证整块触控板从左边缘到右边缘皆可书写；
    - **自由续笔与 `Shift` 悬停瞄准**：抬指后在上一笔落点保留淡琥珀色定位十字参考，任意位置再次落指即按绝对触控板坐标起笔不重置起点；按住 `Shift` 滑动可进入**不落墨悬停瞄准**模式（显示琥珀色定位十字），瞄准目标笔画交点后松开 `Shift` 即可无缝落墨续写；
    - 写完直接按 **`Enter` 或 `Esc`** 立即保存签名（触控板模式故意不提供鼠标点击「保存签名」按钮，避免手指移向按钮把签名划乱），无笔画时按 `Esc` 取消关闭，`Delete` 一键清空重写，`⌘Z` 撤销上一笔，`Space` 暂停采集恢复光标；失焦、退后台、关闭及 `deinit` 中强制恢复鼠标关联与光标显示。
  - **鼠标手写模式（兜底兼容）**：面板顶部提供「触控板 / 鼠标手写」快速切换，支持按住左键自由书写多笔画，支持点击高对比度「保存签名」按钮或按 `Enter` 保存。

### 3.4 工具栏与画布选中/移动/缩放交互（`FloatingToolbarView.swift`、`AnnotationCanvasView.swift`、`ScreenshotEditorWindowController.swift`、`FreezeCaptureOverlayController.swift`）

- **工具栏副栏与工具切色严格隔离**：
  - 选中「签名」工具时展示已保存签名缩略卡片（白底矢量预览、连续曲率圆角、单击立即插入画布、悬停右上角 `×` 删除）、`+ 新建签名` 按钮、墨色盘（默认暗炭黑）与笔触粗细滑块；
  - `ToolbarViewModel.selectTool(_:)` 严格先切换 `activeTool` 并通知画布完成旧工具收尾（取消签名选框 / 按原颜色提交未确认文字），再切换签名色与绘图/文字默认色，彻底杜绝从签名切到文字/形状工具时把已放置黑色签名改红、或从未提交红字切到签名时把文字改黑的串色问题；重新选中已有不同颜色签名时通过静默同步（`syncStyleFromSelectedSignature` + `setCurrentStyleSilently`）同步工具栏色块而不产生多余改色与撤销记录。
- **画布交互**：
  - 插入签名时默认落在画布**当前可见视口中央**（长滚动截图翻到第二页签字时直接出现在眼前，不会跑回第一页顶部），初始尺寸按可见区域比例智能适配并严格保持签名自然宽高比；
  - 选中态显示琥珀色虚线框 + 4 个角部等比缩放手柄：
    - 框内拖动自由移动位置；
    - 拖动任意角部手柄围绕对角锚点**严格等比缩放**（最小边长下限 `24pt`）；
    - 按 `Delete` / `Backspace` 删除当前选中签名；
    - 在签名工具下点击画布上已放置的任意签名可重新选中并调整；点击空白处、按 `Enter`、切换工具或导出时自动取消选框并提交。

---

## 4. 验收计划

1. **滚动拼接专项回归**：
   - 使用真实微信 `.docx` 窗口序列及合成多页留白/固定栏/侧边栏/深色代码/Retina 2x 测试用例，验证跨页留白、分页黑缝、页码变化固定底栏及 30px–750px 全速度档均准确拼接到第二页；
2. **签名核心逻辑单元测试**：
   - 签名归一化/宽高比保持、多签名 JSON 持久化增删、矢量高清导出渲染、`AnnotationDocument` 签名移动/缩放/改色/删除的撤销重做闭环、画布选中拖拽与等比缩放逻辑；
3. **构建部署与本机实机验证**：
   - 全量 `xcodebuild test` 通过；
   - 通过 `./Scripts/deploy_to_applications.sh` 使用稳定证书签名构建并覆盖安装到 `/Applications/ScrCtl.app`；
   - 本机实机验证编辑器打开、新建多签名、选出签名缩放移动、撤销导出及滚动长图拼接效果。
