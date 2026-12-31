import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case jpeg
    case heic
    case tiff
    case bmp
    case avif
    case gif
    case ico

    public var id: String { rawValue }

    /// Formats exposed in the "Save As" picker.
    public static let exportableCases: [ImageOutputFormat] = [
        .png, .jpeg, .heic, .tiff, .bmp, .avif,
    ]

    public var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        case .bmp: return .bmp
        case .avif: return UTType("public.avif") ?? .png
        case .gif: return .gif
        case .ico: return .ico
        }
    }

    public var utIdentifier: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        case .tiff: return UTType.tiff.identifier
        case .bmp: return UTType.bmp.identifier
        case .avif: return "public.avif"
        case .gif: return UTType.gif.identifier
        case .ico: return UTType.ico.identifier
        }
    }

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        case .bmp: return "BMP"
        case .avif: return "AVIF"
        case .gif: return "GIF"
        case .ico: return "ICO"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .tiff: return "tiff"
        case .bmp: return "bmp"
        case .avif: return "avif"
        case .gif: return "gif"
        case .ico: return "ico"
        }
    }

    public var supportsAlpha: Bool {
        switch self {
        case .jpeg, .bmp:
            return false
        case .png, .heic, .tiff, .avif, .gif, .ico:
            return true
        }
    }

    public var compressionQuality: Double? {
        switch self {
        case .jpeg: return 0.92
        case .heic: return 0.90
        case .avif: return 0.88
        default: return nil
        }
    }

    public var isSystemWritable: Bool {
        let writable = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return writable.contains(utIdentifier)
    }

    public static func from(utType: UTType?) -> ImageOutputFormat? {
        guard let utType else { return nil }
        if utType.conforms(to: .png) { return .png }
        if utType.conforms(to: .jpeg) { return .jpeg }
        if utType.conforms(to: .heic) { return .heic }
        if utType.conforms(to: .tiff) { return .tiff }
        if utType.conforms(to: .bmp) { return .bmp }
        if utType.identifier == "public.avif" { return .avif }
        if utType.conforms(to: .gif) { return .gif }
        if utType.conforms(to: .ico) { return .ico }
        return nil
    }
}

public enum OverwriteEligibility: Equatable, Sendable {
    case allowed(ImageOutputFormat)
    case requiresSaveAs(reason: String, suggestedFormat: ImageOutputFormat)
}

public struct LoadedImageFile: Sendable {
    public let url: URL
    public let image: CGImage
    public let sourceUTType: UTType
    public let frameCount: Int

    public init(url: URL, image: CGImage, sourceUTType: UTType, frameCount: Int) {
        self.url = url.standardizedFileURL
        self.image = image
        self.sourceUTType = sourceUTType
        self.frameCount = max(1, frameCount)
    }

    public var isAnimated: Bool {
        frameCount > 1
    }

    public var formatBadgeTitle: String {
        if sourceUTType.conforms(to: .png) { return "PNG" }
        if sourceUTType.conforms(to: .jpeg) { return "JPG" }
        if sourceUTType.conforms(to: .webP) { return "WEBP" }
        if sourceUTType.conforms(to: .heic) { return "HEIC" }
        if sourceUTType.conforms(to: .heif) { return "HEIF" }
        if sourceUTType.conforms(to: .tiff) { return "TIFF" }
        if sourceUTType.conforms(to: .bmp) { return "BMP" }
        if sourceUTType.conforms(to: .gif) { return isAnimated ? L10n.tr("image.badge.animatedGif") : "GIF" }
        if sourceUTType.conforms(to: .ico) { return "ICO" }
        if sourceUTType.identifier == "public.avif" { return "AVIF" }
        let ext = url.pathExtension.uppercased()
        return ext.isEmpty ? "IMAGE" : ext
    }

