import CoreGraphics
import Foundation
import Observation

/// A single normalized point inside a vector signature stroke (`x, y ∈ [0, 1]`, top-left origin).
public struct SignaturePoint: Codable, Equatable, Hashable, Sendable {
    public let x: CGFloat
    public let y: CGFloat
    /// Relative stroke thickness factor derived from drawing velocity (`0.55...1.30`).
    public let widthFactor: CGFloat

    public init(x: CGFloat, y: CGFloat, widthFactor: CGFloat = 1.0) {
        self.x = x
        self.y = y
        self.widthFactor = min(max(widthFactor, 0.45), 1.45)
    }
}

/// A single continuous pen stroke inside a saved signature (supports single-point dots for Chinese strokes).
public struct SignatureStroke: Codable, Equatable, Hashable, Sendable {
    public let points: [SignaturePoint]

    public init(points: [SignaturePoint]) {
        self.points = points
    }
}

/// Timestamped raw point collected from macOS trackpad indirect touches or mouse drag input.
public struct RawSignatureSample: Equatable, Sendable {
    public let point: CGPoint
    public let timestamp: TimeInterval

    public init(point: CGPoint, timestamp: TimeInterval = 0) {
        self.point = point
        self.timestamp = timestamp
    }
}

/// Resolution-independent, normalized multi-stroke vector signature persisted in the user's library.
public struct SavedSignature: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let strokes: [SignatureStroke]
    /// Natural `width / height` ratio of the signature's tight bounding box.
    public let aspectRatio: CGFloat

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        strokes: [SignatureStroke],
        aspectRatio: CGFloat
    ) {
        self.id = id
        self.createdAt = createdAt
        self.strokes = strokes
        self.aspectRatio = min(max(aspectRatio, 0.35), 10.0)
    }

    public var isEmpty: Bool {
        strokes.allSatisfy { $0.points.isEmpty }
    }

    /// Smooths, velocity-weights, and tightly normalizes raw strokes into `[0, 1] × [0, 1]`
    /// while preserving the signature's natural physical aspect ratio.
    public static func makeNormalized(
        from rawStrokes: [[RawSignatureSample]],
        canvasSize: CGSize
    ) -> SavedSignature? {
        let nonEmpty = rawStrokes.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return nil }

        let refW = max(1.0, canvasSize.width)
        let refH = max(1.0, canvasSize.height)
        let minStep = max(1.0, min(refW, refH) * 0.004)

        var processedStrokes: [[(point: CGPoint, weight: CGFloat)]] = []
        processedStrokes.reserveCapacity(nonEmpty.count)

        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for stroke in nonEmpty {
            let deduped = deduplicateSamples(stroke, minDistance: minStep)
            guard !deduped.isEmpty else { continue }

            let weighted: [(point: CGPoint, weight: CGFloat)]
            if deduped.count == 1 {
                weighted = [(deduped[0].point, 1.05)]
            } else {
                let rawWeights = computeVelocityWeights(deduped, referenceSpan: max(refW, refH))
                weighted = smoothWeightedStroke(deduped.map(\.point), weights: rawWeights)
            }

            for item in weighted {
                if item.point.x < minX { minX = item.point.x }
                if item.point.x > maxX { maxX = item.point.x }
                if item.point.y < minY { minY = item.point.y }
                if item.point.y > maxY { maxY = item.point.y }
            }
            processedStrokes.append(weighted)
        }

        guard !processedStrokes.isEmpty, minX.isFinite, maxX.isFinite, minY.isFinite, maxY.isFinite else {
            return nil
        }

        let rawW = maxX - minX
        let rawH = maxY - minY
        // Reject tiny accidental micro-taps (< 6pt total extent) unless multiple distinct strokes were drawn
        if rawW < 6.0 && rawH < 6.0 && processedStrokes.count < 2 {
            return nil
        }

        // Guard against degenerate 1D strokes (e.g. a purely horizontal or vertical stroke)
        let minDim = max(12.0, max(rawW, rawH) * 0.14)
        let boxW = max(rawW, minDim)
        let boxH = max(rawH, minDim)
        let originX = minX - (boxW - rawW) * 0.5
        let originY = minY - (boxH - rawH) * 0.5

        let normalizedStrokes: [SignatureStroke] = processedStrokes.map { stroke in
            let pts = stroke.map { sample -> SignaturePoint in
                let nx = min(max((sample.point.x - originX) / boxW, 0.0), 1.0)
                let ny = min(max((sample.point.y - originY) / boxH, 0.0), 1.0)
                return SignaturePoint(x: nx, y: ny, widthFactor: sample.weight)
            }
            return SignatureStroke(points: pts)
        }

        let aspect = min(max(boxW / boxH, 0.35), 10.0)
        return SavedSignature(strokes: normalizedStrokes, aspectRatio: aspect)
    }

    /// Convenience helper for raw point strokes without timestamps (e.g. mouse input or unit tests).
    public static func makeNormalized(
        fromSimpleStrokes rawStrokes: [[CGPoint]],
        canvasSize: CGSize
    ) -> SavedSignature? {
        let sampled = rawStrokes.map { stroke in
            stroke.enumerated().map { idx, pt in
                RawSignatureSample(point: pt, timestamp: Double(idx) * 0.012)
            }
        }
        return makeNormalized(from: sampled, canvasSize: canvasSize)
    }

    private static func deduplicateSamples(
        _ samples: [RawSignatureSample],
        minDistance: CGFloat
    ) -> [RawSignatureSample] {
        guard let first = samples.first else { return [] }
        var out: [RawSignatureSample] = [first]
        out.reserveCapacity(samples.count)
        for sample in samples.dropFirst() {
            if let last = out.last,
               hypot(sample.point.x - last.point.x, sample.point.y - last.point.y) >= minDistance {
                out.append(sample)
            }
        }
        if let lastRaw = samples.last, let lastOut = out.last,
           hypot(lastRaw.point.x - lastOut.point.x, lastRaw.point.y - lastOut.point.y) > 0.25 {
            out.append(lastRaw)
        }
        return out
    }

    private static func computeVelocityWeights(
        _ samples: [RawSignatureSample],
        referenceSpan: CGFloat
    ) -> [CGFloat] {
        let n = samples.count
        guard n >= 2 else { return Array(repeating: 1.0, count: n) }

        var rawWeights = [CGFloat](repeating: 1.0, count: n)
        let normSpeedBase = max(120.0, referenceSpan * 1.6)

        for i in 0..<n {
            let prev = samples[max(0, i - 1)]
            let next = samples[min(n - 1, i + 1)]
            let dist = hypot(next.point.x - prev.point.x, next.point.y - prev.point.y)
            let dt = max(0.004, next.timestamp - prev.timestamp)
            let speed = dist / CGFloat(dt)
            let t = min(max(speed / normSpeedBase, 0.0), 1.0)
            // Slower strokes feel richer (~1.22), fast sweeps taper gently (~0.62)
            var weight = 1.22 - t * 0.60
            // Subtle end-of-stroke taper for natural handwritten flicks
            if i == n - 1 && n >= 4 {
                weight = min(weight, 0.68)
            } else if i == 0 && n >= 4 {
                weight = min(max(weight, 0.92), 1.15)
            }
            rawWeights[i] = weight
        }

        // Smooth weights across 2 passes so thickness transitions stay silky
        var smoothed = rawWeights
        for _ in 0..<2 {
            var next = smoothed
            for i in 1..<(n - 1) {
                next[i] = 0.25 * smoothed[i - 1] + 0.50 * smoothed[i] + 0.25 * smoothed[i + 1]
            }
            smoothed = next
        }
        return smoothed
    }

    /// Corner-preserving gentle denoising + single Chaikin pass tailored to handwritten calligraphy
    /// (preserves tight Chinese hooks/turns while eliminating trackpad sensor jitter).
    private static func smoothWeightedStroke(
        _ points: [CGPoint],
        weights: [CGFloat]
    ) -> [(point: CGPoint, weight: CGFloat)] {
        let n = points.count
        guard n >= 3 else {
            return zip(points, weights).map { ($0, $1) }
        }

        var pts = points
        for _ in 0..<2 {
            var next = pts
            for i in 1..<(n - 1) {
                let prev = pts[i - 1]
                let curr = pts[i]
                let nxt = pts[i + 1]
                let v1x = curr.x - prev.x
                let v1y = curr.y - prev.y
                let v2x = nxt.x - curr.x
                let v2y = nxt.y - curr.y
                let l1 = hypot(v1x, v1y)
                let l2 = hypot(v2x, v2y)
                let isCorner: Bool
                if l1 > 2.0 && l2 > 2.0 {
                    let cosAngle = (v1x * v2x + v1y * v2y) / (l1 * l2)
                    isCorner = cosAngle < 0.35
                } else {
                    isCorner = false
                }
                let side: CGFloat = isCorner ? 0.05 : 0.22
                let mid: CGFloat = 1.0 - 2.0 * side
                next[i] = CGPoint(
                    x: side * prev.x + mid * curr.x + side * nxt.x,
                    y: side * prev.y + mid * curr.y + side * nxt.y
                )
            }
            pts = next
        }

        guard pts.count >= 4 else {
            return zip(pts, weights).map { ($0, $1) }
        }

        // One light Chaikin subdivision pass keeps curves organic without over-inflating point count
        var out: [(point: CGPoint, weight: CGFloat)] = []
        out.reserveCapacity(pts.count * 2)
        out.append((pts[0], weights[0]))
        for i in 0..<(pts.count - 1) {
            let p0 = pts[i]
            let p1 = pts[i + 1]
            let w0 = weights[i]
            let w1 = weights[i + 1]
            out.append((
                CGPoint(x: 0.75 * p0.x + 0.25 * p1.x, y: 0.75 * p0.y + 0.25 * p1.y),
                0.75 * w0 + 0.25 * w1
            ))
            out.append((
                CGPoint(x: 0.25 * p0.x + 0.75 * p1.x, y: 0.25 * p0.y + 0.75 * p1.y),
                0.25 * w0 + 0.75 * w1
            ))
        }
        out.append((pts[pts.count - 1], weights[weights.count - 1]))
        return out
    }
}

