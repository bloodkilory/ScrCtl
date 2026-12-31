import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import SwiftUI
import Testing
@testable import ScrCtl

@Suite(.serialized)
struct LiveOverlayInteractionTests {
    private static func makeSyntheticImage(width: Int = 800, height: Int = 600) -> CGImage {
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
        ctx.setFillColor(CGColor(srgbRed: 0.14, green: 0.15, blue: 0.17, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1))
        ctx.fill(CGRect(x: 120, y: 120, width: 220, height: 140))
        return ctx.makeImage()!
    }

    private static func makeSampleBuffer(
        width: Int = 64,
        height: Int = 64,
        ptsValue: Int64,
        timescale: Int32 = 30,
        bgra: (UInt8, UInt8, UInt8, UInt8) = (0x7F, 0x7F, 0x7F, 0xFF)
    ) -> CMSampleBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pb
        )
        guard status == kCVReturnSuccess, let pixelBuffer = pb else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                let row = ptr.advanced(by: y * bpr)
                for x in 0..<width {
                    let off = x * 4
                    row[off] = bgra.0
                    row[off + 1] = bgra.1
                    row[off + 2] = bgra.2
                    row[off + 3] = bgra.3
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var formatDesc: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        )
        guard let formatDesc else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: timescale),
            presentationTimeStamp: CMTime(value: ptsValue, timescale: timescale),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        if let sb = sampleBuffer,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            let key = SCStreamFrameInfo.status.rawValue as CFString
            let val = NSNumber(value: SCFrameStatus.complete.rawValue)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(key).toOpaque(),
                Unmanaged.passUnretained(val).toOpaque()
            )
        }
        return sampleBuffer
    }

    @MainActor
    @Test func freezeOverlayHitTestsAllToolbarButtonsAndExpandedColorSwatches() {
        let frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        let capture = FrozenDisplayCapture(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            cgFrame: frame,
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: 1000, height: 700)
        )

        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = FreezeOverlayCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            capture: capture,
            windows: [],
            mode: .region
        )
        panel.contentView = canvas
        panel.orderFrontRegardless()
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        canvas.applySelectionForTesting(CGRect(x: 180, y: 260, width: 520, height: 280))
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        guard let toolbarView = canvas.toolbarViewForTesting else {
            Issue.record("toolbarHostingView should exist")
            return
        }
        #expect(!toolbarView.isHidden)
        #expect(toolbarView.frame.width > 200)
        #expect(toolbarView.frame.height >= 30)

        // Row 1 hitTest across full width must land on toolbarView or its descendant, NEVER canvas
        let row1Y = toolbarView.frame.midY
        for step in stride(from: toolbarView.frame.minX + 16, through: toolbarView.frame.maxX - 16, by: 24) {
            let hit = canvas.hitTest(CGPoint(x: step, y: row1Y))
            let hitsToolbar = (hit === toolbarView) || (hit?.isDescendant(of: toolbarView) ?? false)
            #expect(hitsToolbar, "Row 1 x=\(step) should hit toolbar, got \(String(describing: hit))")
        }

        // Select every annotation tool and verify expanded 2-row hitTest & tool propagation
        for tool in AnnotationTool.allCases {
            canvas.toolbarModelForTesting.activeTool = tool
            canvas.toolbarModelForTesting.onSelectTool?(tool)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            panel.layoutIfNeeded()

            #expect(canvas.annotationCanvasForTesting.activeTool == tool)
            #expect(toolbarView.frame.height >= 66)

            // Row 2 (style/color bar) lies in lower half of expanded toolbarView.frame
            let row2Y = toolbarView.frame.minY + 14
            for xOffset in stride(from: 20.0, through: min(260.0, toolbarView.frame.width - 20), by: 28.0) {
                let hit = canvas.hitTest(CGPoint(x: toolbarView.frame.minX + xOffset, y: row2Y))
                let hitsToolbar = (hit === toolbarView) || (hit?.isDescendant(of: toolbarView) ?? false)
                #expect(hitsToolbar, "Tool \(tool.rawValue) style row xOffset=\(xOffset) should hit toolbar")
            }
        }

        // Switching every color swatch & stroke width keeps selection intact
        for color in AnnotationColor.palette {
            canvas.toolbarModelForTesting.style.color = color
            canvas.toolbarModelForTesting.onStyleChanged?(canvas.toolbarModelForTesting.style)
            #expect(canvas.annotationCanvasForTesting.currentStyle.color == color)
            #expect(canvas.hasSelection)
        }
    }

    @MainActor
    @Test func freezeOverlayRealWindowMouseClicksTriggerEveryToolbarButton() {
        let frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        let capture = FrozenDisplayCapture(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            cgFrame: frame,
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: 1000, height: 700)
        )

        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = FreezeOverlayCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            capture: capture,
            windows: [],
            mode: .region
        )

        var scrollCount = 0
        var saveCount = 0
        var pinCount = 0
        var cancelCount = 0
        var confirmCount = 0
        canvas.onScrollCapture = { _ in scrollCount += 1 }
        canvas.onSave = { _ in saveCount += 1 }
        canvas.onPin = { _, _ in pinCount += 1 }
        canvas.onCancel = { cancelCount += 1 }
        canvas.onConfirm = { _ in confirmCount += 1 }

        panel.contentView = canvas
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        canvas.applySelectionForTesting(CGRect(x: 180, y: 260, width: 520, height: 280))
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        guard let toolbarView = canvas.toolbarViewForTesting else {
            Issue.record("toolbarHostingView should exist")
            return
        }

        func click(at viewPoint: CGPoint) {
            let winPoint = canvas.convert(viewPoint, to: nil)
            let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: winPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            )!
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: winPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 2,
                clickCount: 1,
                pressure: 0.0
            )!
            panel.sendEvent(down)
            panel.sendEvent(up)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            panel.layoutIfNeeded()
        }

        // Row 1 buttons: leading drag handle slot + 7 tools starting at minX + 7 + dragHandleSlotWidth, width 28, spacing 3 (step 31)
        let handleOffset = FloatingToolbarView.dragHandleSlotWidth
        let row1Y = toolbarView.frame.maxY - 19
        for (idx, tool) in AnnotationTool.allCases.enumerated() {
            let btnX = toolbarView.frame.minX + 7 + handleOffset + CGFloat(idx) * 31 + 14
            click(at: CGPoint(x: btnX, y: row1Y))
            #expect(canvas.toolbarModelForTesting.activeTool == tool, "Real mouse click should select \(tool.rawValue)")
            #expect(canvas.annotationCanvasForTesting.activeTool == tool)
            #expect(toolbarView.frame.height >= 66)
        }

        // Row 2 color swatch click while .rectangle is selected: click 3rd swatch (emerald) without losing selection
        let rectX = toolbarView.frame.minX + 7 + handleOffset + 14
        click(at: CGPoint(x: rectX, y: row1Y)) // selects .rectangle
        #expect(canvas.toolbarModelForTesting.activeTool == .rectangle)
        let row2Y = toolbarView.frame.minY + 16
        // Swatch strip sits on right side of styleBar; click amber (2nd) and cobalt (4th) swatches
        click(at: CGPoint(x: toolbarView.frame.minX + 135, y: row2Y))
        #expect(canvas.hasSelection)
        #expect(canvas.annotationCanvasForTesting.currentStyle.color != AnnotationColor.palette[0])

        // Right-side action buttons measured from maxX - 7 (each 28pt wide, spacing 3 -> step 31)
        let confirmX = toolbarView.frame.maxX - 7 - 14
        let cancelX = confirmX - 31
        let pinX = cancelX - 31
        let saveX = pinX - 31
        let undoX = saveX - 31
        let scrollX = undoX - 31 - 12

        // Draw an item so Undo button becomes enabled, then click Undo via real mouse event
        canvas.annotationCanvasForTesting.document.push(
            .rect(CGRect(x: 20, y: 20, width: 50, height: 50), AnnotationStyle())
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        click(at: CGPoint(x: undoX, y: row1Y))
        #expect(!canvas.toolbarModelForTesting.canUndo, "Real mouse click on Undo should undo")

        click(at: CGPoint(x: scrollX, y: row1Y))
        #expect(scrollCount == 1, "Real mouse click on Scroll should trigger")

        click(at: CGPoint(x: saveX, y: row1Y))
        #expect(saveCount == 1, "Real mouse click on Save should trigger")

        click(at: CGPoint(x: pinX, y: row1Y))
        #expect(pinCount == 1, "Real mouse click on Pin should trigger")

        click(at: CGPoint(x: confirmX, y: row1Y))
        #expect(confirmCount == 1, "Real mouse click on Confirm should trigger")

        click(at: CGPoint(x: cancelX, y: row1Y))
        #expect(cancelCount == 1, "Real mouse click on Cancel should trigger")
    }

    @MainActor
    @Test func freezeOverlayAllToolbarActionCallbacksAndEscExit() {
        let frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let capture = FrozenDisplayCapture(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            cgFrame: frame,
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: 900, height: 640)
        )
        let session = FrozenSession(
            displays: [capture.displayID: capture],
            windows: [],
            primaryDisplayHeight: 640
        )

        // 1. Esc exits immediately before any selection exists
        let controller = FreezeCaptureOverlayController()
        var cancelBeforeSelectionCount = 0
        controller.present(
            session: session,
            mode: .region,
            onCompleteCopy: { _ in },
            onCompleteSave: { _ in },
            onCompletePin: { _, _ in },
            onStartScroll: { _ in },
            onCancel: { cancelBeforeSelectionCount += 1 }
        )
        #expect(controller.isActive)
        controller.handleEscapePressedForTesting()
        #expect(!controller.isActive)
        #expect(cancelBeforeSelectionCount == 1)

        // 2. Verify all toolbar action callbacks & Esc exit when selection + active tool are present
        let canvas = FreezeOverlayCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            capture: capture,
            windows: [],
            mode: .region
        )
        canvas.applySelectionForTesting(CGRect(x: 100, y: 150, width: 400, height: 240))

        var copiedImage: CGImage?
        var savedImage: CGImage?
        var pinnedImage: CGImage?
        var pinnedRect: CGRect?
        var cancelCount = 0

        canvas.onConfirm = { copiedImage = $0 }
        canvas.onSave = { savedImage = $0 }
        canvas.onPin = { img, rect in pinnedImage = img; pinnedRect = rect }
        canvas.onCancel = { cancelCount += 1 }

        // Push one annotation and test Undo
        canvas.annotationCanvasForTesting.document.push(
            .rect(CGRect(x: 20, y: 20, width: 60, height: 40), AnnotationStyle())
        )
        #expect(canvas.toolbarModelForTesting.canUndo)
        canvas.toolbarModelForTesting.onUndo?()
        #expect(!canvas.toolbarModelForTesting.canUndo)

        // Test Save, Pin, Confirm (✓), and Cancel (×)
        canvas.toolbarModelForTesting.onSave?()
        #expect(savedImage != nil)

        canvas.toolbarModelForTesting.onPin?()
        #expect(pinnedImage != nil)
        #expect(pinnedRect == CGRect(x: 100, y: 150, width: 400, height: 240))

        canvas.toolbarModelForTesting.onConfirm?()
        #expect(copiedImage != nil)

        canvas.toolbarModelForTesting.activeTool = .arrow
        canvas.handleEscapeKey()
        #expect(cancelCount == 1)
    }

    @MainActor
    @Test func recordingSelectionHitTestPreRecordBarAndEscCancel() {
        guard let screen = NSScreen.screens.first else {
            Issue.record("No NSScreen available")
            return
        }
        let frame = screen.frame
        let barModel = PreRecordBarModel(qualityPreset: .socialBalanced, capturesSystemAudio: true)
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            screen: screen,
            displayID: CoordinateConverter.displayID(for: screen),
            primaryDisplayHeight: CoordinateConverter.primaryDisplayHeight(),
            mode: .region,
            barModel: barModel
        )
        panel.contentView = canvas
        panel.orderFrontRegardless()
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        canvas.applySelectionForTesting(CGRect(x: 160, y: 240, width: 460, height: 280))
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        guard let barView = canvas.barViewForTesting else {
            Issue.record("barHostingView should exist")
            return
        }
        #expect(!barView.isHidden)
        #expect(barView.frame.width > 150)

        let midY = barView.frame.midY
        for x in stride(from: barView.frame.minX + 16, through: barView.frame.maxX - 16, by: 24) {
            let hit = canvas.hitTest(CGPoint(x: x, y: midY))
            let hitsBar = (hit === barView) || (hit?.isDescendant(of: barView) ?? false)
            #expect(hitsBar, "Pre-record bar x=\(x) should hit barView, got \(String(describing: hit))")
        }

        var didStart = false
        var didCancel = false
        canvas.onStartRecording = { _, _, _, _ in didStart = true }
        canvas.onCancel = { didCancel = true }

        canvas.triggerStartIfReady()
        #expect(didStart)

        canvas.onCancel?()
        #expect(didCancel)
    }

    @Test func videoEncoderFinishProducesReadableMP4AndCancelDeletesTempFile() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ScrCtlTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 1. Finish writes readable H.264 MP4
        let validURL = tmpDir.appendingPathComponent("finished.mp4")
        let spec = VideoEncodingSpec(width: 64, height: 64, bitRate: 600_000, fps: 30, keyFrameInterval: 60)
        let encoder = try VideoEncoder(outputURL: validURL, spec: spec, includesAudio: false)
        for idx in Int64(0)..<Int64(6) {
            if let sb = Self.makeSampleBuffer(width: 64, height: 64, ptsValue: idx) {
                encoder.appendVideoSampleBuffer(sb)
            }
        }
        let resultURL = try await encoder.finish()
        #expect(FileManager.default.fileExists(atPath: resultURL.path))
        let asset = AVURLAsset(url: resultURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)

        // 2. Cancel (Esc discard path) aborts and removes temp file without saving
        let discardedURL = tmpDir.appendingPathComponent("discarded.mp4")
        let discardEncoder = try VideoEncoder(outputURL: discardedURL, spec: spec, includesAudio: false)
        for idx in Int64(0)..<Int64(3) {
            if let sb = Self.makeSampleBuffer(width: 64, height: 64, ptsValue: idx) {
                discardEncoder.appendVideoSampleBuffer(sb)
            }
        }
        discardEncoder.cancel()
        try await Task.sleep(for: .milliseconds(250))
        #expect(!FileManager.default.fileExists(atPath: discardedURL.path))
    }

    @MainActor
    @Test func borderlessPanelsDisableReleaseWhenClosedAndPreventHostingResizeLoops() {
        let keyable = KeyableOverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200))
        #expect(!keyable.isReleasedWhenClosed)

        let hud = NonActivatingHUDPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60))
        #expect(!hud.isReleasedWhenClosed)

        // Verify HostedPanelContent installs an NSView container with sizingOptions == []
        let installSize = HostedPanelContent.install(Text("Probe HUD"), in: hud)
        #expect(installSize.width >= 1 && installSize.height >= 1)
        if let container = hud.contentView {
            #expect(!NSStringFromClass(type(of: container)).contains("NSHostingView"))
            if let host = container.subviews.first as? NSHostingView<Text> {
                #expect(host.sizingOptions.isEmpty)
            } else {
                Issue.record("Expected NSHostingView subview inside plain container")
            }
        }
        hud.orderOut(nil)
        hud.close()

        // 1. ToastHUDController survives layout passes without shrinking or crashing
        let toast = ToastHUDController()
        toast.show(
            title: "录屏已复制到剪贴板",
            subtitle: "00:09 · 3.1 MB · 可直接粘贴发送",
            tone: .success,
            actionTitle: "显示文件",
            duration: 5.0
        )
        guard let toastPanel = toast.panelForTesting,
              let toastContent = toastPanel.contentView else {
            Issue.record("Toast panel and contentView should exist")
            return
        }
        #expect(!toastPanel.isReleasedWhenClosed)
        #expect(!NSStringFromClass(type(of: toastContent)).contains("NSHostingView"))
        let toastInitialSize = toastPanel.frame.size
        for _ in 0..<3 {
            toastPanel.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        #expect(toastPanel.frame.size == toastInitialSize)
        toast.dismiss()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        #expect(toast.panelForTesting == nil)

        // 2. RecordingOverlayController active HUD stays stable across preparing->active->tick transitions on all screens
        let recordingOverlay = RecordingOverlayController()
        for screen in NSScreen.screens {
            let targetRect = CGRect(
                x: screen.frame.midX - 180,
                y: screen.frame.midY - 120,
                width: 360,
                height: 240
            )
            recordingOverlay.presentActiveHUD(
                aroundAppKitRect: targetRect,
                onScreen: screen,
                label: "区域录屏 · 社交标准",
                isPreparing: true,
                onStop: {},
                onCancel: {}
            )
            guard let hudPanel = recordingOverlay.activeHUDPanelForTesting,
                  let hudContent = hudPanel.contentView else {
                Issue.record("Active recording HUD panel should exist")
                return
            }
            #expect(!hudPanel.isReleasedWhenClosed)
            #expect(!NSStringFromClass(type(of: hudContent)).contains("NSHostingView"))
            let initialHUDSize = hudPanel.frame.size

            recordingOverlay.activeHUDModel.isPreparing = false
            for sec in 1...4 {
                recordingOverlay.activeHUDModel.elapsedSeconds = sec
                hudPanel.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
            #expect(hudPanel.frame.size == initialHUDSize)
            recordingOverlay.dismissActiveHUD()
            #expect(recordingOverlay.activeHUDPanelForTesting == nil)
        }

        // 3. ScrollPreviewPanelController sidebar hosts cleanly inside container without crash
        if let screen = NSScreen.screens.first {
            let preview = ScrollPreviewPanelController()
            let rect = CGRect(x: screen.frame.midX - 200, y: screen.frame.midY - 200, width: 400, height: 400)
            let img = Self.makeSyntheticImage(width: 400, height: 400)
            preview.present(aroundAppKitRect: rect, onScreen: screen, initialImage: img, onFinish: {}, onCancel: {})
            guard let sidePanel = preview.sidebarPanelForTesting,
                  let sideContent = sidePanel.contentView else {
                Issue.record("Scroll sidebar panel should exist")
                return
            }
            #expect(!sidePanel.isReleasedWhenClosed)
            #expect(!NSStringFromClass(type(of: sideContent)).contains("NSHostingView"))
            preview.updatePreview(image: img, width: 400, height: 640, frameCount: 3, status: "已拼接 3 帧")
            sidePanel.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            preview.dismiss()
            #expect(preview.sidebarPanelForTesting == nil)
        }
    }

    @MainActor
    @Test func recordingSelectionLazyBarCreationAndRealClicks() {
        guard let screen = NSScreen.screens.first else {
            Issue.record("No NSScreen available")
            return
        }
        let frame = screen.frame
        let primaryHeight = CoordinateConverter.primaryDisplayHeight()

        // Window mode with an initial window covering NSEvent.mouseLocation sets hoveredWindow immediately
        let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? screen
        let mouseGlobal = NSEvent.mouseLocation
        let syntheticWinAppKit = CGRect(x: mouseGlobal.x - 100, y: mouseGlobal.y - 80, width: 260, height: 180)
        let syntheticWinCG = CoordinateConverter.appKitToCG(syntheticWinAppKit, primaryDisplayHeight: primaryHeight)
        let syntheticWin = WindowInfo(
            windowID: 999_001,
            ownerPID: 12345,
            ownerName: "TestApp",
            title: "MockWindow",
            cgFrame: syntheticWinCG,
            appKitFrame: syntheticWinAppKit,
            layer: 0
        )
        let windowCanvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: mouseScreen.frame.size),
            screen: mouseScreen,
            displayID: CoordinateConverter.displayID(for: mouseScreen),
            primaryDisplayHeight: primaryHeight,
            mode: .window,
            barModel: PreRecordBarModel(qualityPreset: .socialBalanced, capturesSystemAudio: true),
            initialWindows: [syntheticWin]
        )
        #expect(windowCanvas.barViewForTesting == nil)
        if mouseScreen.frame.contains(mouseGlobal) {
            #expect(windowCanvas.hoveredWindowForTesting?.windowID == syntheticWin.windowID)
        }

        // Region mode starts with zero SwiftUI NSHostingView created (lazy instantiation on selection commit)
        let barModel = PreRecordBarModel(qualityPreset: .socialBalanced, capturesSystemAudio: true)
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            screen: screen,
            displayID: CoordinateConverter.displayID(for: screen),
            primaryDisplayHeight: primaryHeight,
            mode: .region,
            barModel: barModel
        )
        #expect(canvas.barViewForTesting == nil)

        var startCount = 0
        var cancelCount = 0
        canvas.onStartRecording = { _, _, _, _ in startCount += 1 }
        canvas.onCancel = { cancelCount += 1 }

        panel.contentView = canvas
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        canvas.applySelectionForTesting(CGRect(x: 160, y: 240, width: 460, height: 280))
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        guard let barView = canvas.barViewForTesting else {
            Issue.record("barHostingView should be created lazily on commitReady")
            return
        }
        #expect(!barView.isHidden)
        #expect(barView.frame.width > 180)

        func click(at viewPoint: CGPoint) {
            let winPoint = canvas.convert(viewPoint, to: nil)
            let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: winPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            )!
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: winPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 2,
                clickCount: 1,
                pressure: 0.0
            )!
            panel.sendEvent(down)
            panel.sendEvent(up)
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            panel.layoutIfNeeded()
        }

        // Sweep middle buttons so preset switch + system audio toggle are exercised via real events
        let midY = barView.frame.midY
        for x in stride(from: barView.frame.minX + 125, through: barView.frame.maxX - 45, by: 24) {
            click(at: CGPoint(x: x, y: midY))
        }
        #expect(barModel.qualityPreset == .highDefinition || !barModel.capturesSystemAudio)

        // Click "开始录制" button at left end and Cancel "×" button at right end
        click(at: CGPoint(x: barView.frame.minX + 44, y: midY))
        #expect(startCount == 1)

        click(at: CGPoint(x: barView.frame.maxX - 22, y: midY))
        #expect(cancelCount == 1)
    }

    @MainActor
    @Test func appDelegateDoesNotTerminateAfterLastWindowClosed() {
        let delegate = AppDelegate()
        #expect(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp) == false)
    }

    @MainActor
    @Test func freezeOverlayWindowModeTracksCrossDisplayHoverAndClickSelectsWindow() {
        let primaryHeight: CGFloat = 700
        let frameA = NSRect(x: 0, y: 0, width: 1000, height: 700)
        let frameB = NSRect(x: -1200, y: 0, width: 1200, height: 800)
        let didA = CGDirectDisplayID(101)
        let didB = CGDirectDisplayID(102)

        let capA = FrozenDisplayCapture(
            displayID: didA,
            screenFrame: frameA,
            cgFrame: CoordinateConverter.appKitToCG(frameA, primaryDisplayHeight: primaryHeight),
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: 1000, height: 700)
        )
        let capB = FrozenDisplayCapture(
            displayID: didB,
            screenFrame: frameB,
            cgFrame: CoordinateConverter.appKitToCG(frameB, primaryDisplayHeight: primaryHeight),
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: 1200, height: 800)
        )

        let winAAppKit = CGRect(x: 120, y: 140, width: 420, height: 280)
        let winBAppKit = CGRect(x: -900, y: 180, width: 500, height: 320)
        let winA = WindowInfo(
            windowID: 800_001,
            ownerPID: 5001,
            ownerName: "AppA",
            title: "WinA",
            cgFrame: CoordinateConverter.appKitToCG(winAAppKit, primaryDisplayHeight: primaryHeight),
            appKitFrame: winAAppKit,
            layer: 0
        )
        let winB = WindowInfo(
            windowID: 800_002,
            ownerPID: 5002,
            ownerName: "AppB",
            title: "WinB",
            cgFrame: CoordinateConverter.appKitToCG(winBAppKit, primaryDisplayHeight: primaryHeight),
            appKitFrame: winBAppKit,
            layer: 0
        )

        let session = FrozenSession(
            displays: [didA: capA, didB: capB],
            windows: [winA, winB],
            primaryDisplayHeight: primaryHeight
        )
        let controller = FreezeCaptureOverlayController()
        controller.present(
            session: session,
            mode: .window,
            onCompleteCopy: { _ in },
            onCompleteSave: { _ in },
            onCompletePin: { _, _ in },
            onStartScroll: { _ in },
            onCancel: {}
        )
        defer { controller.dismiss(restoreFocus: false) }

        guard let canvasA = controller.canvasViewsForTesting[didA],
              let canvasB = controller.canvasViewsForTesting[didB],
              let panelA = controller.panelsForTesting[didA],
              let panelB = controller.panelsForTesting[didB] else {
            Issue.record("Both display panels and canvases should be present")
            return
        }

        #expect(canvasA.acceptsFirstResponder)
        #expect(panelA.firstResponder === canvasA)
        #expect(panelB.firstResponder === canvasB)

        // Hover over winA on Display A
        controller.handleGlobalMouseMovedForTesting(CGPoint(x: winAAppKit.midX, y: winAAppKit.midY))
        #expect(canvasA.hoveredWindowForTesting == winA)
        #expect(canvasB.hoveredWindowForTesting == nil)

        // Move across onto winB on Display B: clears Display A hover and highlights Display B window
        controller.handleGlobalMouseMovedForTesting(CGPoint(x: winBAppKit.midX, y: winBAppKit.midY))
        #expect(canvasA.hoveredWindowForTesting == nil)
        #expect(canvasB.hoveredWindowForTesting == winB)

        // Move back onto winA and click with real events to lock window selection
        controller.handleGlobalMouseMovedForTesting(CGPoint(x: winAAppKit.midX, y: winAAppKit.midY))
        #expect(canvasA.hoveredWindowForTesting == winA)

        func clickCanvasA(at localPt: CGPoint) {
            let winPt = canvasA.convert(localPt, to: nil)
            let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: winPt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panelA.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            )!
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: winPt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
                windowNumber: panelA.windowNumber,
                context: nil,
                eventNumber: 2,
                clickCount: 1,
                pressure: 0.0
            )!
            panelA.sendEvent(down)
            panelA.sendEvent(up)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }

        clickCanvasA(at: CGPoint(x: winAAppKit.midX, y: winAAppKit.midY))
        #expect(canvasA.hasSelection)
        #expect(canvasA.selectionRectForTesting == winAAppKit)
        #expect(canvasA.toolbarViewForTesting?.isHidden == false)

        // Reset (hoveredWindow == nil) and verify immediate click still selects winA via fallback hit-test
        canvasA.resetSelection()
        #expect(!canvasA.hasSelection)
        #expect(canvasA.hoveredWindowForTesting == nil)
        clickCanvasA(at: CGPoint(x: winAAppKit.midX, y: winAAppKit.midY))
        #expect(canvasA.hasSelection)
        #expect(canvasA.selectionRectForTesting == winAAppKit)
    }

    @MainActor
    @Test func recordingOverlayWindowModeTracksCrossDisplayHoverAndClickSelectsWindow() {
        guard let screen = NSScreen.screens.first else {
            Issue.record("No NSScreen available")
            return
        }
        let frame = screen.frame
        let primaryHeight = CoordinateConverter.primaryDisplayHeight()
        let winAppKit = CGRect(x: frame.minX + 140, y: frame.minY + 180, width: 420, height: 280)
        let win = WindowInfo(
            windowID: 800_003,
            ownerPID: 5003,
            ownerName: "RecWindowApp",
            title: "Main",
            cgFrame: CoordinateConverter.appKitToCG(winAppKit, primaryDisplayHeight: primaryHeight),
            appKitFrame: winAppKit,
            layer: 0
        )

        let barModel = PreRecordBarModel(qualityPreset: .socialBalanced, capturesSystemAudio: true)
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            screen: screen,
            displayID: CoordinateConverter.displayID(for: screen),
            primaryDisplayHeight: primaryHeight,
            mode: .window,
            barModel: barModel,
            initialWindows: [win]
        )

        var selectedWindowID: CGWindowID?
        canvas.onStartRecording = { target, _, _, _ in
            if case let .window(info, _) = target {
                selectedWindowID = info.windowID
            }
        }

        panel.contentView = canvas
        panel.makeFirstResponder(canvas)
        panel.orderFrontRegardless()
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        #expect(canvas.acceptsFirstResponder)
        #expect(panel.firstResponder === canvas)

        // Hover sets window; clearHoverIfIdle clears it
        canvas.updateHover(atGlobalPoint: CGPoint(x: winAppKit.midX, y: winAppKit.midY))
        #expect(canvas.hoveredWindowForTesting == win)
        canvas.clearHoverIfIdle()
        #expect(canvas.hoveredWindowForTesting == nil)

        // Click without prior hover still selects window via fallback hit-test and displays control bar
        let localClick = CGPoint(x: 140 + 210, y: 180 + 140)
        let winPt = canvas.convert(localClick, to: nil)
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: winPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        )!
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: winPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0.0
        )!
        panel.sendEvent(down)
        panel.sendEvent(up)
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))

        #expect(canvas.hasSelection)
        #expect(canvas.barViewForTesting?.isHidden == false)
        canvas.triggerStartIfReady()
        #expect(selectedWindowID == win.windowID)
    }

    @MainActor
    @Test func recordingOverlayWindowModeDisallowsFreehandDragAndPlacesPromptBelowMenuBar() {
        guard let screen = NSScreen.screens.first else {
            Issue.record("No NSScreen available")
            return
        }
        let frame = screen.frame
        let primaryHeight = CoordinateConverter.primaryDisplayHeight()
        let topSystemInset = max(screen.safeAreaInsets.top, max(0, screen.frame.maxY - screen.visibleFrame.maxY))

        func sendMouse(_ panel: KeyableOverlayPanel, on canvas: RecordingSelectionCanvasView, type: NSEvent.EventType, at localPt: CGPoint) {
            let winPt = canvas.convert(localPt, to: nil)
            let event = NSEvent.mouseEvent(
                with: type,
                location: winPt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: type == .leftMouseUp ? 0.0 : 1.0
            )!
            panel.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }

        // 1. Window mode: prompt below status bar/notch, freehand drags rejected, click selects window, click outside clears
        let winLocal = CGRect(x: 160, y: 180, width: 420, height: 280)
        let winAppKit = CGRect(
            x: frame.minX + winLocal.minX,
            y: frame.minY + winLocal.minY,
            width: winLocal.width,
            height: winLocal.height
        )
        let win = WindowInfo(
            windowID: 800_004,
            ownerPID: 5004,
            ownerName: "NoDragWindowApp",
            title: "Main",
            cgFrame: CoordinateConverter.appKitToCG(winAppKit, primaryDisplayHeight: primaryHeight),
            appKitFrame: winAppKit,
            layer: 0
        )

        let winBarModel = PreRecordBarModel(qualityPreset: .socialBalanced, capturesSystemAudio: true)
        let winPanel = KeyableOverlayPanel(contentRect: frame)
        let winCanvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            screen: screen,
            displayID: CoordinateConverter.displayID(for: screen),
            primaryDisplayHeight: primaryHeight,
            mode: .window,
            barModel: winBarModel,
            initialWindows: [win]
        )
        var winStartCount = 0
        winCanvas.onStartRecording = { _, _, _, _ in winStartCount += 1 }
        winPanel.contentView = winCanvas
        winPanel.orderFrontRegardless()
        defer {
            winPanel.orderOut(nil)
            winPanel.close()
        }

        #expect(winCanvas.topPromptBadgeFrameForTesting.maxY <= frame.height - topSystemInset)

        // Drag across empty space -> must NOT create a selection
        sendMouse(winPanel, on: winCanvas, type: .leftMouseDown, at: CGPoint(x: 40, y: 60))
        sendMouse(winPanel, on: winCanvas, type: .leftMouseDragged, at: CGPoint(x: 180, y: 200))
        sendMouse(winPanel, on: winCanvas, type: .leftMouseUp, at: CGPoint(x: 180, y: 200))
        #expect(!winCanvas.hasSelection)
        #expect(winCanvas.selectionRectForTesting == .zero)
        #expect(winCanvas.barViewForTesting == nil || winCanvas.barViewForTesting?.isHidden == true)
        winCanvas.triggerStartIfReady()
        #expect(winStartCount == 0)

        // Drag across the window (distance > 100pt) -> must NOT create a freehand selection or lock window
        sendMouse(winPanel, on: winCanvas, type: .leftMouseDown, at: CGPoint(x: winLocal.minX + 40, y: winLocal.minY + 40))
        sendMouse(winPanel, on: winCanvas, type: .leftMouseDragged, at: CGPoint(x: winLocal.maxX - 40, y: winLocal.maxY - 40))
        sendMouse(winPanel, on: winCanvas, type: .leftMouseUp, at: CGPoint(x: winLocal.maxX - 40, y: winLocal.maxY - 40))
        #expect(!winCanvas.hasSelection)
        #expect(winCanvas.selectionRectForTesting == .zero)
        #expect(winCanvas.barViewForTesting == nil || winCanvas.barViewForTesting?.isHidden == true)
        winCanvas.triggerStartIfReady()
        #expect(winStartCount == 0)

        // Simple click inside the window selects it cleanly and labels it as a window
        let winCenter = CGPoint(x: winLocal.midX, y: winLocal.midY)
        sendMouse(winPanel, on: winCanvas, type: .leftMouseDown, at: winCenter)
        sendMouse(winPanel, on: winCanvas, type: .leftMouseUp, at: winCenter)
        #expect(winCanvas.hasSelection)
        #expect(winCanvas.selectionRectForTesting == winLocal)
        #expect(winCanvas.selectionLabelTextForTesting == L10n.tr("recording.badge.window", "NoDragWindowApp", Int(winLocal.width), Int(winLocal.height)))

        // Click outside the window in empty space clears selection
        let emptyPt = CGPoint(x: 40, y: 60)
        sendMouse(winPanel, on: winCanvas, type: .leftMouseDown, at: emptyPt)
        sendMouse(winPanel, on: winCanvas, type: .leftMouseUp, at: emptyPt)
        #expect(!winCanvas.hasSelection)

        // 2. Region mode: prompt below status bar/notch, dragging from inside top status bar works and labels as region
        let regionBarModel = PreRecordBarModel(qualityPreset: .socialBalanced, capturesSystemAudio: true)
        let regionPanel = KeyableOverlayPanel(contentRect: frame)
        let regionCanvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            screen: screen,
            displayID: CoordinateConverter.displayID(for: screen),
            primaryDisplayHeight: primaryHeight,
            mode: .region,
            barModel: regionBarModel
        )
        var capturedRegionCGRect: CGRect?
        regionCanvas.onStartRecording = { target, _, _, _ in
            if case let .region(_, cgRect, _) = target {
                capturedRegionCGRect = cgRect
            }
        }
        regionPanel.contentView = regionCanvas
        regionPanel.orderFrontRegardless()
        defer {
            regionPanel.orderOut(nil)
            regionPanel.close()
        }

        #expect(regionCanvas.topPromptBadgeFrameForTesting.maxY <= frame.height - topSystemInset)

        let dragStart = CGPoint(x: 200, y: frame.height - 8)
        let dragEnd = CGPoint(x: 500, y: frame.height - 260)
        sendMouse(regionPanel, on: regionCanvas, type: .leftMouseDown, at: dragStart)
        sendMouse(regionPanel, on: regionCanvas, type: .leftMouseDragged, at: dragEnd)
        sendMouse(regionPanel, on: regionCanvas, type: .leftMouseUp, at: dragEnd)
        #expect(regionCanvas.hasSelection)
        #expect(abs(regionCanvas.selectionRectForTesting.maxY - (frame.height - 8)) < 1.0)
        let rW = Int(regionCanvas.selectionRectForTesting.width)
        let rH = Int(regionCanvas.selectionRectForTesting.height)
        #expect(regionCanvas.selectionLabelTextForTesting == L10n.tr("recording.badge.region", rW, rH))

        regionCanvas.triggerStartIfReady()
        guard let regionCGRect = capturedRegionCGRect else {
            Issue.record("Expected region recording target")
            return
        }
        let expectedMinY = primaryHeight - (frame.minY + frame.height - 8)
        #expect(abs(regionCGRect.minY - expectedMinY) < 1.0)
    }

    private static func makeSolidImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage {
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
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private static func sampleCenterRGB(_ image: CGImage) -> (UInt8, UInt8, UInt8) {
        let cs = CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let cx = image.width / 2
        let cy = image.height / 2
        if let onePx = image.cropping(to: CGRect(x: cx, y: cy, width: 1, height: 1)) {
            ctx.draw(onePx, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (pixel[0], pixel[1], pixel[2])
    }

    @Test func windowCaptureCropAlignsFullAndPartiallyClippedWindows() {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: 200,
            height: 100,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.1, blue: 0.95, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.92, blue: 0.12, alpha: 1))
        ctx.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        let splitImg = ctx.makeImage()!

        let fullRect = CGRect(x: 10, y: 20, width: 200, height: 100)
        let unclipped = WindowCaptureCrop.alignWindowImage(splitImg, fullLocalRect: fullRect, clippedLocalRect: fullRect)
        #expect(unclipped.width == 200 && unclipped.height == 100)

        let rightHalfRect = CGRect(x: 110, y: 20, width: 100, height: 100)
        let cropped = WindowCaptureCrop.alignWindowImage(splitImg, fullLocalRect: fullRect, clippedLocalRect: rightHalfRect)
        #expect(cropped.width == 100 && cropped.height == 100)
        let (r, g, b) = Self.sampleCenterRGB(cropped)
        #expect(g > 200 && r < 60 && b < 70)
    }

    @MainActor
    @Test func freezeOverlayWindowSelectionReplacesOccludedCropWithCleanWindowImage() async {
        let primaryHeight: CGFloat = 700
        let frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        let did = CGDirectDisplayID(201)
        let cap = FrozenDisplayCapture(
            displayID: did,
            screenFrame: frame,
            cgFrame: CoordinateConverter.appKitToCG(frame, primaryDisplayHeight: primaryHeight),
            scaleFactor: 1.0,
            image: Self.makeSolidImage(width: 1000, height: 700, r: 0.95, g: 0.08, b: 0.08)
        )
        let winRect = CGRect(x: 120, y: 140, width: 420, height: 280)
        let win = WindowInfo(
            windowID: 910_001,
            ownerPID: 9101,
            ownerName: "WeChat",
            title: "Chats",
            cgFrame: CoordinateConverter.appKitToCG(winRect, primaryDisplayHeight: primaryHeight),
            appKitFrame: winRect,
            layer: 0
        )
        let session = FrozenSession(displays: [did: cap], windows: [win], primaryDisplayHeight: primaryHeight)

        let controller = FreezeCaptureOverlayController()
        var exportedImage: CGImage?

        controller.present(
            session: session,
            mode: .window,
            onCompleteCopy: { exportedImage = $0 },
            onCompleteSave: { _ in },
            onCompletePin: { _, _ in },
            onStartScroll: { _ in },
            onCancel: {},
            captureWindowImage: { requestedWin, _ in
                #expect(requestedWin.windowID == win.windowID)
                try? await Task.sleep(for: .milliseconds(25))
                return Self.makeSolidImage(width: 420, height: 280, r: 0.08, g: 0.92, b: 0.12)
            }
        )
        defer { controller.dismiss(restoreFocus: false) }

        guard let canvas = controller.canvasViewsForTesting[did],
              let panel = controller.panelsForTesting[did] else {
            Issue.record("Canvas and panel should exist")
            return
        }

        func clickWindow() {
            let pt = canvas.convert(CGPoint(x: winRect.midX, y: winRect.midY), to: nil)
            let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: pt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            )!
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: pt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 2,
                clickCount: 1,
                pressure: 0.0
            )!
            panel.sendEvent(down)
            panel.sendEvent(up)
        }

        // 1. Click occluded window and immediately confirm: must await clean GREEN window image instead of RED occluded desktop
        clickWindow()
        #expect(canvas.hasSelection)
        canvas.triggerConfirm()

        for _ in 0..<40 where exportedImage == nil {
            try? await Task.sleep(for: .milliseconds(15))
        }
        guard let finalImg = exportedImage else {
            Issue.record("Expected exported clean window image")
            return
        }
        let (r, g, b) = Self.sampleCenterRGB(finalImg)
        #expect(g > 200 && r < 60 && b < 70, "Expected unobstructed green window pixels, got (\(r),\(g),\(b))")

        // 2. Re-present and verify lockedWindowImageForTesting populates cleanly and clears on resetSelection
        let controller2 = FreezeCaptureOverlayController()
        controller2.present(
            session: session,
            mode: .window,
            onCompleteCopy: { _ in },
            onCompleteSave: { _ in },
            onCompletePin: { _, _ in },
            onStartScroll: { _ in },
            onCancel: {},
            captureWindowImage: { _, _ in
                Self.makeSolidImage(width: 420, height: 280, r: 0.08, g: 0.92, b: 0.12)
            }
        )
        defer { controller2.dismiss(restoreFocus: false) }

        guard let canvas2 = controller2.canvasViewsForTesting[did],
              let panel2 = controller2.panelsForTesting[did] else {
            Issue.record("Second canvas and panel should exist")
            return
        }
        let pt2 = canvas2.convert(CGPoint(x: winRect.midX, y: winRect.midY), to: nil)
        panel2.sendEvent(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: pt2,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel2.windowNumber,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 1.0
        )!)
        panel2.sendEvent(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: pt2,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
            windowNumber: panel2.windowNumber,
            context: nil,
            eventNumber: 4,
            clickCount: 1,
            pressure: 0.0
        )!)

        for _ in 0..<20 where canvas2.lockedWindowImageForTesting == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(canvas2.lockedWindowImageForTesting != nil)
        canvas2.resetSelection()
        #expect(canvas2.lockedWindowImageForTesting == nil)
    }

    @Test func gifExportServiceConvertsMP4AndMergesStaticFrames() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ScrCtlGifTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Also verify uniqueRecordingURL supports .gif collisions
        let firstGif = try FileSaveService.uniqueRecordingURL(in: tmpDir, ext: "gif")
        #expect(firstGif.pathExtension == "gif")
        FileManager.default.createFile(atPath: firstGif.path, contents: Data())
        let secondGif = try FileSaveService.uniqueRecordingURL(in: tmpDir, ext: "gif")
        #expect(secondGif.pathExtension == "gif" && secondGif.lastPathComponent != firstGif.lastPathComponent)
        try? FileManager.default.removeItem(at: firstGif)

        let mp4URL = tmpDir.appendingPathComponent("source.mp4")
        let gifURL = tmpDir.appendingPathComponent("output.gif")
        let videoSpec = VideoEncodingSpec(width: 64, height: 64, bitRate: 600_000, fps: 12, keyFrameInterval: 24)
        let encoder = try VideoEncoder(outputURL: mp4URL, spec: videoSpec, includesAudio: false)

        // Pace appends slightly because VideoEncoder uses `expectsMediaDataInRealTime = true`
        // (feeding 6 identical blue frames followed by 3 distinct color frames).
        for idx in Int64(0)..<Int64(6) {
            if let sb = Self.makeSampleBuffer(width: 64, height: 64, ptsValue: idx, timescale: 12, bgra: (220, 40, 30, 255)) {
                encoder.appendVideoSampleBuffer(sb)
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
        let transitions: [(UInt8, UInt8, UInt8, UInt8)] = [
            (30, 230, 40, 255),
            (30, 40, 235, 255),
            (235, 220, 30, 255),
        ]
        for (offset, color) in transitions.enumerated() {
            if let sb = Self.makeSampleBuffer(width: 64, height: 64, ptsValue: Int64(6 + offset), timescale: 12, bgra: color) {
                encoder.appendVideoSampleBuffer(sb)
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
        try? await Task.sleep(for: .milliseconds(40))
        _ = try await encoder.finish()

        let gifSpec = GifEncodingSpec(width: 64, height: 64, fps: 12.0, maxDurationSeconds: 30)
        let stats = try await GifExportService.convertMP4ToGIF(sourceURL: mp4URL, outputURL: gifURL, spec: gifSpec)
        #expect(FileManager.default.fileExists(atPath: gifURL.path))
        #expect(stats.sampledFrames >= 6)
        #expect(stats.writtenFrames < stats.sampledFrames)
        #expect(stats.writtenFrames >= 3)

        guard let source = CGImageSourceCreateWithURL(gifURL as CFURL, nil) else {
            Issue.record("Expected readable GIF at \(gifURL.path)")
            return
        }
        #expect(CGImageSourceGetCount(source) == stats.writtenFrames)
        if let containerProps = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
           let gifProps = containerProps[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            let loopCount = gifProps[kCGImagePropertyGIFLoopCount] as? Int
            #expect(loopCount == 0)
        } else {
            Issue.record("Expected GIF container properties")
        }
    }

    @MainActor
    @Test func recordingOverlayPreRecordBarAndActiveHUDHandleGIFModeAndFallback() {
        guard let screen = NSScreen.screens.first else {
            Issue.record("No NSScreen available")
            return
        }
        let frame = screen.frame
        let barModel = PreRecordBarModel(
            qualityPreset: .socialBalanced,
            capturesSystemAudio: true,
            outputFormat: .gif,
            gifMaxDurationSeconds: 30
        )
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            screen: screen,
            displayID: CoordinateConverter.displayID(for: screen),
            primaryDisplayHeight: CoordinateConverter.primaryDisplayHeight(),
            mode: .region,
            barModel: barModel
        )

        var receivedFormat: RecordingOutputFormat?
        canvas.onStartRecording = { _, _, _, format in
            receivedFormat = format
        }

        panel.contentView = canvas
        panel.orderFrontRegardless()
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        canvas.applySelectionForTesting(CGRect(x: 160, y: 240, width: 460, height: 280))
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        guard let barView = canvas.barViewForTesting else {
            Issue.record("barHostingView should exist in GIF mode")
            return
        }
        let midY = barView.frame.midY
        for x in stride(from: barView.frame.minX + 16, through: barView.frame.maxX - 16, by: 28) {
            let hit = canvas.hitTest(CGPoint(x: x, y: midY))
            let hitsBar = (hit === barView) || (hit?.isDescendant(of: barView) ?? false)
            #expect(hitsBar)
        }
        canvas.triggerStartIfReady()
        #expect(receivedFormat == .gif)

        // Verify ActiveRecordingHUD transitions cleanly from preparing -> GIF countdown -> MP4 fallback
        let overlay = RecordingOverlayController()
        let rect = CGRect(x: screen.frame.midX - 180, y: screen.frame.midY - 120, width: 360, height: 240)
        overlay.presentActiveHUD(
            aroundAppKitRect: rect,
            onScreen: screen,
            label: "区域 GIF · 社交标准",
            isPreparing: true,
            requestedFormat: .gif,
            gifMaxDurationSeconds: 30,
            onStop: {},
            onCancel: {}
        )
        #expect(overlay.activeHUDModel.statusClockText == L10n.tr("recording.starting"))
        guard let hudPanel = overlay.activeHUDPanelForTesting else {
            Issue.record("Active HUD panel should exist")
            return
        }
        let stableSize = hudPanel.frame.size

        overlay.activeHUDModel.isPreparing = false
        overlay.activeHUDModel.elapsedSeconds = 5
        #expect(overlay.activeHUDModel.statusClockText == "00:05/30s")
        hudPanel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        #expect(hudPanel.frame.size == stableSize)

        overlay.activeHUDModel.elapsedSeconds = 31
        overlay.activeHUDModel.didFallBackToMP4 = true
        overlay.activeHUDModel.labelText = "已超30s · 改存MP4"
        #expect(overlay.activeHUDModel.statusClockText == "00:31")
        hudPanel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        #expect(hudPanel.frame.size == stableSize)

        overlay.dismissActiveHUD()
        #expect(overlay.activeHUDPanelForTesting == nil)
    }

    @Test func cursorRegionPlannerPartitionsBoundsAroundToolbar() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let toolbar = CGRect(x: 300, y: 120, width: 430, height: 40)
        let regions = CursorRegionPlanner.regions(bounds: bounds, toolbarFrame: toolbar)

        // Non-overlapping, covers bounds exactly, only the toolbar gets the arrow
        var area: CGFloat = 0
        for (i, a) in regions.enumerated() {
            area += a.rect.width * a.rect.height
            for b in regions[(i + 1)...] {
                let overlap = a.rect.intersection(b.rect)
                #expect(overlap.isNull || overlap.width * overlap.height == 0)
            }
        }
        #expect(area == bounds.width * bounds.height)
        #expect(regions.filter { $0.cursor == .arrow }.map(\.rect) == [toolbar])
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: 500, y: 140), in: regions) == .arrow)
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: 500, y: 400), in: regions) == .crosshair)
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: 100, y: 140), in: regions) == .crosshair)

        // No toolbar -> crosshair everywhere
        let plain = CursorRegionPlanner.regions(bounds: bounds, toolbarFrame: nil)
        #expect(plain.count == 1 && plain[0].cursor == .crosshair && plain[0].rect == bounds)
    }

    @MainActor
    @Test func overlayCanvasesShowArrowCursorOverVisibleToolbar() {
        // Screenshot overlay: crosshair before selection, arrow over toolbar after selection
        let frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        let capture = FrozenDisplayCapture(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            cgFrame: frame,
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: 1000, height: 700)
        )
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = FreezeOverlayCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            capture: capture,
            windows: [],
            mode: .region
        )
        panel.contentView = canvas
        panel.orderFrontRegardless()
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        #expect(canvas.plannedCursorRegions().allSatisfy { $0.cursor == .crosshair })

        canvas.applySelectionForTesting(CGRect(x: 180, y: 260, width: 520, height: 280))
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard let toolbar = canvas.toolbarViewForTesting else {
            Issue.record("toolbar should exist")
            return
        }
        let regions = canvas.plannedCursorRegions()
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: toolbar.frame.midX, y: toolbar.frame.midY), in: regions) == .arrow)
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: 440, y: 400), in: regions) == .crosshair)

        // Expanded two-row toolbar (tool selected) keeps arrow over the colour row
        canvas.toolbarModelForTesting.activeTool = .rectangle
        canvas.toolbarModelForTesting.onSelectTool?(.rectangle)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.layoutIfNeeded()
        let expanded = canvas.plannedCursorRegions()
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: toolbar.frame.minX + 30, y: toolbar.frame.minY + 10), in: expanded) == .arrow)

        canvas.resetSelection()
        #expect(canvas.plannedCursorRegions().allSatisfy { $0.cursor == .crosshair })

        // Recording overlay: arrow over pre-record bar once selection is committed
        guard let screen = NSScreen.screens.first else { return }
        let recPanel = KeyableOverlayPanel(contentRect: screen.frame)
        let recCanvas = RecordingSelectionCanvasView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            screen: screen,
            displayID: CoordinateConverter.displayID(for: screen),
            primaryDisplayHeight: CoordinateConverter.primaryDisplayHeight(),
            mode: .region,
            barModel: PreRecordBarModel(qualityPreset: .socialBalanced, capturesSystemAudio: true)
        )
        recPanel.contentView = recCanvas
        recPanel.orderFrontRegardless()
        defer {
            recPanel.orderOut(nil)
            recPanel.close()
        }
        #expect(recCanvas.plannedCursorRegions().allSatisfy { $0.cursor == .crosshair })
        recCanvas.applySelectionForTesting(CGRect(x: 160, y: 240, width: 460, height: 280))
        guard let bar = recCanvas.barViewForTesting else {
            Issue.record("bar should exist")
            return
        }
        let recRegions = recCanvas.plannedCursorRegions()
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: bar.frame.midX, y: bar.frame.midY), in: recRegions) == .arrow)
        #expect(CursorRegionPlanner.cursor(at: CGPoint(x: 390, y: 380), in: recRegions) == .crosshair)
    }

    @MainActor
    @Test func overlaysApplyCrosshairCursorImmediatelyOnPresent() async {
        // Region recording selection
        let rec = RecordingOverlayController()
        rec.presentSelection(
            mode: .region,
            defaultQuality: .socialBalanced,
            defaultSystemAudio: true,
            onStartRecording: { _, _, _, _ in },
            onCancel: {}
        )
        try? await Task.sleep(for: .milliseconds(350))
        let recCursor = NSCursor.current == NSCursor.crosshair
        #expect(recCursor, "Region recording overlay should show crosshair immediately")

        // Simulate a stale arrow left by the previously frontmost app: mouse-move / activation paths re-assert crosshair
        NSCursor.arrow.set()
        rec.handleGlobalMouseMovedForTesting(NSEvent.mouseLocation)
        #expect(NSCursor.current == NSCursor.crosshair)
        NSCursor.arrow.set()
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(NSCursor.current == NSCursor.crosshair)
        rec.dismissAll(restoreFocus: false)

        try? await Task.sleep(for: .milliseconds(200))

        // Region screenshot overlay for comparison
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.screens.first else { return }
        let did = CoordinateConverter.displayID(for: screen)
        let capture = FrozenDisplayCapture(
            displayID: did,
            screenFrame: screen.frame,
            cgFrame: CGDisplayBounds(did),
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: Int(screen.frame.width), height: Int(screen.frame.height))
        )
        let freeze = FreezeCaptureOverlayController()
        freeze.present(
            session: FrozenSession(displays: [did: capture], windows: [], primaryDisplayHeight: CoordinateConverter.primaryDisplayHeight()),
            mode: .region,
            onCompleteCopy: { _ in },
            onCompleteSave: { _ in },
            onCompletePin: { _, _ in },
            onStartScroll: { _ in },
            onCancel: {}
        )
        try? await Task.sleep(for: .milliseconds(350))
        let frzCursor = NSCursor.current == NSCursor.crosshair
        freeze.dismiss(restoreFocus: false)
        #expect(frzCursor, "Region screenshot overlay should show crosshair immediately")
    }

    @MainActor
    @Test func freezeOverlayPlacesToolbarOutsideTallSelectionsHidesDuringDrawingAndSupportsDragAndReset() {
        let frame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let capture = FrozenDisplayCapture(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            cgFrame: frame,
            scaleFactor: 1.0,
            image: Self.makeSyntheticImage(width: 1512, height: 982)
        )
        let panel = KeyableOverlayPanel(contentRect: frame)
        let canvas = FreezeOverlayCanvasView(
            frame: NSRect(origin: .zero, size: frame.size),
            capture: capture,
            windows: [],
            mode: .region
        )
        panel.contentView = canvas
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        defer {
            panel.orderOut(nil)
            panel.close()
        }

        func sendMouse(_ type: NSEvent.EventType, at viewPoint: CGPoint, clickCount: Int = 1) {
            let winPoint = canvas.convert(viewPoint, to: nil)
            let event = NSEvent.mouseEvent(
                with: type,
                location: winPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: 10,
                clickCount: clickCount,
                pressure: type == .leftMouseUp ? 0.0 : 1.0
            )!
            panel.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            panel.layoutIfNeeded()
        }

        // 1. Tall left-half selection (e.g. split window): toolbar docks outside on the right with zero overlap
        let leftHalf = CGRect(x: 0, y: 0, width: 756, height: 949)
        canvas.applySelectionForTesting(leftHalf)
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard let toolbar = canvas.toolbarViewForTesting else {
            Issue.record("toolbar should exist")
            return
        }
        #expect(canvas.toolbarPlanForTesting?.region == .rightOutside)
        #expect(!toolbar.frame.intersects(leftHalf), "Toolbar \(toolbar.frame) should stay outside \(leftHalf)")

        // Drawing inside selection while toolbar is completely outside keeps toolbar visible (no flicker)
        canvas.toolbarModelForTesting.activeTool = .rectangle
        canvas.toolbarModelForTesting.onSelectTool?(.rectangle)
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        panel.layoutIfNeeded()
        #expect(!toolbar.frame.intersects(leftHalf))
        sendMouse(.leftMouseDown, at: CGPoint(x: 200, y: 400))
        sendMouse(.leftMouseDragged, at: CGPoint(x: 340, y: 520))
        #expect(!canvas.isToolbarHiddenForDrawingForTesting)
        #expect(toolbar.alphaValue > 0.9)
        sendMouse(.leftMouseUp, at: CGPoint(x: 340, y: 520))
        #expect(canvas.annotationCanvasForTesting.document.items.count == 1)

        // 2. Full-screen maximized selection: toolbar falls back inside bottom, expands upward, and auto-hides while drawing
        let fullWindow = CGRect(x: 0, y: 0, width: 1512, height: 949)
        canvas.toolbarModelForTesting.activeTool = nil
        canvas.toolbarModelForTesting.onSelectTool?(nil)
        canvas.applySelectionForTesting(fullWindow)
        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        #expect(canvas.toolbarPlanForTesting?.region == .insideBottom)
        #expect(canvas.toolbarModelForTesting.expandsSubbarUpward)
        let compactMinY = toolbar.frame.minY

        // Selecting a tool expands subbar UPWARD so mainBar stays anchored at the exact same bottom edge
        canvas.toolbarModelForTesting.activeTool = .line
        canvas.toolbarModelForTesting.onSelectTool?(.line)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.layoutIfNeeded()
        #expect(abs(toolbar.frame.minY - compactMinY) < 1.0, "Main bar should stay fixed when subbar expands upward")
        #expect(toolbar.frame.height >= 66)

        // Starting a line drag inside fullWindow automatically hides the overlapping toolbar & passes hitTest through
        let toolbarMid = CGPoint(x: toolbar.frame.midX, y: toolbar.frame.midY)
        sendMouse(.leftMouseDown, at: CGPoint(x: 400, y: 400))
        sendMouse(.leftMouseDragged, at: toolbarMid)
        #expect(canvas.isToolbarHiddenForDrawingForTesting)
        #expect(toolbar.alphaValue < 0.05)
        let duringDrawHit = canvas.hitTest(toolbarMid)
        #expect(duringDrawHit === canvas.annotationCanvasForTesting || (duringDrawHit?.isDescendant(of: canvas.annotationCanvasForTesting) ?? false))
        sendMouse(.leftMouseUp, at: toolbarMid)
        #expect(!canvas.isToolbarHiddenForDrawingForTesting)
        #expect(toolbar.alphaValue > 0.95)
        #expect(canvas.annotationCanvasForTesting.document.items.count == 2)

        // 3. Dragging the leading grip handle repositions the toolbar freely and double-clicking resets it
        let beforeDragFrame = toolbar.frame
        // Main bar sits at the bottom when expandsSubbarUpward == true
        let handlePoint = CGPoint(x: beforeDragFrame.minX + 7 + 8, y: beforeDragFrame.minY + 19)
        let dragTarget = CGPoint(x: handlePoint.x - 320, y: handlePoint.y + 420)
        sendMouse(.leftMouseDown, at: handlePoint)
        sendMouse(.leftMouseDragged, at: dragTarget)
        sendMouse(.leftMouseUp, at: dragTarget)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.layoutIfNeeded()

        #expect(canvas.hasManualToolbarPositionForTesting)
        #expect(abs((toolbar.frame.minX - beforeDragFrame.minX) - (-320)) < 4.0)
        #expect(abs((toolbar.frame.minY - beforeDragFrame.minY) - 420) < 4.0)

        // Double-click grip handle at its new position to reset back to automatic placement
        let movedHandlePoint = CGPoint(x: toolbar.frame.minX + 7 + 8, y: toolbar.frame.minY + 19)
        sendMouse(.leftMouseDown, at: movedHandlePoint, clickCount: 2)
        sendMouse(.leftMouseUp, at: movedHandlePoint, clickCount: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.layoutIfNeeded()

        #expect(!canvas.hasManualToolbarPositionForTesting)
        #expect(abs(toolbar.frame.minX - beforeDragFrame.minX) < 4.0)
        #expect(abs(toolbar.frame.minY - beforeDragFrame.minY) < 4.0)
    }
}
