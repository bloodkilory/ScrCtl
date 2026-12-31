import AppKit
import CoreGraphics
import Observation
import SwiftUI

/// Multi-window coordinator for editing local image files, scrolling screenshots, and pinned images.
@MainActor
public final class ScreenshotEditorWindowController: NSObject {
    private var sessions: [ObjectIdentifier: ImageEditorSessionController] = [:]
    private var fileSessions: [URL: ObjectIdentifier] = [:]
    private var cascadeIndex: Int = 0

    /// Opens an in-memory image (e.g., scrolling screenshot or pinned image) in a new editor window.
    public func present(
        image: CGImage,
        title: String = L10n.tr("editor.defaultTitle"),
        onCompleteCopy: @escaping (CGImage) -> Void,
        onCompleteSave: @escaping (CGImage) -> URL?,
        onCompletePin: @escaping (CGImage, CGRect) -> Void,
        onRequestOpenFiles: (() -> Void)? = nil,
        onDropImageURLs: (([URL]) -> Void)? = nil,
        onShowToast: ((String, String?, ToastHUDController.Tone, String?, (() -> Void)?) -> Void)? = nil
    ) {
        let session = ImageEditorSessionController(
            initialImage: image,
            sourceFile: nil,
            title: title,
            cascadeOffset: nextCascadeOffset(),
            onCompleteCopy: onCompleteCopy,
            onCompleteSaveFallback: onCompleteSave,
            onCompletePin: onCompletePin,
            onRequestOpenFiles: onRequestOpenFiles,
            onDropImageURLs: onDropImageURLs,
            onShowToast: onShowToast
        )
        registerAndShow(session, fileURL: nil)
    }

    /// Backwards-compatible overload preserving the original void-returning save callback signature.
    public func present(
        image: CGImage,
        title: String = L10n.tr("editor.scrollTitle"),
        onCompleteCopy: @escaping (CGImage) -> Void,
        onCompleteSave: @escaping (CGImage) -> Void,
        onCompletePin: @escaping (CGImage, CGRect) -> Void
    ) {
        present(
            image: image,
            title: title,
            onCompleteCopy: onCompleteCopy,
            onCompleteSave: { img in
                onCompleteSave(img)
                return nil
            },
            onCompletePin: onCompletePin
        )
    }

    /// Opens a local image file in an editor window; if the same file is already open, focuses its existing window.
    public func openFile(
        _ file: LoadedImageFile,
        onCompleteCopy: @escaping (CGImage) -> Void,
        onCompletePin: @escaping (CGImage, CGRect) -> Void,
        onRequestOpenFiles: (() -> Void)? = nil,
        onDropImageURLs: (([URL]) -> Void)? = nil,
        onShowToast: ((String, String?, ToastHUDController.Tone, String?, (() -> Void)?) -> Void)? = nil
    ) {
        let canonicalURL = file.url.standardizedFileURL
        if let existingKey = fileSessions[canonicalURL], let existingSession = sessions[existingKey] {
            existingSession.bringToFront()
            return
        }

        let session = ImageEditorSessionController(
            initialImage: file.image,
            sourceFile: file,
            title: canonicalURL.lastPathComponent,
            cascadeOffset: nextCascadeOffset(),
            onCompleteCopy: onCompleteCopy,
            onCompleteSaveFallback: { _ in nil },
            onCompletePin: onCompletePin,
            onRequestOpenFiles: onRequestOpenFiles,
            onDropImageURLs: onDropImageURLs,
            onShowToast: onShowToast
        )
        registerAndShow(session, fileURL: canonicalURL)

        if file.isAnimated {
            onShowToast?(
                L10n.tr("editor.animatedLoaded.title"),
                L10n.tr("editor.animatedLoaded.subtitle"),
                .warning,
                nil,
                nil
            )
        }
    }

    public func dismiss() {
        let all = Array(sessions.values)
        sessions.removeAll()
        fileSessions.removeAll()
        for session in all {
            session.forceClose()
        }
    }

    public var openWindowCount: Int {
        sessions.count
    }

    internal var activeSessionTextOverlayForTesting: LiveTextSelectionOverlayView? {
        sessions.values.first?.textSelectionOverlayForTesting
    }

    internal var activeSessionToolbarModelForTesting: ToolbarViewModel? {
        sessions.values.first?.toolbarModelForTesting
    }

    internal var activeSessionWindowForTesting: NSWindow? {
        sessions.values.first?.windowForTesting
    }

    internal var activeSessionCanvasForTesting: AnnotationCanvasView? {
        sessions.values.first?.annotationCanvasForTesting
    }

    private func nextCascadeOffset() -> CGPoint {
        let activeCount = sessions.count
        if activeCount == 0 {
            cascadeIndex = 0
            return .zero
        }
        cascadeIndex = (cascadeIndex + 1) % 7
        let step = CGFloat(cascadeIndex) * 26.0
        return CGPoint(x: step, y: -step)
    }

    private func registerAndShow(_ session: ImageEditorSessionController, fileURL: URL?) {
        let key = ObjectIdentifier(session)
        sessions[key] = session
        if let fileURL {
            fileSessions[fileURL] = key
        }
        session.onDidClose = { [weak self] in
            self?.sessions.removeValue(forKey: key)
            if let fileURL, self?.fileSessions[fileURL] == key {
                self?.fileSessions.removeValue(forKey: fileURL)
            }
        }
        session.show()
    }

