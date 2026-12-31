import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
public final class ToolbarViewModel {
    public var activeTool: AnnotationTool?
    public var style = AnnotationStyle()
    public var canUndo: Bool = false
    public var canRedo: Bool = false
    public var showScrollButton: Bool = true
    public var showPinButton: Bool = true
    public var showImageTransformTools: Bool = false
    public var showSaveAsButton: Bool = false
    public var showsDragHandle: Bool = false
    public var expandsSubbarUpward: Bool = false
    public var saveButtonTooltip: String = L10n.tr("toolbar.saveImage")

    public var isCropping: Bool = false
    public var cropAspectRatio: CropAspectRatio = .free
    public var hasRecognizedText: Bool = false

    public var recommendedStrokeWidth: CGFloat = 3.0
    public var recommendedFontSize: CGFloat = 18.0
    public var isUsingAutoStrokeWidth: Bool = true
    public var isUsingAutoFontSize: Bool = true

    public var signatureStore: SignatureLibraryStore = .shared
    private var savedDrawingColor: AnnotationColor?
    private var preferredSignatureColor: AnnotationColor = AnnotationColor.palette.first(where: { $0.id == "ink" }) ?? AnnotationColor.palette[0]

    public var onSelectTool: ((AnnotationTool?) -> Void)?
    public var onStyleChanged: ((AnnotationStyle) -> Void)?
    public var onInsertSignature: ((SavedSignature) -> Void)?
    public var onCreateSignature: (() -> Void)?
    public var onDeleteSignature: ((UUID) -> Void)?
    public var onToggleCrop: (() -> Void)?
    public var onSelectCropAspectRatio: ((CropAspectRatio) -> Void)?
    public var onResetCrop: (() -> Void)?
    public var onCancelCrop: (() -> Void)?
    public var onApplyCrop: (() -> Void)?
    public var onRotateLeft: (() -> Void)?
    public var onRotateRight: (() -> Void)?
    public var onScrollCapture: (() -> Void)?
    public var onCopyAllText: (() -> Void)?
    public var onUndo: (() -> Void)?
    public var onRedo: (() -> Void)?
    public var onSave: (() -> Void)?
    public var onSaveAs: (() -> Void)?
    public var onPin: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onConfirm: (() -> Void)?
    public var onDragBegan: (() -> Void)?
    public var onDragChanged: ((CGSize) -> Void)?
    public var onDragEnded: (() -> Void)?
    public var onResetPosition: (() -> Void)?

    public init(
        showScrollButton: Bool = true,
        showPinButton: Bool = true,
        showImageTransformTools: Bool = false,
        showSaveAsButton: Bool = false,
        showsDragHandle: Bool = false,
        saveButtonTooltip: String = L10n.tr("toolbar.saveImage")
    ) {
        self.showScrollButton = showScrollButton
        self.showPinButton = showPinButton
        self.showImageTransformTools = showImageTransformTools
        self.showSaveAsButton = showSaveAsButton
        self.showsDragHandle = showsDragHandle
        self.saveButtonTooltip = saveButtonTooltip
    }

    /// Recomputes recommended stroke width & font size for the given logical canvas dimensions
    /// and applies them whenever the user hasn't manually overridden them.
    public func applyRecommendedSizing(forLogicalSize size: CGSize) {
        let rec = SmartStrokeSizing.recommended(forLogicalSize: size)
        recommendedStrokeWidth = rec.strokeWidth
        recommendedFontSize = rec.fontSize

        var updated = false
        if isUsingAutoStrokeWidth && abs(style.strokeWidth - rec.strokeWidth) > 0.01 {
            style.strokeWidth = rec.strokeWidth
            updated = true
        }
        if isUsingAutoFontSize && abs(style.fontSize - rec.fontSize) > 0.01 {
            style.fontSize = rec.fontSize
            updated = true
        }
        if updated {
            onStyleChanged?(style)
        }
    }

