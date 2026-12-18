import CoreGraphics
import Testing
@testable import ScrCtl

struct ImageStitcherTests {
    /// Generates a synthetic tall UI document image with distinct per-row patterns and optional sticky bars,
    /// then slices viewport frames from it.
    private func renderSyntheticLongDocument(
        width: Int,
        totalContentHeight: Int,
        stickyHeaderHeight: Int = 0,
        stickyFooterHeight: Int = 0
    ) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: totalContentHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalContentHeight))

        // Draw unique horizontal content stripes every 12px from top (CG y = totalContentHeight - topY)
        var topY = 0
        var rowIndex = 0
        while topY < totalContentHeight {
            let stripeH = min(10, totalContentHeight - topY)
            let cgY = CGFloat(totalContentHeight - topY - stripeH)
            let r = CGFloat(((rowIndex * 53) % 190) + 40) / 255.0
            let g = CGFloat(((rowIndex * 97) % 190) + 40) / 255.0
            let b = CGFloat(((rowIndex * 139) % 190) + 40) / 255.0
            let stripeW = CGFloat(width - 40 - ((rowIndex * 37) % 120))
            let xOff = CGFloat(12 + ((rowIndex * 19) % 50))
            ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            ctx.fill(CGRect(x: xOff, y: cgY, width: max(40, stripeW), height: CGFloat(stripeH - 2)))
            topY += 12
            rowIndex += 1
        }
        return ctx.makeImage()!
    }

    private func captureViewport(
        from document: CGImage,
        scrollTopY: Int,
        viewportHeight: Int,
        stickyHeaderHeight: Int = 0,
        stickyFooterHeight: Int = 0
    ) -> CGImage {
        let width = document.width
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: viewportHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let movableH = viewportHeight - stickyHeaderHeight - stickyFooterHeight
        let bodyCrop = document.cropping(to: CGRect(
            x: 0,
            y: scrollTopY + stickyHeaderHeight,
            width: width,
            height: movableH
        ))!
        ctx.draw(bodyCrop, in: CGRect(x: 0, y: stickyFooterHeight, width: width, height: movableH))

        if stickyHeaderHeight > 0 {
            // Fixed textured top bar
            let headerY = viewportHeight - stickyHeaderHeight
            ctx.setFillColor(CGColor(srgbRed: 0.16, green: 0.15, blue: 0.14, alpha: 1))
            ctx.fill(CGRect(x: 0, y: headerY, width: width, height: stickyHeaderHeight))
            ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1))
            ctx.fill(CGRect(x: 16, y: headerY + 8, width: 120, height: max(4, stickyHeaderHeight - 16)))
        }

        if stickyFooterHeight > 0 {
            ctx.setFillColor(CGColor(srgbRed: 0.13, green: 0.13, blue: 0.12, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: stickyFooterHeight))
            ctx.setFillColor(CGColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1))
            ctx.fill(CGRect(x: width - 90, y: 6, width: 70, height: max(4, stickyFooterHeight - 12)))
        }

        return ctx.makeImage()!
    }

    @Test func stitchesPlainScrollingFramesAndSkipsDuplicates() {
        let doc = renderSyntheticLongDocument(width: 320, totalContentHeight: 900)
        let viewportH = 300
        let stitcher = ImageStitcher()

        let f0 = captureViewport(from: doc, scrollTopY: 0, viewportHeight: viewportH)
        let f0Dup = captureViewport(from: doc, scrollTopY: 0, viewportHeight: viewportH)
        let f1 = captureViewport(from: doc, scrollTopY: 90, viewportHeight: viewportH)
        let f2 = captureViewport(from: doc, scrollTopY: 180, viewportHeight: viewportH)
        let f3 = captureViewport(from: doc, scrollTopY: 270, viewportHeight: viewportH)

        #expect(stitcher.appendFrame(f0) == .initialized(totalHeight: 300))
        #expect(stitcher.appendFrame(f0Dup) == .skippedDuplicate)

        let o1 = stitcher.appendFrame(f1)
        let o2 = stitcher.appendFrame(f2)
        let o3 = stitcher.appendFrame(f3)

        if case .stitched = o1 {} else { Issue.record("Expected frame 1 stitched, got \(o1)") }
        if case .stitched = o2 {} else { Issue.record("Expected frame 2 stitched, got \(o2)") }
        if case .stitched = o3 {} else { Issue.record("Expected frame 3 stitched, got \(o3)") }

        let finalImage = stitcher.buildFinalImage()
        #expect(finalImage != nil)
        let finalH = finalImage?.height ?? 0
        // Expected total height = 300 + 270 = 570 (allow ±3px quantization tolerance from downscaled luma)
        #expect(abs(finalH - 570) <= 3)
    }

    @Test func stitchesWithStickyHeaderAndFooter() {
        let doc = renderSyntheticLongDocument(width: 320, totalContentHeight: 900)
        let viewportH = 340
        let headerH = 40
        let footerH = 30
        let stitcher = ImageStitcher()

        let f0 = captureViewport(from: doc, scrollTopY: 0, viewportHeight: viewportH, stickyHeaderHeight: headerH, stickyFooterHeight: footerH)
        let f1 = captureViewport(from: doc, scrollTopY: 80, viewportHeight: viewportH, stickyHeaderHeight: headerH, stickyFooterHeight: footerH)
        let f2 = captureViewport(from: doc, scrollTopY: 160, viewportHeight: viewportH, stickyHeaderHeight: headerH, stickyFooterHeight: footerH)

        #expect(stitcher.appendFrame(f0) == .initialized(totalHeight: viewportH))
        let o1 = stitcher.appendFrame(f1)
        let o2 = stitcher.appendFrame(f2)

        if case .stitched = o1 {} else { Issue.record("Expected sticky frame 1 stitched, got \(o1)") }
        if case .stitched = o2 {} else { Issue.record("Expected sticky frame 2 stitched, got \(o2)") }

        let finalH = stitcher.buildFinalImage()?.height ?? 0
        // Expected height: 340 + 160 = 500 (±4px tolerance)
        #expect(abs(finalH - 500) <= 4)
    }

    @Test func stitchesWithStaticLeftSidebarAndScrollingRightPane() {
        let doc = renderSyntheticLongDocument(width: 400, totalContentHeight: 1000)
        let viewportH = 340
        let sidebarW = 120 // Fixed 30% left sidebar that does not scroll
        let cs = CGColorSpaceCreateDeviceRGB()

        func captureWithSidebar(scrollTopY: Int) -> CGImage {
            let ctx = CGContext(
                data: nil,
                width: 400,
                height: viewportH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let fullCrop = doc.cropping(to: CGRect(x: 0, y: scrollTopY, width: 400, height: viewportH))!
            ctx.draw(fullCrop, in: CGRect(x: 0, y: 0, width: 400, height: viewportH))

            // Paint a fixed high-contrast sidebar on the left 30%
            ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: sidebarW, height: viewportH))
            for item in 0..<6 {
                let itemY = CGFloat(viewportH - 36 - item * 48)
                ctx.setFillColor(CGColor(srgbRed: 0.78, green: 0.76, blue: 0.72, alpha: 1))
                ctx.fill(CGRect(x: 16, y: itemY, width: 84, height: 14))
            }
            return ctx.makeImage()!
        }

        let stitcher = ImageStitcher()
        let f0 = captureWithSidebar(scrollTopY: 0)
        let f1 = captureWithSidebar(scrollTopY: 75)
        let f2 = captureWithSidebar(scrollTopY: 150)
        let f3 = captureWithSidebar(scrollTopY: 225)

        #expect(stitcher.appendFrame(f0) == .initialized(totalHeight: viewportH))
        let o1 = stitcher.appendFrame(f1)
        let o2 = stitcher.appendFrame(f2)
        let o3 = stitcher.appendFrame(f3)

        if case .stitched = o1 {} else { Issue.record("Expected sidebar frame 1 stitched, got \(o1)") }
        if case .stitched = o2 {} else { Issue.record("Expected sidebar frame 2 stitched, got \(o2)") }
        if case .stitched = o3 {} else { Issue.record("Expected sidebar frame 3 stitched, got \(o3)") }

        let finalH = stitcher.buildFinalImage()?.height ?? 0
        #expect(abs(finalH - (viewportH + 225)) <= 3)
    }

    @Test func stitchesSparseDarkTextRowsAndBuildsFastPreviewThumbnail() {
        let width = 480
        let totalH = 1200
        let viewportH = 360
        let cs = CGColorSpaceCreateDeviceRGB()

        let ctx = CGContext(
            data: nil,
            width: width,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Dark terminal / IDE canvas with sparse 2px text-like horizontal lines every 22px
        ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.075, blue: 0.07, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalH))

        var topY = 10
        var lineIdx = 0
        while topY < totalH - 12 {
            let cgY = CGFloat(totalH - topY - 4)
            let lineWidth = CGFloat(90 + ((lineIdx * 47) % 210))
            let indent = CGFloat(24 + ((lineIdx % 4) * 18))
            let bright: CGFloat = (lineIdx % 5 == 0) ? 0.92 : 0.72
            ctx.setFillColor(CGColor(srgbRed: bright, green: bright * 0.96, blue: bright * 0.90, alpha: 1))
            ctx.fill(CGRect(x: indent, y: cgY, width: lineWidth, height: 3))
            topY += 22
            lineIdx += 1
        }
        let doc = ctx.makeImage()!

        let stitcher = ImageStitcher()
        let f0 = doc.cropping(to: CGRect(x: 0, y: 0, width: width, height: viewportH))!
        let f1 = doc.cropping(to: CGRect(x: 0, y: 80, width: width, height: viewportH))!
        let f2 = doc.cropping(to: CGRect(x: 0, y: 160, width: width, height: viewportH))!
        let f3 = doc.cropping(to: CGRect(x: 0, y: 240, width: width, height: viewportH))!
        let f4 = doc.cropping(to: CGRect(x: 0, y: 320, width: width, height: viewportH))!

        #expect(stitcher.appendFrame(f0) == .initialized(totalHeight: viewportH))
        for (idx, frame) in [f1, f2, f3, f4].enumerated() {
            let outcome = stitcher.appendFrame(frame)
            if case .stitched = outcome {} else {
                Issue.record("Expected sparse text frame \(idx + 1) stitched, got \(outcome)")
            }
        }

        let finalImg = stitcher.buildFinalImage()
        #expect(finalImg != nil)
        #expect(abs((finalImg?.height ?? 0) - (viewportH + 320)) <= 4)

        let thumb = stitcher.buildPreviewThumbnail(maxWidth: 220)
        #expect(thumb != nil)
        #expect((thumb?.width ?? 0) <= 220)
        #expect((thumb?.height ?? 0) > Int(Double(viewportH) * (220.0 / Double(width))))
    }
}
