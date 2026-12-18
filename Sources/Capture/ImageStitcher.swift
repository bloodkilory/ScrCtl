import Accelerate
import CoreGraphics
import Foundation

public enum StitchOutcome: Equatable, Sendable {
    case initialized(totalHeight: Int)
    case skippedDuplicate
    case stitched(addedPixels: Int, totalHeight: Int)
    case noOverlapMatch
    case heightLimitReached
}

/// Deterministic, Accelerate-powered vertical scrolling image stitcher.
/// Automatically detects sticky headers/footers, removes overlapping regions,
/// skips unchanged frames, and appends newly revealed strips cleanly.
public final class ImageStitcher {
    public let maxTotalHeight: Int

    private struct DownscaledLuma {
        let width: Int
        let height: Int
        let pixels: [Float] // row-major 0...255
        let verticalStride: Int

        func rowSlice(_ row: Int) -> ArraySlice<Float> {
            let start = row * width
            return pixels[start..<(start + width)]
        }

        /// Average horizontal gradient per row to distinguish textured UI from blank margins.
        func rowEdgeEnergy(_ row: Int) -> Float {
            guard width > 4 else { return 0 }
            let start = row * width
            var sum: Float = 0
            for x in 1..<(width - 1) {
                sum += abs(pixels[start + x + 1] - pixels[start + x])
            }
            return sum / Float(width - 2)
        }

        /// Dynamic range (max - min) across a row so single-button sticky bars are reliably detected.
        func rowDynamicRange(_ row: Int) -> Float {
            guard width > 2 else { return 0 }
            let start = row * width
            var minVal: Float = 255
            var maxVal: Float = 0
            for x in 0..<width {
                let v = pixels[start + x]
                if v < minVal { minVal = v }
                if v > maxVal { maxVal = v }
            }
            return maxVal - minVal
        }

        /// Projects only `columns` into a compact row-major `DownscaledLuma` for SIMD band matching.
        func projected(columns: [Int]) -> DownscaledLuma {
            let newW = columns.count
            var out = [Float](repeating: 0, count: newW * height)
            for r in 0..<height {
                let srcBase = r * width
                let dstBase = r * newW
                for (dstX, srcX) in columns.enumerated() {
                    out[dstBase + dstX] = pixels[srcBase + srcX]
                }
            }
            return DownscaledLuma(
                width: newW,
                height: height,
                pixels: out,
                verticalStride: verticalStride
            )
        }
    }

    private var firstFrame: CGImage?
    private var committedHeadAndBodyStrips: [CGImage] = []
    private var trailingFooterStrip: CGImage?
    private var committedPreviewStrips: [CGImage] = []
    private var trailingPreviewFooter: CGImage?
    private var committedHeight: Int = 0
    private var stitchedFrameCount: Int = 0
    private let previewTargetWidth: CGFloat = 220

    private var prevFullFrame: CGImage?
    private var prevLuma: DownscaledLuma?
    private var stickyTopFull: Int = 0
    private var stickyBottomFull: Int = 0
    private var hasInitializedBodySplit: Bool = false

    public var frameCount: Int { stitchedFrameCount }
    public var totalHeight: Int {
        if !hasInitializedBodySplit {
            return firstFrame?.height ?? 0
        }
        return committedHeight + (trailingFooterStrip?.height ?? 0)
    }

    public init(maxTotalHeight: Int = 24_000) {
        self.maxTotalHeight = maxTotalHeight
    }