    public func setManualStrokeWidth(_ rawValue: CGFloat) {
        let clamped = min(max(rawValue, AnnotationStyle.strokeRange.lowerBound), AnnotationStyle.strokeRange.upperBound)
        let rounded = (clamped * 10.0).rounded() / 10.0
        isUsingAutoStrokeWidth = false
        if abs(style.strokeWidth - rounded) > 0.01 {
            style.strokeWidth = rounded
            onStyleChanged?(style)
        }
    }

    public func resetStrokeWidthToAuto() {
        isUsingAutoStrokeWidth = true
        if abs(style.strokeWidth - recommendedStrokeWidth) > 0.01 {
            style.strokeWidth = recommendedStrokeWidth
            onStyleChanged?(style)
        }
    }

    public func setManualFontSize(_ rawValue: CGFloat) {
        let clamped = min(max(rawValue, AnnotationStyle.fontSizeRange.lowerBound), AnnotationStyle.fontSizeRange.upperBound)
        let rounded = clamped.rounded()
        isUsingAutoFontSize = false
        if abs(style.fontSize - rounded) > 0.01 {
            style.fontSize = rounded
            onStyleChanged?(style)
        }
    }

    public func resetFontSizeToAuto() {
        isUsingAutoFontSize = true
        if abs(style.fontSize - recommendedFontSize) > 0.01 {
            style.fontSize = recommendedFontSize
            onStyleChanged?(style)
        }
    }

    public func nudgeActiveSize(increase: Bool) {
        guard let tool = activeTool else { return }
        if tool.usesFontSize {
            setManualFontSize(style.fontSize + (increase ? 2.0 : -2.0))
        } else {
            setManualStrokeWidth(style.strokeWidth + (increase ? 0.5 : -0.5))
        }
    }

    /// Switches tool while remembering distinct default ink colors for signatures (default carbon black)
    /// vs regular highlight annotations (default crimson), so signing white documents looks natural immediately.
    ///
    /// Tool switch notifications fire BEFORE swapping colors so the canvas commits active text or
    /// deselects any placed signature under the previous tool's style rather than recoloring it.
    public func selectTool(_ next: AnnotationTool?) {
        let previous = activeTool
        guard previous != next else { return }

        activeTool = next
        onSelectTool?(next)

        if previous == .signature && next != .signature {
            preferredSignatureColor = style.color
            if let restored = savedDrawingColor, restored != style.color {
                style.color = restored
                onStyleChanged?(style)
            }
        } else if previous != .signature && next == .signature {
            savedDrawingColor = style.color
            if style.color != preferredSignatureColor {
                style.color = preferredSignatureColor
                onStyleChanged?(style)
            }
        }
    }

    /// Mirrors an already-placed signature's color and stroke width into the toolbar UI without
    /// firing `onStyleChanged` (used when selecting an existing signature on the canvas).
    public func syncStyleFromSelectedSignature(color: AnnotationColor, strokeWidth: CGFloat) {
        guard activeTool == .signature else { return }
        preferredSignatureColor = color
        if style.color != color {
            style.color = color
        }
        if abs(style.strokeWidth - strokeWidth) > 0.05 {
            style.strokeWidth = strokeWidth
        }
    }

    public func setColor(_ color: AnnotationColor) {
        style.color = color
        if activeTool == .signature {
            preferredSignatureColor = color
        } else {
            savedDrawingColor = color
        }
        onStyleChanged?(style)
    }
}

public struct FloatingToolbarView: View {
    /// Width occupied by the leading drag handle (16pt handle + 3pt HStack spacing) when `showsDragHandle` is enabled.
    public static let dragHandleSlotWidth: CGFloat = 19

    @Bindable public var model: ToolbarViewModel

