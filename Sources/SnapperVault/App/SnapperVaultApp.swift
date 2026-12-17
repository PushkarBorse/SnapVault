import AppKit
import SwiftUI

@main
enum SnapperVaultMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = LibraryStore()
    let editorState = EditorState()
    let settings = AppSettings()
    let shortcutRecorder = ShortcutRecorderState()
    private var statusItem: NSStatusItem?
    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var hotKeyManager: HotKeyManager?
    private let regionSelector = RegionSelector()
    private let scrollService = ScrollCaptureService()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        settings.onHotKeysChanged = { [weak self] in
            guard let self else { return }
            self.hotKeyManager?.updateBindings(self.settings.hotKeys)
            self.setupMainMenu()
            self.rebuildStatusMenu()
        }
        setupMainMenu()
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
        menu.addItem(makeMenuItem(title: "Settings…", key: "", action: #selector(openSettingsMenuAction)))
        return menu
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About SnapperVault", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsMenuAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide SnapperVault", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SnapperVault", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(makeActionMenuItem(title: "Region Capture", actionKind: .regionCapture, selector: #selector(triggerRegionCapture)))
        fileMenu.addItem(makeActionMenuItem(title: "Scroll Capture", actionKind: .scrollCapture, selector: #selector(triggerScrollCapture)))
        fileMenu.addItem(makeActionMenuItem(title: "Full Screen Capture", actionKind: .fullScreenCapture, selector: #selector(triggerFullScreenCapture)))
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit menu (enables native Undo/Cut/Copy/Paste in text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(makeActionMenuItem(title: "Open Editor & Library", actionKind: .openLibrary, selector: #selector(openEditorMenuAction)))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "SnapperVault")
            button.toolTip = "SnapperVault — Fast Screenshot & Annotation"
        }
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        guard let item = statusItem else { return }
        let menu = NSMenu()
        menu.addItem(makeActionMenuItem(title: "Region Capture", actionKind: .regionCapture, selector: #selector(triggerRegionCapture)))
        menu.addItem(makeActionMenuItem(title: "Scroll Capture", actionKind: .scrollCapture, selector: #selector(triggerScrollCapture)))
        menu.addItem(makeActionMenuItem(title: "Full Screen Capture", actionKind: .fullScreenCapture, selector: #selector(triggerFullScreenCapture)))
        menu.addItem(.separator())
        menu.addItem(makeActionMenuItem(title: "Open Editor & Library", actionKind: .openLibrary, selector: #selector(openEditorMenuAction)))
        menu.addItem(makeMenuItem(title: "Open Captures Folder", key: "", action: #selector(openFolderMenuAction)))
        let settingsMenuItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsMenuAction), keyEquivalent: ",")
        settingsMenuItem.target = self
        menu.addItem(settingsMenuItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit SnapperVault", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
        item.menu = menu
    }

    private func makeActionMenuItem(title: String, actionKind: HotKeyManager.Action, selector: Selector) -> NSMenuItem {
        let combo = settings.combo(for: actionKind)
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: combo.menuKeyEquivalent)
        if !combo.menuKeyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = combo.cocoaModifiers
        }
        item.target = self
        return item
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
        hotKeyManager = HotKeyManager(bindings: settings.hotKeys) { [weak self] action in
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
    @objc private func openSettingsMenuAction() { showSettingsWindow() }

    func showSettingsWindow() {
        if settingsWindow == nil {
            shortcutRecorder.configure { [weak self] isRecording in
                self?.hotKeyManager?.setSuspended(isRecording)
            }
            let view = SettingsView(settings: settings, recorder: shortcutRecorder)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "SnapperVault Settings"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            settingsWindow = window
        }

        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showEditorWindow() {
        if editorWindow == nil {
            let rootView = MainWindowView(
                store: store,
                editorState: editorState,
                settings: settings,
                onRegionCapture: { [weak self] in self?.startRegionCapture() },
                onScrollCapture: { [weak self] in self?.startScrollCapture() },
                onFullScreenCapture: { [weak self] in self?.startFullScreenCapture() },
                onOpenSettings: { [weak self] in self?.showSettingsWindow() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "SnapperVault"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: rootView)
            editorWindow = window
        }

        if let window = editorWindow {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func handleNewCapture(image: CGImage, mode: CaptureMode) {
        let item = store.addCapture(image: image, mode: mode)
        if settings.autoCopyOnCapture {
            store.copyToClipboard(item, toastMessage: "Captured, saved & copied to clipboard")
        }
        showEditorWindow()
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
                handleNewCapture(image: image, mode: .region)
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
                handleNewCapture(image: stitched, mode: .scroll)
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
                handleNewCapture(image: image, mode: .fullScreen)
            } catch {
                showEditorWindow()
                store.showToast(error.localizedDescription)
            }
        }
    }
}