    @discardableResult
    public func appendFrame(_ frame: CGImage) -> StitchOutcome {
        guard frame.width >= 16, frame.height >= 24 else { return .noOverlapMatch }
        guard let currLuma = Self.makeLuma(from: frame) else { return .noOverlapMatch }

        if firstFrame == nil {
            firstFrame = frame
            prevFullFrame = frame
            prevLuma = currLuma
            stitchedFrameCount = 1
            return .initialized(totalHeight: frame.height)
        }

        if totalHeight >= maxTotalHeight {
            return .heightLimitReached
        }

        guard let prevLuma, let prevFull = prevFullFrame else {
            return .noOverlapMatch
        }
        guard currLuma.width == prevLuma.width, currLuma.height == prevLuma.height,
              frame.width == prevFull.width, frame.height == prevFull.height else {
            return .noOverlapMatch
        }

        // 1. Detect sticky top/bottom chrome across full width (only if textured & unchanged across frames)
        let h = currLuma.height
        let (detectedTop, detectedBottom) = Self.detectStickyMargins(prev: prevLuma, curr: currLuma)
        let strideY = currLuma.verticalStride
        if !hasInitializedBodySplit {
            stickyTopFull = min(detectedTop * strideY, frame.height / 4)
            stickyBottomFull = min(detectedBottom * strideY, frame.height / 4)
        }

        let movableTop = hasInitializedBodySplit ? (stickyTopFull / strideY) : detectedTop
        let movableBottom = h - (hasInitializedBodySplit ? (stickyBottomFull / strideY) : detectedBottom)
        let movableHeight = movableBottom - movableTop
        guard movableHeight >= 24 else { return .noOverlapMatch }

        // 2. Isolate columns that actually changed inside the movable region (ignores static sidebars/gutters)
        let activeColumns = Self.computeActiveColumns(
            prev: prevLuma,
            curr: currLuma,
            startRow: movableTop,
            endRow: movableBottom
        )
        let minActiveCols = max(6, currLuma.width / 12)
        guard activeColumns.count >= minActiveCols else {
            return .skippedDuplicate
        }

        let matchPrev = activeColumns.count == prevLuma.width ? prevLuma : prevLuma.projected(columns: activeColumns)
        let matchCurr = activeColumns.count == currLuma.width ? currLuma : currLuma.projected(columns: activeColumns)

        let activeMAD = Self.bandMAD(
            a: matchPrev, aStartRow: movableTop,
            b: matchCurr, bStartRow: movableTop,
            rowCount: movableHeight
        )
        if activeMAD < 0.9 {
            return .skippedDuplicate
        }

        // 3. Pick a high-detail template band inside prev's active movable area near the bottom
        let bandH = min(56, max(14, movableHeight / 4))
        let templateTop = Self.selectBestTemplateTop(
            in: matchPrev,
            movableTop: movableTop,
            movableBottom: movableBottom,
            bandHeight: bandH
        )

        // 4. Search upward in curr for the template band
        let searchMinTop = movableTop
        let minStepRows = max(2, 4 / strideY)
        let searchMaxTop = templateTop - minStepRows
        guard searchMaxTop >= searchMinTop else { return .skippedDuplicate }

        let unshiftedBandMAD = Self.bandMAD(
            a: matchPrev, aStartRow: templateTop,
            b: matchCurr, bStartRow: templateTop,
            rowCount: bandH
        )

        var bestCurrTop = -1
        var bestBandMAD: Float = .greatestFiniteMagnitude

        // Exact 1-row scan from largest overlap (searchMaxTop) upward so crisp 1-3px text lines are never skipped
        for y in stride(from: searchMaxTop, through: searchMinTop, by: -1) {
            let mad = Self.bandMAD(
                a: matchPrev, aStartRow: templateTop,
                b: matchCurr, bStartRow: y,
                rowCount: bandH
            )
            // Prefer largest overlap (earliest y in loop) if another periodic match is within tiny noise margin
            if mad + 0.35 < bestBandMAD {
                bestBandMAD = mad
                bestCurrTop = y
                if mad < 0.3 {
                    break
                }
            }
        }

        guard bestCurrTop >= 0,
              bestBandMAD <= 18.0,
              bestBandMAD < max(3.5, unshiftedBandMAD * 0.72) else {
            return .noOverlapMatch
        }

        let downscaledShift = templateTop - bestCurrTop
        guard downscaledShift >= minStepRows else { return .skippedDuplicate }

        // 5. Verify full-overlap consistency across the entire overlapping movable region (active columns only)
        let overlapRows = movableHeight - downscaledShift
        if overlapRows >= 10 {
            let overlapMAD = Self.bandMAD(
                a: matchPrev, aStartRow: movableTop + downscaledShift,
                b: matchCurr, bStartRow: movableTop,
                rowCount: overlapRows
            )
            if overlapMAD > 22.0 {
                return .noOverlapMatch
            }
        }

        // 6. Compute exact full-resolution vertical shift
        let approxShiftFull = downscaledShift * strideY
        let movableBottomFull = frame.height - stickyBottomFull
        let maxUsefulShift = max(4, movableBottomFull - stickyTopFull - 8)
        let clampedShift = min(approxShiftFull, maxUsefulShift)
        guard clampedShift >= 4 else { return .skippedDuplicate }

        let allowedRemaining = max(0, maxTotalHeight - (hasInitializedBodySplit ? committedHeight + stickyBottomFull : frame.height))
        let deltaFull = min(clampedShift, allowedRemaining)
        guard deltaFull >= 4 else {
            return .heightLimitReached
        }

        // 7. Commit head + delta strip (both full resolution & lightweight preview strip)
        if !hasInitializedBodySplit {
            hasInitializedBodySplit = true
            if let first = firstFrame {
                if stickyBottomFull > 0 {
                    let bodyRect = CGRect(x: 0, y: 0, width: first.width, height: movableBottomFull)
                    if let body = first.cropping(to: bodyRect) {
                        committedHeadAndBodyStrips.append(body)
                        committedPreviewStrips.append(Self.downscaleStrip(body, maxWidth: previewTargetWidth))
                        committedHeight += body.height
                    }
                } else {
                    committedHeadAndBodyStrips.append(first)
                    committedPreviewStrips.append(Self.downscaleStrip(first, maxWidth: previewTargetWidth))
                    committedHeight += first.height
                }
            }
        }

        let stripRect = CGRect(
            x: 0,
            y: movableBottomFull - deltaFull,
            width: frame.width,
            height: deltaFull
        )
        guard let newStrip = frame.cropping(to: stripRect) else {
            return .noOverlapMatch
        }
        committedHeadAndBodyStrips.append(newStrip)
        committedPreviewStrips.append(Self.downscaleStrip(newStrip, maxWidth: previewTargetWidth))
        committedHeight += newStrip.height

        if stickyBottomFull > 0 {
            let footerRect = CGRect(
                x: 0,
                y: movableBottomFull,
                width: frame.width,
                height: stickyBottomFull
            )
            let footer = frame.cropping(to: footerRect)
            trailingFooterStrip = footer
            trailingPreviewFooter = footer.map { Self.downscaleStrip($0, maxWidth: previewTargetWidth) }
        } else {
            trailingFooterStrip = nil
            trailingPreviewFooter = nil
        }

        self.prevFullFrame = frame
        self.prevLuma = currLuma
        stitchedFrameCount += 1

        return .stitched(addedPixels: newStrip.height, totalHeight: totalHeight)
    }

