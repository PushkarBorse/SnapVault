import AppKit
import Carbon
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

enum ExportFormat: String, Codable, CaseIterable, Identifiable {
    case png = "PNG"
    case jpeg = "JPEG"
    case webp = "WebP"
    case pdf = "PDF"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .webp: return "webp"
        case .pdf: return "pdf"
        }
    }

    var contentType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .webp: return .webP
        case .pdf: return .pdf
        }
    }

    var supportsQuality: Bool {
        self == .jpeg || self == .webp
    }
}

struct HotKeyCombo: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let defaultRegion = HotKeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | shiftKey))
    static let defaultScroll = HotKeyCombo(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(controlKey | shiftKey))
    static let defaultFullScreen = HotKeyCombo(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(controlKey | shiftKey))
    static let defaultOpenLibrary = HotKeyCombo(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | shiftKey))

    var displayString: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        result += Self.keyLabel(for: keyCode)
        return result
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    var menuKeyEquivalent: String {
        Self.menuKeyMap[keyCode] ?? ""
    }

    static func from(event: NSEvent) -> HotKeyCombo? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var carbonMods: UInt32 = 0
        if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
        if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
        if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
        if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }

        // Require at least one non-shift modifier (⌘, ⌃, or ⌥) so regular typing isn't hijacked.
        let hasPrimaryModifier = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)
        guard hasPrimaryModifier else { return nil }

        // Ignore pure modifier keys.
        let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        guard !modifierKeyCodes.contains(event.keyCode) else { return nil }

        return HotKeyCombo(keyCode: UInt32(event.keyCode), modifiers: carbonMods)
    }

    private static func keyLabel(for keyCode: UInt32) -> String {
        if let label = displayKeyMap[keyCode] {
            return label
        }
        return "Key\(keyCode)"
    }

    private static let displayKeyMap: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
        UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
        UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
        UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
        UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
        UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
        UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
        UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
        UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
        UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
        UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
        UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
        UInt32(kVK_ANSI_9): "9",
        UInt32(kVK_ANSI_Minus): "-", UInt32(kVK_ANSI_Equal): "=",
        UInt32(kVK_ANSI_LeftBracket): "[", UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_Semicolon): ";", UInt32(kVK_ANSI_Quote): "'",
        UInt32(kVK_ANSI_Comma): ",", UInt32(kVK_ANSI_Period): ".",
        UInt32(kVK_ANSI_Slash): "/", UInt32(kVK_ANSI_Backslash): "\\",
        UInt32(kVK_ANSI_Grave): "`",
        UInt32(kVK_Space): "Space", UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫", UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3",
        UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
        UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12"
    ]

    private static let menuKeyMap: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "a", UInt32(kVK_ANSI_B): "b", UInt32(kVK_ANSI_C): "c",
        UInt32(kVK_ANSI_D): "d", UInt32(kVK_ANSI_E): "e", UInt32(kVK_ANSI_F): "f",
        UInt32(kVK_ANSI_G): "g", UInt32(kVK_ANSI_H): "h", UInt32(kVK_ANSI_I): "i",
        UInt32(kVK_ANSI_J): "j", UInt32(kVK_ANSI_K): "k", UInt32(kVK_ANSI_L): "l",
        UInt32(kVK_ANSI_M): "m", UInt32(kVK_ANSI_N): "n", UInt32(kVK_ANSI_O): "o",
        UInt32(kVK_ANSI_P): "p", UInt32(kVK_ANSI_Q): "q", UInt32(kVK_ANSI_R): "r",
        UInt32(kVK_ANSI_S): "s", UInt32(kVK_ANSI_T): "t", UInt32(kVK_ANSI_U): "u",
        UInt32(kVK_ANSI_V): "v", UInt32(kVK_ANSI_W): "w", UInt32(kVK_ANSI_X): "x",
        UInt32(kVK_ANSI_Y): "y", UInt32(kVK_ANSI_Z): "z",
        UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
        UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
        UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
        UInt32(kVK_ANSI_9): "9",
        UInt32(kVK_ANSI_Minus): "-", UInt32(kVK_ANSI_Equal): "=",
        UInt32(kVK_ANSI_LeftBracket): "[", UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_Semicolon): ";", UInt32(kVK_ANSI_Quote): "'",
        UInt32(kVK_ANSI_Comma): ",", UInt32(kVK_ANSI_Period): ".",
        UInt32(kVK_ANSI_Slash): "/", UInt32(kVK_ANSI_Backslash): "\\",
        UInt32(kVK_ANSI_Grave): "`"
    ]
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let autoCopyOnCapture = "snapvault.autoCopyOnCapture"
        static let defaultExportFormat = "snapvault.defaultExportFormat"
        static let exportQuality = "snapvault.exportQuality"
        static let hotKeys = "snapvault.hotKeys"
    }

    @Published var autoCopyOnCapture: Bool {
        didSet { UserDefaults.standard.set(autoCopyOnCapture, forKey: Keys.autoCopyOnCapture) }
    }

    @Published var defaultExportFormat: ExportFormat {
        didSet { UserDefaults.standard.set(defaultExportFormat.rawValue, forKey: Keys.defaultExportFormat) }
    }

    @Published var exportQuality: Double {
        didSet { UserDefaults.standard.set(exportQuality, forKey: Keys.exportQuality) }
    }

    @Published var hotKeys: [HotKeyManager.Action: HotKeyCombo] {
        didSet {
            persistHotKeys()
            onHotKeysChanged?()
        }
    }

    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginError: String?

    var onHotKeysChanged: (() -> Void)?

    static let defaultHotKeys: [HotKeyManager.Action: HotKeyCombo] = [
        .regionCapture: .defaultRegion,
        .scrollCapture: .defaultScroll,
        .fullScreenCapture: .defaultFullScreen,
        .openLibrary: .defaultOpenLibrary
    ]

    init() {
        let defaults = UserDefaults.standard
        self.autoCopyOnCapture = defaults.bool(forKey: Keys.autoCopyOnCapture)

        if let rawFormat = defaults.string(forKey: Keys.defaultExportFormat),
           let format = ExportFormat(rawValue: rawFormat) {
            self.defaultExportFormat = format
        } else {
            self.defaultExportFormat = .png
        }

        let storedQuality = defaults.double(forKey: Keys.exportQuality)
        self.exportQuality = storedQuality > 0 ? min(1.0, max(0.3, storedQuality)) : 0.9

        if let data = defaults.data(forKey: Keys.hotKeys),
           let decoded = try? JSONDecoder().decode([UInt32: HotKeyCombo].self, from: data) {
            var merged = Self.defaultHotKeys
            for (rawID, combo) in decoded {
                if let action = HotKeyManager.Action(rawValue: rawID) {
                    merged[action] = combo
                }
            }
            self.hotKeys = merged
        } else {
            self.hotKeys = Self.defaultHotKeys
        }

        refreshLaunchAtLoginStatus()
    }

    func combo(for action: HotKeyManager.Action) -> HotKeyCombo {
        hotKeys[action] ?? Self.defaultHotKeys[action] ?? .defaultRegion
    }

    func setCombo(_ combo: HotKeyCombo, for action: HotKeyManager.Action) {
        hotKeys[action] = combo
    }

    func resetHotKeysToDefaults() {
        hotKeys = Self.defaultHotKeys
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLoginError = "Could not update Login Items: \(error.localizedDescription)"
            refreshLaunchAtLoginStatus()
        }
    }

    private func persistHotKeys() {
        var rawDict: [UInt32: HotKeyCombo] = [:]
        for (action, combo) in hotKeys {
            rawDict[action.rawValue] = combo
        }
        if let data = try? JSONEncoder().encode(rawDict) {
            UserDefaults.standard.set(data, forKey: Keys.hotKeys)
        }
    }
}
