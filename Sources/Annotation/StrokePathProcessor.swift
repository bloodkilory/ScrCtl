import CoreGraphics
import Foundation

// MARK: - Smart Stroke & Font Sizing

public enum SmartStrokeSizing {
    /// Computes comfortable default stroke width and font size based on the active logical canvas size.
    /// Guards against ultra-tall scrolling screenshots inflating thickness by capping aspect dominance.
    public static func recommended(forLogicalSize size: CGSize) -> (strokeWidth: CGFloat, fontSize: CGFloat) {
        let w = max(1.0, size.width)
        let h = max(1.0, size.height)
        let shortSide = min(w, h)
        let cappedLongSide = min(max(w, h), shortSide * 1.85)
        let effectiveSpan = shortSide * 0.60 + cappedLongSide * 0.40

        let minSpan: CGFloat = 120.0
        let maxSpan: CGFloat = 1350.0
        let t = min(max((effectiveSpan - minSpan) / (maxSpan - minSpan), 0.0), 1.0)

        let rawStroke = 1.8 + t * 4.2 // 1.8pt (small icons) ... 6.0pt (large photos / 4K)
        let stroke = (rawStroke * 10.0).rounded() / 10.0

        let rawFont = 13.0 + t * 13.0 // 13pt ... 26pt
        let font = rawFont.rounded()

        return (
            strokeWidth: min(max(stroke, AnnotationStyle.strokeRange.lowerBound), AnnotationStyle.strokeRange.upperBound),
            fontSize: min(max(font, AnnotationStyle.fontSizeRange.lowerBound), AnnotationStyle.fontSizeRange.upperBound)
        )
    }
}

// MARK: - Gentle Freehand Curve Smoothing

public enum StrokeRecognitionResult: Equatable, Sendable {
    /// Jitter-reduced, gently smoothed freehand curve preserving the user's natural hand-drawn shape.
    case smoothedFreehand(AnnotationItem)
}

public enum StrokePathProcessor {
    /// Gently denoises and smooths a completed freehand stroke (Shottr-style):
    /// removes mouse/trackpad jitter and sharp micro-kinks while faithfully preserving
    /// the original hand-drawn contour without replacing it with rigid geometric shapes.
    public static func process(points rawPoints: [CGPoint], style: AnnotationStyle) -> StrokeRecognitionResult {
        let cleaned = deduplicate(rawPoints, minDistance: 1.5)
        guard cleaned.count >= 3 else {
            return .smoothedFreehand(.freehand(cleaned.isEmpty ? rawPoints : cleaned, style))
        }

        let totalLen = polylineLength(cleaned)
        guard totalLen >= 4.0 else {
            return .smoothedFreehand(.freehand(cleaned, style))
        }

        let smoothedPoints = smoothFreehandPoints(cleaned, strokeWidth: style.strokeWidth, closed: false)
        return .smoothedFreehand(.freehand(smoothedPoints, style))
    }

    // MARK: - Corner-Aware Gentle Curve Smoothing (Gaussian Denoise + Adaptive RDP + Chaikin)

    public static func smoothFreehandPoints(
        _ points: [CGPoint],
        strokeWidth: CGFloat,
        closed: Bool = false
    ) -> [CGPoint] {
        guard points.count >= 4 else { return points }

        // 1. Three gentle corner-preserving Gaussian passes remove high-frequency mouse tremor
        //    without shrinking loops or rounding off intentional sharp corners (e.g. checkmarks).
        var denoised = points
        for _ in 0..<3 {
            denoised = cornerAwareGaussianPass(denoised, closed: closed)
        }

        // 2. Mild adaptive RDP simplification removes medium-frequency wobble while staying tight
        //    to the original hand-drawn contour (scaled down for small strokes like checkmarks/handwriting).
        let bbox = boundingBox(of: denoised)
        let diag = hypot(bbox.width, bbox.height)
        let baseEpsilon = min(max(2.0, strokeWidth * 0.58), 3.6)
        let epsilon = min(baseEpsilon, max(0.75, diag * 0.025))

        var controlPoints = rdpSimplify(denoised, epsilon: epsilon)
        if controlPoints.count < 3 {
            // Avoid collapsing gentle freehand strokes into rigid 2-point ruler segments.
            let targetCount = min(denoised.count, max(4, Int((polylineLength(denoised) / 28.0).rounded()) + 1))
            controlPoints = resampleUniformly(denoised, count: targetCount)
        }

        // 3. Bound long simplified segments before Chaikin subdivision so straight-ish strokes meeting
        //    at a hand-drawn corner (like a box or checkmark) keep crisp corners instead of wide arcs.
        let bounded = subdivideLongSegments(controlPoints, maxSegmentLength: max(16.0, strokeWidth * 4.5))

        // 4. Two Chaikin corner-cutting passes produce C1-smooth curves with exact start/end anchors.
        var smoothed = bounded
        for _ in 0..<2 {
            smoothed = chaikinPass(smoothed, closed: closed)
        }
        return smoothed
    }

    private static func cornerAwareGaussianPass(_ points: [CGPoint], closed: Bool) -> [CGPoint] {
        let n = points.count
        guard n >= 3 else { return points }
        var out = points

        let startIdx = closed ? 0 : 1
        let endIdx = closed ? n : (n - 1)

        for i in startIdx..<endIdx {
            let prev = points[(i - 1 + n) % n]
            let curr = points[i]
            let next = points[(i + 1) % n]

            // Check larger arm angle (~2 steps away) so intentional sharp turns stay crisp
            // while high-frequency 1-sample mouse jitters still get smoothed out.
            let armPrev = points[closed ? (i - 2 + n) % n : max(0, i - 2)]
            let armNext = points[closed ? (i + 2) % n : min(n - 1, i + 2)]
            let isSharpCorner = isIntentionalCorner(prev: armPrev, curr: curr, next: armNext)

            let sideWeight: CGFloat = isSharpCorner ? 0.06 : 0.25
            let centerWeight: CGFloat = 1.0 - 2.0 * sideWeight
            out[i] = CGPoint(
                x: sideWeight * prev.x + centerWeight * curr.x + sideWeight * next.x,
                y: sideWeight * prev.y + centerWeight * curr.y + sideWeight * next.y
            )
        }
        return out
    }

