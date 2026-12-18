import CoreGraphics
import Testing
@testable import ScrCtl

struct AnnotationModelsTests {
    @Test func undoAndRedoStateTransitions() {
        var doc = AnnotationDocument()
        #expect(!doc.canUndo)
        #expect(!doc.canRedo)

        let style = AnnotationStyle()
        let item1 = AnnotationItem.rect(CGRect(x: 10, y: 10, width: 50, height: 40), style)
        let item2 = AnnotationItem.line(CGPoint(x: 5, y: 5), CGPoint(x: 80, y: 80), style)

        doc.push(item1)
        doc.push(item2)
        #expect(doc.items.count == 2)
        #expect(doc.canUndo)
        #expect(!doc.canRedo)

        _ = doc.undo()
        #expect(doc.items == [item1])
        #expect(doc.canRedo)

        _ = doc.redo()
        #expect(doc.items == [item1, item2])
        #expect(!doc.canRedo)

        _ = doc.undo()
        doc.push(AnnotationItem.ellipse(CGRect(x: 0, y: 0, width: 20, height: 20), style))
        #expect(!doc.canRedo)
    }

    @MainActor
    @Test func exportAnnotatedImageDrawsAllToolsAndModifiesPixels() {
        let width = 200
        let height = 200
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to create base bitmap")
            return
        }
        // Solid dark background with a bright stripe so mosaic can pixelate something
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(srgbRed: 0.9, green: 0.9, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 130, y: 20, width: 40, height: 40))

        guard let baseImage = ctx.makeImage() else {
            Issue.record("Failed to make base CGImage")
            return
        }

        var doc = AnnotationDocument()
        let redStyle = AnnotationStyle(color: AnnotationColor.palette[0], strokeWidth: 4, fontSize: 18)
        doc.push(.rect(CGRect(x: 10, y: 10, width: 40, height: 30), redStyle))
        doc.push(.ellipse(CGRect(x: 10, y: 50, width: 30, height: 25), redStyle))
        doc.push(.line(CGPoint(x: 5, y: 80), CGPoint(x: 80, y: 80), redStyle))
        doc.push(.arrow(CGPoint(x: 10, y: 10), CGPoint(x: 80, y: 60), redStyle))
        doc.push(.freehand([CGPoint(x: 10, y: 90), CGPoint(x: 30, y: 95), CGPoint(x: 60, y: 90)], redStyle))
        doc.push(.mosaic([CGPoint(x: 70, y: 15), CGPoint(x: 85, y: 25)], brushSize: 14))
        doc.push(.text(origin: CGPoint(x: 10, y: 15), content: "BUG", style: redStyle))

        // Export at 2x Retina ratio (logical 100x100 -> pixel 200x200)
        let exported = AnnotationRenderer.exportAnnotatedImage(
            baseImage: baseImage,
            document: doc,
            logicalSize: CGSize(width: 100, height: 100)
        )
        #expect(exported != nil)
        #expect(exported?.width == 200)
        #expect(exported?.height == 200)

        // Verify red pixel exists along the drawn rectangle top edge (logical y=10 -> pixel y=20 from top)
        if let exported, let data = exported.dataProvider?.data, let ptr = CFDataGetBytePtr(data) {
            let bpr = exported.bytesPerRow
            let pxY = 20
            let pxX = 40 // logical x=20
            let offset = pxY * bpr + pxX * 4
            let r = ptr[offset]
            let g = ptr[offset + 1]
            #expect(r > 180)
            #expect(g < 120)
        } else {
            Issue.record("Failed to read exported pixel bytes")
        }
    }
}
