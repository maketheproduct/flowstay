import AppKit
import FlowstayCore
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var appState: AppState
    let status: SettingsStatus
    let actions: SettingsActions

    private static let silenceTimeouts: [(label: String, seconds: Double)] = [
        ("Never", 0), ("15 seconds", 15), ("30 seconds", 30), ("45 seconds", 45), ("1 minute", 60), ("90 seconds", 90),
    ]

    var body: some View {
        Form {
            if status.recoveryNeeded {
                Section {
                    HStack {
                        SettingsNotice(
                            kind: .warning,
                            text: "Flowstay had trouble starting last time, so some features are limited until you review the suggested fixes."
                        )
                        Spacer()
                        Button("Fix Startup Issues…", action: actions.openRecovery)
                    }
                }
            }

            Section("Speech") {
                SettingsRow(
                    title: "NVIDIA Parakeet V3",
                    symbol: "waveform.badge.mic",
                    tint: .flowstayBlue,
                    detail: "Runs on this Mac. Detects 25 European languages automatically."
                ) {
                    if status.isModelsReady {
                        StatusBadge(text: "Ready", tint: .green)
                    } else if status.engineError == nil {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Loading").foregroundStyle(.secondary)
                        }
                    } else {
                        StatusBadge(text: "Not ready", tint: .orange)
                    }
                }

                if let error = status.engineError {
                    HStack {
                        SettingsNotice(kind: .warning, text: error)
                        Spacer()
                        Button("Download Model", action: actions.downloadModel)
                    }
                }

                SettingsRow(
                    title: "Microphone",
                    symbol: "mic.fill",
                    tint: .red,
                    detail: "Flowstay uses the input selected in Sound settings."
                ) {
                    Button("Sound Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound?input") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }

            Section("Transcription") {
                SettingsRow(
                    title: "Paste into the active app",
                    symbol: "doc.on.clipboard.fill",
                    tint: .teal,
                    detail: status.hasAccessibilityPermission ? nil : "Needs Accessibility permission."
                ) {
                    Toggle("", isOn: Binding(
                        get: { status.hasAccessibilityPermission && appState.autoPasteEnabled },
                        set: { appState.autoPasteEnabled = $0 }
                    ))
                    .labelsHidden()
                    .disabled(!status.hasAccessibilityPermission)
                }

                if !status.hasAccessibilityPermission {
                    Button("Grant Accessibility Permission…", action: actions.requestAccessibility)
                }

                SettingsRow(
                    title: "Stop after silence",
                    symbol: "timer",
                    tint: .orange,
                    detail: "Ends a recording when you stop talking for this long."
                ) {
                    Picker("", selection: $appState.silenceTimeoutSeconds) {
                        ForEach(Self.silenceTimeouts, id: \.seconds) { option in
                            Text(option.label).tag(option.seconds)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            Section("Feedback") {
                SettingsRow(
                    title: "Show recording indicator",
                    symbol: "capsule.fill",
                    tint: .flowstayBlue,
                    detail: "Shows recording, processing and results at the top of the screen."
                ) {
                    Toggle("", isOn: $appState.showOverlay).labelsHidden()
                }

                SettingsRow(title: "Play sounds", symbol: "speaker.wave.2.fill", tint: .pink, detail: "When recording starts, stops and finishes.") {
                    Toggle("", isOn: $appState.soundFeedbackEnabled).labelsHidden()
                }
            }

            Section("System") {
                SettingsRow(title: "Open at login", symbol: "power", tint: .gray) {
                    Toggle("", isOn: $appState.launchAtLogin).labelsHidden()
                }
            }

            Section {
                SettingsRow(
                    title: "Average dictation speed",
                    symbol: "chart.line.uptrend.xyaxis",
                    tint: .green,
                    detail: appState.averageWPM > 0 ? "Across your recent sessions." : "Appears after a few dictations."
                ) {
                    if appState.averageWPM > 0 {
                        Text("\(appState.averageWPM) wpm")
                            .font(.title3.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.flowstayBlue)
                    }
                }
            }

            Section("Updates") {
                SettingsRow(
                    title: "Flowstay \(status.appVersion)",
                    symbol: "arrow.down.circle.fill",
                    tint: .blue,
                    detail: status.updaterUnavailableReason ?? "Checks for updates automatically."
                ) {
                    Button(status.isCheckingForUpdates ? "Checking…" : "Check for Updates", action: actions.checkForUpdates)
                        .disabled(status.isCheckingForUpdates || !status.isUpdaterAvailable)
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }
}