    public func buildFinalImage() -> CGImage? {
        if !hasInitializedBodySplit {
            return firstFrame
        }
        var parts = committedHeadAndBodyStrips
        if let trailingFooterStrip {
            parts.append(trailingFooterStrip)
        }
        return Self.compositeVerticalStrips(parts)
    }

    public func buildPreviewThumbnail(maxWidth: CGFloat = 220) -> CGImage? {
        if !hasInitializedBodySplit {
            guard let first = firstFrame else { return nil }
            return Self.downscaleStrip(first, maxWidth: maxWidth)
        }
        var parts = committedPreviewStrips
        if let trailingPreviewFooter {
            parts.append(trailingPreviewFooter)
        }
        guard let combined = Self.compositeVerticalStrips(parts) else { return nil }
        return Self.downscaleStrip(combined, maxWidth: maxWidth)
    }

    private static func compositeVerticalStrips(_ parts: [CGImage]) -> CGImage? {
        guard let first = parts.first else { return nil }
        let width = first.width
        let height = parts.reduce(0) { $0 + $1.height }
        guard width > 0, height > 0 else { return nil }

        let colorSpace = first.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        var currentTopY = height
        for part in parts {
            currentTopY -= part.height
            ctx.draw(part, in: CGRect(x: 0, y: currentTopY, width: width, height: part.height))
        }
        return ctx.makeImage()
    }

