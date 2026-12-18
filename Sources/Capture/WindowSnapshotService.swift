import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct WindowInfo: Identifiable, Equatable, Sendable {
    public let windowID: CGWindowID
    public let ownerPID: pid_t
    public let ownerName: String
    public let title: String
    public let cgFrame: CGRect
    public let appKitFrame: CGRect
    public let layer: Int

    public var id: CGWindowID { windowID }

    public var displayTitle: String {
        if title.isEmpty { return ownerName }
        return "\(ownerName) — \(title)"
    }
}

public enum WindowSnapshotService {
    private static let ignoredOwners: Set<String> = [
        "Window Server",
        "WindowManager",
        "Wallpaper",
        "Dock",
    ]

    /// Captures all visible on-screen windows in front-to-back z-order synchronously (<2ms).
    public static func captureOnScreenWindows(
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        primaryDisplayHeight: CGFloat = CoordinateConverter.primaryDisplayHeight()
    ) -> [WindowInfo] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var result: [WindowInfo] = []
        result.reserveCapacity(rawList.count)

        for dict in rawList {
            guard let pidNum = dict[kCGWindowOwnerPID as String] as? NSNumber,
                  let widNum = dict[kCGWindowNumber as String] as? NSNumber,
                  let layerNum = dict[kCGWindowLayer as String] as? NSNumber,
                  let alphaNum = dict[kCGWindowAlpha as String] as? NSNumber
            else {
                continue
            }

            let ownerPID = pid_t(pidNum.int32Value)
            guard ownerPID != excludingPID else { continue }
            let windowID = CGWindowID(widNum.uint32Value)
            let layer = layerNum.intValue
            guard layer >= 0 && layer <= 105 else { continue }
            let alpha = alphaNum.doubleValue
            guard alpha > 0.05,
                  let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary,
                  let cgFrame = CGRect(dictionaryRepresentation: boundsDict),
                  cgFrame.width >= 24,
                  cgFrame.height >= 24
            else {
                continue
            }

            let ownerName = (dict[kCGWindowOwnerName as String] as? String) ?? ""
            if ignoredOwners.contains(ownerName) && (layer > 0 || ownerName == "WindowManager") {
                continue
            }
            if ownerName == "Dock" || ownerName == "Window Server" || ownerName == "Wallpaper" || ownerName == "WindowManager" {
                continue
            }
            // Skip full-screen invisible system overlay backdrops & thin menubar strips
            if (ownerName == "Control Center" || ownerName == "SystemUIServer") && cgFrame.height <= 40 && titleIsEmpty(dict) {
                continue
            }

            let title = (dict[kCGWindowName as String] as? String) ?? ""
            let appKitFrame = CoordinateConverter.cgToAppKit(cgFrame, primaryDisplayHeight: primaryDisplayHeight)

            result.append(
                WindowInfo(
                    windowID: windowID,
                    ownerPID: ownerPID,
                    ownerName: ownerName,
                    title: title,
                    cgFrame: cgFrame,
                    appKitFrame: appKitFrame,
                    layer: layer
                )
            )
        }

        return result
    }

    private static func titleIsEmpty(_ dict: [String: Any]) -> Bool {
        let title = (dict[kCGWindowName as String] as? String) ?? ""
        return title.isEmpty
    }

    public static func hitTest(appKitPoint: CGPoint, windows: [WindowInfo]) -> WindowInfo? {
        windows.first { $0.appKitFrame.contains(appKitPoint) }
    }
}

