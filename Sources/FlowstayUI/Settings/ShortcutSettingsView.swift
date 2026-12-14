import FlowstayCore
import KeyboardShortcuts
import SwiftUI

struct ShortcutSettingsView: View {
    @Bindable var appState: AppState
    @State private var validationMessage: String?
    @State private var lastValidToggleShortcut: KeyboardShortcuts.Shortcut?
    @State private var lastValidHoldShortcut: KeyboardShortcuts.Shortcut?

    var body: some View {
        Form {
            Section {
                SettingsRow(title: "Start and stop", symbol: "keyboard.fill", tint: .indigo, detail: "Press once to start, again to stop.") {
                    KeyboardShortcuts.Recorder(for: .toggleDictation, onChange: handleToggleShortcutChange)
                }
            }

            Section {
                Picker("Shortcut style", selection: $appState.hotkeyPressMode) {
                    ForEach(HotkeyPressMode.allCases, id: \.rawValue) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if appState.hotkeyPressMode != .toggle {
                    Picker("Hold to talk with", selection: $appState.holdToTalkInputSource) {
                        ForEach(HoldToTalkInputSource.allCases, id: \.rawValue) { source in
                            Text(source.displayName).tag(source)
                        }
                    }

                    if appState.holdToTalkInputSource == .alternativeShortcut {
                        LabeledContent("Hold-to-talk shortcut") {
                            KeyboardShortcuts.Recorder(for: .holdToTalk, onChange: handleHoldShortcutChange)
                        }
                    }
                }

                if let validationMessage {
                    SettingsNotice(kind: .warning, text: validationMessage)
                }
            } header: {
                Text("Behavior")
            } footer: {
                Text(behaviorDescription)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onAppear(perform: syncShortcutState)
        .onChange(of: appState.holdToTalkInputSource) { _, _ in
            syncShortcutState()
        }
    }

    private var toggleShortcut: String {
        KeyboardShortcuts.getShortcut(for: .toggleDictation).map(safeShortcutDescription) ?? "⌥Space"
    }

    private var holdShortcut: String? {
        KeyboardShortcuts.getShortcut(for: .holdToTalk).map(safeShortcutDescription)
    }

    private var behaviorDescription: String {
        let usesFn = appState.holdToTalkInputSource == .functionKey
        switch appState.hotkeyPressMode {
        case .toggle:
            return "Press \(toggleShortcut) to start transcribing and again to stop."
        case .hold:
            if usesFn {
                return "Hold Fn while you speak and let go to stop."
            }
            if let holdShortcut {
                return "Hold \(holdShortcut) while you speak and let go to stop."
            }
            return "Set a hold-to-talk shortcut, then hold it while you speak."
        case .both:
            if usesFn {
                return "Press \(toggleShortcut) to start and stop, or hold Fn while you speak."
            }
            if let holdShortcut {
                return "Press \(toggleShortcut) to start and stop, or hold \(holdShortcut) while you speak."
            }
            return "Press \(toggleShortcut) to start and stop. Set a hold-to-talk shortcut to also hold while you speak."
        }
    }

    private func syncShortcutState() {
        lastValidToggleShortcut = KeyboardShortcuts.getShortcut(for: .toggleDictation)
        let configuredHold = KeyboardShortcuts.getShortcut(for: .holdToTalk)
        if appState.holdToTalkInputSource == .alternativeShortcut, let configuredHold, configuredHold == lastValidToggleShortcut {
            KeyboardShortcuts.setShortcut(nil, for: .holdToTalk)
            lastValidHoldShortcut = nil
            validationMessage = "The hold shortcut matched the start/stop shortcut, so it was cleared."
            return
        }
        lastValidHoldShortcut = configuredHold
        validationMessage = nil
    }

    private func handleToggleShortcutChange(_ newShortcut: KeyboardShortcuts.Shortcut?) {
        if appState.holdToTalkInputSource == .alternativeShortcut,
           let newShortcut,
           newShortcut == KeyboardShortcuts.getShortcut(for: .holdToTalk)
        {
            KeyboardShortcuts.setShortcut(lastValidToggleShortcut, for: .toggleDictation)
            validationMessage = "The start/stop and hold shortcuts must be different."
            return
        }
        lastValidToggleShortcut = newShortcut
        validationMessage = nil
    }

    private func handleHoldShortcutChange(_ newShortcut: KeyboardShortcuts.Shortcut?) {
        guard appState.holdToTalkInputSource == .alternativeShortcut else {
            lastValidHoldShortcut = newShortcut
            validationMessage = nil
            return
        }
        if let newShortcut, newShortcut == KeyboardShortcuts.getShortcut(for: .toggleDictation) {
            KeyboardShortcuts.setShortcut(lastValidHoldShortcut, for: .holdToTalk)
            validationMessage = "The start/stop and hold shortcuts must be different."
            return
        }
        lastValidHoldShortcut = newShortcut
        validationMessage = nil
    }
}
