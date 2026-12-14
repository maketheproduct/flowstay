import FlowstayCore
import SwiftUI

struct PermissionsSettingsView: View {
    let status: SettingsStatus
    let actions: SettingsActions

    var body: some View {
        Form {
            Section {
                if status.criticalPermissionsGranted {
                    SettingsNotice(kind: .success, text: "Flowstay has everything it needs to transcribe.")
                } else {
                    SettingsNotice(kind: .warning, text: "Allow microphone access so Flowstay can transcribe.")
                }
            }

            Section("Required") {
                permissionRow(
                    title: "Microphone",
                    symbol: "mic.fill",
                    tint: .red,
                    detail: "Hears you while you're recording. Flowstay only opens the microphone while recording.",
                    granted: status.hasMicrophonePermission,
                    action: actions.requestMicrophone
                )
            }

            Section("Optional") {
                permissionRow(
                    title: "Accessibility",
                    symbol: "accessibility",
                    tint: .blue,
                    detail: "Pastes transcripts into the app you're using.",
                    granted: status.hasAccessibilityPermission,
                    action: actions.requestAccessibility
                )
                permissionRow(
                    title: "Notifications",
                    symbol: "bell.badge.fill",
                    tint: .red,
                    detail: "Tells you when a model finishes downloading or something needs attention.",
                    granted: status.notificationsGranted,
                    action: actions.requestNotifications
                )
            }

            if status.recoveryNeeded {
                Section("Startup Help") {
                    HStack {
                        SettingsNotice(kind: .warning, text: "Flowstay had trouble starting last time, so some features are limited.")
                        Spacer()
                        Button("Fix Startup Issues…", action: actions.openRecovery)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }

    private func permissionRow(
        title: String,
        symbol: String,
        tint: Color,
        detail: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        SettingsRow(title: title, symbol: symbol, tint: tint, detail: detail) {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            } else {
                Button("Allow…", action: action)
            }
        }
    }
}