    private static func downscaleStrip(_ image: CGImage, maxWidth: CGFloat) -> CGImage {
        guard CGFloat(image.width) > maxWidth, maxWidth > 1 else {
            return image
        }
        let scale = maxWidth / CGFloat(image.width)
        let targetW = max(1, Int(maxWidth.rounded()))
        let targetH = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        return ctx.makeImage() ?? image
    }

    // MARK: - Signal Processing Helpers

    private static func computeActiveColumns(
        prev: DownscaledLuma,
        curr: DownscaledLuma,
        startRow: Int,
        endRow: Int
    ) -> [Int] {
        let rows = max(0, endRow - startRow)
        guard rows > 0 else { return [] }
        var active: [Int] = []
        active.reserveCapacity(curr.width)
        for x in 0..<curr.width {
            var sum: Float = 0
            for r in startRow..<endRow {
                let idx = r * curr.width + x
                sum += abs(curr.pixels[idx] - prev.pixels[idx])
            }
            if (sum / Float(rows)) >= 0.8 {
                active.append(x)
            }
        }
        return active
    }

    private static func makeLuma(from image: CGImage) -> DownscaledLuma? {
        let srcW = image.width
        let srcH = image.height
        // Ignore leftmost 2% and rightmost 8% to avoid scrollbar thumb noise
        let cropX = Int(Double(srcW) * 0.02)
        let cropW = max(8, Int(Double(srcW) * 0.90))
        let targetW = min(160, cropW)

        // Exact integer vertical stride (1:1 up to 1400px, 2:1 for tall Retina) avoids vertical resampling blur
        let verticalStride = srcH > 1400 ? 2 : 1
        let targetH = max(16, srcH / verticalStride)
        let effectiveSrcH = targetH * verticalStride

        var bytes = [UInt8](repeating: 0, count: targetW * targetH)
        let graySpace = CGColorSpaceCreateDeviceGray()
        let ok = bytes.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let ptr = rawPtr.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: targetW,
                      height: targetH,
                      bitsPerComponent: 8,
                      bytesPerRow: targetW,
                      space: graySpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }
            ctx.interpolationQuality = verticalStride == 1 ? .none : .medium
            if let sub = image.cropping(to: CGRect(x: cropX, y: 0, width: cropW, height: effectiveSrcH)) {
                ctx.draw(sub, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            } else {
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            }
            return true
        }
        guard ok else { return nil }

        var floats = [Float](repeating: 0, count: bytes.count)
        vDSP_vfltu8(bytes, 1, &floats, 1, vDSP_Length(bytes.count))