    public init(model: ToolbarViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: model.showImageTransformTools ? .center : .leading, spacing: 6) {
            if model.expandsSubbarUpward {
                subbarView
                mainBar
            } else {
                mainBar
                subbarView
            }
        }
        .environment(\.locale, L10n.activeLocale)
        .fixedSize()
    }

    @ViewBuilder
    private var subbarView: some View {
        if model.isCropping {
            cropControlBar
        } else if let tool = model.activeTool {
            if tool == .signature {
                signatureBar(expanded: model.showImageTransformTools)
            } else {
                styleBar(for: tool)
            }
        }
    }

    private var mainBarTooltipEdge: DarkroomTooltipEdge {
        let hasSubbarAbove = model.expandsSubbarUpward && (model.isCropping || model.activeTool != nil)
        return hasSubbarAbove ? .bottom : .top
    }

    private var mainBar: some View {
        HStack(spacing: 3) {
            if model.showsDragHandle {
                ToolbarDragHandleView(
                    onDragBegan: {
                        DarkroomTooltipController.shared.hideImmediately()
                        model.onDragBegan?()
                    },
                    onDragChanged: { model.onDragChanged?($0) },
                    onDragEnded: { model.onDragEnded?() },
                    onResetPosition: {
                        DarkroomTooltipController.shared.hideImmediately()
                        model.onResetPosition?()
                    }
                )
            }

            if model.showImageTransformTools {
                DarkroomToolbarIconButton(
                    systemName: "crop",
                    tooltip: L10n.tr("toolbar.crop"),
                    isSelected: model.isCropping
                ) {
                    model.onToggleCrop?()
                }

                DarkroomToolbarIconButton(
                    systemName: "rotate.left",
                    tooltip: L10n.tr("toolbar.rotateLeft"),
                    isEnabled: !model.isCropping
                ) {
                    model.onRotateLeft?()
                }

                DarkroomToolbarIconButton(
                    systemName: "rotate.right",
                    tooltip: L10n.tr("toolbar.rotateRight"),
                    isEnabled: !model.isCropping
                ) {
                    model.onRotateRight?()
                }

                HairlineDivider(.vertical, length: 18)
                    .padding(.horizontal, 4)
            }

            // Annotation Tools
            ForEach(AnnotationTool.allCases) { tool in
                DarkroomToolbarIconButton(
                    systemName: tool.systemImage,
                    tooltip: tool.title,
                    isSelected: !model.isCropping && model.activeTool == tool
                ) {
                    if model.isCropping {
                        model.onCancelCrop?()
                    }
                    let next: AnnotationTool? = (model.activeTool == tool) ? nil : tool
                    model.selectTool(next)
                }
            }

            if model.showScrollButton {
                HairlineDivider(.vertical, length: 18)
                    .padding(.horizontal, 4)

                DarkroomToolbarIconButton(
                    systemName: "arrow.up.and.down.square",
                    tooltip: L10n.tr("toolbar.scrollCapture"),
                    tint: DarkroomTheme.accentAmber
                ) {
                    model.onScrollCapture?()
                }
            }

            if model.hasRecognizedText {
                if !model.showScrollButton {
                    HairlineDivider(.vertical, length: 18)
                        .padding(.horizontal, 4)
                }

                DarkroomToolbarIconButton(
                    systemName: "text.viewfinder",
                    tooltip: L10n.tr("toolbar.copyAllText"),
                    isEnabled: !model.isCropping,
                    tint: DarkroomTheme.accentAmber
                ) {
                    model.onCopyAllText?()
                }
            }

            HairlineDivider(.vertical, length: 18)
                .padding(.horizontal, 4)

            // Action Controls
            DarkroomToolbarIconButton(
                systemName: "arrow.uturn.backward",
                tooltip: L10n.tr("toolbar.undo"),
                isEnabled: model.canUndo && !model.isCropping
            ) {
                model.onUndo?()
            }

            if model.showImageTransformTools {
                DarkroomToolbarIconButton(
                    systemName: "arrow.uturn.forward",
                    tooltip: L10n.tr("toolbar.redo"),
                    isEnabled: model.canRedo && !model.isCropping
                ) {
                    model.onRedo?()
                }
            }

            DarkroomToolbarIconButton(
                systemName: "square.and.arrow.down",
                tooltip: model.saveButtonTooltip,
                isEnabled: !model.isCropping
            ) {
                model.onSave?()
            }

            if model.showSaveAsButton {
                DarkroomToolbarIconButton(
                    systemName: "square.and.arrow.down.on.square",
                    tooltip: L10n.tr("toolbar.saveAs"),
                    isEnabled: !model.isCropping
                ) {
                    model.onSaveAs?()
                }
            }

            if model.showPinButton {
                DarkroomToolbarIconButton(
                    systemName: "pin",
                    tooltip: L10n.tr("toolbar.pin"),
                    isEnabled: !model.isCropping
                ) {
                    model.onPin?()
                }
            }

            DarkroomToolbarIconButton(
                systemName: "xmark",
                tooltip: L10n.tr("toolbar.close"),
                tint: DarkroomTheme.semanticDanger
            ) {
                model.onCancel?()
            }

            DarkroomToolbarIconButton(
                systemName: "checkmark",
                tooltip: L10n.tr("toolbar.confirmCopy"),
                isEnabled: !model.isCropping,
                tint: DarkroomTheme.semanticConfirm
            ) {
                model.onConfirm?()
            }
        }
        .environment(\.darkroomTooltipPreferredEdge, mainBarTooltipEdge)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 10, x: 0, y: 4)
    }

    private var cropControlBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(CropAspectRatio.allCases) { ratio in
                    let selected = model.cropAspectRatio == ratio
                    Button {
                        model.cropAspectRatio = ratio
                        model.onSelectCropAspectRatio?(ratio)
                    } label: {
                        Text(ratio.title)
                            .font(DarkroomTheme.monoFont(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(selected ? DarkroomTheme.accentAmberSoft : DarkroomTheme.surfaceRaised)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(selected ? DarkroomTheme.accentAmber.opacity(0.7) : .clear, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            HairlineDivider(.vertical, length: 14)

            Button {
                model.onResetCrop?()
            } label: {
                Text(L10n.tr("toolbar.crop.reset"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DarkroomTheme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(DarkroomTheme.surfaceRaised)
                    )
            }
            .buttonStyle(.plain)

            Button {
                model.onCancelCrop?()
            } label: {
                Text(L10n.tr("toolbar.crop.cancel"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DarkroomTheme.textPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(DarkroomTheme.surfaceRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

            Button {
                model.onApplyCrop?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(L10n.tr("toolbar.crop.apply"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(Color(hex: 0x141312))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(DarkroomTheme.accentAmber)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 3)
    }

    private func signatureBar(expanded: Bool) -> some View {
        let signatures = model.signatureStore.signatures
        let preferredTooltipEdge: DarkroomTooltipEdge = model.expandsSubbarUpward ? .top : .bottom

        return HStack(spacing: 8) {
            if signatures.isEmpty {
                Text(L10n.tr("toolbar.sig.empty"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DarkroomTheme.textMuted)
                    .padding(.leading, 2)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(signatures) { signature in
                            SignatureLibraryCard(
                                signature: signature,
                                inkHex: model.style.color.hex,
                                isSelected: model.signatureStore.selectedSignatureID == signature.id,
                                tooltipEdge: preferredTooltipEdge,
                                onInsert: {
                                    model.onInsertSignature?(signature)
                                },
                                onDelete: {
                                    model.onDeleteSignature?(signature.id)
                                }
                            )
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxWidth: expanded ? 256 : 196, maxHeight: 28)
            }

            Button {
                DarkroomTooltipController.shared.hideImmediately()
                model.onCreateSignature?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text(L10n.tr("toolbar.sig.new"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(DarkroomTheme.accentAmber)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                        .fill(DarkroomTheme.accentAmberSoft)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                        .strokeBorder(DarkroomTheme.accentAmber.opacity(0.6), lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .darkroomTooltip(L10n.tr("toolbar.sig.newTooltip"), preferredEdge: preferredTooltipEdge)

            HairlineDivider(.vertical, length: 14)

            HStack(spacing: 5) {
                ForEach(AnnotationColor.palette) { swatch in
                    let selected = model.style.color == swatch
                    Button {
                        model.setColor(swatch)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color(hex: swatch.hex))
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75)
                                )
                            if selected {
                                Circle()
                                    .strokeBorder(DarkroomTheme.accentAmber, lineWidth: 1.5)
                                    .frame(width: 20, height: 20)
                            }
                        }
                        .frame(width: 21, height: 21)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .darkroomTooltip(swatch.name, preferredEdge: preferredTooltipEdge)
                }
            }

            if expanded {
                HairlineDivider(.vertical, length: 14)
                strokeWidthControl(expanded: false)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 3)
    }

    private func styleBar(for tool: AnnotationTool) -> some View {
        let isExpanded = model.showImageTransformTools

        return HStack(spacing: 8) {
            if tool.usesFontSize {
                fontSizeControl(expanded: isExpanded)
            } else {
                strokeWidthControl(expanded: isExpanded)
            }

            if tool.usesColorPalette {
                HairlineDivider(.vertical, length: 14)

                HStack(spacing: 6) {
                    ForEach(AnnotationColor.palette) { swatch in
                        let selected = model.style.color == swatch
                        Button {
                            model.setColor(swatch)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(hex: swatch.hex))
                                    .frame(width: 14, height: 14)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75)
                                    )
                                if selected {
                                    Circle()
                                        .strokeBorder(DarkroomTheme.accentAmber, lineWidth: 1.5)
                                        .frame(width: 20, height: 20)
                                }
                            }
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .darkroomTooltip(swatch.name, preferredEdge: model.expandsSubbarUpward ? .top : .bottom)
                    }
                }
            } else {
                HairlineDivider(.vertical, length: 14)
                Text(L10n.tr("toolbar.mosaicSize"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DarkroomTheme.textSecondary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 3)
    }

    private func strokeWidthControl(expanded: Bool) -> some View {
        let range = AnnotationStyle.strokeRange
        let norm = (model.style.strokeWidth - range.lowerBound) / (range.upperBound - range.lowerBound)
        let dotDiameter = 3.5 + norm * 11.0
        let formattedValue = String(format: "%.1f", model.style.strokeWidth)
        let formattedRec = String(format: "%.1f", model.recommendedStrokeWidth)

        return HStack(spacing: 6) {
            Button {
                model.resetStrokeWidthToAuto()
            } label: {
                ZStack {
                    if model.isUsingAutoStrokeWidth {
                        Circle()
                            .strokeBorder(DarkroomTheme.accentAmber.opacity(0.45), lineWidth: 1)
                            .frame(width: 18, height: 18)
                    }
                    Circle()
                        .fill(model.isUsingAutoStrokeWidth ? DarkroomTheme.accentAmber : DarkroomTheme.textPrimary)
                        .frame(width: dotDiameter, height: dotDiameter)
                }
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .darkroomTooltip(
                model.isUsingAutoStrokeWidth
                    ? L10n.tr("toolbar.stroke.autoTooltip", formattedValue)
                    : L10n.tr("toolbar.stroke.resetTooltip", formattedRec),
                preferredEdge: model.expandsSubbarUpward ? .top : .bottom
            )

            DarkroomContinuousSlider(
                value: Binding(
                    get: { model.style.strokeWidth },
                    set: { model.setManualStrokeWidth($0) }
                ),
                range: range,
                recommendedValue: model.recommendedStrokeWidth,
                wheelStep: 0.4,
                trackWidth: expanded ? 96 : 56
            )

            if expanded {
                Text(formattedValue)
                    .font(DarkroomTheme.monoFont(size: 11, weight: .medium))
                    .foregroundStyle(model.isUsingAutoStrokeWidth ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                    .frame(width: 28, alignment: .trailing)

                if !model.isUsingAutoStrokeWidth {
                    Button {
                        model.resetStrokeWidthToAuto()
                    } label: {
                        Text(L10n.tr("toolbar.auto"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DarkroomTheme.accentAmber)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(DarkroomTheme.accentAmberSoft)
                            )
                    }
                    .buttonStyle(.plain)
                    .darkroomTooltip(L10n.tr("toolbar.stroke.resetTooltip", formattedRec), preferredEdge: model.expandsSubbarUpward ? .top : .bottom)
                }
            }
        }
    }

    private func fontSizeControl(expanded: Bool) -> some View {
        let range = AnnotationStyle.fontSizeRange
        let currentInt = Int(model.style.fontSize.rounded())
        let recInt = Int(model.recommendedFontSize.rounded())

        return HStack(spacing: 6) {
            Button {
                model.resetFontSizeToAuto()
            } label: {
                Text("\(currentInt)")
                    .font(DarkroomTheme.monoFont(size: 11, weight: .semibold))
                    .foregroundStyle(model.isUsingAutoFontSize ? DarkroomTheme.accentAmber : DarkroomTheme.textPrimary)
                    .frame(width: 20, height: 18, alignment: .center)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(model.isUsingAutoFontSize ? DarkroomTheme.accentAmberSoft : DarkroomTheme.surfaceRaised)
                    )
            }
            .buttonStyle(.plain)
            .darkroomTooltip(
                model.isUsingAutoFontSize
                    ? L10n.tr("toolbar.font.autoTooltip", currentInt)
                    : L10n.tr("toolbar.font.resetTooltip", recInt),
                preferredEdge: model.expandsSubbarUpward ? .top : .bottom
            )

            DarkroomContinuousSlider(
                value: Binding(
                    get: { model.style.fontSize },
                    set: { model.setManualFontSize($0) }
                ),
                range: range,
                recommendedValue: model.recommendedFontSize,
                wheelStep: 1.0,
                trackWidth: expanded ? 96 : 54
            )

            if expanded && !model.isUsingAutoFontSize {
                Button {
                    model.resetFontSizeToAuto()
                } label: {
                    Text(L10n.tr("toolbar.auto"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DarkroomTheme.accentAmber)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(DarkroomTheme.accentAmberSoft)
                        )
                }
                .buttonStyle(.plain)
                .darkroomTooltip(L10n.tr("toolbar.font.resetTooltip", recInt), preferredEdge: model.expandsSubbarUpward ? .top : .bottom)
            }
        }
    }
}

// MARK: - Precision Darkroom Continuous Slider

private struct DarkroomContinuousSlider: View {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let recommendedValue: CGFloat
    let wheelStep: CGFloat
    let trackWidth: CGFloat

    @State private var isDragging = false

    private let thumbDiameter: CGFloat = 11.5

    var body: some View {
        let span = max(0.001, range.upperBound - range.lowerBound)
        let progress = min(max((value - range.lowerBound) / span, 0), 1)
        let recProgress = min(max((recommendedValue - range.lowerBound) / span, 0), 1)
        let usableWidth = max(1, trackWidth - thumbDiameter)
        let thumbCenterX = thumbDiameter / 2 + usableWidth * progress
        let recTickX = thumbDiameter / 2 + usableWidth * recProgress

        ZStack(alignment: .leading) {
            // Base recessed track
            Capsule()
                .fill(DarkroomTheme.surfaceRaised)
                .frame(width: trackWidth, height: 4)
                .overlay(
                    Capsule()
                        .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 0.75)
                )

            // Active amber fill
            Capsule()
                .fill(DarkroomTheme.accentAmber)
                .frame(width: max(4, thumbCenterX), height: 4)

            // Subtle smart-recommended tick mark on track
            Circle()
                .fill(DarkroomTheme.textPrimary.opacity(0.65))
                .frame(width: 3, height: 3)
                .offset(x: recTickX - 1.5)

            // Precision circular thumb
            Circle()
                .fill(DarkroomTheme.textPrimary)
                .frame(
                    width: isDragging ? thumbDiameter + 1.5 : thumbDiameter,
                    height: isDragging ? thumbDiameter + 1.5 : thumbDiameter
                )
                .overlay(
                    Circle()
                        .strokeBorder(DarkroomTheme.accentAmber, lineWidth: isDragging ? 2.0 : 1.3)
                )
                .shadow(color: .black.opacity(0.45), radius: 2.5, x: 0, y: 1)
                .offset(x: thumbCenterX - (isDragging ? (thumbDiameter + 1.5) / 2 : thumbDiameter / 2))
        }
        .frame(width: trackWidth, height: 22)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    isDragging = true
                    let x = drag.location.x - thumbDiameter / 2
                    let ratio = min(max(x / usableWidth, 0), 1)
                    value = range.lowerBound + ratio * span
                }
                .onEnded { _ in
                    isDragging = false
                }
        )
        .background(
            SliderScrollWheelCatcher { delta in
                let direction: CGFloat = delta > 0 ? 1 : -1
                let next = min(max(value + direction * wheelStep, range.lowerBound), range.upperBound)
                value = next
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("toolbar.slider.accessibility"))
        .accessibilityValue(String(format: "%.1f", value))
    }
}

private struct SliderScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: WheelView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class WheelView: NSView {
        var onScroll: ((CGFloat) -> Void)?

        override func scrollWheel(with event: NSEvent) {
            let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                ? event.scrollingDeltaY
                : event.scrollingDeltaX
            if abs(delta) > 0.25 {
                onScroll?(delta)
            }
        }
    }
}

// MARK: - Draggable Toolbar Grip Handle

private struct ToolbarDragHandleView: View {
    let onDragBegan: () -> Void
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: () -> Void
    let onResetPosition: () -> Void

    @State private var isHovered = false
    @State private var isDragging = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                .fill(backgroundColor)

            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 3) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 2.3, height: 2.3)
                        Circle()
                            .fill(dotColor)
                            .frame(width: 2.3, height: 2.3)
                    }
                }
            }
        }
        .frame(width: 16, height: 28)
        .overlay(
            ToolbarDragHandleResponder(
                onDragBegan: onDragBegan,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded,
                onResetPosition: onResetPosition,
                onHoverChanged: { isHovered = $0 },
                onDraggingStateChanged: { isDragging = $0 }
            )
        )
        .darkroomTooltip(L10n.tr("toolbar.dragHandle.tooltip"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("toolbar.dragHandle.accessibility"))
    }

    private var dotColor: Color {
        if isDragging { return DarkroomTheme.accentAmber }
        if isHovered { return DarkroomTheme.textSecondary }
        return DarkroomTheme.textMuted
    }

    private var backgroundColor: Color {
        if isDragging { return DarkroomTheme.accentAmberSoft }
        if isHovered { return DarkroomTheme.surfaceRaised }
        return .clear
    }
}

private struct ToolbarDragHandleResponder: NSViewRepresentable {
    let onDragBegan: () -> Void
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: () -> Void
    let onResetPosition: () -> Void
    let onHoverChanged: (Bool) -> Void
    let onDraggingStateChanged: (Bool) -> Void

    func makeNSView(context: Context) -> HandleNSView {
        let view = HandleNSView()
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: HandleNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: HandleNSView) {
        view.onDragBegan = onDragBegan
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onResetPosition = onResetPosition
        view.onHoverChanged = onHoverChanged
        view.onDraggingStateChanged = onDraggingStateChanged
    }

    final class HandleNSView: NSView {
        var onDragBegan: (() -> Void)?
        var onDragChanged: ((CGSize) -> Void)?
        var onDragEnded: (() -> Void)?
        var onResetPosition: (() -> Void)?
        var onHoverChanged: ((Bool) -> Void)?
        var onDraggingStateChanged: ((Bool) -> Void)?

        private var dragStartScreenPoint: CGPoint?
        private var trackingArea: NSTrackingArea?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: dragStartScreenPoint == nil ? .openHand : .closedHand)
        }

        override func mouseEntered(with event: NSEvent) {
            onHoverChanged?(true)
            if dragStartScreenPoint == nil {
                NSCursor.openHand.set()
            }
        }

        override func mouseExited(with event: NSEvent) {
            onHoverChanged?(false)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                dragStartScreenPoint = nil
                onDraggingStateChanged?(false)
                onResetPosition?()
                return
            }
            dragStartScreenPoint = screenPoint(for: event)
            onDraggingStateChanged?(true)
            window?.invalidateCursorRects(for: self)
            NSCursor.closedHand.set()
            onDragBegan?()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = dragStartScreenPoint else { return }
            let current = screenPoint(for: event)
            let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
            onDragChanged?(delta)
        }

        override func mouseUp(with event: NSEvent) {
            guard dragStartScreenPoint != nil else { return }
            dragStartScreenPoint = nil
            onDraggingStateChanged?(false)
            window?.invalidateCursorRects(for: self)
            NSCursor.openHand.set()
            onDragEnded?()
        }

        private func screenPoint(for event: NSEvent) -> CGPoint {
            if let win = window {
                return win.convertPoint(toScreen: event.locationInWindow)
            }
            return NSEvent.mouseLocation
        }
    }
}

// MARK: - Signature Library Mini Card

private struct SignatureLibraryCard: View {
    let signature: SavedSignature
    let inkHex: Int
    let isSelected: Bool
    let tooltipEdge: DarkroomTooltipEdge
    let onInsert: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var previewInkColor: Color {
        // Keep ivory white ink legible on light card preview by falling back to dark ink in thumbnail
        inkHex == 0xF5F2EB ? Color(hex: 0x141312) : Color(hex: inkHex)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                DarkroomTooltipController.shared.hideImmediately()
                onInsert()
            } label: {
                SignatureThumbnailCanvas(strokes: signature.strokes, aspectRatio: signature.aspectRatio, inkColor: previewInkColor)
                    .frame(width: 62, height: 26)
                    .padding(.horizontal, 4)
                    .background(
                        RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                            .fill(Color(hex: 0xF7F5F0))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                            .strokeBorder(
                                isSelected || isHovered ? DarkroomTheme.accentAmber : DarkroomTheme.borderHairline,
                                lineWidth: isSelected ? 1.5 : 1.0
                            )
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .darkroomTooltip(L10n.tr("toolbar.sig.insertTooltip"), preferredEdge: tooltipEdge)

            if isHovered {
                Button {
                    DarkroomTooltipController.shared.hideImmediately()
                    onDelete()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(DarkroomTheme.textPrimary)
                        .frame(width: 14, height: 14)
                        .background(
                            Circle()
                                .fill(DarkroomTheme.semanticDanger.opacity(0.92))
                        )
                }
                .buttonStyle(.plain)
                .offset(x: 3, y: -3)
                .darkroomTooltip(L10n.tr("toolbar.sig.deleteTooltip"), preferredEdge: tooltipEdge)
            }
        }
        .padding(.top, 2)
        .padding(.trailing, 2)
        .onHover { isHovered = $0 }
    }
}

private struct SignatureThumbnailCanvas: View {
    let strokes: [SignatureStroke]
    let aspectRatio: CGFloat
    let inkColor: Color

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 4, size.height > 4, !strokes.isEmpty else { return }
            let pad: CGFloat = 3
            let availW = size.width - pad * 2
            let availH = size.height - pad * 2
            let boxAspect = availW / availH
            let drawW: CGFloat
            let drawH: CGFloat
            if aspectRatio > boxAspect {
                drawW = availW
                drawH = availW / aspectRatio
            } else {
                drawH = availH
                drawW = availH * aspectRatio
            }
            let drawRect = CGRect(
                x: pad + (availW - drawW) * 0.5,
                y: pad + (availH - drawH) * 0.5,
                width: drawW,
                height: drawH
            )

            func mapPt(_ p: SignaturePoint) -> CGPoint {
                CGPoint(x: drawRect.minX + p.x * drawRect.width, y: drawRect.minY + p.y * drawRect.height)
            }

            for stroke in strokes where !stroke.points.isEmpty {
                let pts = stroke.points
                if pts.count == 1 {
                    let c = mapPt(pts[0])
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 1, y: c.y - 1, width: 2, height: 2)), with: .color(inkColor))
                    continue
                }
                var path = Path()
                path.move(to: mapPt(pts[0]))
                for i in 1..<pts.count {
                    let prev = mapPt(pts[i - 1])
                    let curr = mapPt(pts[i])
                    let mid = (i == pts.count - 1) ? curr : CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                    path.addQuadCurve(to: mid, control: prev)
                }
                ctx.stroke(
                    path,
                    with: .color(inkColor),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }
}