    /// Computes a zoom-independent logical reference size for `pixelSize` so stroke widths and fonts
    /// remain visually proportionate on both standard screenshots and large multi-megapixel photos.
    public static func computeReferenceSize(forPixelSize pixelSize: CGSize, backingScale: CGFloat) -> CGSize {
        let scale = max(1.0, backingScale)
        let rawW = max(1.0, pixelSize.width / scale)
        let rawH = max(1.0, pixelSize.height / scale)
        let maxDimension = max(rawW, rawH)
        let referenceCap: CGFloat = 1400.0
        if maxDimension <= referenceCap {
            return CGSize(width: rawW, height: rawH)
        }
        // Preserve full reference size for tall stitched images whose width is modest
        if rawW <= referenceCap && rawH > rawW * 2.2 {
            return CGSize(width: rawW, height: rawH)
        }
        let ratio = referenceCap / maxDimension
        return CGSize(width: max(1.0, rawW * ratio), height: max(1.0, rawH * ratio))
    }
}

// MARK: - Single Window Editor Session

@MainActor
private final class ImageEditorSessionController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var history: ImageEditorHistory
    private let sourceFile: LoadedImageFile?
    private let displayTitle: String
    private let cascadeOffset: CGPoint
    private let backingScale: CGFloat

    private var annotationCanvas: AnnotationCanvasView?
    private var textSelectionOverlay: LiveTextSelectionOverlayView?
    private var cropOverlay: ImageCropOverlayView?
    private var docContainer: CenteredDocumentView?
    private var scrollView: NSScrollView?
    private var toolbarModel: ToolbarViewModel?
    private var footerModel: EditorFooterViewModel?
    private let signatureCreator = TrackpadSignaturePanelController()
    private var keyMonitor: Any?
    private var ocrTask: Task<Void, Never>?
    private var ocrGeneration: UInt64 = 0
    private var allowCloseWithoutPrompt = false

    private var zoomScale: CGFloat = 1.0

    private let onCompleteCopy: (CGImage) -> Void
    private let onCompleteSaveFallback: (CGImage) -> URL?
    private let onCompletePin: (CGImage, CGRect) -> Void
    private let onRequestOpenFiles: (() -> Void)?
    private let onDropImageURLs: (([URL]) -> Void)?
    private let onShowToast: ((String, String?, ToastHUDController.Tone, String?, (() -> Void)?) -> Void)?
    var onDidClose: (() -> Void)?

    internal var textSelectionOverlayForTesting: LiveTextSelectionOverlayView? { textSelectionOverlay }
    internal var toolbarModelForTesting: ToolbarViewModel? { toolbarModel }
    internal var windowForTesting: NSWindow? { window }
    internal var annotationCanvasForTesting: AnnotationCanvasView? { annotationCanvas }

    init(
        initialImage: CGImage,
        sourceFile: LoadedImageFile?,
        title: String,
        cascadeOffset: CGPoint,
        onCompleteCopy: @escaping (CGImage) -> Void,
        onCompleteSaveFallback: @escaping (CGImage) -> URL?,
        onCompletePin: @escaping (CGImage, CGRect) -> Void,
        onRequestOpenFiles: (() -> Void)?,
        onDropImageURLs: (([URL]) -> Void)?,
        onShowToast: ((String, String?, ToastHUDController.Tone, String?, (() -> Void)?) -> Void)?
    ) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let scale = screen?.backingScaleFactor ?? 2.0
        self.backingScale = scale

        let refSize = ScreenshotEditorWindowController.computeReferenceSize(
            forPixelSize: CGSize(width: initialImage.width, height: initialImage.height),
            backingScale: scale
        )
        self.history = ImageEditorHistory(baseImage: initialImage, referenceSize: refSize)
        self.sourceFile = sourceFile
        self.displayTitle = title
        self.cascadeOffset = cascadeOffset
        self.onCompleteCopy = onCompleteCopy
        self.onCompleteSaveFallback = onCompleteSaveFallback
        self.onCompletePin = onCompletePin
        self.onRequestOpenFiles = onRequestOpenFiles
        self.onDropImageURLs = onDropImageURLs
        self.onShowToast = onShowToast
        super.init()
    }

    func show() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1280, height: 840)

        let refSize = history.currentReferenceSize
        let isTallStitched = refSize.height > refSize.width * 2.2

        let targetW = min(visibleFrame.width * 0.84, max(720, refSize.width + 96))
        let targetH = min(visibleFrame.height * 0.86, max(520, refSize.height + 168))

        let originX = min(
            max(visibleFrame.minX + 16, visibleFrame.midX - targetW / 2 + cascadeOffset.x),
            visibleFrame.maxX - targetW - 16
        )
        let originY = min(
            max(visibleFrame.minY + 16, visibleFrame.midY - targetH / 2 + cascadeOffset.y),
            visibleFrame.maxY - targetH - 16
        )
        let windowRect = NSRect(x: originX, y: originY, width: targetW, height: targetH)

        let win = NSWindow(
            contentRect: windowRect,
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titlebarAppearsTransparent = true
        win.backgroundColor = DarkroomTheme.nsBgCanvas
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.minSize = NSSize(width: 640, height: 420)
        if let fileURL = sourceFile?.url {
            win.representedURL = fileURL
        }

        let rootContainer = EditorDropContainerView(frame: NSRect(origin: .zero, size: windowRect.size))
        rootContainer.wantsLayer = true
        rootContainer.layer?.backgroundColor = DarkroomTheme.nsBgCanvas.cgColor
        rootContainer.onDropImageURLs = { [weak self] urls in
            self?.onDropImageURLs?(urls)
        }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 54, width: windowRect.width, height: windowRect.height - 88))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = DarkroomTheme.nsBgCanvas
        scroll.borderType = .noBorder

        let initialViewport = scroll.contentSize
        let initialZoom = computeFitScale(
            referenceSize: refSize,
            viewportSize: initialViewport,
            widthOnlyForTallImage: isTallStitched
        )
        self.zoomScale = initialZoom

        let canvasSize = CGSize(width: refSize.width * initialZoom, height: refSize.height * initialZoom)
        let canvas = AnnotationCanvasView(frame: NSRect(origin: .zero, size: canvasSize), showsBaseImage: true)
        canvas.referenceSize = refSize
        canvas.setBaseImage(history.currentBaseImage)

        let textOverlay = LiveTextSelectionOverlayView(frame: canvas.bounds)
        textOverlay.onAugmentContextMenu = { [weak self] menu in
            guard let self else { return }
            if !menu.items.isEmpty {
                menu.addItem(.separator())
            }
            if let all = self.textSelectionOverlay?.allText, !all.isEmpty {
                let copyAll = NSMenuItem(title: L10n.tr("editor.menu.copyAllText"), action: #selector(self.handleMenuCopyAllText), keyEquivalent: "")
                copyAll.target = self
                menu.addItem(copyAll)
            }
            let copyImg = NSMenuItem(title: L10n.tr("editor.menu.copyAndClose"), action: #selector(self.handleMenuConfirmCopy), keyEquivalent: "")
            copyImg.target = self
            menu.addItem(copyImg)
        }

        let crop = ImageCropOverlayView(frame: canvas.bounds)
        crop.imagePixelSize = CGSize(width: history.currentBaseImage.width, height: history.currentBaseImage.height)
        crop.isHidden = true
        crop.onApplyRequested = { [weak self] in
            self?.applyCrop()
        }

        let docClip = CenteredDocumentView(canvas: canvas, textOverlay: textOverlay, cropOverlay: crop)
        scroll.documentView = docClip
        docClip.updateCanvasLayout(minViewportSize: scroll.contentSize)

        if isTallStitched {
            let topPoint = NSPoint(x: 0, y: max(0, docClip.frame.height - scroll.contentSize.height))
            scroll.contentView.scroll(to: topPoint)
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        let isFileMode = sourceFile != nil
        let model = ToolbarViewModel(
            showScrollButton: false,
            showPinButton: true,
            showImageTransformTools: true,
            showSaveAsButton: isFileMode,
            saveButtonTooltip: isFileMode ? L10n.tr("toolbar.saveOriginal") : L10n.tr("toolbar.saveImage")
        )
        model.applyRecommendedSizing(forLogicalSize: refSize)
        canvas.currentStyle = model.style

        let fModel = EditorFooterViewModel(
            formatBadge: sourceFile?.formatBadgeTitle,
            pixelSize: CGSize(width: history.currentBaseImage.width, height: history.currentBaseImage.height),
            isFileMode: isFileMode,
            isAnimatedSource: sourceFile?.isAnimated ?? false,
            isDirty: false,
            zoomPercent: Double((initialZoom * 100).rounded())
        )

        canvas.onDocumentChanged = { [weak self] doc in
            guard let self else { return }
            self.history.recordAnnotationDocumentChange(doc)
            self.syncUIStateFromHistory()
        }

        canvas.onSignatureSelectionChanged = { [weak self] placed in
            guard let self, let placed, let model = self.toolbarModel, model.activeTool == .signature else { return }
            model.syncStyleFromSelectedSignature(color: placed.color, strokeWidth: placed.strokeWidth)
            self.annotationCanvas?.setCurrentStyleSilently(model.style)
        }

        model.onSelectTool = { [weak self] tool in
            guard let self else { return }
            if tool != nil && self.toolbarModel?.isCropping == true {
                self.exitCropMode()
            }
            self.annotationCanvas?.activeTool = tool
            self.syncTextSelectionEnabled()
        }
        model.onCopyAllText = { [weak self] in
            self?.copyAllRecognizedText()
        }
        model.onStyleChanged = { [weak canvas] style in
            canvas?.currentStyle = style
        }
        model.onInsertSignature = { [weak self] signature in
            guard let self, let canvas = self.annotationCanvas else { return }
            self.toolbarModel?.signatureStore.select(id: signature.id)
            _ = canvas.insertSignature(signature)
        }
        model.onCreateSignature = { [weak self] in
            guard let self else { return }
            self.signatureCreator.present(
                relativeTo: self.window,
                level: .floating,
                onComplete: { [weak self] saved in
                    guard let self else { return }
                    self.toolbarModel?.signatureStore.add(saved)
                    if self.toolbarModel?.activeTool != .signature {
                        self.toolbarModel?.selectTool(.signature)
                    }
                    _ = self.annotationCanvas?.insertSignature(saved)
                }
            )
        }
        model.onDeleteSignature = { [weak self] id in
            self?.toolbarModel?.signatureStore.delete(id: id)
        }
        model.onToggleCrop = { [weak self] in
            self?.toggleCropMode()
        }
        model.onSelectCropAspectRatio = { [weak self] ratio in
            self?.cropOverlay?.setAspectRatio(ratio)
        }
        model.onResetCrop = { [weak self] in
            self?.cropOverlay?.resetCrop()
            self?.toolbarModel?.cropAspectRatio = .free
        }
        model.onCancelCrop = { [weak self] in
            self?.exitCropMode()
        }
        model.onApplyCrop = { [weak self] in
            self?.applyCrop()
        }
        model.onRotateLeft = { [weak self] in
            self?.applyRotation(.counterClockwise90)
        }
        model.onRotateRight = { [weak self] in
            self?.applyRotation(.clockwise90)
        }
        model.onUndo = { [weak self] in
            self?.performUndo()
        }
        model.onRedo = { [weak self] in
            self?.performRedo()
        }
        model.onSave = { [weak self] in
            self?.triggerSave()
        }
        model.onSaveAs = { [weak self] in
            self?.triggerSaveAs()
        }
        model.onPin = { [weak self] in
            self?.triggerPin()
        }
        model.onCancel = { [weak self] in
            self?.requestCloseWindow()
        }
        model.onConfirm = { [weak self] in
            self?.triggerConfirmCopy()
        }

        let footerBar = EditorFooterMetadataHostView(
            model: fModel,
            onZoomChange: { [weak self] newZoom in
                self?.applyZoom(newZoom)
            },
            onZoomToFit: { [weak self] in
                self?.zoomToFit()
            }
        )
        footerBar.frame = NSRect(x: 0, y: 0, width: windowRect.width, height: 54)
        footerBar.autoresizingMask = [.width]

        let floatingToolbarHost = NSHostingView(rootView: FloatingToolbarView(model: model))
        floatingToolbarHost.translatesAutoresizingMaskIntoConstraints = false

        rootContainer.addSubview(scroll)
        rootContainer.addSubview(footerBar)
        rootContainer.addSubview(floatingToolbarHost)

        NSLayoutConstraint.activate([
            floatingToolbarHost.centerXAnchor.constraint(equalTo: rootContainer.centerXAnchor),
            floatingToolbarHost.bottomAnchor.constraint(equalTo: footerBar.topAnchor, constant: -10),
        ])

        win.contentView = rootContainer
        self.window = win
        self.annotationCanvas = canvas
        self.textSelectionOverlay = textOverlay
        self.cropOverlay = crop
        self.docContainer = docClip
        self.scrollView = scroll
        self.toolbarModel = model
        self.footerModel = fModel

        syncWindowTitleAndDirtyFlag()
        installKeyMonitor()
        startOCR(for: history.currentBaseImage)

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func bringToFront() {
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func forceClose() {
        allowCloseWithoutPrompt = true
        cleanupAndClose()
    }

    private func requestCloseWindow() {
        guard let window else { return }
        if windowShouldClose(window) {
            allowCloseWithoutPrompt = true
            cleanupAndClose()
        }
    }

    private func cleanupAndClose() {
        signatureCreator.dismiss(notifyCancel: false)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        ocrTask?.cancel()
        ocrTask = nil
        DarkroomTooltipController.shared.hideImmediately()
        textSelectionOverlay?.cleanup()
        let closingWindow = window
        window = nil
        annotationCanvas = nil
        textSelectionOverlay = nil
        cropOverlay = nil
        docContainer = nil
        toolbarModel = nil
        footerModel = nil
        scrollView = nil
        closingWindow?.orderOut(nil)
        closingWindow?.close()
        onDidClose?()
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        guard let scroll = scrollView, let doc = docContainer else { return }
        doc.updateCanvasLayout(minViewportSize: scroll.contentSize)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if allowCloseWithoutPrompt || sourceFile == nil || !history.isDirty {
            return true
        }
        annotationCanvas?.commitActiveTextIfNeeded()
        if toolbarModel?.isCropping == true {
            exitCropMode()
        }

        let alert = NSAlert()
        alert.messageText = L10n.tr("editor.closeAlert.title", displayTitle)
        alert.informativeText = L10n.tr("editor.closeAlert.body")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.tr("editor.closeAlert.save"))
        alert.addButton(withTitle: L10n.tr("editor.closeAlert.dontSave"))
        alert.addButton(withTitle: L10n.tr("editor.closeAlert.cancel"))

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            return triggerSave()
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        signatureCreator.dismiss(notifyCancel: false)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        ocrTask?.cancel()
        ocrTask = nil
        DarkroomTooltipController.shared.hideImmediately()
        textSelectionOverlay?.cleanup()
        window = nil
        annotationCanvas = nil
        textSelectionOverlay = nil
        cropOverlay = nil
        docContainer = nil
        toolbarModel = nil
        footerModel = nil
        scrollView = nil
        onDidClose?()
    }

    // MARK: - Keyboard Shortcuts

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let win = self.window, win.isKeyWindow else { return event }
            if let first = win.firstResponder as? NSTextView, first.isEditable {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let keyChar = event.charactersIgnoringModifiers?.lowercased()

            if event.keyCode == 51 || event.keyCode == 117 { // Delete / Forward Delete
                if self.toolbarModel?.isCropping != true,
                   self.annotationCanvas?.deleteSelectedSignature() == true {
                    return nil
                }
            }
            if event.keyCode == 53 { // Esc
                if self.toolbarModel?.isCropping == true {
                    self.exitCropMode()
                } else if self.annotationCanvas?.hasSelectedSignature == true {
                    self.annotationCanvas?.deselectSignature()
                } else if self.toolbarModel?.activeTool != nil {
                    self.toolbarModel?.selectTool(nil)
                } else if self.textSelectionOverlay?.hasActiveSelection == true {
                    self.textSelectionOverlay?.clearSelection()
                } else {
                    self.requestCloseWindow()
                }
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                if self.toolbarModel?.isCropping == true {
                    self.applyCrop()
                } else {
                    self.triggerConfirmCopy()
                }
                return nil
            }
            if flags == .command && keyChar == "z" {
                if self.toolbarModel?.isCropping != true {
                    self.performUndo()
                }
                return nil
            }
            if flags == [.command, .shift] && keyChar == "z" {
                if self.toolbarModel?.isCropping != true {
                    self.performRedo()
                }
                return nil
            }
            if flags == .command && keyChar == "s" {
                if self.toolbarModel?.isCropping != true {
                    _ = self.triggerSave()
                }
                return nil
            }
            if flags == [.command, .shift] && keyChar == "s" {
                if self.toolbarModel?.isCropping != true {
                    _ = self.triggerSaveAs()
                }
                return nil
            }
            if flags == .command && keyChar == "a" {
                if self.toolbarModel?.isCropping != true,
                   self.toolbarModel?.activeTool == nil,
                   self.textSelectionOverlay?.selectAllText() == true {
                    return nil
                }
            }
            if flags == [.command, .shift] && keyChar == "c" {
                if self.toolbarModel?.isCropping != true {
                    self.copyAllRecognizedText()
                }
                return nil
            }
            if flags == .command && keyChar == "c" {
                if self.toolbarModel?.isCropping != true {
                    if let selected = self.textSelectionOverlay?.selectedText, !selected.isEmpty {
                        self.copyRecognizedText(selected, isAll: false)
                    } else {
                        self.triggerConfirmCopy()
                    }
                }
                return nil
            }
            if flags == .command && keyChar == "w" {
                self.requestCloseWindow()
                return nil
            }
            if flags == .command && keyChar == "o" {
                self.onRequestOpenFiles?()
                return nil
            }
            if flags == .command && keyChar == "l" {
                if self.toolbarModel?.isCropping != true {
                    self.applyRotation(.counterClockwise90)
                }
                return nil
            }
            if flags == .command && keyChar == "r" {
                if self.toolbarModel?.isCropping != true {
                    self.applyRotation(.clockwise90)
                }
                return nil
            }
            if flags == .command && (keyChar == "=" || keyChar == "+") {
                self.applyZoom(self.zoomScale * 1.25)
                return nil
            }
            if flags == .command && keyChar == "-" {
                self.applyZoom(self.zoomScale / 1.25)
                return nil
            }
            if flags == .command && keyChar == "0" {
                self.zoomToFit()
                return nil
            }
            if flags.isEmpty && keyChar == "[" && self.toolbarModel?.isCropping != true {
                self.toolbarModel?.nudgeActiveSize(increase: false)
                return nil
            }
            if flags.isEmpty && keyChar == "]" && self.toolbarModel?.isCropping != true {
                self.toolbarModel?.nudgeActiveSize(increase: true)
                return nil
            }
            return event
        }
    }

    // MARK: - Zoom & Layout

    private func computeFitScale(
        referenceSize: CGSize,
        viewportSize: CGSize,
        widthOnlyForTallImage: Bool = false
    ) -> CGFloat {
        let pad: CGFloat = 56
        let availW = max(120, viewportSize.width - pad)
        let availH = max(120, viewportSize.height - pad - 56) // leave breathing room above floating toolbar
        let scaleW = availW / max(1, referenceSize.width)
        let scaleH = availH / max(1, referenceSize.height)
        let fit = widthOnlyForTallImage ? min(1.0, scaleW) : min(1.0, min(scaleW, scaleH))
        return min(max(0.25, fit), 3.0)
    }

    private func zoomToFit() {
        guard let scroll = scrollView else { return }
        let fit = computeFitScale(referenceSize: history.currentReferenceSize, viewportSize: scroll.contentSize)
        applyZoom(fit)
    }

    private func applyZoom(_ scale: CGFloat) {
        guard let canvas = annotationCanvas, let scroll = scrollView, let doc = docContainer else { return }
        canvas.commitActiveTextIfNeeded()
        let clamped = min(max(0.25, scale), 3.0)
        zoomScale = clamped
        let ref = history.currentReferenceSize
        let newSize = CGSize(width: ref.width * clamped, height: ref.height * clamped)
        canvas.frame.size = newSize
        textSelectionOverlay?.frame = canvas.frame
        cropOverlay?.frame = canvas.frame
        doc.updateCanvasLayout(minViewportSize: scroll.contentSize)
        footerModel?.zoomPercent = Double((clamped * 100).rounded())
    }

    // MARK: - Crop & Rotate

    private func toggleCropMode() {
        if toolbarModel?.isCropping == true {
            exitCropMode()
        } else {
            enterCropMode()
        }
    }

    private func enterCropMode() {
        guard let canvas = annotationCanvas, let crop = cropOverlay else { return }
        canvas.commitActiveTextIfNeeded()
        toolbarModel?.selectTool(nil)
        canvas.activeTool = nil

        let img = history.currentBaseImage
        crop.imagePixelSize = CGSize(width: img.width, height: img.height)
        crop.resetCrop()
        crop.frame = canvas.frame
        crop.isHidden = false
        toolbarModel?.cropAspectRatio = .free
        toolbarModel?.isCropping = true
        syncTextSelectionEnabled()
    }

    private func exitCropMode() {
        cropOverlay?.isHidden = true
        toolbarModel?.isCropping = false
        syncTextSelectionEnabled()
    }

    // MARK: - Live Text OCR

    private func syncTextSelectionEnabled() {
        let enabled = (toolbarModel?.activeTool == nil && toolbarModel?.isCropping != true)
        textSelectionOverlay?.isSelectionEnabled = enabled
    }

    private func startOCR(for image: CGImage) {
        ocrGeneration &+= 1
        let gen = ocrGeneration
        ocrTask?.cancel()
        textSelectionOverlay?.clearOCRResult()
        toolbarModel?.hasRecognizedText = false

        ocrTask = Task { @MainActor [weak self] in
            let result = await ImageOCRService.analyze(image: image)
            guard !Task.isCancelled, let self, self.ocrGeneration == gen else { return }
            self.textSelectionOverlay?.applyOCRResult(result)
            self.syncTextSelectionEnabled()
            self.toolbarModel?.hasRecognizedText = result.hasText
        }
    }

    private func copyAllRecognizedText() {
        guard let all = textSelectionOverlay?.allText, !all.isEmpty else { return }
        copyRecognizedText(all, isAll: true)
    }

    private func copyRecognizedText(_ text: String, isAll: Bool) {
        ClipboardService.copyText(text)
        let trimmed = text.replacingOccurrences(of: "\n", with: " ")
        let preview = trimmed.count > 26 ? String(trimmed.prefix(26)) + "…" : trimmed
        onShowToast?(
            isAll ? L10n.tr("toast.copiedAllText") : L10n.tr("toast.copiedSelectedText"),
            L10n.tr("toast.charCountPreview", text.count, preview),
            .success,
            nil,
            nil
        )
    }

    @objc private func handleMenuCopyAllText() {
        copyAllRecognizedText()
    }

    @objc private func handleMenuConfirmCopy() {
        triggerConfirmCopy()
    }

    private func applyCrop() {
        guard let crop = cropOverlay, !crop.isHidden else { return }
        let pixelRect = crop.currentPixelRect
        guard let composited = exportFinalImage() else {
            exitCropMode()
            return
        }
        guard let cropped = ImageTransformService.crop(composited, toTopLeftPixelRect: pixelRect) else {
            onShowToast?(L10n.tr("editor.cropTooSmall.title"), L10n.tr("editor.cropTooSmall.subtitle"), .warning, nil, nil)
            return
        }
        exitCropMode()
        commitRasterTransform(newImage: cropped)
    }

    private func applyRotation(_ direction: ImageRotationDirection) {
        if toolbarModel?.isCropping == true {
            exitCropMode()
        }
        guard let composited = exportFinalImage(),
              let rotated = ImageTransformService.rotate90(composited, direction: direction) else {
            return
        }
        commitRasterTransform(newImage: rotated)
    }

    private func commitRasterTransform(newImage: CGImage) {
        let newRefSize = ScreenshotEditorWindowController.computeReferenceSize(
            forPixelSize: CGSize(width: newImage.width, height: newImage.height),
            backingScale: backingScale
        )
        history.applyRasterTransform(newBaseImage: newImage, newReferenceSize: newRefSize)
        refreshCanvasFromHistory(refitZoom: true)
    }

    // MARK: - Undo / Redo

    private func performUndo() {
        annotationCanvas?.commitActiveTextIfNeeded()
        let imageChanged = history.undo()
        refreshCanvasFromHistory(refitZoom: imageChanged)
    }

    private func performRedo() {
        annotationCanvas?.commitActiveTextIfNeeded()
        let imageChanged = history.redo()
        refreshCanvasFromHistory(refitZoom: imageChanged)
    }

    private func refreshCanvasFromHistory(refitZoom: Bool) {
        guard let canvas = annotationCanvas, let scroll = scrollView, let doc = docContainer else { return }
        let img = history.currentBaseImage
        let ref = history.currentReferenceSize

        canvas.referenceSize = ref
        canvas.setBaseImage(img)
        canvas.setDocumentSilently(history.currentDocument)
        cropOverlay?.imagePixelSize = CGSize(width: img.width, height: img.height)

        if refitZoom {
            canvas.deselectSignature()
            let fit = computeFitScale(referenceSize: ref, viewportSize: scroll.contentSize)
            zoomScale = fit
            footerModel?.zoomPercent = Double((fit * 100).rounded())
            toolbarModel?.applyRecommendedSizing(forLogicalSize: ref)
        }
        canvas.frame.size = CGSize(width: ref.width * zoomScale, height: ref.height * zoomScale)
        textSelectionOverlay?.frame = canvas.frame
        cropOverlay?.frame = canvas.frame
        doc.updateCanvasLayout(minViewportSize: scroll.contentSize)

        syncUIStateFromHistory()
        if refitZoom {
            startOCR(for: img)
        }
    }

    private func syncUIStateFromHistory() {
        toolbarModel?.canUndo = history.canUndo
        toolbarModel?.canRedo = history.canRedo
        footerModel?.pixelSize = CGSize(width: history.currentBaseImage.width, height: history.currentBaseImage.height)
        footerModel?.isDirty = history.isDirty
        syncWindowTitleAndDirtyFlag()
    }

    private func syncWindowTitleAndDirtyFlag() {
        guard let window else { return }
        let img = history.currentBaseImage
        window.title = "\(displayTitle) · \(img.width) × \(img.height) px"
        window.isDocumentEdited = (sourceFile != nil && history.isDirty)
    }

    // MARK: - Export, Save, Copy & Pin

    private func exportFinalImage() -> CGImage? {
        guard let canvas = annotationCanvas else { return nil }
        canvas.commitActiveTextIfNeeded()
        return AnnotationRenderer.exportAnnotatedImage(
            baseImage: history.currentBaseImage,
            document: history.currentDocument,
            logicalSize: history.currentReferenceSize
        )
    }

    @discardableResult
    private func triggerSave() -> Bool {
        guard let output = exportFinalImage() else { return false }

        guard let sourceFile else {
            if let savedURL = onCompleteSaveFallback(output) {
                history.markSaved()
                syncUIStateFromHistory()
                _ = savedURL
                return true
            }
            return false
        }

        let pixelSize = CGSize(width: output.width, height: output.height)
        switch sourceFile.overwriteEligibility(forPixelSize: pixelSize) {
        case let .allowed(format):
            do {
                try FileSaveService.writeImage(output, to: sourceFile.url, format: format, atomically: true)
                history.markSaved()
                syncUIStateFromHistory()
                onShowToast?(
                    L10n.tr("editor.savedOriginal"),
                    "\(sourceFile.url.lastPathComponent) · \(format.displayName)",
                    .success,
                    L10n.tr("toast.revealInFinder"),
                    { NSWorkspace.shared.activateFileViewerSelecting([sourceFile.url]) }
                )
                return true
            } catch {
                onShowToast?(L10n.tr("editor.saveOriginalFailed"), error.localizedDescription, .error, nil, nil)
                return false
            }

        case let .requiresSaveAs(reason, suggestedFormat):
            onShowToast?(L10n.tr("editor.switchedToSaveAs"), reason, .warning, nil, nil)
            return performSaveAs(output: output, preferredFormat: suggestedFormat)
        }
    }

    @discardableResult
    private func triggerSaveAs() -> Bool {
        guard let output = exportFinalImage() else { return false }
        let preferred = sourceFile?.preferredSaveAsFormat ?? .png
        return performSaveAs(output: output, preferredFormat: preferred)
    }

    private func performSaveAs(output: CGImage, preferredFormat: ImageOutputFormat) -> Bool {
        let targetDir: URL
        let suggestedStem: String
        if let sourceFile {
            targetDir = sourceFile.url.deletingLastPathComponent()
            let stem = sourceFile.url.deletingPathExtension().lastPathComponent
            suggestedStem = "\(stem)_edited"
        } else {
            targetDir = FileSaveService.defaultScreenshotDirectory
            suggestedStem = (FileSaveService.timestampedFilename(prefix: "ScrCtl", ext: "png") as NSString).deletingPathExtension
        }

        guard let savedURL = FileSaveService.saveImageAsWithPanel(
            output,
            defaultDirectory: targetDir,
            suggestedBaseName: suggestedStem,
            preferredFormat: preferredFormat
        ) else {
            return false
        }

        if sourceFile == nil || savedURL.standardizedFileURL == sourceFile?.url.standardizedFileURL {
            history.markSaved()
            syncUIStateFromHistory()
        }
        onShowToast?(
            L10n.tr("editor.savedCopy"),
            savedURL.lastPathComponent,
            .success,
            L10n.tr("toast.revealInFinder"),
            { NSWorkspace.shared.activateFileViewerSelecting([savedURL]) }
        )
        return true
    }

    private func triggerConfirmCopy() {
        guard let output = exportFinalImage() else { return }
        allowCloseWithoutPrompt = true
        cleanupAndClose()
        onCompleteCopy(output)
    }

    private func triggerPin() {
        guard let output = exportFinalImage(), let win = window else { return }
        let screen = win.screen ?? NSScreen.main
        let vis = screen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1000, height: 700)
        let ref = history.currentReferenceSize
        let pinW = min(vis.width * 0.45, ref.width)
        let pinH = min(vis.height * 0.65, ref.height * (pinW / max(1, ref.width)))
        let pinRect = NSRect(x: vis.midX - pinW / 2, y: vis.midY - pinH / 2, width: pinW, height: pinH)
        allowCloseWithoutPrompt = true
        cleanupAndClose()
        onCompletePin(output, pinRect)
    }
}

