import CoreGraphics
import Foundation
import Testing
@testable import ScrCtl

struct SmartStrokeAndSliderTests {
    // MARK: - 1. Smart Stroke Sizing

    @Test func smartStrokeSizingScalesWithImageSizeAndGuardsTallScrollCaptures() {
        let small = SmartStrokeSizing.recommended(forLogicalSize: CGSize(width: 180, height: 140))
        let medium = SmartStrokeSizing.recommended(forLogicalSize: CGSize(width: 800, height: 500))
        let large = SmartStrokeSizing.recommended(forLogicalSize: CGSize(width: 1400, height: 1000))
        let tallScroll = SmartStrokeSizing.recommended(forLogicalSize: CGSize(width: 600, height: 5000))

        #expect(small.strokeWidth <= 2.3)
        #expect(small.fontSize <= 15)

        #expect(medium.strokeWidth > small.strokeWidth)
        #expect(large.strokeWidth > medium.strokeWidth)
        #expect(large.strokeWidth >= 5.0)
        #expect(large.fontSize >= 22)

        // Ultra-tall scrolling capture should NOT balloon to huge stroke width just because height is 5000
        #expect(tallScroll.strokeWidth < large.strokeWidth)
        #expect(tallScroll.strokeWidth <= 4.6)
    }

    // MARK: - 2. Gentle Curve Smoothing Without Aggressive Geometric Replacement

    /// Measures average turning-angle jitter along a polyline (lower = smoother curve).
    private static func averageTurningAngle(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 3 else { return 0 }
        var sum: CGFloat = 0
        var count: CGFloat = 0
        for i in 1..<(points.count - 1) {
            let v1x = points[i].x - points[i - 1].x
            let v1y = points[i].y - points[i - 1].y
            let v2x = points[i + 1].x - points[i].x
            let v2y = points[i + 1].y - points[i].y
            let l1 = hypot(v1x, v1y)
            let l2 = hypot(v2x, v2y)
            guard l1 > 0.001, l2 > 0.001 else { continue }
            let cosA = min(max((v1x * v2x + v1y * v2y) / (l1 * l2), -1.0), 1.0)
            sum += acos(cosA)
            count += 1
        }
        return count > 0 ? sum / count : 0
    }

    @Test func handDrawnLineStaysFreehandWithReducedJitterAndPreservedEndpoints() {
        let style = AnnotationStyle(strokeWidth: 3.0)
        var points: [CGPoint] = []
        // Jittery hand-drawn underline with gentle natural arch
        for i in 0...40 {
            let t = CGFloat(i) / 40.0
            let x = 40 + t * 240
            let jitter = (i % 2 == 0 ? 1.8 : -1.8) + sin(t * 25) * 1.4
            let y = 120 + sin(t * .pi) * 5.0 + jitter
            points.append(CGPoint(x: x, y: y))
        }

        let result = StrokePathProcessor.process(points: points, style: style)
        if case let .smoothedFreehand(.freehand(smoothed, _)) = result {
            #expect(smoothed.count >= 4)
            #expect(smoothed.first == points.first)
            #expect(smoothed.last == points.last)
            #expect(Self.averageTurningAngle(smoothed) < Self.averageTurningAngle(points) * 0.35)
        } else {
            Issue.record("Expected smoothed freehand curve (no rigid line replacement), got \(result)")
        }
    }

    @Test func handDrawnCircleAndOvalStayNaturalFreehandCurvesInsteadOfGeometricEllipses() {
        let style = AnnotationStyle(strokeWidth: 3.5)
        let cx: CGFloat = 260
        let cy: CGFloat = 140
        let rx: CGFloat = 115
        let ry: CGFloat = 42
        var points: [CGPoint] = []
        // Natural hand-drawn loop with slight wobble and imperfect oval contour
        let steps = 68
        for i in 0...steps {
            let theta = CGFloat(i) / CGFloat(steps) * (2.05 * .pi)
            let wobbleX = sin(theta * 17) * 2.4 + sin(theta * 2) * 7.0
            let wobbleY = cos(theta * 19) * 2.1 + cos(theta * 3) * 4.5
            points.append(CGPoint(
                x: cx + cos(theta) * rx + wobbleX,
                y: cy + sin(theta) * ry + wobbleY
            ))
        }

        let result = StrokePathProcessor.process(points: points, style: style)
        if case let .smoothedFreehand(.freehand(smoothed, _)) = result {
            #expect(smoothed.count >= 12)
            #expect(smoothed.first == points.first)
            #expect(smoothed.last == points.last)
            // High-frequency tremor is reduced while staying faithful to the hand-drawn shape
            #expect(Self.averageTurningAngle(smoothed) < Self.averageTurningAngle(points) * 0.5)
        } else {
            Issue.record("Expected hand-drawn oval to stay a smoothed freehand curve, got \(result)")
        }
    }