        return DownscaledLuma(
            width: targetW,
            height: targetH,
            pixels: floats,
            verticalStride: verticalStride
        )
    }

    private static func regionMAD(a: DownscaledLuma, b: DownscaledLuma, startRow: Int, endRow: Int) -> Float {
        let count = max(0, endRow - startRow)
        guard count > 0 else { return 0 }
        return bandMAD(a: a, aStartRow: startRow, b: b, bStartRow: startRow, rowCount: count)
    }

    private static func bandMAD(
        a: DownscaledLuma, aStartRow: Int,
        b: DownscaledLuma, bStartRow: Int,
        rowCount: Int
    ) -> Float {
        guard rowCount > 0,
              aStartRow >= 0, aStartRow + rowCount <= a.height,
              bStartRow >= 0, bStartRow + rowCount <= b.height else {
            return .greatestFiniteMagnitude
        }
        let n = rowCount * a.width
        let aOffset = aStartRow * a.width
        let bOffset = bStartRow * b.width

        var diff = [Float](repeating: 0, count: n)
        var mean: Float = 0
        a.pixels.withUnsafeBufferPointer { aBuf in
            b.pixels.withUnsafeBufferPointer { bBuf in
                guard let aPtr = aBuf.baseAddress?.advanced(by: aOffset),
                      let bPtr = bBuf.baseAddress?.advanced(by: bOffset) else { return }
                vDSP_vsub(aPtr, 1, bPtr, 1, &diff, 1, vDSP_Length(n))
                vDSP_vabs(diff, 1, &diff, 1, vDSP_Length(n))
                vDSP_meanv(diff, 1, &mean, vDSP_Length(n))
            }
        }
        return mean
    }

    private static func detectStickyMargins(prev: DownscaledLuma, curr: DownscaledLuma) -> (top: Int, bottom: Int) {
        let h = prev.height
        let maxTop = min(h / 3, 120)
        let maxBottom = min(h / 3, 120)

        var topEnd = 0
        var topHasDetail = false
        for r in 0..<maxTop {
            let mad = bandMAD(a: prev, aStartRow: r, b: curr, bStartRow: r, rowCount: 1)
            if mad < 1.2 {
                topEnd = r + 1
                if prev.rowDynamicRange(r) >= 12.0 || prev.rowEdgeEnergy(r) >= 0.5 {
                    topHasDetail = true
                }
            } else {
                break
            }
        }
        let stickyTop = topHasDetail ? topEnd : 0

        var bottomCount = 0
        var bottomHasDetail = false
        for offset in 0..<maxBottom {
            let r = h - 1 - offset
            let mad = bandMAD(a: prev, aStartRow: r, b: curr, bStartRow: r, rowCount: 1)
            if mad < 1.2 {
                bottomCount = offset + 1
                if prev.rowDynamicRange(r) >= 12.0 || prev.rowEdgeEnergy(r) >= 0.5 {
                    bottomHasDetail = true
                }
            } else {
                break
            }
        }
        let stickyBottom = bottomHasDetail ? bottomCount : 0
        return (stickyTop, stickyBottom)
    }

    private static func selectBestTemplateTop(
        in luma: DownscaledLuma,
        movableTop: Int,
        movableBottom: Int,
        bandHeight: Int
    ) -> Int {
        let defaultTop = max(movableTop, movableBottom - bandHeight)
        let minScan = max(movableTop, movableBottom - bandHeight * 3)
        if defaultTop <= minScan {
            return defaultTop
        }
        var bestTop = defaultTop
        var bestScore: Float = -1
        for top in stride(from: defaultTop, through: minScan, by: -2) {
            var rangeSum: Float = 0
            var vertDiffSum: Float = 0
            for r in top..<(top + bandHeight) {
                rangeSum += luma.rowDynamicRange(r)
                if r + 1 < top + bandHeight {
                    let s1 = r * luma.width
                    let s2 = (r + 1) * luma.width
                    var rowDiff: Float = 0
                    for x in stride(from: 0, to: luma.width, by: 4) {
                        rowDiff += abs(luma.pixels[s2 + x] - luma.pixels[s1 + x])
                    }
                    vertDiffSum += rowDiff / Float(max(1, (luma.width + 3) / 4))
                }
            }
            let meanDynamicRange = rangeSum / Float(bandHeight)
            let meanVerticalDiff = vertDiffSum / Float(max(1, bandHeight - 1))
            if meanDynamicRange >= 15.0 && meanVerticalDiff >= 3.0 {
                return top
            }
            let score = meanDynamicRange + meanVerticalDiff * 2.0
            if score > bestScore {
                bestScore = score
                bestTop = top
            }
        }
        return bestTop
    }
}