// MARK: - Drop-Enabled Root Container

private final class EditorDropContainerView: NSView {
    var onDropImageURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractSupportedImageURLs(from: sender.draggingPasteboard)
        return urls.isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractSupportedImageURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDropImageURLs?(urls)
        return true
    }

    private func extractSupportedImageURLs(from pasteboard: NSPasteboard) -> [URL] {
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return urls.filter { ImageFileService.isSupportedImageURL($0) }
    }
}

// MARK: - Centered Document Container

private final class CenteredDocumentView: NSView {
    private let canvas: AnnotationCanvasView
    private let textOverlay: LiveTextSelectionOverlayView
    private let cropOverlay: ImageCropOverlayView

    override var isFlipped: Bool { true }

    init(
        canvas: AnnotationCanvasView,
        textOverlay: LiveTextSelectionOverlayView,
        cropOverlay: ImageCropOverlayView
    ) {
        self.canvas = canvas
        self.textOverlay = textOverlay
        self.cropOverlay = cropOverlay
        super.init(frame: canvas.bounds)
        addSubview(canvas)
        addSubview(textOverlay)
        addSubview(cropOverlay)
        canvas.layer?.borderWidth = 1
        canvas.layer?.borderColor = DarkroomTheme.nsBorderHairline.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        textOverlay.clearSelection()
        super.mouseDown(with: event)
    }

