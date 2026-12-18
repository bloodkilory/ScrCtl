import AppKit

public enum MenuBarIcon {
    /// Crisp 18x18pt template optical viewfinder icon for macOS status bar.
    public static func idleTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { bounds in
            let rect = bounds.insetBy(dx: 2.5, dy: 2.5)
            let leg: CGFloat = 3.6

            NSColor.labelColor.setStroke()
            let brackets = NSBezierPath()
            brackets.lineWidth = 1.5
            brackets.lineCapStyle = .round
            brackets.lineJoinStyle = .round

            // Bottom-left
            brackets.move(to: NSPoint(x: rect.minX, y: rect.minY + leg))
            brackets.line(to: NSPoint(x: rect.minX, y: rect.minY))
            brackets.line(to: NSPoint(x: rect.minX + leg, y: rect.minY))
            // Bottom-right
            brackets.move(to: NSPoint(x: rect.maxX - leg, y: rect.minY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.minY + leg))
            // Top-left
            brackets.move(to: NSPoint(x: rect.minX, y: rect.maxY - leg))
            brackets.line(to: NSPoint(x: rect.minX, y: rect.maxY))
            brackets.line(to: NSPoint(x: rect.minX + leg, y: rect.maxY))
            // Top-right
            brackets.move(to: NSPoint(x: rect.maxX - leg, y: rect.maxY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.maxY - leg))
            brackets.stroke()

            // Inner reticle square + tiny center crosshair
            let inner = rect.insetBy(dx: 3.4, dy: 3.4)
            let innerPath = NSBezierPath(roundedRect: inner, xRadius: 1.0, yRadius: 1.0)
            innerPath.lineWidth = 1.25
            innerPath.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }

    /// Colored recording icon with coral-red live indicator dot.
    public static func recordingIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { bounds in
            let rect = bounds.insetBy(dx: 2.5, dy: 2.5)
            let leg: CGFloat = 3.6

            NSColor.labelColor.setStroke()
            let brackets = NSBezierPath()
            brackets.lineWidth = 1.5
            brackets.lineCapStyle = .round
            brackets.lineJoinStyle = .round

            brackets.move(to: NSPoint(x: rect.minX, y: rect.minY + leg))
            brackets.line(to: NSPoint(x: rect.minX, y: rect.minY))
            brackets.line(to: NSPoint(x: rect.minX + leg, y: rect.minY))
            brackets.move(to: NSPoint(x: rect.maxX - leg, y: rect.minY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.minY + leg))
            brackets.move(to: NSPoint(x: rect.minX, y: rect.maxY - leg))
            brackets.line(to: NSPoint(x: rect.minX, y: rect.maxY))
            brackets.line(to: NSPoint(x: rect.minX + leg, y: rect.maxY))
            brackets.move(to: NSPoint(x: rect.maxX - leg, y: rect.maxY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
            brackets.line(to: NSPoint(x: rect.maxX, y: rect.maxY - leg))
            brackets.stroke()

            DarkroomTheme.nsSemanticDanger.setFill()
            let dot = NSBezierPath(ovalIn: NSRect(x: bounds.midX - 3.2, y: bounds.midY - 3.2, width: 6.4, height: 6.4))
            dot.fill()

            return true
        }
        image.isTemplate = false
        return image
    }
}
