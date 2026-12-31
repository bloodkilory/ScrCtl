import AppKit
import CoreGraphics
import Foundation
import Testing
@preconcurrency import VisionKit
@testable import ScrCtl

@Suite(.serialized)
struct PinnedImageAndOCRTests {
    // MARK: - Helpers

    private static func makeTextImage(
        lines: [String],
        width: Int = 720,
        height: Int = 360
    ) -> CGImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx

        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold),
            .foregroundColor: NSColor.black,
        ]
        for (idx, line) in lines.enumerated() {
            let y = CGFloat(height) - 96.0 - CGFloat(idx) * 72.0
            (line as NSString).draw(at: NSPoint(x: 48, y: y), withAttributes: attrs)
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    private static func makeBlankImage(width: Int = 360, height: Int = 220) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private static func makeMouseEvent(
        type: NSEvent.EventType,
        windowPoint: CGPoint,
        windowNumber: Int,
        clickCount: Int = 1,
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: windowPoint,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: clickCount,
            pressure: type == .leftMouseUp ? 0 : 1
        )!
    }

    private static func makeKeyEvent(
        characters: String,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags = [],
        windowNumber: Int
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    // MARK: - 1. OCR Service Tests

    @Test func preferredLocalesPrioritizesChineseAndEnglishWithinSupportedList() {
        let supported = ["en-US", "fr-FR", "zh-Hans", "zh-Hant", "de-DE"]
        let locales = ImageOCRService.preferredLocales(
            supported: supported,
            userPreferred: ["de-DE", "en-GB"]
        )
        #expect(locales.prefix(3) == ["zh-Hans", "zh-Hant", "en-US"])
        #expect(locales.contains("de-DE"))
        #expect(!locales.contains("ja-JP"))
    }

    @Test func readingOrderSortingOrdersTopToBottomAndLeftToRight() {
        let bottomLine = RecognizedTextLine(
            text: "Bottom",
            normalizedBoundingBox: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)
        )
        let topRight = RecognizedTextLine(
            text: "Right",
            normalizedBoundingBox: CGRect(x: 0.55, y: 0.72, width: 0.3, height: 0.1)
        )
        let topLeft = RecognizedTextLine(
            text: "Left",
            normalizedBoundingBox: CGRect(x: 0.1, y: 0.71, width: 0.3, height: 0.1)
        )

        let joined = ImageOCRService.joinLines([bottomLine, topRight, topLeft])
        #expect(joined == "Left Right\nBottom")
    }

    @MainActor
    @Test func ocrRecognizesChineseAndEnglishTextOffline() async {
        let image = Self.makeTextImage(lines: [
            "ScrCtl Pin OCR 2026",
            "桌面贴图文字识别测试",
        ])

        let visionLines = ImageOCRService.recognizeLinesWithVisionSync(image: image)
        let visionText = ImageOCRService.joinLines(visionLines)
        #expect(!visionLines.isEmpty)
        #expect(visionText.contains("ScrCtl") || visionText.contains("OCR"))
        #expect(visionText.contains("桌面") || visionText.contains("文字识别"))

        let result = await ImageOCRService.analyze(image: image)
        #expect(result.hasText)
        #expect(result.fullText.contains("ScrCtl") || result.fullText.contains("OCR"))
        #expect(result.fullText.contains("桌面") || result.fullText.contains("文字识别"))
    }

    // MARK: - 2. Geometry & Aspect Ratio Scaling Tests

    @Test func aspectPreservingZoomNeverDistortsThinBanners() {
        let bannerSize = CGSize(width: 480, height: 48)
        let initialFrame = CGRect(x: 200, y: 300, width: 480, height: 48)

        let zoomedOutScale = PinnedImageGeometry.clampedScale(
            currentScale: 1.0,
            factor: 0.1,
            logicalSize: bannerSize
        )
        let zoomedOutFrame = PinnedImageGeometry.scaledFrame(
            around: initialFrame,
            logicalSize: bannerSize,
            scale: zoomedOutScale
        )
        let originalRatio = bannerSize.width / bannerSize.height
        let actualRatio = zoomedOutFrame.width / zoomedOutFrame.height
        #expect(abs(actualRatio - originalRatio) < 0.05)
        #expect(abs(zoomedOutFrame.midX - initialFrame.midX) < 1.0)
        #expect(abs(zoomedOutFrame.midY - initialFrame.midY) < 1.0)

        let zoomedInScale = PinnedImageGeometry.clampedScale(
            currentScale: 1.0,
            factor: 5.0,
            logicalSize: bannerSize
        )
        #expect(zoomedInScale == 3.0)
    }

    // MARK: - 3. Free Dragging, Multi-Display & Unrestricted Constrain Tests

    @MainActor
    @Test func pinnedPanelAllowsUnrestrictedPositioningAndSmoothBlankAreaDragging() {
        let controller = PinnedImageWindowController()
        let img = Self.makeBlankImage(width: 320, height: 200)
        let startRect = CGRect(x: 240, y: 260, width: 320, height: 200)
        let panel = controller.pinForTesting(image: img, atAppKitRect: startRect, preferLiveTextOverlay: false)
        defer { controller.closeAll() }

        #expect(!panel.isReleasedWhenClosed)
        #expect(!panel.hidesOnDeactivate)

        // Unrestricted constrainFrameRect allows secondary-display negative & above-menu-bar coordinates
        let offscreenTarget = CGRect(x: -950, y: 2400, width: 320, height: 200)
        #expect(panel.constrainFrameRect(offscreenTarget, to: NSScreen.main) == offscreenTarget)

        guard let content = panel.pinnedContentViewForTesting else {
            Issue.record("PinnedImageContentView should be installed")
            return
        }

        // Simulate mouse drag from (120, 100) by (-420, +180) to move into negative coordinates
        let down = Self.makeMouseEvent(
            type: .leftMouseDown,
            windowPoint: CGPoint(x: 120, y: 100),
            windowNumber: panel.windowNumber
        )
        content.mouseDown(with: down)

        // Step 1: drag +60, +40 in screen space -> window moves from (240, 260) to (300, 300)
        let drag1 = Self.makeMouseEvent(
            type: .leftMouseDragged,
            windowPoint: CGPoint(x: 180, y: 140),
            windowNumber: panel.windowNumber
        )
        content.mouseDragged(with: drag1)
        #expect(abs(panel.frame.origin.x - 300) < 0.5)
        #expect(abs(panel.frame.origin.y - 300) < 0.5)

        // Step 2: drag to negative screen X (-200): since panel is now at x=300, windowPoint.x = -380 => screenX = -80 (delta -440 from 360)
        let drag2 = Self.makeMouseEvent(
            type: .leftMouseDragged,
            windowPoint: CGPoint(x: -380, y: 200),
            windowNumber: panel.windowNumber
        )
        content.mouseDragged(with: drag2)
        let up = Self.makeMouseEvent(
            type: .leftMouseUp,
            windowPoint: CGPoint(x: -380, y: 200),
            windowNumber: panel.windowNumber
        )
        content.mouseUp(with: up)

        #expect(abs(panel.frame.origin.x - (-200)) < 0.5)
        #expect(abs(panel.frame.origin.y - 400) < 0.5)

        // Verify multi-step CGEvent dragging has zero runaway accumulation (regression test)
        panel.setFrameOrigin(CGPoint(x: 500, y: 300))
        let primaryH = CoordinateConverter.primaryDisplayHeight()
        let startCG = CGPoint(x: 600, y: primaryH - 360)
        if let cgDown = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: startCG, mouseButton: .left),
           let nsDown = NSEvent(cgEvent: cgDown) {
            content.mouseDown(with: nsDown)
            for step in 1...10 {
                let pt = CGPoint(x: startCG.x + CGFloat(step) * 10.0, y: startCG.y - CGFloat(step) * 6.0)
                if let cgDrag = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left),
                   let nsDrag = NSEvent(cgEvent: cgDrag) {
                    content.mouseDragged(with: nsDrag)
                }
            }
            let endCG = CGPoint(x: startCG.x + 100.0, y: startCG.y - 60.0)
            if let cgUp = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: endCG, mouseButton: .left),
               let nsUp = NSEvent(cgEvent: cgUp) {
                content.mouseUp(with: nsUp)
            }
            // Moved +100 X and +60 AppKit Y (since CG Y decreased by 60) -> exact (600, 360)
            #expect(abs(panel.frame.origin.x - 600) < 1.0)
            #expect(abs(panel.frame.origin.y - 360) < 1.0)
        }
    }

    // MARK: - 4. Smart Event Routing, Text Selection, Smart Copy, Toolbar & Zoom Sync

    @MainActor
    @Test func smartHitRoutingTextSelectionShortcutsAndZoomSync() {
        let controller = PinnedImageWindowController()
        let img = Self.makeBlankImage(width: 400, height: 240)
        let startRect = CGRect(x: 180, y: 220, width: 400, height: 240)

        var copiedImageCount = 0
        var copiedTexts: [(String, Bool)] = []
        let panel = controller.pinForTesting(
            image: img,
            atAppKitRect: startRect,
            preferLiveTextOverlay: false,
            runAutomaticOCR: false,
            onCopy: { _ in copiedImageCount += 1 },
            onCopyText: { text, isAll in copiedTexts.append((text, isAll)) }
        )
        defer { controller.closeAll() }

        guard let content = panel.pinnedContentViewForTesting else {
            Issue.record("PinnedImageContentView should exist")
            return
        }

        // Inject deterministic recognized text lines covering upper half; lower half stays blank
        let lines = [
            RecognizedTextLine(
                text: "Hello ScrCtl",
                normalizedBoundingBox: CGRect(x: 0.1, y: 0.70, width: 0.6, height: 0.14)
            ),
            RecognizedTextLine(
                text: "第二行中文内容",
                normalizedBoundingBox: CGRect(x: 0.1, y: 0.50, width: 0.6, height: 0.14)
            ),
        ]
        content.applyOCRResult(PinnedImageOCRResult(fallbackLines: lines, fullText: "Hello ScrCtl\n第二行中文内容"))
        content.setHoveredForTesting(true)
        panel.layoutIfNeeded()

        // Hover toolbar measures non-zero size cleanly
        #expect(content.isToolbarVisibleForTesting)
        #expect(content.toolbarHostForTesting.frame.width > 120)
        #expect(content.toolbarHostForTesting.frame.height >= 28)

        // 1. Point on text routes to text overlay; point on blank lower half routes to content (drag)
        let textPoint = CGPoint(x: 120, y: 0.77 * 240)
        let blankPoint = CGPoint(x: 120, y: 0.18 * 240)
        #expect(content.shouldRouteToTextOverlay(at: textPoint, modifierFlags: []))
        #expect(!content.shouldRouteToTextOverlay(at: blankPoint, modifierFlags: []))
        #expect(content.hitTest(textPoint) === content.fallbackTextOverlayForTesting)
        #expect(content.hitTest(blankPoint) === content)

        // 2. Holding Option forces even text points to route to drag
        #expect(!content.shouldRouteToTextOverlay(at: textPoint, modifierFlags: [.option]))

        // 3. Toolbar leading drag handle routes to content (drag even when hovered)
        let handlePoint = CGPoint(
            x: content.toolbarHostForTesting.frame.minX + 8,
            y: content.toolbarHostForTesting.frame.midY
        )
        #expect(content.isPointInToolbarDragHandle(handlePoint))
        #expect(content.hitTest(handlePoint) === content)

        // 4. Double-clicking blank area copies the image without closing
        let dblClick = Self.makeMouseEvent(
            type: .leftMouseDown,
            windowPoint: blankPoint,
            windowNumber: panel.windowNumber,
            clickCount: 2
        )
        content.mouseDown(with: dblClick)
        #expect(copiedImageCount == 1)
        #expect(controller.pinnedCount == 1)

        // 5. Drag-selecting first text line + Cmd+C copies ONLY selected text (keeps pin open)
        let textDown = Self.makeMouseEvent(
            type: .leftMouseDown,
            windowPoint: textPoint,
            windowNumber: panel.windowNumber
        )
        let textUp = Self.makeMouseEvent(
            type: .leftMouseUp,
            windowPoint: textPoint,
            windowNumber: panel.windowNumber
        )
        content.fallbackTextOverlayForTesting.mouseDown(with: textDown)
        content.fallbackTextOverlayForTesting.mouseUp(with: textUp)
        #expect(content.hasActiveTextSelection)

        let cmdC = Self.makeKeyEvent(characters: "c", keyCode: 8, modifiers: [.command], windowNumber: panel.windowNumber)
        #expect(panel.handleShortcutEvent(cmdC))
        #expect(copiedTexts.count == 1)
        #expect(copiedTexts.last?.0 == "Hello ScrCtl")
        #expect(copiedTexts.last?.1 == false)
        #expect(NSPasteboard.general.string(forType: .string) == "Hello ScrCtl")
        #expect(copiedImageCount == 1)
        #expect(controller.pinnedCount == 1)

        // 6. Esc clears active text selection FIRST without closing the panel
        let esc = Self.makeKeyEvent(characters: "\u{1B}", keyCode: 53, modifiers: [], windowNumber: panel.windowNumber)
        #expect(panel.handleShortcutEvent(esc))
        #expect(!content.hasActiveTextSelection)
        #expect(controller.pinnedCount == 1)

        // 7. Cmd+C with NO text selection copies image
        #expect(panel.handleShortcutEvent(cmdC))
        #expect(copiedImageCount == 2)

        // 8. Cmd+Shift+C copies ALL recognized text
        let cmdShiftC = Self.makeKeyEvent(
            characters: "c",
            keyCode: 8,
            modifiers: [.command, .shift],
            windowNumber: panel.windowNumber
        )
        #expect(panel.handleShortcutEvent(cmdShiftC))
        #expect(copiedTexts.last?.0 == "Hello ScrCtl\n第二行中文内容")
        #expect(copiedTexts.last?.1 == true)

        // 9. Cmd+A selects all lines
        let cmdA = Self.makeKeyEvent(characters: "a", keyCode: 0, modifiers: [.command], windowNumber: panel.windowNumber)
        #expect(panel.handleShortcutEvent(cmdA))
        #expect(content.selectedRecognizedText() == "Hello ScrCtl\n第二行中文内容")

        // 10. Zooming scales panel + text overlay frame synchronously and keeps aspect ratio
        let key = ObjectIdentifier(panel)
        controller.setScale(key: key, targetScale: 1.5)
        panel.layoutIfNeeded()
        #expect(abs(panel.frame.width - 600) < 1.0)
        #expect(abs(panel.frame.height - 360) < 1.0)
        #expect(content.fallbackTextOverlayForTesting.frame == content.bounds)

        // Text hit-test stays aligned at 1.5x zoom (0.77 * 360 = 277.2)
        let scaledTextPoint = CGPoint(x: 180, y: 0.77 * 360)
        #expect(content.shouldRouteToTextOverlay(at: scaledTextPoint, modifierFlags: []))

        // 11. Toggling OCR OFF clears selection and makes even text points drag the window
        content.toggleOCRMode()
        #expect(!content.isOCREnabled)
        #expect(!content.hasActiveTextSelection)
        #expect(!content.shouldRouteToTextOverlay(at: scaledTextPoint, modifierFlags: []))
        #expect(content.hitTest(scaledTextPoint) === content)

        // 12. Second Esc (with no active selection) closes the panel cleanly
        #expect(panel.handleShortcutEvent(esc))
        #expect(controller.pinnedCount == 0)
    }

    @MainActor
    @Test func liveTextOverlayInitializesAndSynchronizesWithZoom() async {
        let controller = PinnedImageWindowController()
        // Asymmetric layout: ONLY one text line placed strictly in the top 25% of the image;
        // the bottom 60% is pure blank space (catches any flipped-Y VisionKit coordinate bugs!).
        let img = Self.makeTextImage(lines: [
            "TopLine LiveText 2026 实况文本",
        ], width: 680, height: 340)
        let rect = CGRect(x: 160, y: 200, width: 480, height: 240)
        let panel = controller.pinForTesting(
            image: img,
            atAppKitRect: rect,
            preferLiveTextOverlay: true,
            runAutomaticOCR: false
        )
        defer { controller.closeAll() }

        guard let content = panel.pinnedContentViewForTesting else {
            Issue.record("PinnedImageContentView should exist")
            return
        }

        let result = await ImageOCRService.analyze(image: img)
        content.applyOCRResult(result)
        panel.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(80))

        #expect(content.hasRecognizedText)
        #expect(content.allRecognizedText()?.contains("LiveText") == true || content.allRecognizedText()?.contains("实况") == true)

        if ImageAnalyzer.isSupported {
            #expect(result.visionKitAnalysis != nil)
        }

        if let overlay = content.liveTextOverlayForTesting {
            #expect(overlay.isSupplementaryInterfaceHidden)
            #expect(overlay.frame == content.bounds)
            #expect(content.contentsRect(for: overlay) == CGRect(x: 0, y: 0, width: 1, height: 1))

            // Top band (70%..90% from bottom = where text is drawn) MUST hit live text
            var hitTopTextPoint: CGPoint?
            for y in stride(from: content.bounds.height * 0.68, through: content.bounds.height * 0.90, by: 4.0) {
                for x in stride(from: 40.0, through: content.bounds.width * 0.75, by: 12.0) {
                    let pt = CGPoint(x: x, y: y)
                    if content.shouldRouteToTextOverlay(at: pt, modifierFlags: []) {
                        hitTopTextPoint = pt
                        break
                    }
                }
                if hitTopTextPoint != nil { break }
            }
            #expect(hitTopTextPoint != nil, "VisionKit should hit live text strictly in the top text band")

            // Mirror bottom band (10%..35% from bottom = pure blank area) MUST NOT hit live text
            var falselyHitBottom = false
            for y in stride(from: content.bounds.height * 0.10, through: content.bounds.height * 0.35, by: 6.0) {
                for x in stride(from: 40.0, through: content.bounds.width * 0.75, by: 16.0) {
                    if content.shouldRouteToTextOverlay(at: CGPoint(x: x, y: y), modifierFlags: []) {
                        falselyHitBottom = true
                        break
                    }
                }
                if falselyHitBottom { break }
            }
            #expect(!falselyHitBottom, "Blank bottom area must NOT match VisionKit text (prevents flipped-Y coordinate regression)")

            // Real mouse drag across the top text line selects text WITHOUT moving the pinned window
            if let startPt = hitTopTextPoint {
                let originBefore = panel.frame.origin
                let down = Self.makeMouseEvent(type: .leftMouseDown, windowPoint: startPt, windowNumber: panel.windowNumber)
                panel.sendEvent(down)
                for dx in stride(from: 10.0, through: 180.0, by: 12.0) {
                    let dragPt = CGPoint(x: min(content.bounds.width - 10, startPt.x + dx), y: startPt.y)
                    let drag = Self.makeMouseEvent(type: .leftMouseDragged, windowPoint: dragPt, windowNumber: panel.windowNumber)
                    panel.sendEvent(drag)
                }
                let endPt = CGPoint(x: min(content.bounds.width - 10, startPt.x + 180.0), y: startPt.y)
                let up = Self.makeMouseEvent(type: .leftMouseUp, windowPoint: endPt, windowNumber: panel.windowNumber)
                panel.sendEvent(up)
                try? await Task.sleep(for: .milliseconds(40))

                #expect(panel.frame.origin == originBefore, "Dragging over text must select text, not move the pinned window")
                #expect(content.hasActiveTextSelection, "Real mouse drag over text should produce active VisionKit text selection")
                #expect(!(content.selectedRecognizedText() ?? "").isEmpty)
                content.clearTextSelection()
            }

            // Scale to 1.4x and verify overlay stays matched and top band still hits live text while bottom stays blank
            controller.setScale(key: ObjectIdentifier(panel), targetScale: 1.4)
            panel.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(50))
            #expect(overlay.frame == content.bounds)

            var hitScaledTop = false
            for y in stride(from: content.bounds.height * 0.68, through: content.bounds.height * 0.90, by: 6.0) {
                for x in stride(from: 56.0, through: content.bounds.width * 0.75, by: 16.0) {
                    if content.shouldRouteToTextOverlay(at: CGPoint(x: x, y: y), modifierFlags: []) {
                        hitScaledTop = true
                        break
                    }
                }
                if hitScaledTop { break }
            }
            #expect(hitScaledTop, "VisionKit live text hit targets must remain aligned in top band after 1.4x zoom")
        }
    }

    @MainActor
    @Test func multiplePinnedPanelsRemainIndependent() {
        let controller = PinnedImageWindowController()
        let img = Self.makeBlankImage(width: 240, height: 160)
        let panel1 = controller.pinForTesting(image: img, atAppKitRect: CGRect(x: 100, y: 100, width: 240, height: 160), preferLiveTextOverlay: false)
        let panel2 = controller.pinForTesting(image: img, atAppKitRect: CGRect(x: 420, y: 180, width: 240, height: 160), preferLiveTextOverlay: false)
        defer { controller.closeAll() }

        #expect(controller.pinnedCount == 2)
        controller.close(key: ObjectIdentifier(panel1))
        #expect(controller.pinnedCount == 1)
        #expect(panel2.frame.origin == CGPoint(x: 420, y: 180))
        controller.closeAll()
        #expect(controller.pinnedCount == 0)
    }

    // MARK: - 5. Post-Capture Freeze Overlay Direct Text Selection Tests

    @MainActor
    @Test func freezeOverlayEnablesDirectTextSelectionAndYieldsToAnnotationTools() {
        let frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let capture = FrozenDisplayCapture(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            cgFrame: frame,
            scaleFactor: 1.0,
            image: Self.makeBlankImage(width: 900, height: 640)
        )
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = FreezeOverlayCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            capture: capture,
            windows: [],
            mode: .region,
            preferLiveTextOverlay: false
        )
        panel.contentView = canvas
        panel.orderFrontRegardless()
        defer {
            canvas.cleanupOCR()
            panel.orderOut(nil)
            panel.close()
        }

        var cancelCount = 0
        var copiedTexts: [(String, Bool)] = []
        canvas.onCancel = { cancelCount += 1 }
        canvas.onCopyText = { text, isAll in copiedTexts.append((text, isAll)) }

        let selRect = CGRect(x: 160, y: 200, width: 480, height: 260)
        canvas.applySelectionForTesting(selRect)
        panel.layoutIfNeeded()

        let lines = [
            RecognizedTextLine(
                text: "Capture Overlay OCR",
                normalizedBoundingBox: CGRect(x: 0.1, y: 0.65, width: 0.7, height: 0.16)
            ),
            RecognizedTextLine(
                text: "截屏完成后直接选字",
                normalizedBoundingBox: CGRect(x: 0.1, y: 0.42, width: 0.7, height: 0.16)
            ),
        ]
        canvas.applyOCRResultForTesting(PinnedImageOCRResult(fallbackLines: lines, fullText: "Capture Overlay OCR\n截屏完成后直接选字"))
        panel.layoutIfNeeded()

        #expect(canvas.toolbarModelForTesting.hasRecognizedText)
        #expect(canvas.textSelectionOverlayForTesting.frame == selRect)

        // 1. Over recognized text inside selectionRect -> routes to text overlay; over blank bottom strip -> routes to canvas (move selection)
        let textInCanvas = CGPoint(x: selRect.minX + 120, y: selRect.minY + 0.72 * selRect.height)
        let blankInCanvas = CGPoint(x: selRect.minX + 120, y: selRect.minY + 0.12 * selRect.height)
        #expect(canvas.shouldRouteToTextOverlay(at: textInCanvas, modifierFlags: []))
        #expect(!canvas.shouldRouteToTextOverlay(at: blankInCanvas, modifierFlags: []))
        #expect(canvas.hitTest(textInCanvas) === canvas.textSelectionOverlayForTesting.fallbackTextOverlay)
        #expect(canvas.hitTest(blankInCanvas) === canvas)

        // 2. Holding Option bypasses text overlay so user can still move selection box even over text
        #expect(!canvas.shouldRouteToTextOverlay(at: textInCanvas, modifierFlags: [.option]))

        // 3. Resize handles ALWAYS take priority over text selection
        let topLeftHandle = CGPoint(x: selRect.minX, y: selRect.maxY)
        #expect(canvas.hitTest(topLeftHandle) === canvas)

        // 4. Select text via Cmd+A / direct selection -> Esc clears text selection FIRST without cancelling overlay
        #expect(canvas.selectAllRecognizedText())
        #expect(canvas.hasActiveTextSelection)
        #expect(canvas.selectedRecognizedText() == "Capture Overlay OCR\n截屏完成后直接选字")

        canvas.handleEscapeKey()
        #expect(!canvas.hasActiveTextSelection)
        #expect(cancelCount == 0)

        // 5. Toolbar Copy All Text button works cleanly
        canvas.toolbarModelForTesting.onCopyAllText?()
        #expect(copiedTexts.count == 1)
        #expect(copiedTexts.last?.0 == "Capture Overlay OCR\n截屏完成后直接选字")
        #expect(copiedTexts.last?.1 == true)

        // 6. Activating an annotation tool disables text selection & yields hitTest to annotationCanvas
        #expect(canvas.selectAllRecognizedText())
        canvas.toolbarModelForTesting.activeTool = .rectangle
        canvas.toolbarModelForTesting.onSelectTool?(.rectangle)
        #expect(!canvas.hasActiveTextSelection)
        #expect(!canvas.shouldRouteToTextOverlay(at: textInCanvas, modifierFlags: []))
        #expect(canvas.hitTest(textInCanvas) === canvas.annotationCanvasForTesting)

        // 7. Deselecting annotation tool restores direct text selection
        canvas.toolbarModelForTesting.activeTool = nil
        canvas.toolbarModelForTesting.onSelectTool?(nil)
        #expect(canvas.shouldRouteToTextOverlay(at: textInCanvas, modifierFlags: []))

        // 8. Esc with no active text selection cancels overlay
        canvas.handleEscapeKey()
        #expect(cancelCount == 1)
    }

    @MainActor
    @Test func freezeOverlayLiveTextOverlayRunsVisionKitWithoutNSImageView() async {
        let img = Self.makeTextImage(lines: [
            "Freeze LiveText 2026",
            "截屏选区实况文本",
        ], width: 720, height: 340)
        let frame = NSRect(x: 0, y: 0, width: 720, height: 340)
        let capture = FrozenDisplayCapture(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            cgFrame: frame,
            scaleFactor: 1.0,
            image: img
        )
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = FreezeOverlayCanvasView(
            frame: frame,
            capture: capture,
            windows: [],
            mode: .region,
            preferLiveTextOverlay: ImageAnalyzer.isSupported
        )
        panel.contentView = canvas
        panel.orderFrontRegardless()
        defer {
            canvas.cleanupOCR()
            panel.orderOut(nil)
            panel.close()
        }

        canvas.applySelectionForTesting(CGRect(x: 20, y: 20, width: 680, height: 300))
        // Wait briefly for automatic background OCR task to finish
        for _ in 0..<40 {
            if canvas.toolbarModelForTesting.hasRecognizedText { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        panel.layoutIfNeeded()

        #expect(canvas.toolbarModelForTesting.hasRecognizedText)
        let text = canvas.allRecognizedText() ?? ""
        #expect(text.contains("Freeze") || text.contains("LiveText") || text.contains("截屏"))

        if ImageAnalyzer.isSupported {
            var hitPoint: CGPoint?
            for y in stride(from: 210.0, through: 295.0, by: 5.0) {
                for x in stride(from: 45.0, through: 500.0, by: 12.0) {
                    let pt = CGPoint(x: x, y: y)
                    if canvas.shouldRouteToTextOverlay(at: pt, modifierFlags: []) {
                        hitPoint = pt
                        break
                    }
                }
                if hitPoint != nil { break }
            }
            #expect(hitPoint != nil, "Freeze overlay LiveText should detect text hits directly inside top text band of selectionRect")

            // Blank bottom strip inside selectionRect must NOT hit text (must stay available for moving selection)
            #expect(!canvas.shouldRouteToTextOverlay(at: CGPoint(x: 200, y: 45), modifierFlags: []))

            // Real mouse drag across text inside selectionRect selects text WITHOUT moving selectionRect
            if let startPt = hitPoint {
                let selBefore = canvas.selectionRectForTesting
                panel.sendEvent(Self.makeMouseEvent(type: .leftMouseDown, windowPoint: startPt, windowNumber: panel.windowNumber))
                for dx in stride(from: 10.0, through: 160.0, by: 12.0) {
                    panel.sendEvent(Self.makeMouseEvent(type: .leftMouseDragged, windowPoint: CGPoint(x: startPt.x + dx, y: startPt.y), windowNumber: panel.windowNumber))
                }
                panel.sendEvent(Self.makeMouseEvent(type: .leftMouseUp, windowPoint: CGPoint(x: startPt.x + 160.0, y: startPt.y), windowNumber: panel.windowNumber))
                try? await Task.sleep(for: .milliseconds(40))
                #expect(canvas.selectionRectForTesting == selBefore, "Dragging over text in freeze overlay must select text, not move selectionRect")
                #expect(canvas.hasActiveTextSelection)
                #expect(!(canvas.selectedRecognizedText() ?? "").isEmpty)
            }
        }
    }

    // MARK: - 6. Editor Window Automatic OCR & Tool Mutual Exclusion Tests

    @MainActor
    @Test func screenshotEditorAutomaticallyRunsOCRAndRespectsToolsAndCrop() async {
        let controller = ScreenshotEditorWindowController()
        let img = Self.makeTextImage(lines: [
            "Editor OCR 2026",
            "编辑窗口直接划选文字",
        ], width: 700, height: 320)

        var toastTitles: [String] = []
        controller.present(
            image: img,
            title: "测试编辑",
            onCompleteCopy: { _ in },
            onCompleteSave: { _ in nil },
            onCompletePin: { _, _ in },
            onShowToast: { title, _, _, _, _ in
                toastTitles.append(title)
            }
        )
        defer { controller.dismiss() }

        guard let overlay = controller.activeSessionTextOverlayForTesting,
              let toolbar = controller.activeSessionToolbarModelForTesting else {
            Issue.record("Editor session text overlay & toolbar should exist")
            return
        }

        for _ in 0..<40 {
            if toolbar.hasRecognizedText { break }
            try? await Task.sleep(for: .milliseconds(50))
        }

        #expect(toolbar.hasRecognizedText)
        #expect(overlay.isSelectionEnabled)
        let all = overlay.allText ?? ""
        #expect(all.contains("Editor") || all.contains("编辑窗口"))

        // Copy all text via toolbar callback triggers toast without closing editor
        toolbar.onCopyAllText?()
        #expect(controller.openWindowCount == 1)
        #expect(toastTitles.contains(L10n.tr("toast.copiedAllText")))

        // Entering crop mode disables text selection; cancelling crop re-enables it
        toolbar.onToggleCrop?()
        #expect(toolbar.isCropping)
        #expect(!overlay.isSelectionEnabled)
        toolbar.onCancelCrop?()
        #expect(!toolbar.isCropping)
        #expect(overlay.isSelectionEnabled)

        // Activating annotation tool disables text selection; clearing tool re-enables it
        toolbar.activeTool = .arrow
        toolbar.onSelectTool?(.arrow)
        #expect(!overlay.isSelectionEnabled)
        toolbar.activeTool = nil
        toolbar.onSelectTool?(nil)
        #expect(overlay.isSelectionEnabled)
    }

    // MARK: - 7. Darkroom Hover Tooltip Parsing, Placement & Panel Lifecycle Tests

    @Test func tooltipParserSplitsShortcutKeycapsCleanly() {
        #expect(DarkroomTooltipSpec.parse("保存原图 (⌘S)") == DarkroomTooltipSpec(title: "保存原图", shortcut: "⌘S"))
        #expect(DarkroomTooltipSpec.parse("复制全部文字 (⇧⌘C)") == DarkroomTooltipSpec(title: "复制全部文字", shortcut: "⇧⌘C"))
        #expect(DarkroomTooltipSpec.parse("关闭 (Esc)") == DarkroomTooltipSpec(title: "关闭", shortcut: "Esc"))
        #expect(DarkroomTooltipSpec.parse("复制并完成 (Enter)") == DarkroomTooltipSpec(title: "复制并完成", shortcut: "Enter"))
        #expect(DarkroomTooltipSpec.parse("矩形") == DarkroomTooltipSpec(title: "矩形", shortcut: nil))
        #expect(DarkroomTooltipSpec.parse("拖动工具栏 · 双击复位") == DarkroomTooltipSpec(title: "拖动工具栏 · 双击复位", shortcut: nil))
    }

    @Test func tooltipPlacementFlipsNearTopEdgeAndClampsHorizontally() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let tipSize = CGSize(width: 120, height: 24)

        // Centered above anchor when space permits
        let midAnchor = CGRect(x: 500, y: 400, width: 28, height: 28)
        let aboveFrame = DarkroomTooltipPlacement.frame(for: tipSize, anchorScreenRect: midAnchor, screenFrame: screen, preferredEdge: .top)
        #expect(aboveFrame.minY >= midAnchor.maxY + 6)
        #expect(abs(aboveFrame.midX - midAnchor.midX) <= 1.0)

        // Flips below anchor when near top screen edge
        let topAnchor = CGRect(x: 500, y: 866, width: 28, height: 28)
        let flippedFrame = DarkroomTooltipPlacement.frame(for: tipSize, anchorScreenRect: topAnchor, screenFrame: screen, preferredEdge: .top)
        #expect(flippedFrame.maxY <= topAnchor.minY - 6)

        // Clamps inside left & right edges
        let leftAnchor = CGRect(x: 4, y: 400, width: 28, height: 28)
        let leftFrame = DarkroomTooltipPlacement.frame(for: tipSize, anchorScreenRect: leftAnchor, screenFrame: screen)
        #expect(leftFrame.minX >= screen.minX + 8)

        let rightAnchor = CGRect(x: 1410, y: 400, width: 28, height: 28)
        let rightFrame = DarkroomTooltipPlacement.frame(for: tipSize, anchorScreenRect: rightAnchor, screenFrame: screen)
        #expect(rightFrame.maxX <= screen.maxX - 8)

        // Respects explicit bottom preference (e.g. when toolbar subbar expands upward)
        let bottomPrefFrame = DarkroomTooltipPlacement.frame(for: tipSize, anchorScreenRect: midAnchor, screenFrame: screen, preferredEdge: .bottom)
        #expect(bottomPrefFrame.maxY <= midAnchor.minY - 6)
    }

    @MainActor
    @Test func tooltipControllerFloatsAboveOverlayIsClickThroughAndCleansUp() {
        let anchorWindow = KeyableOverlayPanel(contentRect: CGRect(x: 200, y: 200, width: 400, height: 300))
        anchorWindow.orderFrontRegardless()
        defer {
            anchorWindow.orderOut(nil)
            anchorWindow.close()
        }

        let controller = DarkroomTooltipController()
        let token = UUID()
        controller.showImmediatelyForTesting(
            token: token,
            text: "复制全部文字 (⇧⌘C)",
            anchorScreenRect: CGRect(x: 340, y: 320, width: 28, height: 28),
            anchorWindow: anchorWindow
        )
        defer { controller.hideImmediately() }

        guard let tipPanel = controller.panelForTesting else {
            Issue.record("Tooltip panel should be created")
            return
        }
        #expect(tipPanel.ignoresMouseEvents)
        #expect(!tipPanel.canBecomeKey)
        #expect(!tipPanel.isReleasedWhenClosed)
        #expect(tipPanel.level.rawValue > anchorWindow.level.rawValue)
        #expect(tipPanel.frame.width > 60 && tipPanel.frame.height >= 20 && tipPanel.frame.height <= 32)
        #expect(controller.activeSpecForTesting == DarkroomTooltipSpec(title: "复制全部文字", shortcut: "⇧⌘C"))

        controller.hideImmediately()
        #expect(controller.panelForTesting == nil)
    }
}
