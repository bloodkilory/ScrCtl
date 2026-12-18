import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ScrCtl

struct ImageFileAndEditorTests {
    // MARK: - Helpers

    private func makeSolidImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1.0) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: a))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    /// Creates a 4-quadrant image in visual (top-left origin) layout:
    /// Top-Left = Red, Top-Right = Green, Bottom-Left = Blue, Bottom-Right = Yellow.
    private func makeQuadrantImage(width: Int, height: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let halfW = CGFloat(width) / 2.0
        let halfH = CGFloat(height) / 2.0
        // Remember CGContext origin is bottom-left!
        // Bottom-Left (Blue)
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.15, blue: 0.95, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))
        // Bottom-Right (Yellow)
        ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.90, blue: 0.05, alpha: 1))
        ctx.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))
        // Top-Left (Red)
        ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.10, blue: 0.10, alpha: 1))
        ctx.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))
        // Top-Right (Green)
        ctx.setFillColor(CGColor(srgbRed: 0.10, green: 0.90, blue: 0.15, alpha: 1))
        ctx.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))
        return ctx.makeImage()!
    }

    /// Samples RGBA bytes (0...255) at top-left origin pixel coordinates `(x, y)`.
    private func sampleTopLeftRGBA(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixel: [UInt8] = [0, 0, 0, 0]
        let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Shift image so top-left pixel (x, y) lands on our 1x1 target at (0, 0)
        let cgY = image.height - 1 - y
        ctx.draw(image, in: CGRect(x: -x, y: -cgY, width: image.width, height: image.height))
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScrCtlTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. Image Formats & Atomic Overwrite

    @Test func writeAndLoadCommonWritableFormatsAndCheckEligibility() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let rectSample = makeSolidImage(width: 64, height: 48, r: 0.2, g: 0.7, b: 0.4, a: 0.85)
        let squareSample = makeSolidImage(width: 64, height: 64, r: 0.2, g: 0.7, b: 0.4, a: 0.85)
        let formats: [ImageOutputFormat] = [.png, .jpeg, .heic, .tiff, .bmp, .avif, .gif, .ico]

        for format in formats where format.isSystemWritable {
            let sample = (format == .ico) ? squareSample : rectSample
            let fileURL = dir.appendingPathComponent("sample.\(format.fileExtension)")
            try FileSaveService.writeImage(sample, to: fileURL, format: format, atomically: true)

            #expect(ImageFileService.isSupportedImageURL(fileURL))
            let loaded = try ImageFileService.loadImage(from: fileURL)
            #expect(loaded.image.width == sample.width)
            #expect(loaded.image.height == sample.height)
            #expect(!loaded.isAnimated)
            #expect(
                loaded.overwriteEligibility(forPixelSize: CGSize(width: sample.width, height: sample.height))
                    == .allowed(format)
            )
        }
    }

    @Test func atomicOverwriteReplacesContentWithoutLeavingTempFiles() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("overwrite.png")
        let red = makeSolidImage(width: 32, height: 32, r: 0.95, g: 0.1, b: 0.1)
        let blue = makeSolidImage(width: 32, height: 32, r: 0.1, g: 0.2, b: 0.95)

        try FileSaveService.writeImage(red, to: url, format: .png, atomically: true)
        let first = try ImageFileService.loadImage(from: url)
        let firstPx = sampleTopLeftRGBA(first.image, x: 10, y: 10)
        #expect(firstPx.r > 200 && firstPx.b < 60)

        try FileSaveService.writeImage(blue, to: url, format: .png, atomically: true)
        let second = try ImageFileService.loadImage(from: url)
        let secondPx = sampleTopLeftRGBA(second.image, x: 10, y: 10)
        #expect(secondPx.b > 200 && secondPx.r < 60)

        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(entries == ["overwrite.png"])
    }

    @Test func animatedGifWebPAndOversizedIcoRequireSaveAs() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Build a 2-frame animated GIF
        let gifURL = dir.appendingPathComponent("anim.gif")
        let frame1 = makeSolidImage(width: 32, height: 32, r: 1, g: 0, b: 0)
        let frame2 = makeSolidImage(width: 32, height: 32, r: 0, g: 0, b: 1)
        let dest = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, 2, nil)!
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
        CGImageDestinationAddImage(dest, frame1, frameProps)
        CGImageDestinationAddImage(dest, frame2, frameProps)
        #expect(CGImageDestinationFinalize(dest))

        let loadedGif = try ImageFileService.loadImage(from: gifURL)
        #expect(loadedGif.isAnimated)
        #expect(loadedGif.frameCount == 2)
        if case let .requiresSaveAs(_, suggested) = loadedGif.overwriteEligibility(forPixelSize: CGSize(width: 32, height: 32)) {
            #expect(suggested == .png)
        } else {
            Issue.record("Animated GIF must not allow destructive single-frame overwrite")
        }

        // WebP synthetic metadata check
        let webpLoaded = LoadedImageFile(
            url: dir.appendingPathComponent("photo.webp"),
            image: frame1,
            sourceUTType: .webP,
            frameCount: 1
        )
        if case let .requiresSaveAs(_, suggested) = webpLoaded.overwriteEligibility(forPixelSize: CGSize(width: 32, height: 32)) {
            #expect(suggested == .png)
        } else {
            Issue.record("WebP should require Save As on macOS ImageIO")
        }

        // Oversized or non-square ICO check
        let icoLoaded = LoadedImageFile(
            url: dir.appendingPathComponent("large.ico"),
            image: frame1,
            sourceUTType: .ico,
            frameCount: 1
        )
        if case .requiresSaveAs = icoLoaded.overwriteEligibility(forPixelSize: CGSize(width: 512, height: 512)) {
            // expected
        } else {
            Issue.record("ICO > 256px must require Save As")
        }
        if case .requiresSaveAs = icoLoaded.overwriteEligibility(forPixelSize: CGSize(width: 64, height: 48)) {
            // expected
        } else {
            Issue.record("Non-square ICO must require Save As")
        }
    }

    @Test func exifOrientationIsNormalizedToUprightOnLoad() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Raw landscape 40x20 image with Red at visual top-left; tag with EXIF Orientation 6 (90° CW display).
        let raw = makeQuadrantImage(width: 40, height: 20)
        let jpgURL = dir.appendingPathComponent("rotated_exif.jpg")
        let dest = CGImageDestinationCreateWithURL(jpgURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue, // 6
            kCGImageDestinationLossyCompressionQuality: 1.0,
        ]
        CGImageDestinationAddImage(dest, raw, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))

        let loaded = try ImageFileService.loadImage(from: jpgURL)
        // After normalizing EXIF .right (90° CW), 40x20 becomes portrait 20x40
        #expect(loaded.image.width == 20)
        #expect(loaded.image.height == 40)

        // Original Top-Left (Red) rotated 90° CW should now sit at Top-Right (x=16, y=4)
        let tr = sampleTopLeftRGBA(loaded.image, x: 16, y: 4)
        #expect(tr.r > 180 && tr.g < 80 && tr.b < 80)
    }

    // MARK: - 2. Rotation & Crop Accuracy

    @Test func rotate90ClockwiseAndCounterClockwisePreserveCornersAndRoundTrip() {
        let src = makeQuadrantImage(width: 40, height: 20)

        guard let cw = ImageTransformService.rotate90(src, direction: .clockwise90) else {
            Issue.record("CW rotation failed")
            return
        }
        #expect(cw.width == 20)
        #expect(cw.height == 40)

        // Visual CW 90° mapping:
        // old TL(Red) -> new TR, old TR(Green) -> new BR, old BL(Blue) -> new TL, old BR(Yellow) -> new BL
        let newTL = sampleTopLeftRGBA(cw, x: 4, y: 4)
        let newTR = sampleTopLeftRGBA(cw, x: 15, y: 4)
        let newBL = sampleTopLeftRGBA(cw, x: 4, y: 35)
        let newBR = sampleTopLeftRGBA(cw, x: 15, y: 35)

        #expect(newTL.b > 200 && newTL.r < 60)       // Blue
        #expect(newTR.r > 200 && newTR.g < 60)       // Red
        #expect(newBL.r > 200 && newBL.g > 180 && newBL.b < 60) // Yellow
        #expect(newBR.g > 200 && newBR.r < 60)       // Green

        // Rotating back CCW restores original 40x20 layout
        guard let back = ImageTransformService.rotate90(cw, direction: .counterClockwise90) else {
            Issue.record("CCW rotation failed")
            return
        }
        #expect(back.width == 40)
        #expect(back.height == 20)
        let origTL = sampleTopLeftRGBA(back, x: 5, y: 4)
        #expect(origTL.r > 200 && origTL.g < 60 && origTL.b < 60)

        // 4x CW rotation round-trip
        var current = src
        for _ in 0..<4 {
            current = ImageTransformService.rotate90(current, direction: .clockwise90)!
        }
        #expect(current.width == 40 && current.height == 20)
        let roundTripBR = sampleTopLeftRGBA(current, x: 35, y: 15)
        #expect(roundTripBR.r > 200 && roundTripBR.g > 180 && roundTripBR.b < 60)
    }

    @Test func cropExtractsExactTopLeftRegionAndRejectsTinyRects() {
        let src = makeQuadrantImage(width: 40, height: 20)

        // Top-right green quadrant is x: 20...40, y: 0...10
        guard let greenCrop = ImageTransformService.crop(src, toTopLeftPixelRect: CGRect(x: 20, y: 0, width: 20, height: 10)) else {
            Issue.record("Crop failed")
            return
        }
        #expect(greenCrop.width == 20)
        #expect(greenCrop.height == 10)
        let px = sampleTopLeftRGBA(greenCrop, x: 10, y: 5)
        #expect(px.g > 200 && px.r < 60 && px.b < 60)

        // Too-small crop should be rejected
        #expect(ImageTransformService.crop(src, toTopLeftPixelRect: CGRect(x: 0, y: 0, width: 4, height: 4)) == nil)
    }

    // MARK: - 3. Unified Undo/Redo History

    @Test func unifiedEditorHistoryUndoesAndRedoesAcrossAnnotationsAndRasterTransforms() {
        let initial = makeQuadrantImage(width: 40, height: 20)
        var history = ImageEditorHistory(baseImage: initial, referenceSize: CGSize(width: 40, height: 20))

        #expect(!history.canUndo)
        #expect(!history.canRedo)
        #expect(!history.isDirty)

        // Push 2 vector annotations
        var doc = history.currentDocument
        let style = AnnotationStyle()
        doc.push(.rect(CGRect(x: 2, y: 2, width: 10, height: 8), style))
        history.recordAnnotationDocumentChange(doc)
        doc.push(.line(CGPoint(x: 1, y: 1), CGPoint(x: 20, y: 10), style))
        history.recordAnnotationDocumentChange(doc)

        #expect(history.currentDocument.items.count == 2)
        #expect(history.isDirty)
        #expect(history.canUndo)

        // Rotate 90° CW
        let rotated = ImageTransformService.rotate90(initial, direction: .clockwise90)!
        history.applyRasterTransform(newBaseImage: rotated, newReferenceSize: CGSize(width: 20, height: 40))
        #expect(history.currentBaseImage.width == 20)
        #expect(history.currentDocument.items.isEmpty)

        // Add 1 annotation after rotation
        var postDoc = history.currentDocument
        postDoc.push(.ellipse(CGRect(x: 2, y: 2, width: 8, height: 8), style))
        history.recordAnnotationDocumentChange(postDoc)
        #expect(history.currentDocument.items.count == 1)

        // Crop after rotation
        let cropped = ImageTransformService.crop(rotated, toTopLeftPixelRect: CGRect(x: 0, y: 0, width: 16, height: 16))!
        history.applyRasterTransform(newBaseImage: cropped, newReferenceSize: CGSize(width: 16, height: 16))
        #expect(history.currentBaseImage.width == 16 && history.currentBaseImage.height == 16)

        // Undo 1: restores rotated image + post-rotation annotation
        let changed1 = history.undo()
        #expect(changed1 == true)
        #expect(history.currentBaseImage.width == 20 && history.currentBaseImage.height == 40)
        #expect(history.currentDocument.items.count == 1)

        // Undo 2: removes post-rotation annotation
        let changed2 = history.undo()
        #expect(changed2 == false)
        #expect(history.currentDocument.items.isEmpty)

        // Undo 3: restores original image + 2 pre-rotation annotations
        let changed3 = history.undo()
        #expect(changed3 == true)
        #expect(history.currentBaseImage.width == 40 && history.currentBaseImage.height == 20)
        #expect(history.currentDocument.items.count == 2)

        // Undo 4 & 5: back to clean initial state
        _ = history.undo()
        _ = history.undo()
        #expect(!history.canUndo)
        #expect(!history.isDirty)

        // Redo all the way back to cropped image
        _ = history.redo() // ann 1
        _ = history.redo() // ann 2
        #expect(history.redo() == true)  // rotate
        #expect(history.redo() == false) // post ann
        #expect(history.redo() == true)  // crop
        #expect(history.currentBaseImage.width == 16 && history.currentBaseImage.height == 16)
        #expect(!history.canRedo)

        history.markSaved()
        #expect(!history.isDirty)
        _ = history.undo()
        #expect(history.isDirty)
    }

    // MARK: - 4. Transparent Inline Text Input & Zoom Independence

    @MainActor
    @Test func inlineTextInputHasNoDarkBackdropOrBorderAndMapsZoomedCoordinates() {
        let canvas = AnnotationCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 400), showsBaseImage: false)
        canvas.referenceSize = CGSize(width: 400, height: 200) // 200% zoom
        canvas.activeTool = .text

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas

        // Simulate click at view point (200, 100) in flipped view -> window y is 400 - 100 = 300
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 200, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        )!
        canvas.mouseDown(with: click)

        guard let scroll = canvas.activeTextScrollViewForTesting,
              let tv = canvas.activeTextViewForTesting else {
            Issue.record("Inline text editor should have opened")
            return
        }

        // Verify zero black backdrop and zero border
        #expect(scroll.drawsBackground == false)
        #expect(scroll.backgroundColor == .clear)
        #expect(scroll.contentView.drawsBackground == false)
        #expect((scroll.layer?.borderWidth ?? 0) == 0)
        #expect(tv.drawsBackground == false)
        #expect(tv.backgroundColor == .clear)

        // Commit text and verify zoom-independent logical coordinates (view 200,100 @ 2x -> logical 100,50)
        tv.string = "Hello"
        canvas.commitActiveTextIfNeeded()

        #expect(canvas.document.items.count == 1)
        if case let .text(origin, content, _) = canvas.document.items.first {
            #expect(content == "Hello")
            #expect(abs(origin.x - 100) < 1.0)
            #expect(abs(origin.y - 50) < 1.0)
        } else {
            Issue.record("Expected committed text annotation")
        }
    }

    // MARK: - 5. Multi-Window Editor Deduplication

    @MainActor
    @Test func editorControllerDeduplicatesSameFileAndSupportsMultipleWindows() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url1 = dir.appendingPathComponent("one.png")
        let url2 = dir.appendingPathComponent("two.png")
        try FileSaveService.writeImage(makeSolidImage(width: 80, height: 60, r: 0.8, g: 0.2, b: 0.2), to: url1, format: .png)
        try FileSaveService.writeImage(makeSolidImage(width: 90, height: 70, r: 0.2, g: 0.5, b: 0.9), to: url2, format: .png)

        let file1 = try ImageFileService.loadImage(from: url1)
        let file2 = try ImageFileService.loadImage(from: url2)

        let controller = ScreenshotEditorWindowController()
        defer { controller.dismiss() }

        controller.openFile(file1, onCompleteCopy: { _ in }, onCompletePin: { _, _ in })
        #expect(controller.openWindowCount == 1)

        // Opening the exact same file focuses existing window instead of duplicating
        controller.openFile(file1, onCompleteCopy: { _ in }, onCompletePin: { _, _ in })
        #expect(controller.openWindowCount == 1)

        // Opening a second file opens a second independent window
        controller.openFile(file2, onCompleteCopy: { _ in }, onCompletePin: { _, _ in })
        #expect(controller.openWindowCount == 2)

        controller.dismiss()
        #expect(controller.openWindowCount == 0)
    }
}
