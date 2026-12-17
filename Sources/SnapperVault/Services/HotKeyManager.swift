import Carbon
import Foundation

/// Registers global keyboard shortcuts via Carbon RegisterEventHotKey
/// (works in background without requiring Accessibility permissions).
final class HotKeyManager {
    enum Action: UInt32, CaseIterable, Identifiable {
        case regionCapture = 1
        case scrollCapture = 2
        case fullScreenCapture = 3
        case openLibrary = 4

        var id: UInt32 { rawValue }

        var title: String {
            switch self {
            case .regionCapture: return "Region Capture"
            case .scrollCapture: return "Scroll Capture"
            case .fullScreenCapture: return "Full Screen Capture"
            case .openLibrary: return "Open Editor & Library"
            }
        }
    }

    private var eventHandler: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var currentBindings: [Action: HotKeyCombo] = [:]
    private var isSuspended = false
    private let onAction: (Action) -> Void

    init(bindings: [Action: HotKeyCombo], onAction: @escaping (Action) -> Void) {
        self.onAction = onAction
        installHandler()
        updateBindings(bindings)
    }

    deinit {
        unregisterAll()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
        }
    }

    func updateBindings(_ bindings: [Action: HotKeyCombo]) {
        currentBindings = bindings
        guard !isSuspended else { return }
        reregisterAll()
    }

    func setSuspended(_ suspended: Bool) {
        guard isSuspended != suspended else { return }
        isSuspended = suspended
        if suspended {
            unregisterAll()
        } else {
            reregisterAll()
        }
    }

    private func reregisterAll() {
        unregisterAll()
        for action in Action.allCases {
            if let combo = currentBindings[action] {
                register(keyCode: combo.keyCode, modifiers: combo.modifiers, action: action)
            }
        }
    }

    private func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if status == noErr, let action = Action(rawValue: hotKeyID.id) {
                    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                    DispatchQueue.main.async {
                        manager.onAction(action)
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandler
        )
    }

    private func register(keyCode: UInt32, modifiers: UInt32, action: Action) {
        let hotKeyID = EventHotKeyID(signature: OSType(0x534E5056), id: action.rawValue) // 'SNPV'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }
}
