import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplayFound
    case emptySelection
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required. Enable SnapperVault in System Settings → Privacy & Security → Screen & System Audio Recording."
        case .noDisplayFound:
            return "No active display found."
        case .emptySelection:
            return "Selection was too small."
        case .captureFailed(let msg):
            return "Capture failed: \(msg)"
        }
    }
}

enum ScreenCaptureService {
    /// Checks and triggers macOS Screen Recording permission dialog if needed.
    static func ensureScreenRecordingPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        return CGRequestScreenCaptureAccess()
    }

    /// Captures the full display currently under the mouse cursor.
    @MainActor
    static func captureFullScreen() async throws -> CGImage {
        guard ensureScreenRecordingPermission() else {
            throw CaptureError.permissionDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main

        guard let display = matchingSCDisplay(for: targetScreen, in: content.displays) else {
            throw CaptureError.noDisplayFound
        }

        let scale = targetScreen?.backingScaleFactor ?? 2.0
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = false
        config.scalesToFit = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Captures a specific screen rectangle (in AppKit screen coordinates, bottom-left origin)
    /// on the given NSScreen at full Retina resolution.
    @MainActor
    static func captureRegion(appKitRect: CGRect, on screen: NSScreen) async throws -> CGImage {
        guard appKitRect.width >= 4, appKitRect.height >= 4 else {
            throw CaptureError.emptySelection
        }
        guard ensureScreenRecordingPermission() else {
            throw CaptureError.permissionDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = matchingSCDisplay(for: screen, in: content.displays) else {
            throw CaptureError.noDisplayFound
        }

        // Convert AppKit global rect (bottom-left origin) to display-local top-left coordinates.
        let screenFrame = screen.frame
        let localX = appKitRect.minX - screenFrame.minX
        let localTopY = screenFrame.maxY - appKitRect.maxY
        let sourceRect = CGRect(
            x: max(0, localX),
            y: max(0, localTopY),
            width: min(appKitRect.width, screenFrame.width - max(0, localX)),
            height: min(appKitRect.height, screenFrame.height - max(0, localTopY))
        )

        let scale = screen.backingScaleFactor
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = max(1, Int(sourceRect.width * scale))
        config.height = max(1, Int(sourceRect.height * scale))
        config.showsCursor = false
        config.scalesToFit = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private static func matchingSCDisplay(for screen: NSScreen?, in displays: [SCDisplay]) -> SCDisplay? {
        if let screen,
           let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let displayID = CGDirectDisplayID(number.uint32Value)
            if let match = displays.first(where: { $0.displayID == displayID }) {
                return match
            }
        }
        return displays.first
    }
}
