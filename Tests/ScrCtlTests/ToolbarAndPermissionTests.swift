import CoreGraphics
import Testing
@testable import ScrCtl

struct ToolbarAndPermissionTests {
    @Test func expandedToolbarPreservesTopAnchorAndEnclosesColorSubbar() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let selection = CGRect(x: 300, y: 400, width: 600, height: 320)

        let compactSize = CGSize(width: 440, height: 40)
        let expandedSize = CGSize(width: 440, height: 82)

        let compactFrame = ToolbarPlacement.computeFrame(
            selectionRect: selection,
            toolbarSize: compactSize,
            bounds: bounds
        )
        let expandedFrame = ToolbarPlacement.computeFrame(
            selectionRect: selection,
            toolbarSize: expandedSize,
            bounds: bounds
        )

        // Top edge of toolbar stays anchored cleanly 10pt below selection when expanding
        #expect(abs(compactFrame.maxY - (selection.minY - 10)) < 0.01)
        #expect(abs(expandedFrame.maxY - (selection.minY - 10)) < 0.01)

        // Expanded frame fully encloses the second-row color swatch strip at the bottom
        let colorSwatchTestPoint = CGPoint(x: expandedFrame.minX + 120, y: expandedFrame.minY + 14)
        #expect(expandedFrame.contains(colorSwatchTestPoint))
        #expect(!compactFrame.contains(colorSwatchTestPoint))
    }

    @Test func expandedToolbarFlipsAboveSelectionNearBottomEdge() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let bottomSelection = CGRect(x: 200, y: 20, width: 500, height: 300)
        let expandedSize = CGSize(width: 440, height: 82)

        let frame = ToolbarPlacement.computeFrame(
            selectionRect: bottomSelection,
            toolbarSize: expandedSize,
            bounds: bounds
        )

        #expect(frame.minY >= 8)
        #expect(frame.maxY <= bounds.height - 8)
        #expect(abs(frame.minY - (bottomSelection.maxY + 10)) < 0.01)
    }

    @Test func tallSelectionPrefersRightOrLeftOutsideBeforeFallingInside() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let toolbarSize = CGSize(width: 460, height: 38)

        // Left-half tall window (bottom 0, top 33pt below menu bar): right side has plenty of room
        let leftHalf = CGRect(x: 0, y: 0, width: 756, height: 949)
        let rightPlan = ToolbarPlacement.plan(
            selectionRect: leftHalf,
            toolbarSize: toolbarSize,
            compactHeight: 38,
            expandedHeight: 80,
            bounds: bounds
        )
        #expect(rightPlan.region == .rightOutside)
        #expect(rightPlan.isCompletelyOutsideSelection)
        #expect(!rightPlan.frame.intersects(leftHalf))
        #expect(abs(rightPlan.frame.minX - (leftHalf.maxX + 10)) < 0.01)
        #expect(rightPlan.expandsSubbarUpward)

        // Right-half tall window: right is blocked, falls back cleanly to left outside
        let rightHalf = CGRect(x: 756, y: 0, width: 756, height: 949)
        let leftPlan = ToolbarPlacement.plan(
            selectionRect: rightHalf,
            toolbarSize: toolbarSize,
            compactHeight: 38,
            expandedHeight: 80,
            bounds: bounds
        )
        #expect(leftPlan.region == .leftOutside)
        #expect(leftPlan.isCompletelyOutsideSelection)
        #expect(!leftPlan.frame.intersects(rightHalf))
        #expect(abs(leftPlan.frame.maxX - (rightHalf.minX - 10)) < 0.01)
        #expect(leftPlan.expandsSubbarUpward)
    }

    @Test func wideSelectionWithTightVerticalGapKeepsMainBarOutsideBeforeInsideFallback() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let toolbarSize = CGSize(width: 460, height: 38)

        // Wide selection with 72pt below (enough for 38pt main bar, not 80pt expanded) and 50pt above
        let wideBottomGap = CGRect(x: 120, y: 72, width: 1272, height: 860)
        let belowCompact = ToolbarPlacement.plan(
            selectionRect: wideBottomGap,
            toolbarSize: toolbarSize,
            compactHeight: 38,
            expandedHeight: 80,
            bounds: bounds
        )
        #expect(belowCompact.region == .belowCompact)
        #expect(!belowCompact.frame.intersects(wideBottomGap))
        #expect(belowCompact.expandsSubbarUpward)

        // Wide selection with 12pt below and 70pt above
        let wideTopGap = CGRect(x: 120, y: 12, width: 1272, height: 900)
        let aboveCompact = ToolbarPlacement.plan(
            selectionRect: wideTopGap,
            toolbarSize: toolbarSize,
            compactHeight: 38,
            expandedHeight: 80,
            bounds: bounds
        )
        #expect(aboveCompact.region == .aboveCompact)
        #expect(!aboveCompact.frame.intersects(wideTopGap))
        #expect(!aboveCompact.expandsSubbarUpward)

        // True full-screen / maximized window with zero exterior room on all 4 sides
        let fullWindow = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let insidePlan = ToolbarPlacement.plan(
            selectionRect: fullWindow,
            toolbarSize: toolbarSize,
            compactHeight: 38,
            expandedHeight: 80,
            bounds: bounds
        )
        #expect(insidePlan.region == .insideBottom)
        #expect(insidePlan.frame.intersects(fullWindow))
        #expect(insidePlan.expandsSubbarUpward)
    }

    @Test func manualDragClampingExpansionDirectionAndDrawingHidePredicate() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let barSize = CGSize(width: 460, height: 38)

        let clampedLow = ToolbarPlacement.clampOrigin(CGPoint(x: -50, y: -20), toolbarSize: barSize, bounds: bounds)
        #expect(clampedLow == CGPoint(x: 8, y: 8))

        let clampedHigh = ToolbarPlacement.clampOrigin(CGPoint(x: 2000, y: 1200), toolbarSize: barSize, bounds: bounds)
        #expect(clampedHigh == CGPoint(x: 1512 - 460 - 8, y: 982 - 38 - 8))

        // Near bottom edge -> expand upward so style bar stays on screen
        let bottomBar = CGRect(x: 400, y: 16, width: 460, height: 38)
        #expect(ToolbarPlacement.shouldExpandUpwardAfterManualDrag(toolbarFrame: bottomBar, subbarExtraHeight: 42, bounds: bounds))

        // In upper half -> expand downward
        let upperBar = CGRect(x: 400, y: 600, width: 460, height: 38)
        #expect(!ToolbarPlacement.shouldExpandUpwardAfterManualDrag(toolbarFrame: upperBar, subbarExtraHeight: 42, bounds: bounds))

        // Auto-hide during drawing triggers only when overlapping or flush against selection
        let selection = CGRect(x: 200, y: 200, width: 600, height: 400)
        let outsideBelow = CGRect(x: 340, y: 152, width: 460, height: 38) // 10pt below selection
        let insideOverlap = CGRect(x: 320, y: 214, width: 460, height: 38)
        #expect(!ToolbarPlacement.shouldHideDuringDrawing(toolbarFrame: outsideBelow, selectionRect: selection))
        #expect(ToolbarPlacement.shouldHideDuringDrawing(toolbarFrame: insideOverlap, selectionRect: selection))
    }

    @Test func permissionSettingsURLsAreDefinedForAllKinds() {
        for kind in PermissionKind.allCases {
            #expect(kind.systemSettingsURL != nil)
        }
    }
}