    public func overwriteEligibility(forPixelSize pixelSize: CGSize) -> OverwriteEligibility {
        if isAnimated {
            return .requiresSaveAs(
                reason: L10n.tr("image.overwrite.animated"),
                suggestedFormat: .png
            )
        }
        if sourceUTType.conforms(to: .webP) {
            return .requiresSaveAs(
                reason: L10n.tr("image.overwrite.webp"),
                suggestedFormat: .png
            )
        }
        if sourceUTType == .heif && !sourceUTType.conforms(to: .heic) {
            return .requiresSaveAs(
                reason: L10n.tr("image.overwrite.heif"),
                suggestedFormat: .heic
            )
        }
        guard let outputFormat = ImageOutputFormat.from(utType: sourceUTType) else {
            return .requiresSaveAs(
                reason: L10n.tr("image.overwrite.unsupportedFormat"),
                suggestedFormat: .png
            )
        }
        if outputFormat == .ico && (
            pixelSize.width > 256 ||
            pixelSize.height > 256 ||
            Int(pixelSize.width.rounded()) != Int(pixelSize.height.rounded())
        ) {
            return .requiresSaveAs(
                reason: L10n.tr("image.overwrite.icoLimit"),
                suggestedFormat: .png
            )
        }
        guard outputFormat.isSystemWritable else {
            return .requiresSaveAs(
                reason: L10n.tr("image.overwrite.systemUnsupported", outputFormat.displayName),
                suggestedFormat: .png
            )
        }
        return .allowed(outputFormat)
    }

    public var preferredSaveAsFormat: ImageOutputFormat {
        switch overwriteEligibility(forPixelSize: CGSize(width: image.width, height: image.height)) {
        case let .allowed(format):
            return ImageOutputFormat.exportableCases.contains(format) ? format : .png
        case let .requiresSaveAs(_, suggested):
            return ImageOutputFormat.exportableCases.contains(suggested) ? suggested : .png
        }
    }
}

public enum ImageFileLoadError: LocalizedError, Sendable {
    case fileNotFound(URL)
    case unsupportedFormat(URL)
    case decodeFailed(URL)

    public var errorDescription: String? {
        switch self {
        case let .fileNotFound(url):
            return L10n.tr("error.imageLoad.notFound", url.lastPathComponent)
        case let .unsupportedFormat(url):
            return L10n.tr("error.imageLoad.unsupported", url.lastPathComponent)
        case let .decodeFailed(url):
            return L10n.tr("error.imageLoad.decodeFailed", url.lastPathComponent)
        }
    }
}

public enum ImageFileService {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public static let supportedContentTypes: [UTType] = {
        var types: [UTType] = [
            .png,
            .jpeg,
            .webP,
            .heic,
            .heif,
            .tiff,
            .bmp,
            .gif,
            .ico,
        ]
        if let avif = UTType("public.avif") {
            types.append(avif)
        }
        return types
    }()

    public static func isSupportedImageURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey]) {
            if values.isDirectory == true { return false }
            if let contentType = values.contentType {
                if supportedContentTypes.contains(where: { contentType.conforms(to: $0) }) {
                    return true
                }
            }
        }
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty, let extType = UTType(filenameExtension: ext) {
            return supportedContentTypes.contains(where: { extType.conforms(to: $0) })
        }
        return false
    }

    public static func loadImage(from url: URL) throws -> LoadedImageFile {
        let standardized = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else {
            throw ImageFileLoadError.fileNotFound(standardized)
        }

        guard let source = CGImageSourceCreateWithURL(standardized as CFURL, nil) else {
            throw ImageFileLoadError.unsupportedFormat(standardized)
        }

        let count = CGImageSourceGetCount(source)
        guard count > 0 else {
            throw ImageFileLoadError.decodeFailed(standardized)
        }

        let detectedUTType: UTType = {
            if let typeID = CGImageSourceGetType(source) as String?,
               let ut = UTType(typeID) {
                return ut
            }
            if let extType = UTType(filenameExtension: standardized.pathExtension.lowercased()) {
                return extType
            }
            return .png
        }()

        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let rawImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
            throw ImageFileLoadError.decodeFailed(standardized)
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientationRaw = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value
            ?? CGImagePropertyOrientation.up.rawValue
        let orientation = CGImagePropertyOrientation(rawValue: orientationRaw) ?? .up

        let normalizedImage = normalizeOrientation(rawImage, orientation: orientation) ?? rawImage

        return LoadedImageFile(
            url: standardized,
            image: normalizedImage,
            sourceUTType: detectedUTType,
            frameCount: count
        )
    }

    /// Normalizes a `CGImage` carrying an EXIF orientation (2...8) into upright `.up` pixels.
    public static func normalizeOrientation(
        _ image: CGImage,
        orientation: CGImagePropertyOrientation
    ) -> CGImage? {
        guard orientation != .up else { return image }
        let ciImage = CIImage(cgImage: image).oriented(forExifOrientation: Int32(orientation.rawValue))
        let extent = ciImage.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return ciContext.createCGImage(ciImage, from: extent, format: .RGBA8, colorSpace: colorSpace)
    }
}
