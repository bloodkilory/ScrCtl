import AppKit
import CoreGraphics
import Foundation

public enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case rectangle
    case ellipse
    case line
    case arrow
    case freehand
    case mosaic
    case text

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rectangle: return "矩形"
        case .ellipse: return "椭圆"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .freehand: return "画笔（温和曲线平滑）"
        case .mosaic: return "马赛克"
        case .text: return "文字"
        }
    }

    public var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .freehand: return "pencil.tip"
        case .mosaic: return "checkerboard.rectangle"
        case .text: return "textformat"
        }
    }

    public var usesColorPalette: Bool {
        self != .mosaic
    }

    public var usesFontSize: Bool {
        self == .text
    }
}

public struct AnnotationColor: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let hex: Int
    public let name: String

    public var nsColor: NSColor { NSColor(hex: hex) }
    public var cgColor: CGColor { nsColor.cgColor }

    public static let palette: [AnnotationColor] = [
        AnnotationColor(id: "crimson", hex: 0xEF4444, name: "朱红"),
        AnnotationColor(id: "amber", hex: 0xF59E0B, name: "琥珀"),
        AnnotationColor(id: "emerald", hex: 0x22C55E, name: "翠绿"),
        AnnotationColor(id: "cobalt", hex: 0x3B82F6, name: "钴蓝"),
        AnnotationColor(id: "ivory", hex: 0xF5F2EB, name: "象牙白"),
        AnnotationColor(id: "ink", hex: 0x141312, name: "暗炭黑"),
    ]
}

public struct AnnotationStyle: Equatable, Sendable {
    public var color: AnnotationColor
    public var strokeWidth: CGFloat
    public var fontSize: CGFloat

    public static let strokeRange: ClosedRange<CGFloat> = 1.0...16.0
    public static let fontSizeRange: ClosedRange<CGFloat> = 10.0...48.0

    public static let strokePresets: [CGFloat] = [2.0, 4.0, 7.0]
    public static let fontSizePresets: [CGFloat] = [14.0, 18.0, 24.0]
    public static let mosaicBrushPresets: [CGFloat] = [12.0, 20.0, 32.0]

    public init(
        color: AnnotationColor = AnnotationColor.palette[0],
        strokeWidth: CGFloat = 3.0,
        fontSize: CGFloat = 18.0
    ) {
        self.color = color
        self.strokeWidth = min(max(strokeWidth, Self.strokeRange.lowerBound), Self.strokeRange.upperBound)
        self.fontSize = min(max(fontSize, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
    }
}

public enum AnnotationItem: Equatable, Sendable {
    case rect(CGRect, AnnotationStyle)
    case ellipse(CGRect, AnnotationStyle)
    case line(CGPoint, CGPoint, AnnotationStyle)
    case arrow(CGPoint, CGPoint, AnnotationStyle)
    case freehand([CGPoint], AnnotationStyle)
    case mosaic([CGPoint], brushSize: CGFloat)
    case text(origin: CGPoint, content: String, style: AnnotationStyle)
}

public struct AnnotationDocument: Equatable, Sendable {
    private enum HistoryStep: Equatable, Sendable {
        case append(AnnotationItem)
        case replaceLast(previous: AnnotationItem, replacement: AnnotationItem)
    }

    public private(set) var items: [AnnotationItem] = []
    private var undoSteps: [HistoryStep] = []
    private var redoSteps: [HistoryStep] = []

    public init(items: [AnnotationItem] = []) {
        self.items = items
        self.undoSteps = items.map { .append($0) }
    }

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }
    public var undoCount: Int { undoSteps.count }

    public mutating func push(_ item: AnnotationItem) {
        items.append(item)
        undoSteps.append(.append(item))
        redoSteps.removeAll()
    }

    /// Commits a smart-recognized shape with two-step undo support:
    /// - 1st Undo reverts `smart` back to the user's `raw` smoothed freehand curve.
    /// - 2nd Undo removes the stroke entirely.
    public mutating func pushSmartReplaced(raw: AnnotationItem, smart: AnnotationItem) {
        items.append(smart)
        undoSteps.append(.append(raw))
        undoSteps.append(.replaceLast(previous: raw, replacement: smart))
        redoSteps.removeAll()
    }

    @discardableResult
    public mutating func undo() -> AnnotationItem? {
        guard let step = undoSteps.popLast() else { return nil }
        redoSteps.append(step)
        switch step {
        case let .append(item):
            if !items.isEmpty {
                items.removeLast()
            }
            return item
        case let .replaceLast(previous, replacement):
            if !items.isEmpty {
                items[items.count - 1] = previous
            }
            return replacement
        }
    }

    @discardableResult
    public mutating func redo() -> AnnotationItem? {
        guard let step = redoSteps.popLast() else { return nil }
        undoSteps.append(step)
        switch step {
        case let .append(item):
            items.append(item)
            return item
        case let .replaceLast(_, replacement):
            if !items.isEmpty {
                items[items.count - 1] = replacement
            }
            return replacement
        }
    }

    public mutating func clear() {
        items.removeAll()
        undoSteps.removeAll()
        redoSteps.removeAll()
    }
}