    func updateCanvasLayout(minViewportSize: CGSize) {
        let pad: CGFloat = 28
        let bottomClearance: CGFloat = 68
        let docW = max(minViewportSize.width, canvas.frame.width + pad * 2)
        let docH = max(minViewportSize.height, canvas.frame.height + pad + bottomClearance)
        frame = NSRect(origin: .zero, size: CGSize(width: docW, height: docH))
        let canvasOrigin = CGPoint(
            x: (docW - canvas.frame.width) / 2,
            y: max(pad, (docH - bottomClearance - canvas.frame.height) / 2 + pad * 0.5)
        )
        canvas.frame.origin = canvasOrigin
        textOverlay.frame = canvas.frame
        textOverlay.syncGeometry()
        cropOverlay.frame = canvas.frame
    }
}

// MARK: - Footer Bar

@MainActor
@Observable
private final class EditorFooterViewModel {
    var formatBadge: String?
    var pixelSize: CGSize
    var isFileMode: Bool
    var isAnimatedSource: Bool
    var isDirty: Bool
    var zoomPercent: Double

    init(
        formatBadge: String?,
        pixelSize: CGSize,
        isFileMode: Bool,
        isAnimatedSource: Bool,
        isDirty: Bool,
        zoomPercent: Double
    ) {
        self.formatBadge = formatBadge
        self.pixelSize = pixelSize
        self.isFileMode = isFileMode
        self.isAnimatedSource = isAnimatedSource
        self.isDirty = isDirty
        self.zoomPercent = zoomPercent
    }
}

