# ScrCtl 无极笔触调节、智能粗细与画笔路径智能规整设计

日期：2026-12-15

## 1. 需求目标

1. **笔触与字号无极调节**：将工具栏子条的 3 档固定圆点（笔触）和 3 档固定字号统一升级为暗房风格无极滑块（连续调节、支持点击轨道跳转、拖拽、滚轮微调），附带实时粗细/字号预览与推荐值微刻度。
2. **按图片大小智能匹配粗细**：打开图片、裁剪/旋转图片或框选截屏区域时，根据当前画布有效尺度自动算出最舒适的默认笔触粗细和文字字号；未手动拖滑块前自动适配，手动调节后以手动值为准，支持一键恢复自动推荐值。
3. **画笔路径智能处理与二段撤销**：
   - 用画笔画直线 → 松手自动拉直（接近水平/垂直时轻微吸附）；
   - 用画笔画圈（允许轻微缺口或略微画超的尾巴）→ 松手自动规整为光滑椭圆/正圆；
   - 用画笔画方框 → 松手自动规整为圆角矩形；
   - 其他自由手绘（打勾、波浪线、写字等）→ RDP 抽稀去抖 + Chaikin 曲线平滑，保持自然手绘感不误识别；
   - **二段撤销**：发生智能规整时，按第 1 次 `⌘Z` 退回平滑原始手绘曲线，按第 2 次 `⌘Z` 才撤销整笔；`⇧⌘Z` 完全对称重做。

## 2. 关键模块

- `Sources/Annotation/StrokePathProcessor.swift`（新增）：`SmartStrokeSizing` 智能粗细/字号计算 + `StrokePathProcessor` 直线/椭圆/矩形识别与曲线去抖平滑。
- `Sources/Annotation/AnnotationModels.swift`：`AnnotationStyle` 连续范围常量；`AnnotationDocument` 引入原子历史动作与 `pushSmartReplaced(raw:smart:)` 支持二段撤销，新增 `historyRevision` 供编辑器历史栈精准同步。
- `Sources/Annotation/ImageEditorHistory.swift`：依据 `AnnotationDocument.historyRevision` 与撤销栈深度同步标注步进，无缝兼容二段撤销。
- `Sources/Annotation/AnnotationCanvasView.swift`：画笔松手接入 `StrokePathProcessor`，区分智能规整（二段入栈）与普通平滑手绘（单步入栈）。
- `Sources/UI/FloatingToolbarView.swift`：自定义暗房风无极滑块 `DarkroomContinuousSlider`（连续曲率圆角、实时圆点/字号预览、推荐刻度点与一键恢复自动）。
- `Sources/UI/ScreenshotEditorWindowController.swift` & `Sources/UI/FreezeCaptureOverlayController.swift`：在图片打开、裁剪、旋转及截屏选区确定时自动同步智能粗细/字号。

> 2026-12-18 修订：画笔路径处理已简化为 Shottr 风格的温和曲线平滑（3 次保角轻度高斯去抖 + 自适应温和 RDP + 限长细分 + 2 次 Chaikin 平滑），移除强制替换几何图形行为，忠实保留自然手绘走势与拐角。
