import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import ScrCtl

struct SignatureFeatureTests {
    private func makeSampleChineseSignature() -> SavedSignature {
        // Two-stroke synthetic handwritten signature (horizontal sweep + curved stroke + dot)
        let stroke1: [RawSignatureSample] = [
            RawSignatureSample(point: CGPoint(x: 60, y: 80), timestamp: 0.00),
            RawSignatureSample(point: CGPoint(x: 110, y: 76), timestamp: 0.02),
            RawSignatureSample(point: CGPoint(x: 170, y: 72), timestamp: 0.04),
            RawSignatureSample(point: CGPoint(x: 240, y: 78), timestamp: 0.07),
        ]
        let stroke2: [RawSignatureSample] = [
            RawSignatureSample(point: CGPoint(x: 150, y: 40), timestamp: 0.15),
            RawSignatureSample(point: CGPoint(x: 146, y: 95), timestamp: 0.18),
            RawSignatureSample(point: CGPoint(x: 138, y: 145), timestamp: 0.22),
            RawSignatureSample(point: CGPoint(x: 165, y: 138), timestamp: 0.26),
        ]
        let dotStroke: [RawSignatureSample] = [
            RawSignatureSample(point: CGPoint(x: 215, y: 122), timestamp: 0.34),
        ]
        return SavedSignature.makeNormalized(
            from: [stroke1, stroke2, dotStroke],
            canvasSize: CGSize(width: 448, height: 196)
        )!
    }

    private func makeWhiteImage(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    @Test func normalizesMultiStrokeSignatureAndPreservesNaturalAspectRatio() {
        let sig = makeSampleChineseSignature()
        #expect(sig.strokes.count == 3)
        // Raw width ~180 (60...240), raw height ~105 (40...145) -> aspect ~1.71
        #expect(sig.aspectRatio > 1.3 && sig.aspectRatio < 2.2)

        for stroke in sig.strokes {
            #expect(!stroke.points.isEmpty)
            for pt in stroke.points {
                #expect(pt.x >= 0 && pt.x <= 1)
                #expect(pt.y >= 0 && pt.y <= 1)
                #expect(pt.widthFactor >= 0.45 && pt.widthFactor <= 1.45)
            }
        }

        // Rejects empty input and tiny accidental micro-taps
        #expect(SavedSignature.makeNormalized(from: [], canvasSize: CGSize(width: 400, height: 200)) == nil)
        let microTap = [[RawSignatureSample(point: CGPoint(x: 100, y: 100), timestamp: 0)]]
        #expect(SavedSignature.makeNormalized(from: microTap, canvasSize: CGSize(width: 400, height: 200)) == nil)
    }

    @Test func trackpadNormalizedMappingFlipsYAndPreservesPhysicalAspectRatio() {
        let padBounds = CGRect(x: 0, y: 0, width: 448, height: 196)
        let trackpadSize = CGSize(width: 370, height: 240) // physical ~1.54:1

        let bottomLeft = TrackpadSignatureCaptureView.mapTrackpadNormalizedPoint(
            CGPoint(x: 0.0, y: 0.0),
            deviceSize: trackpadSize,
            into: padBounds
        )
        let topRight = TrackpadSignatureCaptureView.mapTrackpadNormalizedPoint(
            CGPoint(x: 1.0, y: 1.0),
            deviceSize: trackpadSize,
            into: padBounds
        )

        // Trackpad bottom (y=0) maps to larger flipped Y; top (y=1) maps to smaller flipped Y
        #expect(bottomLeft.y > topRight.y)
        #expect(topRight.x > bottomLeft.x)

        // Mapped width/height ratio strictly matches physical trackpad aspect ratio (no stretching!)
        let mappedAspect = (topRight.x - bottomLeft.x) / (bottomLeft.y - topRight.y)
        let physicalAspect = trackpadSize.width / trackpadSize.height
        #expect(abs(mappedAspect - physicalAspect) < 0.01)
    }

    @MainActor
    @Test func signatureLibraryPersistsMultipleSignaturesAndSupportsSelectionAndDeletion() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scrctl-sig-test-\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("signatures.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = SignatureLibraryStore(storageURL: fileURL)
        #expect(store1.signatures.isEmpty)

        let sigA = SavedSignature.makeNormalized(
            fromSimpleStrokes: [[CGPoint(x: 10, y: 50), CGPoint(x: 180, y: 60)]],
            canvasSize: CGSize(width: 400, height: 180)
        )!
        let sigB = makeSampleChineseSignature()
        let sigC = SavedSignature.makeNormalized(
            fromSimpleStrokes: [[CGPoint(x: 40, y: 20), CGPoint(x: 90, y: 140), CGPoint(x: 140, y: 30)]],
            canvasSize: CGSize(width: 400, height: 180)
        )!

        store1.add(sigA)
        store1.add(sigB)
        store1.add(sigC)
        #expect(store1.signatures.count == 3)
        #expect(store1.signatures.map(\.id) == [sigC.id, sigB.id, sigA.id])
        #expect(store1.selectedSignatureID == sigC.id)

        // Fresh store reloads all 3 persisted signatures cleanly
        let store2 = SignatureLibraryStore(storageURL: fileURL)
        #expect(store2.signatures.count == 3)
        #expect(store2.signatures.map(\.id) == [sigC.id, sigB.id, sigA.id])

        // Deleting a signature persists immediately and updates selection
        store2.delete(id: sigC.id)
        #expect(store2.signatures.count == 2)
        #expect(store2.selectedSignatureID == sigB.id)

        let store3 = SignatureLibraryStore(storageURL: fileURL)
        #expect(store3.signatures.map(\.id) == [sigB.id, sigA.id])
    }

    @MainActor
    @Test func canvasInsertsSignatureInVisibleViewportScalesProportionallyMovesAndUndoesCleanly() {
        let canvas = AnnotationCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 2400), showsBaseImage: false)
        canvas.referenceSize = CGSize(width: 800, height: 2400)
        canvas.activeTool = .signature
        let inkColor = AnnotationColor.palette.first(where: { $0.id == "ink" })!
        canvas.currentStyle = AnnotationStyle(color: inkColor, strokeWidth: 3.5)