    @Test func handDrawnBoxAndCheckmarkStayFreehandAndPreserveCorners() {
        let style = AnnotationStyle(strokeWidth: 3.0)

        // 1. Hand-drawn box keeps its freehand character and corners stay close to original corners
        var boxPoints: [CGPoint] = []
        func addEdge(from a: CGPoint, to b: CGPoint, steps: Int) {
            for i in 0..<steps {
                let t = CGFloat(i) / CGFloat(steps)
                let jitter = sin(t * .pi * 7) * 1.8
                boxPoints.append(CGPoint(
                    x: a.x + (b.x - a.x) * t + jitter,
                    y: a.y + (b.y - a.y) * t - jitter * 0.7
                ))
            }
        }
        let tl = CGPoint(x: 50, y: 50)
        let tr = CGPoint(x: 230, y: 50)
        let br = CGPoint(x: 230, y: 150)
        let bl = CGPoint(x: 50, y: 150)
        addEdge(from: tl, to: tr, steps: 20)
        addEdge(from: tr, to: br, steps: 14)
        addEdge(from: br, to: bl, steps: 20)
        addEdge(from: bl, to: CGPoint(x: 52, y: 53), steps: 14)

        let boxResult = StrokePathProcessor.process(points: boxPoints, style: style)
        if case let .smoothedFreehand(.freehand(smoothedBox, _)) = boxResult {
            #expect(smoothedBox.count >= 12)
            // Top-right corner must not be excessively rounded away by Chaikin
            let nearestToTR = smoothedBox.map { hypot($0.x - tr.x, $0.y - tr.y) }.min() ?? 999
            #expect(nearestToTR < 10.0, "Top-right corner deviated too far: \(nearestToTR)")
        } else {
            Issue.record("Expected hand-drawn box to stay smoothed freehand, got \(boxResult)")
        }

        // 2. Checkmark stays freehand and keeps its sharp apex close to (70, 140)
        var checkPoints: [CGPoint] = []
        for i in 0...12 {
            let t = CGFloat(i) / 12.0
            checkPoints.append(CGPoint(x: 40 + t * 30, y: 100 + t * 40))
        }
        for i in 1...18 {
            let t = CGFloat(i) / 18.0
            checkPoints.append(CGPoint(x: 70 + t * 75, y: 140 - t * 90))
        }
        let checkResult = StrokePathProcessor.process(points: checkPoints, style: style)
        if case let .smoothedFreehand(.freehand(smoothedCheck, _)) = checkResult {
            #expect(smoothedCheck.count >= 6)
            let nearestToApex = smoothedCheck.map { hypot($0.x - 70, $0.y - 140) }.min() ?? 999
            #expect(nearestToApex < 8.0, "Checkmark apex rounded too much: \(nearestToApex)")
        } else {
            Issue.record("Checkmark must stay smoothed freehand, got \(checkResult)")
        }

        // 3. Sine wave with jitter stays freehand and smoother
        var wave: [CGPoint] = []
        for i in 0...44 {
            let t = CGFloat(i) / 44.0
            wave.append(CGPoint(x: 20 + t * 220, y: 100 + sin(t * .pi * 3) * 35 + sin(t * 31) * 2.0))
        }
        let waveResult = StrokePathProcessor.process(points: wave, style: style)
        if case let .smoothedFreehand(.freehand(smoothedWave, _)) = waveResult {
            #expect(Self.averageTurningAngle(smoothedWave) < Self.averageTurningAngle(wave) * 0.5)
        } else {
            Issue.record("Wave curve must remain smoothed freehand, got \(waveResult)")
        }
    }

