import Carbon
import Foundation

/// Registers global keyboard shortcuts via Carbon RegisterEventHotKey
/// (works in background without requiring Accessibility permissions).
final class HotKeyManager {
    enum Action: UInt32 {
        case regionCapture = 1
        case scrollCapture = 2
        case fullScreenCapture = 3
        case openLibrary = 4
    }

    private var eventHandler: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private let onAction: (Action) -> Void

    init(onAction: @escaping (Action) -> Void) {
        self.onAction = onAction
        installHandler()
        registerDefaults()
    }

    deinit {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandler {
            RemoveEventHandler(handler)
        }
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

    private func registerDefaults() {
        let ctrlShift = UInt32(controlKey | shiftKey)
        // Control + Shift + S -> Region Capture
        register(keyCode: UInt32(kVK_ANSI_S), modifiers: ctrlShift, action: .regionCapture)
        // Control + Shift + 4 -> Scroll Capture
        register(keyCode: UInt32(kVK_ANSI_4), modifiers: ctrlShift, action: .scrollCapture)
        // Control + Shift + 2 -> Full Screen Capture
        register(keyCode: UInt32(kVK_ANSI_2), modifiers: ctrlShift, action: .fullScreenCapture)
        // Control + Shift + L -> Open Editor & Library
        register(keyCode: UInt32(kVK_ANSI_L), modifiers: ctrlShift, action: .openLibrary)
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
