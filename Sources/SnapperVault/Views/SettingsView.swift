import AppKit
import SwiftUI

@MainActor
final class ShortcutRecorderState: ObservableObject {
    @Published var recordingAction: HotKeyManager.Action?
    private var keyMonitor: Any?
    private var onRecordingChanged: ((Bool) -> Void)?

    func configure(onRecordingChanged: @escaping (Bool) -> Void) {
        self.onRecordingChanged = onRecordingChanged
    }

    func startRecording(action: HotKeyManager.Action, settings: AppSettings) {
        stopRecording()
        recordingAction = action
        onRecordingChanged?(true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak settings] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Escape
                self.stopRecording()
                return nil
            }
            if let captured = HotKeyCombo.from(event: event) {
                settings?.setCombo(captured, for: action)
                self.stopRecording()
                return nil
            }
            NSSound.beep()
            return nil
        }
    }

    func stopRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        let wasRecording = recordingAction != nil
        recordingAction = nil
        if wasRecording {
            onRecordingChanged?(false)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var recorder: ShortcutRecorderState

    var body: some View {
        Form {
            Section("General") {
                Toggle(
                    "Launch SnapperVault at login",
                    isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.setLaunchAtLogin($0) }
                    )
                )

                if let err = settings.launchAtLoginError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Toggle(
                    "Auto-copy screenshot to clipboard after capture",
                    isOn: $settings.autoCopyOnCapture
                )
            }

            Section("Export") {
                Picker("Default export format", selection: $settings.defaultExportFormat) {
                    ForEach(ExportFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("JPEG / WebP quality")
                    Spacer()
                    Slider(value: $settings.exportQuality, in: 0.3...1.0, step: 0.05)
                        .frame(width: 170)
                    Text("\(Int(round(settings.exportQuality * 100)))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }

            Section {
                ForEach(HotKeyManager.Action.allCases) { action in
                    let isRecording = recorder.recordingAction == action
                    HStack {
                        Text(action.title)
                        Spacer()
                        Button {
                            if isRecording {
                                recorder.stopRecording()
                            } else {
                                recorder.startRecording(action: action, settings: settings)
                            }
                        } label: {
                            Text(isRecording ? "Press shortcut…" : settings.combo(for: action).displayString)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .frame(minWidth: 112)
                                .padding(.vertical, 3)
                                .padding(.horizontal, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isRecording ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isRecording ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    Text("Use ⌘, ⌃, or ⌥ with any key. Press Esc to cancel.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset to Defaults") {
                        recorder.stopRecording()
                        settings.resetHotKeysToDefaults()
                    }
                }
            } header: {
                Text("Global Shortcuts")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 420)
        .onAppear {
            settings.refreshLaunchAtLoginStatus()
        }
        .onDisappear {
            recorder.stopRecording()
        }
    }
}
