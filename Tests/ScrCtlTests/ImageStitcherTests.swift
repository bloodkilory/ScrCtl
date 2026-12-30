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

    /// Builds a realistic paginated document canvas (matching WeChat `.docx` / PDF / Word previews):
    /// dark gray left/right margins, white paper pages, generous blank top/bottom page margins,
    /// a dark horizontal page break between Page 1 and Page 2, and sparse signature lines on Page 2.
    private func renderPaginatedDocumentCanvas(
        width: Int,
        includeDarkSidebars: Bool,
        page1BodyLines: Int = 18,
        page2Lines: Int = 2,
        scale: Int = 1
    ) -> (canvas: CGImage, page2MarkerY: Int) {
        let s = max(1, scale)
        let w = width
        let marginX = includeDarkSidebars ? Int(Double(w) * 0.14) : 0
        let paperW = w - marginX * 2

        let topMargin = 110 * s
        let linePitch = 28 * s
        let page1TextH = page1BodyLines * linePitch
        let page1BottomBlank = 160 * s
        let pageBreakH = 18 * s
        let page2TopBlank = 110 * s
        let page2TextH = page2Lines * 44 * s
        let page2BottomBlank = 260 * s

        let totalH = topMargin + page1TextH + page1BottomBlank + pageBreakH + page2TopBlank + page2TextH + page2BottomBlank
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: w,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Dark outer viewer backdrop
        ctx.setFillColor(CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: totalH))

        func fillTopDownRect(x: Int, topY: Int, width rw: Int, height rh: Int, r: CGFloat, g: CGFloat, b: CGFloat) {
            ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            ctx.fill(CGRect(x: x, y: totalH - topY - rh, width: rw, height: rh))
        }

        // Page 1 white sheet
        let page1H = topMargin + page1TextH + page1BottomBlank
        fillTopDownRect(x: marginX, topY: 0, width: paperW, height: page1H, r: 1, g: 1, b: 1)

        // Page 1 text paragraphs
        let textInset = marginX + max(24 * s, paperW / 12)
        let textMaxW = max(60, paperW - max(48 * s, paperW / 6))
        for i in 0..<page1BodyLines {
            let lineTop = topMargin + i * linePitch
            let lineW = max(40, textMaxW - ((i * 53 * s) % max(20, textMaxW / 3)))
            fillTopDownRect(x: textInset, topY: lineTop, width: lineW, height: 11 * s, r: 0.12, g: 0.12, b: 0.13)
            // Secondary distinct word blocks so every line is visually distinct
            fillTopDownRect(
                x: textInset + ((i * 37 * s) % max(16, textMaxW / 2)),
                topY: lineTop + 4 * s,
                width: 18 * s,
                height: 6 * s,
                r: 0.85, g: 0.85, b: 0.86
            )
        }

        // Page 2 white sheet below dark horizontal page break
        let page2StartTop = page1H + pageBreakH
        let page2H = totalH - page2StartTop
        fillTopDownRect(x: marginX, topY: page2StartTop, width: paperW, height: page2H, r: 1, g: 1, b: 1)

        // Sparse signature lines on Page 2 (e.g. "班级：___ 幼儿：___ 家长：___" & date)
        let page2FirstLineTop = page2StartTop + page2TopBlank
        for j in 0..<page2Lines {
            let lineTop = page2FirstLineTop + j * 44 * s
            let xOff = (j == 0) ? textInset : (textInset + textMaxW / 2)
            let lw = (j == 0) ? (textMaxW * 3 / 4) : (textMaxW / 3)
            fillTopDownRect(x: xOff, topY: lineTop, width: lw, height: 12 * s, r: 0.10, g: 0.10, b: 0.11)
        }

        return (ctx.makeImage()!, page2FirstLineTop + 6 * s)
    }

    private func capturePaginatedViewport(
        from canvas: CGImage,
        scrollTopY: Int,
        viewportHeight: Int,
        headerH: Int,
        footerH: Int,
        footerPageLabelIsTwo: Bool
    ) -> CGImage {
        let w = canvas.width
        let movableH = viewportHeight - headerH - footerH
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: w,
            height: viewportHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let body = canvas.cropping(to: CGRect(x: 0, y: scrollTopY, width: w, height: movableH))!
        ctx.draw(body, in: CGRect(x: 0, y: footerH, width: w, height: movableH))

        if headerH > 0 {
            // Dark title bar with traffic lights on far left (outside scrolling paper active columns)
            let headerY = viewportHeight - headerH
            ctx.setFillColor(CGColor(srgbRed: 0.06, green: 0.06, blue: 0.06, alpha: 1))
            ctx.fill(CGRect(x: 0, y: headerY, width: w, height: headerH))
            let dotR = max(4, headerH / 6)
            ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.35, blue: 0.32, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 16, y: headerY + headerH / 2 - dotR, width: dotR * 2, height: dotR * 2))
            ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.74, blue: 0.24, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 16 + dotR * 3, y: headerY + headerH / 2 - dotR, width: dotR * 2, height: dotR * 2))
        }

        if footerH > 0 {
            // Dark status bar with left page indicator ("1 / 2" -> "2 / 2") and right zoom control
            ctx.setFillColor(CGColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: footerH))
            let barColor: CGFloat = footerPageLabelIsTwo ? 0.88 : 0.62
            ctx.setFillColor(CGColor(srgbRed: barColor, green: barColor, blue: barColor, alpha: 1))
            ctx.fill(CGRect(x: 20, y: footerH / 3, width: footerPageLabelIsTwo ? 28 : 18, height: max(4, footerH / 3)))
            ctx.fill(CGRect(x: w - 90, y: footerH / 3, width: 64, height: max(4, footerH / 3)))
        }

        return ctx.makeImage()!
    }

    private func hasDarkPixelsInRowBand(_ image: CGImage, topY: Int, height bandH: Int) -> Bool {
        let clampedY = min(max(0, topY), max(0, image.height - 1))
        let clampedH = min(max(1, bandH), image.height - clampedY)
        guard let sub = image.cropping(to: CGRect(
            x: Int(Double(image.width) * 0.20),
            y: clampedY,
            width: max(8, Int(Double(image.width) * 0.60)),
            height: clampedH
        )) else {
            return false
        }
        var bytes = [UInt8](repeating: 255, count: sub.width * sub.height)
        bytes.withUnsafeMutableBytes { raw in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: sub.width,
                      height: sub.height,
                      bitsPerComponent: 8,
                      bytesPerRow: sub.width,
                      space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return }
            ctx.draw(sub, in: CGRect(x: 0, y: 0, width: sub.width, height: sub.height))
        }
        return bytes.contains { $0 < 90 }
    }

    @Test func stitchesPaginatedRetinaDocumentAcrossBlankMarginsAndPageBreak() {
        // Exercises 2x Retina height > 1400 (verticalStride == 2), dark sidebars, sticky header/footer
        // with page counter flip, large pure-white bottom/top margins, dark page gap, and sparse Page 2.
        let (canvas, page2MarkerY) = renderPaginatedDocumentCanvas(
            width: 1120,
            includeDarkSidebars: true,
            page1BodyLines: 18,
            page2Lines: 2,
            scale: 2
        )
        let viewportH = 1520
        let headerH = 68
        let footerH = 68
        let movableH = viewportH - headerH - footerH
        let maxScroll = canvas.height - movableH

        for step in [80, 180, 420] {
            let stitcher = ImageStitcher()
            var y = 0
            while true {
                let frame = capturePaginatedViewport(
                    from: canvas,
                    scrollTopY: y,
                    viewportHeight: viewportH,
                    headerH: headerH,
                    footerH: footerH,
                    footerPageLabelIsTwo: y > maxScroll / 2
                )
                let outcome = stitcher.appendFrame(frame)
                if y == 0 {
                    #expect(outcome == .initialized(totalHeight: viewportH))
                } else {
                    if case .stitched = outcome {} else {
                        Issue.record("Retina paginated step=\(step) at y=\(y) failed with \(outcome)")
                    }
                }
                if y >= maxScroll { break }
                y = min(maxScroll, y + step)
            }

            let finalImg = stitcher.buildFinalImage()
            #expect(finalImg != nil)
            let expectedH = viewportH + maxScroll
            let actualH = finalImg?.height ?? 0
            #expect(abs(actualH - expectedH) <= 12, "step=\(step) actualH=\(actualH) expectedH=\(expectedH)")

            // Confirm Page 2 text actually made it into the final stitched image at its expected position
            if let finalImg {
                let expectedMarkerInFinal = headerH + page2MarkerY
                #expect(
                    hasDarkPixelsInRowBand(finalImg, topY: expectedMarkerInFinal - 16, height: 40),
                    "Page 2 content missing in Retina stitched image for step=\(step)"
                )
            }
        }
    }

    @Test func stitchesBorderlessWhitePaperDocumentWithoutFalseStickyMargins() {
        // Pure white paper crop (no title/footer chrome, no dark sidebars) with huge white top/bottom margins
        let (canvas, page2MarkerY) = renderPaginatedDocumentCanvas(
            width: 560,
            includeDarkSidebars: false,
            page1BodyLines: 14,
            page2Lines: 2,
            scale: 1
        )
        let viewportH = 540
        let maxScroll = canvas.height - viewportH

        let stitcher = ImageStitcher()
        var y = 0
        while true {
            let frame = canvas.cropping(to: CGRect(x: 0, y: y, width: canvas.width, height: viewportH))!
            let out = stitcher.appendFrame(frame)
            if y > 0 {
                if case .stitched = out {} else {
                    Issue.record("Borderless white paper failed at y=\(y) with \(out)")
                }
            }
            if y >= maxScroll { break }
            y = min(maxScroll, y + 70)
        }

        let finalImg = stitcher.buildFinalImage()
        #expect(finalImg != nil)
        #expect(abs((finalImg?.height ?? 0) - canvas.height) <= 6)
        if let finalImg {
            #expect(hasDarkPixelsInRowBand(finalImg, topY: page2MarkerY - 10, height: 28))
        }
    }

    @Test func refusesToHallucinateHugeShiftOnAllBlankWhiteFrame() {
        let (canvas, _) = renderPaginatedDocumentCanvas(
            width: 520,
            includeDarkSidebars: true,
            page1BodyLines: 10,
            page2Lines: 1,
            scale: 1
        )
        let viewportH = 520
        let cs = CGColorSpaceCreateDeviceRGB()

        // Create a 100% solid white paper frame (zero text/landmarks)
        let blankCtx = CGContext(
            data: nil,
            width: canvas.width,
            height: viewportH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        blankCtx.setFillColor(CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1))
        blankCtx.fill(CGRect(x: 0, y: 0, width: canvas.width, height: viewportH))
        let marginX = Int(Double(canvas.width) * 0.14)
        blankCtx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        blankCtx.fill(CGRect(x: marginX, y: 0, width: canvas.width - marginX * 2, height: viewportH))
        let allBlankFrame = blankCtx.makeImage()!

        let stitcher = ImageStitcher()
        let f0 = canvas.cropping(to: CGRect(x: 0, y: 0, width: canvas.width, height: viewportH))!
        let f1 = canvas.cropping(to: CGRect(x: 0, y: 120, width: canvas.width, height: viewportH))!
        #expect(stitcher.appendFrame(f0) == .initialized(totalHeight: viewportH))
        if case .stitched = stitcher.appendFrame(f1) {} else {
            Issue.record("Expected initial scroll to stitch")
        }
        let heightBeforeBlank = stitcher.totalHeight

        let blankOutcome = stitcher.appendFrame(allBlankFrame)
        #expect(blankOutcome == .noOverlapMatch || blankOutcome == .skippedDuplicate)
        #expect(stitcher.totalHeight == heightBeforeBlank)
    }
}