private final class EditorFooterMetadataHostView: NSView {
    init(
        model: EditorFooterViewModel,
        onZoomChange: @escaping (CGFloat) -> Void,
        onZoomToFit: @escaping () -> Void
    ) {
        super.init(frame: .zero)
        let view = EditorFooterMetadataSwiftUI(
            model: model,
            onZoomChange: onZoomChange,
            onZoomToFit: onZoomToFit
        )
        let host = NSHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct EditorFooterMetadataSwiftUI: View {
    @Bindable var model: EditorFooterViewModel
    let onZoomChange: (CGFloat) -> Void
    let onZoomToFit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HairlineDivider(.horizontal)
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    if let badge = model.formatBadge {
                        Text(badge)
                            .font(DarkroomTheme.monoFont(size: 10.5, weight: .semibold))
                            .foregroundStyle(DarkroomTheme.accentAmber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: DarkroomTheme.badgeRadius, style: .continuous)
                                    .fill(DarkroomTheme.accentAmberSoft)
                            )
                    }

                    Text("\(Int(model.pixelSize.width)) × \(Int(model.pixelSize.height)) px")
                        .font(DarkroomTheme.monoFont(size: 11.5, weight: .medium))
                        .foregroundStyle(DarkroomTheme.textSecondary)

                    if model.isFileMode {
                        Text(model.isDirty ? L10n.tr("editor.status.unsaved") : L10n.tr("editor.status.synced"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(model.isDirty ? DarkroomTheme.accentAmber : DarkroomTheme.textMuted)
                    }
                }

                Spacer()

                Text(hintText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DarkroomTheme.textMuted)
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 6) {
                    Button(L10n.tr("editor.zoom.fit")) {
                        onZoomToFit()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DarkroomTheme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(DarkroomTheme.surfaceRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
                    )
                    .darkroomTooltip(L10n.tr("editor.zoom.fitTooltip"))

                    Menu {
                        Button(L10n.tr("editor.zoom.fitTooltip")) { onZoomToFit() }
                        Divider()
                        Button("25%") { onZoomChange(0.25) }
                        Button("50%") { onZoomChange(0.5) }
                        Button("75%") { onZoomChange(0.75) }
                        Button("100%") { onZoomChange(1.0) }
                        Button("150%") { onZoomChange(1.5) }
                        Button("200%") { onZoomChange(2.0) }
                    } label: {
                        Text("\(Int(model.zoomPercent))%")
                            .font(DarkroomTheme.monoFont(size: 11.5, weight: .medium))
                            .foregroundStyle(DarkroomTheme.textPrimary)
                            .padding(.horizontal, 8)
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
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(DarkroomTheme.surfacePanel)
        }
    }

    private var hintText: String {
        if model.isAnimatedSource {
            return L10n.tr("editor.hint.animated")
        }
        if model.isFileMode {
            return L10n.tr("editor.hint.fileMode")
        }
        return L10n.tr("editor.hint.captureMode")
    }
}
