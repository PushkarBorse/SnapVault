import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

/// Drives automated scrolling + frame capture + vertical stitching for Scroll Capture.
@MainActor
final class ScrollCaptureService {
    private var hudWindow: NSPanel?
    private var isStopped = false
    private var escapeMonitor: Any?

    static func ensureAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func captureScrollingRegion(appKitRect: CGRect, on screen: NSScreen) async throws -> CGImage {
        guard ScreenCaptureService.ensureScreenRecordingPermission() else {
            throw CaptureError.permissionDenied
        }
        // Prompt for Accessibility if not granted (needed to synthesize scroll wheel events).
        let canAutoScroll = Self.ensureAccessibilityPermission()

        isStopped = false
        var frameCount = 1
        let statusState = ScrollHUDState(
            frameCount: 1,
            autoScrollEnabled: canAutoScroll,
            onStop: { [weak self] in self?.isStopped = true }
        )

        showHUD(state: statusState, near: appKitRect, on: screen)
        installEscapeMonitor()
        defer {
            removeEscapeMonitor()
            hideHUD()
        }

        // Wait briefly for region overlay to vanish cleanly.
        try? await Task.sleep(nanoseconds: 180_000_000)

        var accumulated = try await ScreenCaptureService.captureRegion(appKitRect: appKitRect, on: screen)

        // Convert center of AppKit rect (bottom-left origin) to CGEvent global coordinates (top-left of primary screen).
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let centerCG = CGPoint(
            x: appKitRect.midX,
            y: primaryHeight - appKitRect.midY
        )

        let maxFrames = 40
        var stagnantCount = 0

        for _ in 0..<maxFrames {
            if isStopped { break }

            if canAutoScroll {
                sendScrollDown(at: centerCG, lines: -8)
                try? await Task.sleep(nanoseconds: 260_000_000)
            } else {
                // Manual fallback if user hasn't enabled Accessibility yet: capture every 600ms while user scrolls.
                try? await Task.sleep(nanoseconds: 600_000_000)
            }

            if isStopped { break }

            let nextFrame = try await ScreenCaptureService.captureRegion(appKitRect: appKitRect, on: screen)
            let outcome = ImageStitcher.appendFrame(accumulated: accumulated, nextFrame: nextFrame)

            if outcome.appendedRows > 0 {
                accumulated = outcome.image
                frameCount += 1
                statusState.frameCount = frameCount
                stagnantCount = 0
            } else {
                stagnantCount += 1
            }

            if outcome.reachedBottom || stagnantCount >= 2 {
                break
            }
        }

        return accumulated
    }

    private func sendScrollDown(at cgPoint: CGPoint, lines: Int32) {
        // Move cursor into the target region so the scroll wheel event routes to the right view.
        if let moveEvent = CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: cgPoint,
            mouseButton: .left
        ) {
            moveEvent.post(tap: .cghidEventTap)
        }
        if let scrollEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: lines,
            wheel2: 0,
            wheel3: 0
        ) {
            scrollEvent.location = cgPoint
            scrollEvent.post(tap: .cghidEventTap)
        }
    }

    private func showHUD(state: ScrollHUDState, near rect: CGRect, on screen: NSScreen) {
        let hudSize = CGSize(width: 280, height: 48)
        let x = min(screen.frame.maxX - hudSize.width - 16, max(screen.frame.minX + 16, rect.midX - hudSize.width / 2))
        let y = min(screen.frame.maxY - hudSize.height - 40, rect.maxY + 14)

        let panel = NSPanel(
            contentRect: NSRect(origin: CGPoint(x: x, y: y), size: hudSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: ScrollHUDView(state: state))
        panel.orderFrontRegardless()
        hudWindow = panel
    }

    private func hideHUD() {
        hudWindow?.orderOut(nil)
        hudWindow = nil
    }

    private func installEscapeMonitor() {
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in
                    self?.isStopped = true
                }
            }
        }
    }

    private func removeEscapeMonitor() {
        if let monitor = escapeMonitor {
            NSEvent.removeMonitor(monitor)
            escapeMonitor = nil
        }
    }
}

@MainActor
private final class ScrollHUDState: ObservableObject {
    @Published var frameCount: Int
    let autoScrollEnabled: Bool
    let onStop: () -> Void

    init(frameCount: Int, autoScrollEnabled: Bool, onStop: @escaping () -> Void) {
        self.frameCount = frameCount
        self.autoScrollEnabled = autoScrollEnabled
        self.onStop = onStop
    }
}

private struct ScrollHUDView: View {
    @ObservedObject var state: ScrollHUDState

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
                .tint(.white)
            VStack(alignment: .leading, spacing: 1) {
                Text("Scroll Capturing (\(state.frameCount) frames)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Text(state.autoScrollEnabled ? "Press Esc or click Stop" : "Scroll manually, then click Stop")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.75))
            }
            Spacer()
            Button("Stop") {
                state.onStop()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 10))
    }
}