        let sig = makeSampleChineseSignature()
        // Simulate scrolled to Page 2 (y = 1400...2200)
        let page2Visible = CGRect(x: 0, y: 1400, width: 800, height: 800)
        let placed = canvas.insertSignature(sig, preferredVisibleLogicalRect: page2Visible)
        #expect(placed != nil)
        #expect(canvas.hasSelectedSignature)
        #expect(canvas.document.items.count == 1)

        // Must land inside Page 2 visible area rather than off-screen on Page 1
        let initialRect = placed!.rect
        #expect(page2Visible.contains(CGPoint(x: initialRect.midX, y: initialRect.midY)))
        #expect(abs((initialRect.width / initialRect.height) - sig.aspectRatio) < 0.02)

        // Move signature
        canvas.moveSelectedSignatureForTesting(to: CGPoint(x: 420, y: 1750))
        let movedRect = canvas.selectedPlacedSignature!.rect
        #expect(abs(movedRect.origin.x - 420) < 0.5)
        #expect(abs(movedRect.origin.y - 1750) < 0.5)

        // Proportional corner resize
        let targetDrag = CGPoint(x: movedRect.minX + 340, y: movedRect.minY + 140)
        canvas.resizeSelectedSignatureForTesting(toBottomRight: targetDrag)
        let resizedRect = canvas.selectedPlacedSignature!.rect
        #expect(resizedRect.width > movedRect.width + 40)
        #expect(abs((resizedRect.width / resizedRect.height) - sig.aspectRatio) < 0.02)

        // Live color change & coalesced thickness slider adjustment
        let cobalt = AnnotationColor.palette.first(where: { $0.id == "cobalt" })!
        canvas.currentStyle = AnnotationStyle(color: cobalt, strokeWidth: 4.0)
        canvas.currentStyle = AnnotationStyle(color: cobalt, strokeWidth: 5.5)
        canvas.currentStyle = AnnotationStyle(color: cobalt, strokeWidth: 7.0)
        #expect(canvas.selectedPlacedSignature?.color == cobalt)
        #expect(canvas.selectedPlacedSignature?.strokeWidth == 7.0)

        // Undo coalesced style -> restores inkColor & 3.5 in ONE undo step
        canvas.undo()
        #expect(canvas.selectedPlacedSignature?.color == inkColor)
        #expect(canvas.selectedPlacedSignature?.strokeWidth == 3.5)

