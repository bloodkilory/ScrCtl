import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

public enum ClipboardService {
    /// Silently writes a `CGImage` to the general pasteboard as PNG + TIFF without activating the app.
    @MainActor
    @discardableResult
    public static func copyImage(_ image: CGImage) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        if let pngData = FileSaveService.pngData(from: image) {
            item.setData(pngData, forType: .png)
        }
        let nsImage = NSImage(
            cgImage: image,
            size: NSSize(width: image.width, height: image.height)
        )
        if let tiffData = nsImage.tiffRepresentation {
            item.setData(tiffData, forType: .tiff)
        }
        return pasteboard.writeObjects([item])
    }

    /// Silently writes a file URL (e.g. `.mp4` recording) to the general pasteboard so `Cmd+V`
    /// works directly in WeChat, Feishu, Slack, DingTalk, and Finder.
    @MainActor
    @discardableResult
    public static func copyFileURL(_ url: URL) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }

    /// Silently writes plain UTF-8 text to the general pasteboard without activating the app.
    @MainActor
    @discardableResult
    public static func copyText(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