    @Test func singleClickDotAndVeryShortStrokeArePreserved() {
        let style = AnnotationStyle(strokeWidth: 3.0)
        let dot = StrokePathProcessor.process(points: [CGPoint(x: 50, y: 50)], style: style)
        #expect(dot == .smoothedFreehand(.freehand([CGPoint(x: 50, y: 50)], style)))

        let tiny = StrokePathProcessor.process(points: [CGPoint(x: 10, y: 10), CGPoint(x: 12, y: 11)], style: style)
        if case let .smoothedFreehand(.freehand(pts, _)) = tiny {
            #expect(pts.count == 2)
        } else {
            Issue.record("Short stroke should stay freehand")
        }
    }

    // MARK: - 3. Document History & Single-Step Freehand Undo

    @Test func twoStepUndoRevertsSmartShapeToRawFreehandThenRemovesAndSyncsEditorHistory() {
        let style = AnnotationStyle(strokeWidth: 3.0)
        let raw = AnnotationItem.freehand([CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 10), CGPoint(x: 90, y: 90)], style)
        let smart = AnnotationItem.ellipse(CGRect(x: 10, y: 10, width: 80, height: 80), style)

        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let img = ctx.makeImage()!

        var history = ImageEditorHistory(baseImage: img, referenceSize: CGSize(width: 100, height: 100))
        var doc = history.currentDocument
        doc.pushSmartReplaced(raw: raw, smart: smart)
        history.recordAnnotationDocumentChange(doc)

        #expect(history.currentDocument.items == [smart])
        #expect(history.isDirty)
        #expect(history.canUndo)

        // 1st Undo: reverts smart ellipse back to original hand-drawn curve
        _ = history.undo()
        #expect(history.currentDocument.items == [raw])
        #expect(history.isDirty) // still dirty because raw freehand stroke remains
        #expect(history.canUndo)
        #expect(history.canRedo)

        // Redo restores smart ellipse
        _ = history.redo()
        #expect(history.currentDocument.items == [smart])

        // Undo twice completely removes stroke and restores clean state
        _ = history.undo()
        _ = history.undo()
        #expect(history.currentDocument.items.isEmpty)
        #expect(!history.canUndo)
        #expect(!history.isDirty)
    }

    // MARK: - 7. ToolbarViewModel Continuous Slider Auto/Manual Lifecycle

    @MainActor
    @Test func toolbarViewModelAdaptsAutoSizingRespectsManualOverrideAndResetsCleanly() {
        let model = ToolbarViewModel(showScrollButton: false, showPinButton: true, showImageTransformTools: true)
        var lastEmitted: AnnotationStyle?
        model.onStyleChanged = { lastEmitted = $0 }

        // Large image sets larger auto stroke & font
        model.applyRecommendedSizing(forLogicalSize: CGSize(width: 1300, height: 900))
        let largeRecStroke = model.recommendedStrokeWidth
        #expect(model.isUsingAutoStrokeWidth)
        #expect(abs(model.style.strokeWidth - largeRecStroke) < 0.01)
        #expect(lastEmitted?.strokeWidth == largeRecStroke)

        // Manual slider drag overrides auto
        model.setManualStrokeWidth(9.4)
        #expect(!model.isUsingAutoStrokeWidth)
        #expect(abs(model.style.strokeWidth - 9.4) < 0.01)

        // After cropping to small image, recommended updates, but manual value is respected
        model.applyRecommendedSizing(forLogicalSize: CGSize(width: 220, height: 180))
        let smallRecStroke = model.recommendedStrokeWidth
        #expect(smallRecStroke < largeRecStroke)
        #expect(abs(model.style.strokeWidth - 9.4) < 0.01)

        // Clicking Auto reset snaps to the new cropped image's recommended stroke
        model.resetStrokeWidthToAuto()
        #expect(model.isUsingAutoStrokeWidth)
        #expect(abs(model.style.strokeWidth - smallRecStroke) < 0.01)
    }
}