/// Persistent multi-signature repository backed by JSON in Application Support.
@MainActor
@Observable
public final class SignatureLibraryStore {
    public static let shared = SignatureLibraryStore()

    public private(set) var signatures: [SavedSignature] = []
    public var selectedSignatureID: UUID?

    private let storageURL: URL

    public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("ScrCtl", isDirectory: true)
            .appendingPathComponent("signatures.json")
    }

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL ?? Self.defaultStorageURL
        load()
    }

    public var selectedSignature: SavedSignature? {
        if let id = selectedSignatureID, let found = signatures.first(where: { $0.id == id }) {
            return found
        }
        return signatures.first
    }

    public func signature(for id: UUID) -> SavedSignature? {
        signatures.first { $0.id == id }
    }

    public func add(_ signature: SavedSignature) {
        guard !signature.isEmpty else { return }
        signatures.removeAll { $0.id == signature.id }
        signatures.insert(signature, at: 0)
        selectedSignatureID = signature.id
        persist()
    }

    public func delete(id: UUID) {
        signatures.removeAll { $0.id == id }
        if selectedSignatureID == id {
            selectedSignatureID = signatures.first?.id
        }
        persist()
    }

    public func select(id: UUID?) {
        selectedSignatureID = id
    }

    public func reload() {
        load()
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([SavedSignature].self, from: data) else {
            signatures = []
            selectedSignatureID = nil
            return
        }
        signatures = decoded.filter { !$0.isEmpty }
        if let sel = selectedSignatureID, signatures.contains(where: { $0.id == sel }) {
            return
        }
        selectedSignatureID = signatures.first?.id
    }

    private func persist() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(signatures) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}