    private static func subdivideLongSegments(_ points: [CGPoint], maxSegmentLength: CGFloat) -> [CGPoint] {
        guard points.count >= 2, maxSegmentLength > 1 else { return points }
        var out: [CGPoint] = [points[0]]
        out.reserveCapacity(points.count * 2)
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            let dist = hypot(b.x - a.x, b.y - a.y)
            if dist > maxSegmentLength {
                let pieces = Int(ceil(dist / maxSegmentLength))
                for k in 1...pieces {
                    let t = CGFloat(k) / CGFloat(pieces)
                    out.append(CGPoint(
                        x: a.x + (b.x - a.x) * t,
                        y: a.y + (b.y - a.y) * t
                    ))
                }
            } else {
                out.append(b)
            }
        }
        return out
    }

    private static func isIntentionalCorner(prev: CGPoint, curr: CGPoint, next: CGPoint) -> Bool {
        let v1x = curr.x - prev.x
        let v1y = curr.y - prev.y
        let v2x = next.x - curr.x
        let v2y = next.y - curr.y
        let l1 = hypot(v1x, v1y)
        let l2 = hypot(v2x, v2y)
        guard l1 >= 6.0 && l2 >= 6.0 else { return false }
        let cosTurn = (v1x * v2x + v1y * v2y) / (l1 * l2)
        // Turning angle > ~70 degrees (cos < 0.34) indicates a deliberate corner like a checkmark apex.
        return cosTurn < 0.34
    }

    private static func rdpSimplify(_ points: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else {
            return points
        }
        var maxDist: CGFloat = 0
        var splitIndex = 0
        for i in 1..<(points.count - 1) {
            let d = perpendicularDistance(point: points[i], lineStart: first, lineEnd: last)
            if d > maxDist {
                maxDist = d
                splitIndex = i
            }
        }

        if maxDist > epsilon {
            let left = rdpSimplify(Array(points[0...splitIndex]), epsilon: epsilon)
            let right = rdpSimplify(Array(points[splitIndex..<points.count]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [first, last]
        }
    }

    private static func chaikinPass(_ points: [CGPoint], closed: Bool) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        var result: [CGPoint] = []
        result.reserveCapacity(points.count * 2)

        if closed {
            let n = points.count
            for i in 0..<n {
                let p0 = points[i]
                let p1 = points[(i + 1) % n]
                result.append(CGPoint(x: 0.75 * p0.x + 0.25 * p1.x, y: 0.75 * p0.y + 0.25 * p1.y))
                result.append(CGPoint(x: 0.25 * p0.x + 0.75 * p1.x, y: 0.25 * p0.y + 0.75 * p1.y))
            }
            if let first = result.first {
                result.append(first)
            }
        } else {
            result.append(points[0])
            for i in 0..<(points.count - 1) {
                let p0 = points[i]
                let p1 = points[i + 1]
                result.append(CGPoint(x: 0.75 * p0.x + 0.25 * p1.x, y: 0.75 * p0.y + 0.25 * p1.y))
                result.append(CGPoint(x: 0.25 * p0.x + 0.75 * p1.x, y: 0.25 * p0.y + 0.75 * p1.y))
            }
            result.append(points[points.count - 1])
        }
        return result
    }

    // MARK: - Geometry Utilities

    private static func deduplicate(_ points: [CGPoint], minDistance: CGFloat) -> [CGPoint] {
        guard let first = points.first else { return [] }
        var out: [CGPoint] = [first]
        for pt in points.dropFirst() {
            if let last = out.last, hypot(pt.x - last.x, pt.y - last.y) >= minDistance {
                out.append(pt)
            }
        }
        if let lastRaw = points.last, let lastOut = out.last,
           hypot(lastRaw.x - lastOut.x, lastRaw.y - lastOut.y) > 0.1 {
            out.append(lastRaw)
        }
        return out
    }

    private static func polylineLength(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 2 else { return 0 }
        var sum: CGFloat = 0
        for i in 1..<points.count {
            sum += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
        }
        return sum
    }

    private static func boundingBox(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func perpendicularDistance(point p: CGPoint, lineStart a: CGPoint, lineEnd b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0.0001 else { return hypot(p.x - a.x, p.y - a.y) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / len
    }

    private static func resampleUniformly(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard points.count >= 2, count >= 2 else { return points }
        let total = polylineLength(points)
        guard total > 0.001 else { return points }
        let step = total / CGFloat(count - 1)

        var result: [CGPoint] = [points[0]]
        var accumulated: CGFloat = 0
        var prev = points[0]
        var idx = 1

        while idx < points.count {
            let curr = points[idx]
            let seg = hypot(curr.x - prev.x, curr.y - prev.y)
            if accumulated + seg >= step && seg > 0.0001 {
                let ratio = (step - accumulated) / seg
                let interp = CGPoint(
                    x: prev.x + ratio * (curr.x - prev.x),
                    y: prev.y + ratio * (curr.y - prev.y)
                )
                result.append(interp)
                prev = interp
                accumulated = 0
            } else {
                accumulated += seg
                prev = curr
                idx += 1
            }
        }

        if result.count < count, let last = points.last {
            result.append(last)
        }
        return result
    }
}