/// Raises a target window (even if occluded behind other apps) to the front via Accessibility + NSRunningApplication.
@MainActor
public enum WindowFocusService {
    public static func raiseWindow(_ info: WindowInfo) {
        if AXIsProcessTrusted() {
            let appElem = AXUIElementCreateApplication(info.ownerPID)
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let axWindows = windowsRef as? [AXUIElement] {
                var bestMatch: AXUIElement?
                var bestScore = Double.greatestFiniteMagnitude
                var bestTitleMatched = false

                for winElem in axWindows {
                    var posRef: CFTypeRef?
                    var sizeRef: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(winElem, kAXPositionAttribute as CFString, &posRef) == .success,
                          AXUIElementCopyAttributeValue(winElem, kAXSizeAttribute as CFString, &sizeRef) == .success,
                          let pRef = posRef, CFGetTypeID(pRef) == AXValueGetTypeID(),
                          let sRef = sizeRef, CFGetTypeID(sRef) == AXValueGetTypeID()
                    else {
                        continue
                    }

                    var axPos = CGPoint.zero
                    var axSize = CGSize.zero
                    let pVal = unsafeDowncast(pRef, to: AXValue.self)
                    let sVal = unsafeDowncast(sRef, to: AXValue.self)
                    guard AXValueGetValue(pVal, .cgPoint, &axPos),
                          AXValueGetValue(sVal, .cgSize, &axSize) else {
                        continue
                    }

                    let dx = abs(axPos.x - info.cgFrame.origin.x)
                    let dy = abs(axPos.y - info.cgFrame.origin.y)
                    let dw = abs(axSize.width - info.cgFrame.width)
                    let dh = abs(axSize.height - info.cgFrame.height)
                    guard dx <= 6, dy <= 6, dw <= 6, dh <= 6 else {
                        continue
                    }

                    let score = dx + dy + dw + dh
                    var titleRef: CFTypeRef?
                    let winTitle = (AXUIElementCopyAttributeValue(winElem, kAXTitleAttribute as CFString, &titleRef) == .success)
                        ? (titleRef as? String ?? "")
                        : ""
                    let titleMatched = !info.title.isEmpty && winTitle == info.title

                    if bestMatch == nil
                        || (titleMatched && !bestTitleMatched)
                        || (titleMatched == bestTitleMatched && score < bestScore) {
                        bestMatch = winElem
                        bestScore = score
                        bestTitleMatched = titleMatched
                    }
                }

                if let match = bestMatch {
                    _ = AXUIElementPerformAction(match, kAXRaiseAction as CFString)
                    _ = AXUIElementSetAttributeValue(match, kAXMainAttribute as CFString, kCFBooleanTrue)
                }
            }
        }

        NSRunningApplication(processIdentifier: info.ownerPID)?.activate()
    }
}

/// Crops a full desktop-independent window CGImage when the window was clipped to a display's bounds.
public enum WindowCaptureCrop {
    public static func alignWindowImage(
        _ image: CGImage,
        fullLocalRect: CGRect,
        clippedLocalRect: CGRect
    ) -> CGImage {
        guard fullLocalRect.width > 0, fullLocalRect.height > 0,
              clippedLocalRect.width > 0, clippedLocalRect.height > 0 else {
            return image
        }
        let edgesMatch = abs(clippedLocalRect.minX - fullLocalRect.minX) <= 0.5
            && abs(clippedLocalRect.minY - fullLocalRect.minY) <= 0.5
            && abs(clippedLocalRect.maxX - fullLocalRect.maxX) <= 0.5
            && abs(clippedLocalRect.maxY - fullLocalRect.maxY) <= 0.5
        if edgesMatch {
            return image
        }

        let relRect = CGRect(
            x: clippedLocalRect.minX - fullLocalRect.minX,
            y: clippedLocalRect.minY - fullLocalRect.minY,
            width: clippedLocalRect.width,
            height: clippedLocalRect.height
        )
        let pxRect = CoordinateConverter.viewLocalToImagePixels(
            relRect,
            viewSize: fullLocalRect.size,
            imageSize: CGSize(width: image.width, height: image.height)
        )
        guard pxRect.width >= 2, pxRect.height >= 2,
              let cropped = image.cropping(to: pxRect) else {
            return image
        }
        return cropped
    }
}
