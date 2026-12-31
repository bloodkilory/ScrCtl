import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum FileSaveService {
    public static var defaultScreenshotDirectory: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("ScrCtl", isDirectory: true)
    }

    public static var defaultRecordingDirectory: URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
        return movies.appendingPathComponent("ScrCtl", isDirectory: true)
    }

    public static func ensureDirectoryExists(_ url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    public static func timestampedFilename(prefix: String = "ScrCtl", ext: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = formatter.string(from: Date())
        return "\(prefix)_\(stamp).\(ext)"
    }

    public static func uniqueRecordingURL(in directory: URL, ext: String = "mp4") throws -> URL {
        try ensureDirectoryExists(directory)
        let baseName = timestampedFilename(prefix: "ScrCtl_Rec", ext: ext)
        var candidate = directory.appendingPathComponent(baseName)
        let stem = (baseName as NSString).deletingPathExtension
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem)_\(index).\(ext)")
            index += 1
        }
        return candidate
    }

    public static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return data as Data
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        try writeImage(image, to: url, format: .png, atomically: true)
    }

    public static func writeImage(
        _ image: CGImage,
        to url: URL,
        format: ImageOutputFormat,
        atomically: Bool = true
    ) throws {
        let directory = url.deletingLastPathComponent()
        try ensureDirectoryExists(directory)

        let preparedImage = format.supportsAlpha ? image : flattenedOpaqueImage(from: image)
        var properties: [CFString: Any] = [:]
        if let quality = format.compressionQuality {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }

        if atomically {
            let tempName = ".scrctl-tmp-\(UUID().uuidString).\(format.fileExtension)"
            let tempURL = directory.appendingPathComponent(tempName)
            defer {
                if FileManager.default.fileExists(atPath: tempURL.path) {
                    try? FileManager.default.removeItem(at: tempURL)
                }
            }
            try writeEncodedImage(preparedImage, to: tempURL, format: format, properties: properties)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } else {
            try writeEncodedImage(preparedImage, to: url, format: format, properties: properties)
        }
    }

    private static func writeEncodedImage(
        _ image: CGImage,
        to url: URL,
        format: ImageOutputFormat,
        properties: [CFString: Any]
    ) throws {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            format.utIdentifier as CFString,
            1,
            nil
        ) else {
            throw NSError(
                domain: "ScrCtl.FileSave",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("error.save.createDest", format.displayName)]
            )
        }
        CGImageDestinationAddImage(dest, image, properties.isEmpty ? nil : (properties as CFDictionary))
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(
                domain: "ScrCtl.FileSave",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("error.save.finalize", format.displayName)]
            )
        }
    }

    /// Flattens images with alpha onto a white opaque RGB bitmap for formats like JPEG/BMP.
    private static func flattenedOpaqueImage(from image: CGImage) -> CGImage {
        let alpha = image.alphaInfo
        let hasAlpha = alpha != .none && alpha != .noneSkipFirst && alpha != .noneSkipLast
        guard hasAlpha else { return image }

        let colorSpace: CGColorSpace = {
            if let cs = image.colorSpace, cs.model == .rgb {
                return cs
            }
            return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()

        guard let ctx = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return image
        }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    @MainActor
    public static func saveImageWithPanel(_ image: CGImage, defaultDirectory: URL) -> URL? {
        let stem = (timestampedFilename(prefix: "ScrCtl", ext: "png") as NSString).deletingPathExtension
        return saveImageAsWithPanel(
            image,
            defaultDirectory: defaultDirectory,
            suggestedBaseName: stem,
            preferredFormat: .png
        )
    }

    @MainActor
    public static func saveImageAsWithPanel(
        _ image: CGImage,
        defaultDirectory: URL,
        suggestedBaseName: String,
        preferredFormat: ImageOutputFormat = .png
    ) -> URL? {
        try? ensureDirectoryExists(defaultDirectory)
        let exportFormats = ImageOutputFormat.exportableCases.filter(\.isSystemWritable)
        let initialFormat: ImageOutputFormat = exportFormats.contains(preferredFormat)
            ? preferredFormat
            : (exportFormats.first ?? .png)

        let panel = NSSavePanel()
        panel.allowedContentTypes = [initialFormat.utType]
        panel.directoryURL = defaultDirectory
        panel.nameFieldStringValue = "\(suggestedBaseName).\(initialFormat.fileExtension)"
        panel.canCreateDirectories = true
        panel.level = .floating

        let accessory = SaveFormatAccessoryController(
            panel: panel,
            formats: exportFormats.isEmpty ? [.png] : exportFormats,
            initialFormat: initialFormat
        )
        panel.accessoryView = accessory.view

        guard panel.runModal() == .OK, let chosenURL = panel.url else {
            return nil
        }

        let selectedFormat = accessory.selectedFormat
        let finalURL: URL = {
            let ext = chosenURL.pathExtension.lowercased()
            if ext.isEmpty {
                return chosenURL.appendingPathExtension(selectedFormat.fileExtension)
            }
            return chosenURL
        }()

        do {
            try writeImage(image, to: finalURL, format: selectedFormat, atomically: true)
            return finalURL
        } catch {
            return nil
        }
    }

    public static func formattedFileSize(at url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

@MainActor
private final class SaveFormatAccessoryController: NSObject {
    let view: NSView
    private weak var panel: NSSavePanel?
    private let formats: [ImageOutputFormat]
    private(set) var selectedFormat: ImageOutputFormat

    init(panel: NSSavePanel, formats: [ImageOutputFormat], initialFormat: ImageOutputFormat) {
        self.panel = panel
        self.formats = formats
        self.selectedFormat = initialFormat

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 34))
        let label = NSTextField(labelWithString: L10n.tr("save.formatLabel"))
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.translatesAutoresizingMaskIntoConstraints = false
        for format in formats {
            popup.addItem(withTitle: "\(format.displayName) (.\(format.fileExtension))")
        }
        if let idx = formats.firstIndex(of: initialFormat) {
            popup.selectItem(at: idx)
        }

        container.addSubview(label)
        container.addSubview(popup)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            popup.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 6),
            popup.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 136),
        ])

        self.view = container
        super.init()

        popup.target = self
        popup.action = #selector(handleFormatChanged(_:))
    }

    @objc private func handleFormatChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < formats.count else { return }
        selectedFormat = formats[idx]
        guard let panel else { return }
        panel.allowedContentTypes = [selectedFormat.utType]
        let currentName = panel.nameFieldStringValue
        let stem = (currentName as NSString).deletingPathExtension
        let safeStem = stem.isEmpty ? "ScrCtl" : stem
        panel.nameFieldStringValue = "\(safeStem).\(selectedFormat.fileExtension)"
    }
}
