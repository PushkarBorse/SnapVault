import AppKit

/// Full-screen borderless crosshair overlay for selecting a capture region or scroll area.
@MainActor
final class RegionSelector {
    struct SelectionResult {
        let appKitRect: CGRect
        let screen: NSScreen
    }

    private var overlayWindows: [SelectionPanel] = []
    private var continuation: CheckedContinuation<SelectionResult?, Never>?

    func selectRegion(prompt: String = "Drag to select region  •  ESC to cancel") async -> SelectionResult? {
        await withCheckedContinuation { cont in
            self.continuation = cont
            self.presentOverlays(prompt: prompt)
        }
    }

    private func presentOverlays(prompt: String) {
        NSCursor.crosshair.push()
        for screen in NSScreen.screens {
            let panel = SelectionPanel(screen: screen, prompt: prompt) { [weak self] rect in
                guard let self else { return }
                let result: SelectionResult? = rect.map { SelectionResult(appKitRect: $0, screen: screen) }
                self.finish(with: result)
            }
            overlayWindows.append(panel)
            panel.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finish(with result: SelectionResult?) {
        NSCursor.pop()
        for panel in overlayWindows {
            panel.orderOut(nil)
        }
        overlayWindows.removeAll()
        let cont = continuation
        continuation = nil
        cont?.resume(returning: result)
    }
}

private final class SelectionPanel: NSPanel {
    init(screen: NSScreen, prompt: String, onComplete: @escaping (CGRect?) -> Void) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        acceptsMouseMovedEvents = true

        let view = SelectionOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size), screenOrigin: screen.frame.origin, prompt: prompt, onComplete: onComplete)
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class SelectionOverlayView: NSView {
    private let screenOrigin: CGPoint
    private let prompt: String
    private let onComplete: (CGRect?) -> Void

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var mouseLocation: CGPoint = .zero

    init(frame: NSRect, screenOrigin: CGPoint, prompt: String, onComplete: @escaping (CGRect?) -> Void) {
        self.screenOrigin = screenOrigin
        self.prompt = prompt
        self.onComplete = onComplete
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onComplete(nil)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        mouseLocation = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        startPoint = pt
        currentPoint = pt
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        mouseLocation = currentPoint ?? mouseLocation
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = startPoint else {
            onComplete(nil)
            return
        }
        let end = convert(event.locationInWindow, from: nil)
        let localRect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
        if localRect.width < 6 || localRect.height < 6 {
            onComplete(nil)
            return
        }
        let globalRect = localRect.offsetBy(dx: screenOrigin.x, dy: screenOrigin.y)
        onComplete(globalRect)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()

        if let start = startPoint, let end = currentPoint {
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
            // Punch out the selected area so the underlying screen is bright and clear.
            NSColor.clear.setFill()
            rect.fill(using: .copy)

            // Crisp white + accent border.
            NSColor.white.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 1.5
            path.stroke()

            // Dimension badge.
            let label = "\(Int(rect.width)) × \(Int(rect.height))"
            drawBadge(text: label, at: CGPoint(x: rect.minX, y: min(bounds.maxY - 30, rect.maxY + 8)))
        } else {
            // Subtle instruction banner at top center.
            drawBadge(text: prompt, at: CGPoint(x: bounds.midX - 150, y: bounds.maxY - 64))
        }
    }

    private func drawBadge(text: String, at origin: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let pill = CGRect(x: origin.x, y: origin.y, width: size.width + 18, height: size.height + 10)
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6).fill()
        str.draw(at: CGPoint(x: pill.minX + 9, y: pill.minY + 5))
    }
}
