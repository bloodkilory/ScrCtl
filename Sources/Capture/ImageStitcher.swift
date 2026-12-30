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

        /// Horizontal gradient energy per row to distinguish textured UI from blank margins.
        func rowEdgeEnergy(_ row: Int) -> Float {
            guard width > 2 else { return 0 }
            let start = row * width
            var sum: Float = 0
            for x in 0..<(width - 1) {
                sum += abs(pixels[start + x + 1] - pixels[start + x])
            }
            return sum / Float(width - 1)
        }

        /// Dynamic range (max - min) across a row so single-button sticky bars are reliably detected.
        func rowDynamicRange(_ row: Int) -> Float {
            guard width > 1 else { return 0 }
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

        /// Mean absolute difference between two rows within this same luma image.
        func interRowDiff(_ rowA: Int, _ rowB: Int) -> Float {
            guard rowA >= 0, rowA < height, rowB >= 0, rowB < height, width > 0 else { return 0 }
            let baseA = rowA * width
            let baseB = rowB * width
            var sum: Float = 0
            for x in 0..<width {
                sum += abs(pixels[baseA + x] - pixels[baseB + x])
            }
            return sum / Float(width)
        }

        /// Per-row vertical texture score measuring vertical gradient (row-to-row change).
        /// Static vertical features (dark sidebars, paper edges, vertical dividers, blank margins)
        /// score ~0 because they carry zero information about vertical scroll displacement;
        /// text lines, images, horizontal borders, and page breaks score high.
        func computeRowVerticalTextures() -> [Float] {
            var scores = [Float](repeating: 0, count: height)
            guard width > 0, height > 2 else { return scores }
            for r in 0..<height {
                var best: Float = 0
                if r > 0 { best = max(best, interRowDiff(r, r - 1)) }
                if r + 1 < height { best = max(best, interRowDiff(r, r + 1)) }
                if r > 1 { best = max(best, interRowDiff(r, r - 2)) }
                if r + 2 < height { best = max(best, interRowDiff(r, r + 2)) }
                scores[r] = best
            }
            return scores
        }

        /// Horizontally downsamples to `targetCols` bins per row for fast 1-row exact candidate discovery.
        func compressedHorizontally(maxCols: Int = 32) -> DownscaledLuma {
            guard width > maxCols, maxCols >= 4 else { return self }
            var out = [Float](repeating: 0, count: maxCols * height)
            for r in 0..<height {
                let srcBase = r * width
                let dstBase = r * maxCols
                for c in 0..<maxCols {
                    let x0 = (c * width) / maxCols
                    let x1 = max(x0 + 1, ((c + 1) * width) / maxCols)
                    var sum: Float = 0
                    for x in x0..<x1 {
                        sum += pixels[srcBase + x]
                    }
                    out[dstBase + c] = sum / Float(x1 - x0)
                }
            }
            return DownscaledLuma(
                width: maxCols,
                height: height,
                pixels: out,
                verticalStride: verticalStride
            )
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

    private struct AnchorBand {
        let top: Int
        let height: Int
        let meanTexture: Float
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

        // 1. Identify sticky top/bottom chrome without misclassifying blank document margins as sticky bars
        let h = currLuma.height
        let strideY = currLuma.verticalStride
        let minActiveCols = max(6, currLuma.width / 12)

        if !hasInitializedBodySplit {
            let midTop = h / 5
            let midBottom = h - (h / 5)
            let prelimCols = Self.computeActiveColumns(
                prev: prevLuma,
                curr: currLuma,
                startRow: midTop,
                endRow: max(midTop + 1, midBottom)
            )
            let stickyCols = prelimCols.count >= minActiveCols
                ? prelimCols
                : Self.computeActiveColumns(prev: prevLuma, curr: currLuma, startRow: 0, endRow: h)
            guard stickyCols.count >= minActiveCols else {
                return .skippedDuplicate
            }
            let (detectedTop, detectedBottom) = Self.detectStickyMargins(
                prev: prevLuma,
                curr: currLuma,
                activeColumns: stickyCols
            )
            // Pad detected sticky chrome by a few pixels to absorb subtle hairline dividers,
            // drop shadows, and 2x Retina anti-aliased edges so they never stamp into stitch seams.
            let chromeSeamPad = strideY * 4
            let rawTopFull = detectedTop > 0 ? (detectedTop * strideY + chromeSeamPad) : 0
            let rawBottomFull = detectedBottom > 0 ? (detectedBottom * strideY + chromeSeamPad) : 0
            stickyTopFull = min(rawTopFull, frame.height / 4)
            stickyBottomFull = min(rawBottomFull, frame.height / 4)
        }

        let movableTop = stickyTopFull / strideY
        let movableBottom = h - (stickyBottomFull / strideY)
        let movableHeight = movableBottom - movableTop
        guard movableHeight >= 24 else { return .noOverlapMatch }

        // 2. Isolate columns that actually changed inside the movable region (ignores static sidebars/gutters)
        let activeColumns = Self.computeActiveColumns(
            prev: prevLuma,
            curr: currLuma,
            startRow: movableTop,
            endRow: movableBottom
        )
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

        // 3. Compute per-row vertical texture profiles inside active columns so blank margins/sidebars score ~0
        let prevRowTex = matchPrev.computeRowVerticalTextures()
        let currRowTex = matchCurr.computeRowVerticalTextures()
        let textureThreshold: Float = 1.5

        let minStepRows = max(2, 4 / strideY)
        let minOverlapRows = max(16, min(48, movableHeight / 6))
        let maxShiftRows = movableHeight - minOverlapRows
        guard maxShiftRows >= minStepRows else { return .noOverlapMatch }

        // 4. Generate candidate shifts via diverse textured anchor bands + coarse global textured-row scan
        let compPrev = matchPrev.compressedHorizontally(maxCols: 32)
        let compCurr = matchCurr.compressedHorizontally(maxCols: 32)
        let anchors = Self.selectTexturedAnchors(
            rowTextures: prevRowTex,
            movableTop: movableTop,
            movableBottom: movableBottom,
            minStepRows: minStepRows,
            textureThreshold: textureThreshold
        )
        guard !anchors.isEmpty else {
            return activeMAD < 2.0 ? .skippedDuplicate : .noOverlapMatch
        }

        var candidateSet = Set<Int>()
        for anchor in anchors {
            let anchorShifts = Self.findAnchorCandidateShifts(
                compPrev: compPrev,
                compCurr: compCurr,
                anchor: anchor,
                movableTop: movableTop,
                minStepRows: minStepRows,
                maxShiftRows: maxShiftRows
            )
            for s in anchorShifts {
                candidateSet.insert(s)
            }
        }

        let coarseGlobalShifts = Self.findGlobalCoarseShifts(
            compPrev: compPrev,
            compCurr: compCurr,
            prevRowTex: prevRowTex,
            movableTop: movableTop,
            movableBottom: movableBottom,
            minStepRows: minStepRows,
            maxShiftRows: maxShiftRows,
            textureThreshold: textureThreshold
        )
        for s in coarseGlobalShifts {
            candidateSet.insert(s)
        }

        // Expand candidate neighborhood by ±1 row to ensure 1-row precision around coarse hits
        let baseCandidates = Array(candidateSet)
        for s in baseCandidates {
            if s - 1 >= minStepRows { candidateSet.insert(s - 1) }
            if s + 1 <= maxShiftRows { candidateSet.insert(s + 1) }
        }
        guard !candidateSet.isEmpty else { return .noOverlapMatch }

        // 5. Verify candidates across the ENTIRE overlapping region on full active columns
        let unshiftedMetrics = Self.evaluateOverlap(
            prev: matchPrev,
            curr: matchCurr,
            prevRowTex: prevRowTex,
            currRowTex: currRowTex,
            movableTop: movableTop,
            movableHeight: movableHeight,
            shift: 0,
            textureThreshold: textureThreshold
        )
        let totalPrevTextured = (movableTop..<movableBottom).reduce(0) { $0 + (prevRowTex[$1] >= textureThreshold ? 1 : 0) }
        let minRequiredTextured = max(3, min(10, totalPrevTextured / 8))

        struct ScoredShift {
            let shift: Int
            let score: Float
            let fullMAD: Float
            let texturedMAD: Float
        }

        var validCandidates: [ScoredShift] = []
        validCandidates.reserveCapacity(candidateSet.count)

        for shift in candidateSet.sorted() {
            let metrics = Self.evaluateOverlap(
                prev: matchPrev,
                curr: matchCurr,
                prevRowTex: prevRowTex,
                currRowTex: currRowTex,
                movableTop: movableTop,
                movableHeight: movableHeight,
                shift: shift,
                textureThreshold: textureThreshold
            )
            guard metrics.fullMAD <= 22.0,
                  metrics.unionTexturedCount >= minRequiredTextured,
                  min(metrics.prevTexturedCount, metrics.currTexturedCount) >= 2,
                  metrics.texturedMAD <= 26.0 else {
                continue
            }
            guard metrics.fullMAD <= max(3.5, unshiftedMetrics.fullMAD * 0.72),
                  metrics.texturedMAD <= max(5.0, unshiftedMetrics.texturedMAD * 0.72) else {
                continue
            }

            let combinedScore = metrics.fullMAD * 0.35 + metrics.texturedMAD * 0.65
            validCandidates.append(ScoredShift(
                shift: shift,
                score: combinedScore,
                fullMAD: metrics.fullMAD,
                texturedMAD: metrics.texturedMAD
            ))
        }

        guard let minScoreEntry = validCandidates.min(by: { $0.score < $1.score }) else {
            return .noOverlapMatch
        }

        // Among shifts essentially tied with the global minimum (e.g. periodic rows), prefer larger overlap (smaller shift)
        let chosen = validCandidates
            .filter { $0.score <= minScoreEntry.score + 0.6 }
            .min(by: { $0.shift < $1.shift }) ?? minScoreEntry

        let downscaledShift = chosen.shift
        guard downscaledShift >= minStepRows else { return .skippedDuplicate }

        // 6. Compute exact full-resolution vertical shift (with ±1px refinement when verticalStride == 2)
        var approxShiftFull = downscaledShift * strideY
        if strideY > 1 {
            approxShiftFull = Self.refineFullResolutionShift(
                prevFull: prevFull,
                currFull: frame,
                approxShift: approxShiftFull,
                strideY: strideY,
                stickyTopFull: stickyTopFull,
                stickyBottomFull: stickyBottomFull,
                prevRowTex: prevRowTex,
                movableTop: movableTop,
                movableBottom: movableBottom,
                downscaledShift: downscaledShift
            )
        }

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

    private struct OverlapMetrics {
        let fullMAD: Float
        let texturedMAD: Float
        let prevTexturedCount: Int
        let currTexturedCount: Int
        let unionTexturedCount: Int
    }

    private static func detectStickyMargins(
        prev: DownscaledLuma,
        curr: DownscaledLuma,
        activeColumns: [Int]
    ) -> (top: Int, bottom: Int) {
        let h = prev.height
        let maxTop = min(h / 4, 120)
        let maxBottom = min(h / 4, 120)
        let activePrev = activeColumns.count == prev.width ? prev : prev.projected(columns: activeColumns)
        let activeCurr = activeColumns.count == curr.width ? curr : curr.projected(columns: activeColumns)

        func rowBlendsWithBody(_ r: Int, bodyStart: Int, direction: Int) -> Bool {
            // Check 1..3 rows into the movable body (in both prev & curr) so a 1px anti-aliased
            // boundary at verticalStride == 2 never causes a real sticky bar to be trimmed away.
            for step in 1...3 {
                let bRow = bodyStart + direction * (step - 1)
                guard bRow >= 0, bRow < h else { break }
                if activePrev.interRowDiff(r, bRow) >= 2.0 || activeCurr.interRowDiff(r, bRow) >= 2.0 {
                    return false
                }
            }
            return true
        }

        var topEnd = 0
        for r in 0..<maxTop {
            let mad = bandMAD(a: prev, aStartRow: r, b: curr, bStartRow: r, rowCount: 1)
            if mad < 1.5 {
                topEnd = r + 1
            } else {
                break
            }
        }
        // Trim trailing flat body-margin rows (e.g. blank white top page margins) from the inner edge
        while topEnd > 0 {
            let r = topEnd - 1
            let isFlatRow = activePrev.rowDynamicRange(r) < 10.0 && activePrev.rowEdgeEnergy(r) < 0.8
            if isFlatRow && rowBlendsWithBody(r, bodyStart: topEnd, direction: 1) {
                topEnd -= 1
            } else {
                break
            }
        }
        var topHasDetail = false
        if topEnd > 0 {
            var maxBoundaryDiff: Float = 0
            for step in 1...3 where topEnd + step - 1 < h {
                maxBoundaryDiff = max(maxBoundaryDiff, activePrev.interRowDiff(topEnd - 1, topEnd + step - 1))
                maxBoundaryDiff = max(maxBoundaryDiff, activeCurr.interRowDiff(topEnd - 1, topEnd + step - 1))
            }
            for r in 0..<topEnd {
                if activePrev.rowDynamicRange(r) >= 10.0 || activePrev.rowEdgeEnergy(r) >= 0.5 {
                    topHasDetail = true
                    break
                }
                if maxBoundaryDiff >= 3.0 && (prev.rowDynamicRange(r) >= 12.0 || prev.rowEdgeEnergy(r) >= 0.5) {
                    topHasDetail = true
                    break
                }
            }
            if !topHasDetail && maxBoundaryDiff >= 8.0 {
                topHasDetail = true
            }
        }
        let stickyTop = topHasDetail ? topEnd : 0

        var bottomCount = 0
        for offset in 0..<maxBottom {
            let r = h - 1 - offset
            let mad = bandMAD(a: prev, aStartRow: r, b: curr, bStartRow: r, rowCount: 1)
            if mad < 1.5 {
                bottomCount = offset + 1
            } else {
                break
            }
        }
        // Trim leading flat body-margin rows (e.g. blank bottom page margins) from the inner edge
        while bottomCount > 0 {
            let r = h - bottomCount
            let isFlatRow = activePrev.rowDynamicRange(r) < 10.0 && activePrev.rowEdgeEnergy(r) < 0.8
            if isFlatRow && rowBlendsWithBody(r, bodyStart: r - 1, direction: -1) {
                bottomCount -= 1
            } else {
                break
            }
        }
        var bottomHasDetail = false
        if bottomCount > 0 {
            let startRow = h - bottomCount
            var maxBoundaryDiff: Float = 0
            for step in 1...3 where startRow - step >= 0 {
                maxBoundaryDiff = max(maxBoundaryDiff, activePrev.interRowDiff(startRow, startRow - step))
                maxBoundaryDiff = max(maxBoundaryDiff, activeCurr.interRowDiff(startRow, startRow - step))
            }
            for r in startRow..<h {
                if activePrev.rowDynamicRange(r) >= 10.0 || activePrev.rowEdgeEnergy(r) >= 0.5 {
                    bottomHasDetail = true
                    break
                }
                if maxBoundaryDiff >= 3.0 && (prev.rowDynamicRange(r) >= 12.0 || prev.rowEdgeEnergy(r) >= 0.5) {
                    bottomHasDetail = true
                    break
                }
            }
            if !bottomHasDetail && maxBoundaryDiff >= 8.0 {
                bottomHasDetail = true
            }
        }
        let stickyBottom = bottomHasDetail ? bottomCount : 0
        return (stickyTop, stickyBottom)
    }

    private static func selectTexturedAnchors(
        rowTextures: [Float],
        movableTop: Int,
        movableBottom: Int,
        minStepRows: Int,
        textureThreshold: Float
    ) -> [AnchorBand] {
        let movableHeight = movableBottom - movableTop
        let bandH = min(44, max(14, movableHeight / 7))
        let minTop = movableTop + minStepRows
        let maxTop = movableBottom - bandH
        guard maxTop >= minTop else { return [] }

        var allCandidates: [AnchorBand] = []
        for top in stride(from: minTop, through: maxTop, by: 2) {
            var sum: Float = 0
            var texRows = 0
            for r in top..<(top + bandH) {
                let t = rowTextures[r]
                sum += t
                if t >= textureThreshold {
                    texRows += 1
                }
            }
            let meanTex = sum / Float(bandH)
            if texRows >= 3 && meanTex >= 0.8 {
                allCandidates.append(AnchorBand(top: top, height: bandH, meanTexture: meanTex))
            }
        }
        // Fallback for extremely sparse documents (e.g. a single thin divider line)
        if allCandidates.isEmpty {
            for top in stride(from: minTop, through: maxTop, by: 2) {
                var sum: Float = 0
                var texRows = 0
                for r in top..<(top + bandH) {
                    let t = rowTextures[r]
                    sum += t
                    if t >= textureThreshold {
                        texRows += 1
                    }
                }
                if texRows >= 1 && sum > 0 {
                    allCandidates.append(AnchorBand(top: top, height: bandH, meanTexture: sum / Float(bandH)))
                }
            }
        }
        guard !allCandidates.isEmpty else { return [] }

        var picked: [AnchorBand] = []
        // 1. Always include the bottom-most textured band to preserve matches across large fast-scroll jumps
        if let lowest = allCandidates.last {
            picked.append(lowest)
        }
        // 2. Add up to 4 highest-texture non-overlapping bands distributed across the whole viewport
        let minSpacing = max(bandH / 2, 16)
        for cand in allCandidates.sorted(by: { $0.meanTexture > $1.meanTexture }) {
            guard picked.count < 5 else { break }
            if picked.allSatisfy({ abs($0.top - cand.top) >= minSpacing }) {
                picked.append(cand)
            }
        }
        return picked
    }

    private static func findAnchorCandidateShifts(
        compPrev: DownscaledLuma,
        compCurr: DownscaledLuma,
        anchor: AnchorBand,
        movableTop: Int,
        minStepRows: Int,
        maxShiftRows: Int
    ) -> [Int] {
        let minShift = minStepRows
        let maxShift = min(maxShiftRows, anchor.top - movableTop)
        guard maxShift >= minShift else { return [] }

        var mads: [(shift: Int, mad: Float)] = []
        mads.reserveCapacity(maxShift - minShift + 1)
        for shift in minShift...maxShift {
            let y = anchor.top - shift
            let mad = bandMAD(
                a: compPrev, aStartRow: anchor.top,
                b: compCurr, bStartRow: y,
                rowCount: anchor.height
            )
            if mad <= 26.0 {
                mads.append((shift, mad))
            }
        }
        guard !mads.isEmpty else { return [] }

        mads.sort { $0.mad < $1.mad }
        var picked: [Int] = []
        for entry in mads {
            guard picked.count < 4 else { break }
            if picked.allSatisfy({ abs($0 - entry.shift) >= 4 }) {
                picked.append(entry.shift)
            }
        }
        return picked
    }

    private static func findGlobalCoarseShifts(
        compPrev: DownscaledLuma,
        compCurr: DownscaledLuma,
        prevRowTex: [Float],
        movableTop: Int,
        movableBottom: Int,
        minStepRows: Int,
        maxShiftRows: Int,
        textureThreshold: Float
    ) -> [Int] {
        // Sample up to 40 evenly distributed textured rows in prev for an all-shift global sweep
        var allTexturedRows: [Int] = []
        for r in movableTop..<movableBottom where prevRowTex[r] >= textureThreshold {
            allTexturedRows.append(r)
        }
        guard allTexturedRows.count >= 2 else { return [] }

        let sampleRows: [Int]
        if allTexturedRows.count <= 40 {
            sampleRows = allTexturedRows
        } else {
            var sampled: [Int] = []
            sampled.reserveCapacity(40)
            let strideStep = Float(allTexturedRows.count - 1) / 39.0
            for i in 0..<40 {
                let idx = min(allTexturedRows.count - 1, Int((Float(i) * strideStep).rounded()))
                sampled.append(allTexturedRows[idx])
            }
            sampleRows = sampled
        }

        let w = compPrev.width
        let step = max(1, (maxShiftRows - minStepRows) > 250 ? 2 : 1)
        var scores: [(shift: Int, mad: Float)] = []
        scores.reserveCapacity((maxShiftRows - minStepRows) / step + 1)

        for shift in stride(from: minStepRows, through: maxShiftRows, by: step) {
            let overlapStart = movableTop + shift
            var totalDiff: Float = 0
            var usedRows = 0
            for pr in sampleRows {
                guard pr >= overlapStart else { continue }
                let cr = pr - shift
                let pBase = pr * w
                let cBase = cr * w
                var rowDiff: Float = 0
                for x in 0..<w {
                    rowDiff += abs(compPrev.pixels[pBase + x] - compCurr.pixels[cBase + x])
                }
                totalDiff += rowDiff / Float(w)
                usedRows += 1
            }
            guard usedRows >= 2 else { continue }
            let meanDiff = totalDiff / Float(usedRows)
            if meanDiff <= 26.0 {
                scores.append((shift, meanDiff))
            }
        }
        guard !scores.isEmpty else { return [] }
        scores.sort { $0.mad < $1.mad }

        var picked: [Int] = []
        for entry in scores {
            guard picked.count < 5 else { break }
            if picked.allSatisfy({ abs($0 - entry.shift) >= 4 }) {
                picked.append(entry.shift)
            }
        }
        return picked
    }

    private static func evaluateOverlap(
        prev: DownscaledLuma,
        curr: DownscaledLuma,
        prevRowTex: [Float],
        currRowTex: [Float],
        movableTop: Int,
        movableHeight: Int,
        shift: Int,
        textureThreshold: Float
    ) -> OverlapMetrics {
        let overlapRows = movableHeight - shift
        guard overlapRows > 0 else {
            return OverlapMetrics(
                fullMAD: .greatestFiniteMagnitude,
                texturedMAD: .greatestFiniteMagnitude,
                prevTexturedCount: 0,
                currTexturedCount: 0,
                unionTexturedCount: 0
            )
        }

        let w = prev.width
        let n = overlapRows * w
        let pOffset = (movableTop + shift) * w
        let cOffset = movableTop * w

        var diff = [Float](repeating: 0, count: n)
        var fullMean: Float = .greatestFiniteMagnitude
        prev.pixels.withUnsafeBufferPointer { pBuf in
            curr.pixels.withUnsafeBufferPointer { cBuf in
                guard let pPtr = pBuf.baseAddress?.advanced(by: pOffset),
                      let cPtr = cBuf.baseAddress?.advanced(by: cOffset) else { return }
                vDSP_vsub(pPtr, 1, cPtr, 1, &diff, 1, vDSP_Length(n))
                vDSP_vabs(diff, 1, &diff, 1, vDSP_Length(n))
                vDSP_meanv(diff, 1, &fullMean, vDSP_Length(n))
            }
        }

        // Fast exit when full-overlap MAD is already far above threshold (only for shifted checks)
        if shift > 0 && fullMean > 24.0 {
            return OverlapMetrics(
                fullMAD: fullMean,
                texturedMAD: .greatestFiniteMagnitude,
                prevTexturedCount: 0,
                currTexturedCount: 0,
                unionTexturedCount: 0
            )
        }

        var prevTexCount = 0
        var currTexCount = 0
        var unionTexCount = 0
        var texturedRowDiffSum: Float = 0

        diff.withUnsafeBufferPointer { dBuf in
            guard let dBase = dBuf.baseAddress else { return }
            for k in 0..<overlapRows {
                let pTex = prevRowTex[movableTop + shift + k] >= textureThreshold
                let cTex = currRowTex[movableTop + k] >= textureThreshold
                if pTex { prevTexCount += 1 }
                if cTex { currTexCount += 1 }
                if pTex || cTex {
                    var rowMean: Float = 0
                    vDSP_meanv(dBase.advanced(by: k * w), 1, &rowMean, vDSP_Length(w))
                    texturedRowDiffSum += rowMean
                    unionTexCount += 1
                }
            }
        }

        let texMAD = unionTexCount > 0 ? (texturedRowDiffSum / Float(unionTexCount)) : .greatestFiniteMagnitude
        return OverlapMetrics(
            fullMAD: fullMean,
            texturedMAD: texMAD,
            prevTexturedCount: prevTexCount,
            currTexturedCount: currTexCount,
            unionTexturedCount: unionTexCount
        )
    }

    /// Refines a downscaled shift (`verticalStride > 1`, e.g. 2x Retina) to exact 1-pixel precision
    /// by checking `approxShift + {-1, 0, +1}` on the highest-texture overlapping band at native vertical resolution.
    private static func refineFullResolutionShift(
        prevFull: CGImage,
        currFull: CGImage,
        approxShift: Int,
        strideY: Int,
        stickyTopFull: Int,
        stickyBottomFull: Int,
        prevRowTex: [Float],
        movableTop: Int,
        movableBottom: Int,
        downscaledShift: Int
    ) -> Int {
        let overlapStart = movableTop + downscaledShift
        let bandDownH = min(32, max(8, movableBottom - overlapStart))
        guard bandDownH >= 8 else { return approxShift }

        // Pick the richest textured band inside the overlapping region of prev
        var bestBandTop = overlapStart
        var bestTexSum: Float = -1
        for top in stride(from: overlapStart, through: movableBottom - bandDownH, by: 4) {
            var sum: Float = 0
            for r in top..<(top + bandDownH) {
                sum += prevRowTex[r]
            }
            if sum > bestTexSum {
                bestTexSum = sum
                bestBandTop = top
            }
        }

        let bandFullH = bandDownH * strideY
        let bandFullTop = bestBandTop * strideY
        let radius = strideY - 1 // ±1 for strideY == 2
        let minCurrTop = stickyTopFull
        let maxCurrBottom = currFull.height - stickyBottomFull
        guard bandFullTop >= stickyTopFull,
              bandFullTop + bandFullH <= prevFull.height - stickyBottomFull else {
            return approxShift
        }

        let srcW = prevFull.width
        let cropX = Int(Double(srcW) * 0.02)
        let cropW = max(8, Int(Double(srcW) * 0.90))
        let targetW = min(128, cropW)

        func extract1to1Strip(_ img: CGImage, y: Int, h: Int) -> [Float]? {
            guard y >= 0, h > 0, y + h <= img.height,
                  let sub = img.cropping(to: CGRect(x: cropX, y: y, width: cropW, height: h)) else {
                return nil
            }
            var bytes = [UInt8](repeating: 0, count: targetW * h)
            let ok = bytes.withUnsafeMutableBytes { rawPtr -> Bool in
                guard let ptr = rawPtr.baseAddress,
                      let ctx = CGContext(
                          data: ptr,
                          width: targetW,
                          height: h,
                          bitsPerComponent: 8,
                          bytesPerRow: targetW,
                          space: CGColorSpaceCreateDeviceGray(),
                          bitmapInfo: CGImageAlphaInfo.none.rawValue
                      ) else {
                    return false
                }
                ctx.interpolationQuality = .none
                ctx.draw(sub, in: CGRect(x: 0, y: 0, width: targetW, height: h))
                return true
            }
            guard ok else { return nil }
            var floats = [Float](repeating: 0, count: bytes.count)
            vDSP_vfltu8(bytes, 1, &floats, 1, vDSP_Length(bytes.count))
            return floats
        }

        guard let prevStrip = extract1to1Strip(prevFull, y: bandFullTop, h: bandFullH) else {
            return approxShift
        }

        var bestShift = approxShift
        var bestMAD: Float = .greatestFiniteMagnitude
        let n = targetW * bandFullH
        var diff = [Float](repeating: 0, count: n)

        for delta in (-radius)...radius {
            let candidateShift = approxShift + delta
            let currY = bandFullTop - candidateShift
            guard candidateShift >= 4, currY >= minCurrTop, currY + bandFullH <= maxCurrBottom else {
                continue
            }
            guard let currStrip = extract1to1Strip(currFull, y: currY, h: bandFullH) else { continue }
            var mean: Float = .greatestFiniteMagnitude
            prevStrip.withUnsafeBufferPointer { pBuf in
                currStrip.withUnsafeBufferPointer { cBuf in
                    guard let pPtr = pBuf.baseAddress, let cPtr = cBuf.baseAddress else { return }
                    vDSP_vsub(pPtr, 1, cPtr, 1, &diff, 1, vDSP_Length(n))
                    vDSP_vabs(diff, 1, &diff, 1, vDSP_Length(n))
                    vDSP_meanv(diff, 1, &mean, vDSP_Length(n))
                }
            }
            if mean < bestMAD {
                bestMAD = mean
                bestShift = candidateShift
            }
        }
        return bestShift
    }
}
