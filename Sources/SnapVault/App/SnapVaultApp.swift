import AppKit
import SwiftUI

@main
struct SnapVaultApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Editor & Library window is managed by AppDelegate so the app stays warm
        // in the menu bar and opens instantly on capture or hotkey.
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = LibraryStore()
    let editorState = EditorState()
    private var statusItem: NSStatusItem?
    private var editorWindow: NSWindow?
    private var hotKeyManager: HotKeyManager?
    private let regionSelector = RegionSelector()
    private let scrollService = ScrollCaptureService()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupStatusItem()
        setupHotKeys()
        // Open editor window on initial launch so the user immediately sees their library.
        showEditorWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditorWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(title: "Region Capture", key: "", action: #selector(triggerRegionCapture)))
        menu.addItem(makeMenuItem(title: "Scroll Capture", key: "", action: #selector(triggerScrollCapture)))
        menu.addItem(makeMenuItem(title: "Full Screen Capture", key: "", action: #selector(triggerFullScreenCapture)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "Open Editor & Library", key: "", action: #selector(openEditorMenuAction)))
        menu.addItem(makeMenuItem(title: "Open Captures Folder", key: "", action: #selector(openFolderMenuAction)))
        return menu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "SnapVault")
            button.toolTip = "SnapVault — Fast Screenshot & Annotation"
        }

        let menu = NSMenu()
        menu.addItem(makeMenuItem(title: "Region Capture", key: "s", action: #selector(triggerRegionCapture)))
        menu.addItem(makeMenuItem(title: "Scroll Capture", key: "4", action: #selector(triggerScrollCapture)))
        menu.addItem(makeMenuItem(title: "Full Screen Capture", key: "2", action: #selector(triggerFullScreenCapture)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "Open Editor & Library", key: "l", action: #selector(openEditorMenuAction)))
        menu.addItem(makeMenuItem(title: "Open Captures Folder", key: "", action: #selector(openFolderMenuAction)))
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit SnapVault", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    private func makeMenuItem(title: String, key: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty {
            item.keyEquivalentModifierMask = [.control, .shift]
        }
        item.target = self
        return item
    }

    private func setupHotKeys() {
        hotKeyManager = HotKeyManager { [weak self] action in
            Task { @MainActor in
                switch action {
                case .regionCapture:
                    self?.startRegionCapture()
                case .scrollCapture:
                    self?.startScrollCapture()
                case .fullScreenCapture:
                    self?.startFullScreenCapture()
                case .openLibrary:
                    self?.showEditorWindow()
                }
            }
        }
    }

    @objc private func triggerRegionCapture() { startRegionCapture() }
    @objc private func triggerScrollCapture() { startScrollCapture() }
    @objc private func triggerFullScreenCapture() { startFullScreenCapture() }
    @objc private func openEditorMenuAction() { showEditorWindow() }
    @objc private func openFolderMenuAction() { store.openLibraryFolder() }

    func showEditorWindow() {
        if editorWindow == nil {
            let rootView = MainWindowView(
                store: store,
                editorState: editorState,
                onRegionCapture: { [weak self] in self?.startRegionCapture() },
                onScrollCapture: { [weak self] in self?.startScrollCapture() },
                onFullScreenCapture: { [weak self] in self?.startFullScreenCapture() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "SnapVault"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: rootView)
            editorWindow = window
        }

        editorWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func startRegionCapture() {
        Task { @MainActor in
            let wasVisible = editorWindow?.isVisible ?? false
            editorWindow?.orderOut(nil)
            try? await Task.sleep(nanoseconds: 120_000_000)

            guard let selection = await regionSelector.selectRegion() else {
                if wasVisible { showEditorWindow() }
                return
            }

            try? await Task.sleep(nanoseconds: 120_000_000)
            do {
                let image = try await ScreenCaptureService.captureRegion(appKitRect: selection.appKitRect, on: selection.screen)
                store.addCapture(image: image, mode: .region)
                showEditorWindow()
            } catch {
                showEditorWindow()
                store.showToast(error.localizedDescription)
            }
        }
    }

    private func startScrollCapture() {
        Task { @MainActor in
            let wasVisible = editorWindow?.isVisible ?? false
            editorWindow?.orderOut(nil)
            try? await Task.sleep(nanoseconds: 120_000_000)

            guard let selection = await regionSelector.selectRegion(
                prompt: "Drag over the scrollable area  •  ESC to cancel"
            ) else {
                if wasVisible { showEditorWindow() }
                return
            }

            do {
                let stitched = try await scrollService.captureScrollingRegion(
                    appKitRect: selection.appKitRect,
                    on: selection.screen
                )
                store.addCapture(image: stitched, mode: .scroll)
                showEditorWindow()
            } catch {
                showEditorWindow()
                store.showToast(error.localizedDescription)
            }
        }
    }

    private func startFullScreenCapture() {
        Task { @MainActor in
            editorWindow?.orderOut(nil)
            try? await Task.sleep(nanoseconds: 150_000_000)
            do {
                let image = try await ScreenCaptureService.captureFullScreen()
                store.addCapture(image: image, mode: .fullScreen)
                showEditorWindow()
            } catch {
                showEditorWindow()
                store.showToast(error.localizedDescription)
            }
        }
    }
}
