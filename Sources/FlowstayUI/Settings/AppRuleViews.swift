import AppKit
import FlowstayCore
import SwiftUI

// MARK: - App Selector Sheet

struct AppSelectorView: View {
    let appState: AppState
    let onSelectApp: (DetectedApp) -> Void
    let onDismiss: () -> Void
    @State private var apps: [DetectedApp] = []
    @State private var isLoading = true
    @State private var searchText = ""

    var filteredApps: [DetectedApp] {
        if searchText.isEmpty {
            return apps
        }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Select an app")
                .font(.headline)

            TextField("Search apps...", text: $searchText)
                .textFieldStyle(.roundedBorder)

            List(filteredApps) { app in
                Button {
                    onSelectApp(app)
                } label: {
                    AppSelectorRow(app: app, ruleSummary: ruleSummary(for: app))
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            .overlay {
                if isLoading {
                    ProgressView()
                } else if filteredApps.isEmpty {
                    Text("No apps found")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Cancel") {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()
            }
        }
        .padding()
        .frame(width: 450, height: 520)
        .task {
            apps = await AppDetectionService.shared.availableApps()
            isLoading = false
        }
    }

    private func ruleSummary(for app: DetectedApp) -> String {
        guard let rule = appState.appRules.first(where: { $0.appBundleId == app.bundleId }) else {
            return "No rule set"
        }
        if rule.personaId == "none" {
            return "Currently: No persona"
        }
        if let persona = appState.allPersonas.first(where: { $0.id == rule.personaId }) {
            return "Currently: \(persona.name)"
        }
        return "Currently: Unknown persona"
    }
}

private struct AppSelectorRow: View {
    let app: DetectedApp
    let ruleSummary: String

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let icon = app.icon {
                    Image(nsImage: icon)
                        .resizable()
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.subheadline)
                Text(ruleSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

// MARK: - App Rule Picker Sheet

struct AppRulePickerView: View {
    let app: DetectedApp
    let appState: AppState
    let onDismiss: () -> Void
    @State private var selectedPersonaId: String

    init(app: DetectedApp, appState: AppState, onDismiss: @escaping () -> Void) {
        self.app = app
        self.appState = appState
        self.onDismiss = onDismiss
        let existing = appState.appRules.first { $0.appBundleId == app.bundleId }?.personaId
        _selectedPersonaId = State(initialValue: existing ?? appState.selectedPersonaId ?? "none")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: "app.dashed")
                            .font(.system(size: 32))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Persona for")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(app.name)
                        .font(.title3.weight(.semibold))
                }
                Spacer()
            }
            .padding([.horizontal, .top], 20)

            Form {
                Picker("Persona", selection: $selectedPersonaId) {
                    Text("No persona").tag("none")
                    ForEach(appState.allPersonas) { persona in
                        Text([persona.emoji, persona.name].compactMap(\.self).joined(separator: "  "))
                            .tag(persona.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)

            HStack {
                Button("Cancel", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    appState.addAppRule(AppRule(
                        appBundleId: app.bundleId,
                        appName: app.name,
                        appIcon: AppDetectionService.shared.getIconData(for: app),
                        personaId: selectedPersonaId
                    ))
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 420, height: 460)
    }
}
