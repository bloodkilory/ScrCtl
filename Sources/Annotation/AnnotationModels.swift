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
    case signature

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rectangle: return L10n.tr("tool.rectangle")
        case .ellipse: return L10n.tr("tool.ellipse")
        case .line: return L10n.tr("tool.line")
        case .arrow: return L10n.tr("tool.arrow")
        case .freehand: return L10n.tr("tool.freehand")
        case .mosaic: return L10n.tr("tool.mosaic")
        case .text: return L10n.tr("tool.text")
        case .signature: return L10n.tr("tool.signature")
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
        case .signature: return "signature"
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
    private let fallbackName: String

    public init(id: String, hex: Int, name: String) {
        self.id = id
        self.hex = hex
        self.fallbackName = name
    }

    public var name: String {
        let key = "color.\(id)"
        let localized = L10n.tr(key)
        return localized == key ? fallbackName : localized
    }

    public var nsColor: NSColor { NSColor(hex: hex) }
    public var cgColor: CGColor { nsColor.cgColor }

    public static let palette: [AnnotationColor] = [
        AnnotationColor(id: "crimson", hex: 0xEF4444, name: "Crimson"),
        AnnotationColor(id: "amber", hex: 0xF59E0B, name: "Amber"),
        AnnotationColor(id: "emerald", hex: 0x22C55E, name: "Emerald"),
        AnnotationColor(id: "cobalt", hex: 0x3B82F6, name: "Cobalt"),
        AnnotationColor(id: "ivory", hex: 0xF5F2EB, name: "Ivory"),
        AnnotationColor(id: "ink", hex: 0x141312, name: "Charcoal"),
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

public struct PlacedSignature: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let signatureID: UUID
    public let strokes: [SignatureStroke]
    public let aspectRatio: CGFloat
    public var rect: CGRect
    public var color: AnnotationColor
    public var strokeWidth: CGFloat

    public init(
        id: UUID = UUID(),
        signatureID: UUID,
        strokes: [SignatureStroke],
        aspectRatio: CGFloat,
        rect: CGRect,
        color: AnnotationColor,
        strokeWidth: CGFloat
    ) {
        self.id = id
        self.signatureID = signatureID
        self.strokes = strokes
        self.aspectRatio = min(max(aspectRatio, 0.35), 10.0)
        self.rect = rect
        self.color = color
        self.strokeWidth = strokeWidth
    }

    public init(signature: SavedSignature, rect: CGRect, color: AnnotationColor, strokeWidth: CGFloat) {
        self.init(
            signatureID: signature.id,
            strokes: signature.strokes,
            aspectRatio: signature.aspectRatio,
            rect: rect,
            color: color,
            strokeWidth: strokeWidth
        )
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
    case signature(PlacedSignature)
}

public struct AnnotationDocument: Equatable, Sendable {
    private enum HistoryStep: Equatable, Sendable {
        case append(AnnotationItem)
        case replaceLast(previous: AnnotationItem, replacement: AnnotationItem)
        case replaceAt(index: Int, previous: AnnotationItem, replacement: AnnotationItem)
        case removeAt(index: Int, item: AnnotationItem)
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

    /// Updates an existing item live during interactive move/resize without pushing intermediate undo steps.
    public mutating func replaceInPlaceWithoutHistory(at index: Int, with replacement: AnnotationItem) {
        guard items.indices.contains(index) else { return }
        items[index] = replacement
    }

    /// Records a single undoable edit after an in-place interactive move/resize/restyle completes.
    public mutating func commitInPlaceChange(at index: Int, from previous: AnnotationItem, to replacement: AnnotationItem) {
        guard items.indices.contains(index), previous != replacement else { return }
        items[index] = replacement
        undoSteps.append(.replaceAt(index: index, previous: previous, replacement: replacement))
        redoSteps.removeAll()
    }

    /// Replaces an existing item with an immediate single undo step (e.g. changing ink color).
    public mutating func update(at index: Int, to replacement: AnnotationItem) {
        guard items.indices.contains(index) else { return }
        let previous = items[index]
        guard previous != replacement else { return }
        items[index] = replacement
        undoSteps.append(.replaceAt(index: index, previous: previous, replacement: replacement))
        redoSteps.removeAll()
    }

    /// Updates a placed signature's style (color/strokeWidth) while coalescing continuous slider adjustments
    /// on the same signature into a single clean undo step.
    public mutating func updateSignatureStyleCoalescing(at index: Int, to replacement: PlacedSignature) {
        guard items.indices.contains(index),
              case let .signature(current) = items[index],
              current != replacement else {
            return
        }
        let nextItem = AnnotationItem.signature(replacement)
        items[index] = nextItem
        redoSteps.removeAll()

        if let last = undoSteps.last,
           case let .replaceAt(lastIdx, origPrev, lastRep) = last,
           lastIdx == index,
           case let .signature(origSig) = origPrev,
           case let .signature(prevSig) = lastRep,
           origSig.id == replacement.id,
           prevSig.id == replacement.id,
           origSig.rect == prevSig.rect,
           prevSig.rect == replacement.rect {
            undoSteps[undoSteps.count - 1] = .replaceAt(index: index, previous: origPrev, replacement: nextItem)
        } else {
            undoSteps.append(.replaceAt(index: index, previous: .signature(current), replacement: nextItem))
        }
    }

    /// Removes an existing item with full undo/redo support.
    @discardableResult
    public mutating func remove(at index: Int) -> AnnotationItem? {
        guard items.indices.contains(index) else { return nil }
        let removed = items.remove(at: index)
        undoSteps.append(.removeAt(index: index, item: removed))
        redoSteps.removeAll()
        return removed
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
        case let .replaceAt(index, previous, replacement):
            if items.indices.contains(index) {
                items[index] = previous
            }
            return replacement
        case let .removeAt(index, item):
            let clamped = min(max(0, index), items.count)
            items.insert(item, at: clamped)
            return item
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
        case let .replaceAt(index, _, replacement):
            if items.indices.contains(index) {
                items[index] = replacement
            }
            return replacement
        case let .removeAt(index, item):
            if items.indices.contains(index) {
                items.remove(at: index)
            }
            return item
        }
    }

    public mutating func clear() {
        items.removeAll()
        undoSteps.removeAll()
        redoSteps.removeAll()
    }
}
