import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit

public struct FrozenDisplayCapture: Sendable {
    public let displayID: CGDirectDisplayID
    public let screenFrame: CGRect
    public let cgFrame: CGRect
    public let scaleFactor: CGFloat
    public let image: CGImage
}

public struct FrozenSession: Sendable {
    public let displays: [CGDirectDisplayID: FrozenDisplayCapture]
    public let windows: [WindowInfo]
    public let primaryDisplayHeight: CGFloat
}

public enum ScreenFreezeError: LocalizedError {
    case permissionDenied
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L10n.tr("error.freeze.permissionDenied")
        case let .captureFailed(reason):
            return L10n.tr("error.freeze.captureFailed", reason)
        }
    }
}

@MainActor
public final class ScreenFreezeEngine {
    private var prefetchedContentTask: Task<SCShareableContent, Error>?

    public init() {}

    public func warmShareableContent() {
        guard prefetchedContentTask == nil else { return }
        prefetchedContentTask = Task.detached(priority: .userInitiated) {
            try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
    }

    public func clearPrefetchedContent() {
        prefetchedContentTask?.cancel()
        prefetchedContentTask = nil
    }

    /// Immediately snapshots window list and grabs full-screen images for all displays
    /// to freeze transient popups, tooltips, and error dialogs.
    public func captureAllDisplays(prewarmWindowCapture: Bool = false) async throws -> FrozenSession {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenFreezeError.permissionDenied
        }

        if prewarmWindowCapture {
            warmShareableContent()
        }

        let primaryHeight = CoordinateConverter.primaryDisplayHeight()
        // Snapshot window bounds synchronously before async capture finishes
        let windows = WindowSnapshotService.captureOnScreenWindows(primaryDisplayHeight: primaryHeight)

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            throw ScreenFreezeError.captureFailed(L10n.tr("error.freeze.noDisplay"))
        }

        struct ScreenTarget: Sendable {
            let displayID: CGDirectDisplayID
            let screenFrame: CGRect
            let cgFrame: CGRect
            let scaleFactor: CGFloat
        }

        let targets = screens.map { screen in
            let did = CoordinateConverter.displayID(for: screen)
            let cgFrame = CGDisplayBounds(did)
            return ScreenTarget(
                displayID: did,
                screenFrame: screen.frame,
                cgFrame: cgFrame,
                scaleFactor: screen.backingScaleFactor
            )
        }

        var displayMap: [CGDirectDisplayID: FrozenDisplayCapture] = [:]

        if #available(macOS 15.2, *) {
            try await withThrowingTaskGroup(of: FrozenDisplayCapture.self) { group in
                for target in targets {
                    group.addTask {
                        let image = try await Self.captureRect(target.cgFrame)
                        return FrozenDisplayCapture(
                            displayID: target.displayID,
                            screenFrame: target.screenFrame,
                            cgFrame: target.cgFrame,
                            scaleFactor: target.scaleFactor,
                            image: image
                        )
                    }
                }
                for try await item in group {
                    displayMap[item.displayID] = item
                }
            }
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownApp = content.applications.first(where: { $0.processID == ownPID })
            let excludedApps = ownApp.map { [$0] } ?? []

            for target in targets {
                guard let scDisplay = content.displays.first(where: { $0.displayID == target.displayID }) else {
                    continue
                }
                let filter = SCContentFilter(
                    display: scDisplay,
                    excludingApplications: excludedApps,
                    exceptingWindows: []
                )
                let config = SCStreamConfiguration()
                config.width = Int(target.cgFrame.width * target.scaleFactor)
                config.height = Int(target.cgFrame.height * target.scaleFactor)
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                displayMap[target.displayID] = FrozenDisplayCapture(
                    displayID: target.displayID,
                    screenFrame: target.screenFrame,
                    cgFrame: target.cgFrame,
                    scaleFactor: target.scaleFactor,
                    image: image
                )
            }
        }

        guard !displayMap.isEmpty else {
            throw ScreenFreezeError.captureFailed(L10n.tr("error.freeze.noFrame"))
        }

        return FrozenSession(
            displays: displayMap,
            windows: windows,
            primaryDisplayHeight: primaryHeight
        )
    }

    /// Captures a clean, unobstructed single-window CGImage (without occluding foreground apps)
    /// using ScreenCaptureKit's `desktopIndependentWindow` filter.
    public func captureWindowImage(windowInfo: WindowInfo, scaleFactor: CGFloat) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { return nil }

        var content: SCShareableContent?
        if let warmed = prefetchedContentTask {
            prefetchedContentTask = nil
            content = try? await warmed.value
        }
        if content == nil {
            content = try? await Task.detached(priority: .userInitiated) {
                try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            }.value
        }
        if let existing = content, !existing.windows.contains(where: { $0.windowID == windowInfo.windowID }) {
            content = try? await Task.detached(priority: .userInitiated) {
                try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            }.value
        }

        guard let scWindow = content?.windows.first(where: { $0.windowID == windowInfo.windowID }) else {
            return nil
        }

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        let effectiveScale = max(1.0, scaleFactor)
        config.width = max(2, Int((scWindow.frame.width * effectiveScale).rounded()))
        config.height = max(2, Int((scWindow.frame.height * effectiveScale).rounded()))
        config.showsCursor = false
        config.scalesToFit = true
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.shouldBeOpaque = false
        config.captureResolution = .best

        return try? await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )
    }

    @available(macOS 15.2, *)
    private nonisolated static func captureRect(_ rect: CGRect) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            SCScreenshotManager.captureImage(in: rect) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: ScreenFreezeError.captureFailed(L10n.tr("error.freeze.emptyFrame")))
                }
            }
        }
    }
}