        // Undo resize -> restores movedRect
        canvas.undo()
        #expect(abs(canvas.selectedPlacedSignature!.rect.width - movedRect.width) < 0.5)

        // Redo resize -> back to resizedRect
        canvas.redo()
        #expect(abs(canvas.selectedPlacedSignature!.rect.width - resizedRect.width) < 0.5)

        // Delete & Undo deletion
        #expect(canvas.deleteSelectedSignature())
        #expect(canvas.document.items.isEmpty)
        canvas.undo()
        #expect(canvas.document.items.count == 1)
    }

    @Test func exportsPlacedVectorSignatureCrisplyIntoHighResolutionImage() {
        let base = makeWhiteImage(width: 800, height: 600)
        let sig = makeSampleChineseSignature()
        let ink = AnnotationColor.palette.first(where: { $0.id == "ink" })!
        let placed = PlacedSignature(
            signature: sig,
            rect: CGRect(x: 120, y: 100, width: 180, height: 180 / sig.aspectRatio),
            color: ink,
            strokeWidth: 4.0
        )
        var doc = AnnotationDocument()
        doc.push(.signature(placed))

        let exported = AnnotationRenderer.exportAnnotatedImage(
            baseImage: base,
            document: doc,
            logicalSize: CGSize(width: 400, height: 300) // 2x Retina export
        )
        #expect(exported != nil)
        guard let exported else { return }
        #expect(exported.width == 800)
        #expect(exported.height == 600)

        // Sample grayscale pixels inside signature region (2x -> x: 240...600, y: 200...410) vs untouched top-left corner
        var gray = [UInt8](repeating: 255, count: 800 * 600)
        gray.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress,
                width: 800,
                height: 600,
                bitsPerComponent: 8,
                bytesPerRow: 800,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )!
            ctx.draw(exported, in: CGRect(x: 0, y: 0, width: 800, height: 600))
        }

        var darkInsideCount = 0
        for y in 200..<420 {
            for x in 240..<600 {
                if gray[y * 800 + x] < 80 {
                    darkInsideCount += 1
                }
            }
        }
        var darkOutsideCount = 0
        for y in 0..<120 {
            for x in 0..<180 {
                if gray[y * 800 + x] < 240 {
                    darkOutsideCount += 1
                }
            }
        }
        #expect(darkInsideCount > 500, "Expected crisp dark ink pixels inside 2x exported signature region")
        #expect(darkOutsideCount == 0, "Expected untouched white pixels outside signature region")
    }

    @MainActor
    @Test func toolbarDefaultsSignatureInkToBlackAndRestoresDrawingColorOnToolSwitch() {
        let model = ToolbarViewModel(showScrollButton: false, showPinButton: true, showImageTransformTools: true)
        let crimson = AnnotationColor.palette[0]
        let ink = AnnotationColor.palette.first(where: { $0.id == "ink" })!
        let cobalt = AnnotationColor.palette.first(where: { $0.id == "cobalt" })!

        #expect(model.style.color == crimson)

        // Switching to signature automatically defaults to carbon black
        model.selectTool(.signature)
        #expect(model.activeTool == .signature)
        #expect(model.style.color == ink)

        // User chooses cobalt blue for signature
        model.setColor(cobalt)
        #expect(model.style.color == cobalt)

        // Switching back to rectangle restores crimson
        model.selectTool(.rectangle)
        #expect(model.style.color == crimson)

        // Switching back to signature remembers cobalt
        model.selectTool(.signature)
        #expect(model.style.color == cobalt)
    }

    @MainActor
    @Test func trackpadCaptureViewSupportsMultiStrokeUndoAndExport() {
        let view = TrackpadSignatureCaptureView(frame: NSRect(x: 0, y: 0, width: 448, height: 256))
        #expect(view.allowedTouchTypes.contains(.indirect))
        #expect(view.wantsRestingTouches)

        let proj = TrackpadSignatureCaptureView.trackpadProjectionRect(for: view.bounds)
        let bl = TrackpadSignatureCaptureView.mapTrackpadNormalizedPoint(
            CGPoint(x: 0, y: 0),
            deviceSize: TrackpadSignatureCaptureView.defaultTrackpadDeviceSize,
            into: view.bounds
        )
        let tr = TrackpadSignatureCaptureView.mapTrackpadNormalizedPoint(
            CGPoint(x: 1, y: 1),
            deviceSize: TrackpadSignatureCaptureView.defaultTrackpadDeviceSize,
            into: view.bounds
        )
        #expect(abs(bl.x - proj.minX) < 0.01 && abs(bl.y - proj.maxY) < 0.01)
        #expect(abs(tr.x - proj.maxX) < 0.01 && abs(tr.y - proj.minY) < 0.01)

        view.appendNormalizedTrackpadStrokeForTesting([
            CGPoint(x: 0.15, y: 0.65),
            CGPoint(x: 0.45, y: 0.62),
            CGPoint(x: 0.75, y: 0.60),
        ])
        view.appendNormalizedTrackpadStrokeForTesting([
            CGPoint(x: 0.45, y: 0.80),
            CGPoint(x: 0.43, y: 0.25),
        ])

        let twoStroke = view.buildSavedSignature()
        #expect(twoStroke != nil)
        #expect(twoStroke?.strokes.count == 2)

        view.undoLastStroke()
        let oneStroke = view.buildSavedSignature()
        #expect(oneStroke?.strokes.count == 1)

        view.clearAll()
        #expect(view.buildSavedSignature() == nil)
    }

    @MainActor
    @Test func endToEndEditorOpensTrackpadCreatorSavesMultipleSignaturesAndHandlesRealMouseMoveAndResize() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scrctl-e2e-sig-\(UUID().uuidString)", isDirectory: true)
        let storeURL = tempDir.appendingPathComponent("signatures.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SignatureLibraryStore(storageURL: storeURL)
        let editor = ScreenshotEditorWindowController()
        let baseImg = makeWhiteImage(width: 1000, height: 700)
        editor.present(
            image: baseImg,
            title: "签名实测",
            onCompleteCopy: { _ in },
            onCompleteSave: { _ in nil },
            onCompletePin: { _, _ in }
        )
        defer { editor.dismiss() }

        guard let toolbarModel = editor.activeSessionToolbarModelForTesting,
              let canvas = editor.activeSessionCanvasForTesting,
              let win = editor.activeSessionWindowForTesting else {
            Issue.record("Editor session components should be initialized")
            return
        }
        toolbarModel.signatureStore = store

        // 1. Switch to Signature tool -> defaults to carbon black ink
        toolbarModel.selectTool(.signature)
        #expect(toolbarModel.activeTool == .signature)
        #expect(canvas.activeTool == .signature)
        #expect(toolbarModel.style.color.id == "ink")

        // 2. Open Trackpad Signature Creator panel via toolbar callback and verify real panel opens
        let creator = TrackpadSignaturePanelController()
        var createdSignatures: [SavedSignature] = []
        creator.present(relativeTo: win, level: .floating) { saved in
            createdSignatures.append(saved)
            store.add(saved)
            _ = canvas.insertSignature(saved)
        }
        defer { creator.dismiss(notifyCancel: false) }

        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        #expect(creator.isPresented)
        #expect(creator.panelForTesting != nil)
        guard let pad = creator.captureViewForTesting else {
            Issue.record("TrackpadSignatureCaptureView should be installed")
            return
        }
        #expect(pad.allowedTouchTypes.contains(.indirect))

        // 3. Simulate 2-stroke trackpad signature and verify saved + inserted + selected on canvas
        pad.appendNormalizedTrackpadStrokeForTesting([
            CGPoint(x: 0.15, y: 0.65),
            CGPoint(x: 0.50, y: 0.68),
            CGPoint(x: 0.82, y: 0.60),
        ])
        pad.appendNormalizedTrackpadStrokeForTesting([
            CGPoint(x: 0.48, y: 0.82),
            CGPoint(x: 0.45, y: 0.25),
            CGPoint(x: 0.62, y: 0.30),
        ])
        #expect(creator.stateForTesting.strokeCount == 2)
        #expect(creator.stateForTesting.canSave)

        let sig1 = pad.buildSavedSignature()!
        store.add(sig1)
        let sig2 = makeSampleChineseSignature()
        store.add(sig2)
        #expect(store.signatures.count == 2)

        // 4. Insert signature via toolbar callback (simulating clicking a saved signature card)
        toolbarModel.onInsertSignature?(sig1)
        #expect(canvas.document.items.count == 1)
        #expect(canvas.hasSelectedSignature)
        let placedBefore = canvas.selectedPlacedSignature!

        // 5. Real NSEvent mouse drag inside signature box moves it cleanly
        func sendCanvasMouse(type: NSEvent.EventType, logicalPoint: CGPoint) {
            let sx = canvas.bounds.width / canvas.effectiveReferenceSize.width
            let sy = canvas.bounds.height / canvas.effectiveReferenceSize.height
            let viewPt = CGPoint(x: logicalPoint.x * sx, y: logicalPoint.y * sy)
            let winPt = canvas.convert(viewPt, to: nil)
            let ev = NSEvent.mouseEvent(
                with: type,
                location: winPt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: win.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            )!
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: ev)
            case .leftMouseDragged: canvas.mouseDragged(with: ev)
            case .leftMouseUp: canvas.mouseUp(with: ev)
            default: break
            }
        }

        let dragFrom = CGPoint(x: placedBefore.rect.midX, y: placedBefore.rect.midY)
        let dragTo = CGPoint(x: dragFrom.x + 60, y: dragFrom.y + 45)
        sendCanvasMouse(type: .leftMouseDown, logicalPoint: dragFrom)
        sendCanvasMouse(type: .leftMouseDragged, logicalPoint: dragTo)
        sendCanvasMouse(type: .leftMouseUp, logicalPoint: dragTo)

        let placedAfterMove = canvas.selectedPlacedSignature!
        #expect(abs((placedAfterMove.rect.origin.x - placedBefore.rect.origin.x) - 60) < 2.0)
        #expect(abs((placedAfterMove.rect.origin.y - placedBefore.rect.origin.y) - 45) < 2.0)

        // 6. Real NSEvent drag on bottom-right corner handle scales proportionally
        let cornerStart = CGPoint(x: placedAfterMove.rect.maxX, y: placedAfterMove.rect.maxY)
        let cornerEnd = CGPoint(x: cornerStart.x + 90, y: cornerStart.y + 50)
        sendCanvasMouse(type: .leftMouseDown, logicalPoint: cornerStart)
        sendCanvasMouse(type: .leftMouseDragged, logicalPoint: cornerEnd)
        sendCanvasMouse(type: .leftMouseUp, logicalPoint: cornerEnd)

        let placedAfterScale = canvas.selectedPlacedSignature!
        #expect(placedAfterScale.rect.width > placedAfterMove.rect.width + 60)
        #expect(abs((placedAfterScale.rect.width / placedAfterScale.rect.height) - sig1.aspectRatio) < 0.02)

        // 7. Clicking toolbar Undo undoes the resize back to moved size cleanly
        #expect(toolbarModel.canUndo)
        toolbarModel.onUndo?()
        #expect(abs((canvas.selectedPlacedSignature?.rect.width ?? 0) - placedAfterMove.rect.width) < 1.0)
    }

    @MainActor
    @Test func trackpadCreatorSavesDirectlyOnEnterOrEscAndCancelsCleanlyWhenEmpty() {
        func makeKeyEvent(keyCode: UInt16, chars: String) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: keyCode
            )!
        }

        // 1. Trackpad mode with strokes: Esc saves directly so user never moves finger toward a button
        do {
            let creator = TrackpadSignaturePanelController()
            var saved: SavedSignature?
            var cancelled = false
            creator.present(onComplete: { saved = $0 }, onCancel: { cancelled = true })
            defer { creator.dismiss(notifyCancel: false) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            creator.captureViewForTesting?.appendNormalizedTrackpadStrokeForTesting([
                CGPoint(x: 0.2, y: 0.5),
                CGPoint(x: 0.7, y: 0.55),
            ])
            #expect(creator.stateForTesting.canSave)
            #expect(creator.handleKeyDownForTesting(makeKeyEvent(keyCode: 53, chars: "\u{1B}")))
            #expect(saved != nil)
            #expect(!cancelled)
            #expect(!creator.isPresented)
        }

        // 2. Trackpad mode with strokes: Enter saves directly
        do {
            let creator = TrackpadSignaturePanelController()
            var saved: SavedSignature?
            creator.present(onComplete: { saved = $0 })
            defer { creator.dismiss(notifyCancel: false) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            creator.captureViewForTesting?.appendNormalizedTrackpadStrokeForTesting([
                CGPoint(x: 0.2, y: 0.6),
                CGPoint(x: 0.8, y: 0.4),
            ])
            #expect(creator.handleKeyDownForTesting(makeKeyEvent(keyCode: 36, chars: "\r")))
            #expect(saved != nil)
            #expect(!creator.isPresented)
        }

        // 3. Trackpad mode: Delete clears strokes, then Esc cancels without saving
        do {
            let creator = TrackpadSignaturePanelController()
            var saved: SavedSignature?
            var cancelled = false
            creator.present(onComplete: { saved = $0 }, onCancel: { cancelled = true })
            defer { creator.dismiss(notifyCancel: false) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            creator.captureViewForTesting?.appendNormalizedTrackpadStrokeForTesting([
                CGPoint(x: 0.2, y: 0.5),
                CGPoint(x: 0.6, y: 0.5),
            ])
            #expect(creator.handleKeyDownForTesting(makeKeyEvent(keyCode: 51, chars: "\u{7F}")))
            #expect(!creator.stateForTesting.canSave)
            #expect(creator.handleKeyDownForTesting(makeKeyEvent(keyCode: 53, chars: "\u{1B}")))
            #expect(saved == nil)
            #expect(cancelled)
            #expect(!creator.isPresented)
        }
    }

    @MainActor
    @Test func switchingToolsNeverRecolorsPlacedSignatureOrUncommittedText() {
        let editor = ScreenshotEditorWindowController()
        let baseImg = makeWhiteImage(width: 900, height: 600)
        editor.present(
            image: baseImg,
            title: "颜色隔离回归",
            onCompleteCopy: { _ in },
            onCompleteSave: { _ in nil },
            onCompletePin: { _, _ in }
        )
        defer { editor.dismiss() }

        guard let toolbarModel = editor.activeSessionToolbarModelForTesting,
              let canvas = editor.activeSessionCanvasForTesting else {
            Issue.record("Editor session should be active")
            return
        }

        let crimson = AnnotationColor.palette[0]
        let ink = AnnotationColor.palette.first(where: { $0.id == "ink" })!
        let cobalt = AnnotationColor.palette.first(where: { $0.id == "cobalt" })!
        let emerald = AnnotationColor.palette.first(where: { $0.id == "emerald" })!
        let sig = makeSampleChineseSignature()

        // 1. User places a BLACK signature, then clicks Text (`Aa`): placed signature MUST stay black!
        toolbarModel.selectTool(.signature)
        #expect(toolbarModel.style.color == ink)
        #expect(canvas.currentStyle.color == ink)

        let placedBlack = canvas.insertSignature(sig)
        #expect(placedBlack?.color == ink)
        #expect(canvas.hasSelectedSignature)

        toolbarModel.selectTool(.text)
        #expect(toolbarModel.activeTool == .text)
        #expect(toolbarModel.style.color == crimson)
        #expect(canvas.currentStyle.color == crimson)
        #expect(!canvas.hasSelectedSignature)
        if case let .signature(stored) = canvas.document.items.first {
            #expect(stored.color == ink, "Switching from Signature to Text must NEVER recolor placed black signature to crimson")
        } else {
            Issue.record("Expected placed signature as item 0")
        }

        // 2. Test all other drawing tools & nil toggle: placed cobalt signature stays cobalt across switches
        toolbarModel.selectTool(.signature)
        toolbarModel.setColor(cobalt)
        _ = canvas.insertSignature(sig)
        for nextTool in [AnnotationTool.rectangle, .ellipse, .line, .arrow, .freehand, .mosaic] {
            toolbarModel.selectTool(nextTool)
            #expect(toolbarModel.style.color == crimson)
            if case let .signature(stored) = canvas.document.items.last {
                #expect(stored.color == cobalt, "Switching to \(nextTool) must preserve cobalt signature color")
            } else {
                Issue.record("Expected cobalt signature at end")
            }
            toolbarModel.selectTool(.signature)
            #expect(toolbarModel.style.color == cobalt)
        }
        toolbarModel.selectTool(nil)
        #expect(toolbarModel.style.color == crimson)
        if case let .signature(stored) = canvas.document.items.last {
            #expect(stored.color == cobalt)
        }

        // 3. Reverse direction: active uncommitted crimson inline text -> switch to Signature -> text commits as crimson!
        toolbarModel.selectTool(.text)
        #expect(toolbarModel.style.color == crimson)
        let clickWinPt = canvas.convert(CGPoint(x: 120, y: 120), to: nil)
        let textClick = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: clickWinPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: editor.activeSessionWindowForTesting?.windowNumber ?? 0,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )!
        canvas.mouseDown(with: textClick)
        #expect(canvas.isEditingText)
        canvas.activeTextViewForTesting?.string = "张小明"

        toolbarModel.selectTool(.signature)
        #expect(!canvas.isEditingText)
        #expect(toolbarModel.style.color == cobalt)
        if case let .text(_, content, style) = canvas.document.items.last {
            #expect(content == "张小明")
            #expect(style.color == crimson, "Committed text must keep crimson color when switching to Signature")
        } else {
            Issue.record("Expected committed text annotation")
        }

        // 4. Positive control: explicitly picking a color swatch while signature IS selected still updates it
        let placed3 = canvas.insertSignature(sig)
        #expect(placed3?.color == cobalt)
        toolbarModel.setColor(emerald)
        #expect(canvas.selectedPlacedSignature?.color == emerald)
    }

    @MainActor
    @Test func trackpadLiftAndContinueUsesAbsoluteCoordinatesAndIgnoresTapToClick() {
        let view = TrackpadSignatureCaptureView(frame: NSRect(x: 0, y: 0, width: 448, height: 256))
        let dev = TrackpadSignatureCaptureView.defaultTrackpadDeviceSize
        view.startTrackpadCapture(fromClick: true)
        defer { view.stopTrackpadCapture() }

        #expect(view.isCapturingTrackpadForTesting)

        // 1. Click-to-start finger still touching (no `.began` after start) must NOT draw a stray stroke
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "click", phase: .stationary, normalizedPosition: CGPoint(x: 0.5, y: 0.5), deviceSize: dev),
        ], timestamp: 0.01)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "click", phase: .moved, normalizedPosition: CGPoint(x: 0.52, y: 0.51), deviceSize: dev),
        ], timestamp: 0.02)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "click", phase: .ended, normalizedPosition: CGPoint(x: 0.52, y: 0.51), deviceSize: dev),
        ], timestamp: 0.03)
        #expect(view.completedStrokesForTesting.isEmpty)
        #expect(view.activeStrokeForTesting.isEmpty)

        // 2. Stroke 1 near left edge (macOS TrackpadHandResting=1 often flags single edge touch as isResting=true)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f1", phase: .began, normalizedPosition: CGPoint(x: 0.15, y: 0.70), deviceSize: dev, isResting: true),
        ], timestamp: 0.10)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f1", phase: .moved, normalizedPosition: CGPoint(x: 0.35, y: 0.70), deviceSize: dev, isResting: false),
        ], timestamp: 0.14)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f1", phase: .ended, normalizedPosition: CGPoint(x: 0.35, y: 0.70), deviceSize: dev, isResting: false),
        ], timestamp: 0.18)

        #expect(view.completedStrokesForTesting.count == 1)
        let s1StartExpected = TrackpadSignatureCaptureView.mapTrackpadNormalizedPoint(CGPoint(x: 0.15, y: 0.70), deviceSize: dev, into: view.bounds)
        let s1EndExpected = TrackpadSignatureCaptureView.mapTrackpadNormalizedPoint(CGPoint(x: 0.35, y: 0.70), deviceSize: dev, into: view.bounds)
        let s1 = view.completedStrokesForTesting[0]
        #expect(abs(s1.first!.point.x - s1StartExpected.x) < 0.5 && abs(s1.first!.point.y - s1StartExpected.y) < 0.5)
        #expect(abs(s1.last!.point.x - s1EndExpected.x) < 0.5 && abs(s1.last!.point.y - s1EndExpected.y) < 0.5)
        #expect(abs((view.lastLiftPointForTesting?.x ?? -1) - s1EndExpected.x) < 0.5)

        // 3. Tap-to-Click (`Clicking = 1`) synthetic leftMouseDown MUST NOT kill trackpad capture
        let tapDown = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: CGPoint(x: 200, y: 120),
            modifierFlags: [],
            timestamp: 0.20,
            windowNumber: 0,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        )!
        view.mouseDown(with: tapDown)
        #expect(view.isCapturingTrackpadForTesting, "Tap-to-Click mouseDown must never abort active trackpad capture")

        // 4. Stroke 2 after lift crosses exact midpoint of Stroke 1 (`x = 0.25`) — no origin reset!
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f2", phase: .began, normalizedPosition: CGPoint(x: 0.25, y: 0.85), deviceSize: dev),
        ], timestamp: 0.30)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f2", phase: .moved, normalizedPosition: CGPoint(x: 0.25, y: 0.30), deviceSize: dev),
        ], timestamp: 0.35)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f2", phase: .ended, normalizedPosition: CGPoint(x: 0.25, y: 0.30), deviceSize: dev),
        ], timestamp: 0.40)

        #expect(view.completedStrokesForTesting.count == 2)
        let s2 = view.completedStrokesForTesting[1]
        let expectedMidX = (s1StartExpected.x + s1EndExpected.x) * 0.5
        #expect(abs(s2.first!.point.x - expectedMidX) < 0.5, "Stroke 2 must land at exact absolute trackpad X crossing Stroke 1")
        #expect(s2.first!.point.y < s1StartExpected.y && s2.last!.point.y > s1StartExpected.y)

        // 5. Palm resting alongside active writing finger still tracks the writing finger cleanly
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "palm", phase: .stationary, normalizedPosition: CGPoint(x: 0.05, y: 0.10), deviceSize: dev, isResting: true),
            TrackpadTouchSnapshot(id: "f3", phase: .began, normalizedPosition: CGPoint(x: 0.65, y: 0.60), deviceSize: dev, isResting: false),
        ], timestamp: 0.50)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "palm", phase: .stationary, normalizedPosition: CGPoint(x: 0.05, y: 0.10), deviceSize: dev, isResting: true),
            TrackpadTouchSnapshot(id: "f3", phase: .moved, normalizedPosition: CGPoint(x: 0.80, y: 0.60), deviceSize: dev, isResting: false),
        ], timestamp: 0.55)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "palm", phase: .ended, normalizedPosition: CGPoint(x: 0.05, y: 0.10), deviceSize: dev, isResting: true),
            TrackpadTouchSnapshot(id: "f3", phase: .ended, normalizedPosition: CGPoint(x: 0.80, y: 0.60), deviceSize: dev, isResting: false),
        ], timestamp: 0.60)
        #expect(view.completedStrokesForTesting.count == 3)

        // 6. Shift hover-aim lets user aim crosshair onto exact stroke junction without drawing ink,
        //    then releasing Shift drops ink seamlessly at that exact coordinate!
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f4", phase: .began, normalizedPosition: CGPoint(x: 0.45, y: 0.45), deviceSize: dev),
        ], timestamp: 0.70, shiftPressed: true)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f4", phase: .moved, normalizedPosition: CGPoint(x: 0.25, y: 0.70), deviceSize: dev),
        ], timestamp: 0.74, shiftPressed: true)
        #expect(view.isHoverAimingForTesting)
        #expect(view.completedStrokesForTesting.count == 3)
        #expect(view.activeStrokeForTesting.isEmpty)

        // Release Shift without lifting finger -> stroke 4 starts at exact aimed junction (0.25, 0.70)
        let junctionExpected = TrackpadSignatureCaptureView.mapTrackpadNormalizedPoint(CGPoint(x: 0.25, y: 0.70), deviceSize: dev, into: view.bounds)
        view.handleModifierFlagsChanged([], timestamp: 0.76)
        #expect(!view.isHoverAimingForTesting)
        #expect(view.activeStrokeForTesting.count == 1)
        #expect(abs(view.activeStrokeForTesting[0].point.x - junctionExpected.x) < 0.5)
        #expect(abs(view.activeStrokeForTesting[0].point.y - junctionExpected.y) < 0.5)

        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f4", phase: .moved, normalizedPosition: CGPoint(x: 0.35, y: 0.50), deviceSize: dev),
        ], timestamp: 0.80, shiftPressed: false)
        view.processTrackpadTouchesForTesting([
            TrackpadTouchSnapshot(id: "f4", phase: .ended, normalizedPosition: CGPoint(x: 0.35, y: 0.50), deviceSize: dev),
        ], timestamp: 0.84, shiftPressed: false)
        #expect(view.completedStrokesForTesting.count == 4)

        // Exported signature contains exact 4 real strokes (hover crosshair & lift anchor never pollute output)
        let saved = view.buildSavedSignature()
        #expect(saved != nil)
        #expect(saved?.strokes.count == 4)
    }
}
