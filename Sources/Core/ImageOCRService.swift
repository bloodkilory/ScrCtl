import CoreGraphics
import Foundation
@preconcurrency import Vision
@preconcurrency import VisionKit

/// A single recognized line of text with its normalized bounding box in bottom-left origin coordinates
/// (`[0, 1] x [0, 1]`, matching both Vision and AppKit view coordinate direction).
public struct RecognizedTextLine: Equatable, Sendable {
    public let text: String
    public let normalizedBoundingBox: CGRect

    public init(text: String, normalizedBoundingBox: CGRect) {
        self.text = text
        self.normalizedBoundingBox = normalizedBoundingBox
    }
}

/// Result of running offline OCR on a pinned screenshot.
@MainActor
public struct PinnedImageOCRResult {
    /// Native VisionKit analysis ready to be assigned directly to `ImageAnalysisOverlayView.analysis`.
    public let visionKitAnalysis: ImageAnalysis?
    /// Recognized text lines from Vision fallback (or supplementary query).
    public let fallbackLines: [RecognizedTextLine]
    /// Full recognized text across the image, trimmed of leading/trailing whitespace.
    public let fullText: String

    public var hasText: Bool {
        !fullText.isEmpty
    }

    public init(
        visionKitAnalysis: ImageAnalysis? = nil,
        fallbackLines: [RecognizedTextLine] = [],
        fullText: String
    ) {
        self.visionKitAnalysis = visionKitAnalysis
        self.fallbackLines = fallbackLines
        self.fullText = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Local offline OCR service backed by Apple `VisionKit` (`ImageAnalyzer`) on supported Macs,
/// with automatic fallback to `Vision` (`VNRecognizeTextRequest`) when Live Text is unavailable.
public enum ImageOCRService {
    /// Preferred recognition languages prioritizing Chinese (Simplified/Traditional) and English,
    /// followed by Japanese/Korean and user system languages.
    private static let priorityLocaleCandidates: [String] = [
        "zh-Hans",
        "zh-Hant",
        "en-US",
        "ja-JP",
        "ko-KR",
    ]

    /// Filters desired recognition locales against the system's supported list while preserving priority order.
    public static func preferredLocales(
        supported: [String],
        userPreferred: [String] = Locale.preferredLanguages
    ) -> [String] {
        guard !supported.isEmpty else { return [] }
        let supportedSet = Set(supported)
        var ordered: [String] = []
        var seen: Set<String> = []

        func appendIfSupported(_ raw: String) {
            if supportedSet.contains(raw), seen.insert(raw).inserted {
                ordered.append(raw)
                return
            }
            // Match base language prefix (e.g. "zh-Hans-CN" -> "zh-Hans", "en-GB" -> "en-US")
            let normalized = raw.replacingOccurrences(of: "_", with: "-")
            if supportedSet.contains(normalized), seen.insert(normalized).inserted {
                ordered.append(normalized)
                return
            }
            if let match = supported.first(where: { normalized.hasPrefix($0) || $0.hasPrefix(normalized) }),
               seen.insert(match).inserted {
                ordered.append(match)
            }
        }

        for candidate in priorityLocaleCandidates {
            appendIfSupported(candidate)
        }
        for lang in userPreferred {
            appendIfSupported(lang)
        }
        return ordered
    }

    /// Analyzes an image for interactive text selection and full-text extraction.
    /// Runs `VisionKit.ImageAnalyzer` on supported hardware and falls back to `VNRecognizeTextRequest` otherwise.
    @MainActor
    public static func analyze(image: CGImage) async -> PinnedImageOCRResult {
        if ImageAnalyzer.isSupported {
            do {
                let analyzer = ImageAnalyzer()
                var config = ImageAnalyzer.Configuration([.text])
                let locales = preferredLocales(supported: ImageAnalyzer.supportedTextRecognitionLanguages)
                if !locales.isEmpty {
                    config.locales = locales
                }
                let analysis = try await analyzer.analyze(image, orientation: .up, configuration: config)
                if Task.isCancelled {
                    return PinnedImageOCRResult(fullText: "")
                }
                let transcript = analysis.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                return PinnedImageOCRResult(
                    visionKitAnalysis: analysis,
                    fallbackLines: [],
                    fullText: transcript
                )
            } catch {
                if Task.isCancelled {
                    return PinnedImageOCRResult(fullText: "")
                }
                // Fall back seamlessly to Vision text recognition on analyzer failure.
            }
        }

        let lines = await recognizeLinesWithVision(image: image)
        if Task.isCancelled {
            return PinnedImageOCRResult(fullText: "")
        }
        let fullText = joinLines(lines)
        return PinnedImageOCRResult(
            visionKitAnalysis: nil,
            fallbackLines: lines,
            fullText: fullText
        )
    }

    /// Runs `Vision.VNRecognizeTextRequest` off the main thread and returns lines in visual reading order
    /// (top-to-bottom, left-to-right).
    public static func recognizeLinesWithVision(image: CGImage) async -> [RecognizedTextLine] {
        await Task.detached(priority: .userInitiated) {
            recognizeLinesWithVisionSync(image: image)
        }.value
    }

    /// Synchronous Vision OCR helper used by background task & deterministic unit tests.
    public static func recognizeLinesWithVisionSync(image: CGImage) -> [RecognizedTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if let supported = try? request.supportedRecognitionLanguages() {
            let locales = preferredLocales(supported: supported)
            if !locales.isEmpty {
                request.recognitionLanguages = locales
            }
        }

        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results, !observations.isEmpty else {
            return []
        }

        let rawLines: [RecognizedTextLine] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return RecognizedTextLine(
                text: text,
                normalizedBoundingBox: observation.boundingBox
            )
        }

        return sortInReadingOrder(rawLines)
    }

    /// Sorts recognized lines from top to bottom (higher `midY` first in bottom-left coordinates),
    /// grouping lines that share the same visual row from left to right.
    public static func sortInReadingOrder(_ lines: [RecognizedTextLine]) -> [RecognizedTextLine] {
        lines.sorted { lhs, rhs in
            let rowTolerance = max(lhs.normalizedBoundingBox.height, rhs.normalizedBoundingBox.height) * 0.5
            if abs(lhs.normalizedBoundingBox.midY - rhs.normalizedBoundingBox.midY) <= rowTolerance {
                return lhs.normalizedBoundingBox.minX < rhs.normalizedBoundingBox.minX
            }
            return lhs.normalizedBoundingBox.midY > rhs.normalizedBoundingBox.midY
        }
    }

    /// Joins reading-order lines into clean clipboard text, separating same-row segments with spaces
    /// and distinct rows with newlines.
    public static func joinLines(_ lines: [RecognizedTextLine]) -> String {
        guard !lines.isEmpty else { return "" }
        let sorted = sortInReadingOrder(lines)
        var result = sorted[0].text
        var previous = sorted[0]

        for line in sorted.dropFirst() {
            let rowTolerance = max(previous.normalizedBoundingBox.height, line.normalizedBoundingBox.height) * 0.5
            let sameRow = abs(previous.normalizedBoundingBox.midY - line.normalizedBoundingBox.midY) <= rowTolerance
            result += sameRow ? " " : "\n"
            result += line.text
            previous = line
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
