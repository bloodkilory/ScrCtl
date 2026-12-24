import AppKit
import SwiftUI

/// Fullscreen capture overlay panel that can become key to accept keyboard shortcuts & text input.
public final class KeyableOverlayPanel: NSPanel {
    public var onEscapeKey: (() -> Void)?
    public var onReturnKey: (() -> Void)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown) && !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }

    public override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }
}

/// Non-activating HUD panel for recording control bar, scroll preview, and toast notifications.
/// Never steals focus or activates the app.
public final class NonActivatingHUDPanel: NSPanel {
    public init(contentRect: NSRect, level: NSWindow.Level = .screenSaver, ignoresMouseEvents: Bool = false) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        self.level = level
        self.ignoresMouseEvents = ignoresMouseEvents
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = !ignoresMouseEvents
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

/// Cursor shown over a region of a capture overlay canvas.
public enum OverlayCursorKind: Equatable, Sendable {
    case crosshair
    case arrow

    @MainActor
    public var nsCursor: NSCursor {
        switch self {
        case .crosshair: return .crosshair
        case .arrow: return .arrow
        }
    }
}

/// Splits a canvas into non-overlapping cursor regions: crosshair everywhere except the
/// floating toolbar, which gets the standard arrow (AppKit leaves overlapping cursor rects undefined).
public enum CursorRegionPlanner {
    public static func regions(bounds: CGRect, toolbarFrame: CGRect?) -> [(rect: CGRect, cursor: OverlayCursorKind)] {
        guard let toolbarFrame else {
            return [(bounds, .crosshair)]
        }
        let toolbar = toolbarFrame.intersection(bounds)
        guard !toolbar.isNull, toolbar.width > 0, toolbar.height > 0 else {
            return [(bounds, .crosshair)]
        }

        var result: [(rect: CGRect, cursor: OverlayCursorKind)] = []
        let below = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: toolbar.minY - bounds.minY)
        let above = CGRect(x: bounds.minX, y: toolbar.maxY, width: bounds.width, height: bounds.maxY - toolbar.maxY)
        let left = CGRect(x: bounds.minX, y: toolbar.minY, width: toolbar.minX - bounds.minX, height: toolbar.height)
        let right = CGRect(x: toolbar.maxX, y: toolbar.minY, width: bounds.maxX - toolbar.maxX, height: toolbar.height)
        for strip in [below, above, left, right] where strip.width > 0 && strip.height > 0 {
            result.append((strip, .crosshair))
        }
        result.append((toolbar, .arrow))
        return result
    }

    public static func cursor(at point: CGPoint, in regions: [(rect: CGRect, cursor: OverlayCursorKind)]) -> OverlayCursorKind? {
        regions.first { $0.rect.contains(point) }?.cursor
    }
}

/// Safely hosts SwiftUI views inside borderless `NSPanel` instances without triggering
/// macOS AppKit/SwiftUI `NSHostingView` window-resize constraint feedback loops.
@MainActor
public enum HostedPanelContent {
    public static func measure<Content: View>(_ rootView: Content) -> (host: NSHostingView<Content>, size: NSSize) {
        let host = NSHostingView(rootView: rootView)
        // Must read `fittingSize` BEFORE clearing `sizingOptions` (`[]` causes fittingSize to return zero).
        let raw = host.fittingSize
        let size = NSSize(width: max(1, ceil(raw.width)), height: max(1, ceil(raw.height)))
        host.sizingOptions = []
        return (host, size)
    }

    public static func attach<Content: View>(_ host: NSHostingView<Content>, size: NSSize, to panel: NSPanel) {
        host.sizingOptions = []
        let rounded = NSSize(width: max(1, ceil(size.width)), height: max(1, ceil(size.height)))
        let container = NSView(frame: NSRect(origin: .zero, size: rounded))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
    }

    @discardableResult
    public static func install<Content: View>(_ rootView: Content, in panel: NSPanel, fixedSize: NSSize? = nil) -> NSSize {
        if let fixedSize {
            let host = NSHostingView(rootView: rootView)
            host.sizingOptions = []
            let size = NSSize(width: max(1, ceil(fixedSize.width)), height: max(1, ceil(fixedSize.height)))
            attach(host, size: size, to: panel)
            return size
        } else {
            let (host, size) = measure(rootView)
            attach(host, size: size, to: panel)
            return size
        }
    }
}
