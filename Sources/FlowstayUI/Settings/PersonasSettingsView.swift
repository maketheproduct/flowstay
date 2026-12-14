import AppKit
import FlowstayCore
import SwiftUI

struct PersonasSettingsView: View {
    @Bindable var appState: AppState
    let status: SettingsStatus
    let actions: SettingsActions

    @ObservedObject private var modelCache = OpenRouterModelCache.shared
    @State private var editingPersona: PersonaEditorView.Mode?
    @State private var personaPendingDeletion: Persona?
    @State private var rulePendingDeletion: AppRule?
    @State private var showingAppSelector = false
    @State private var appForRule: DetectedApp?
    @State private var showingModelBrowser = false
    @State private var showingDisconnectConfirmation = false

    private var providerId: String {
        appState.selectedAIProviderId ?? AIProviderIdentifier.appleIntelligence.rawValue
    }

    private var providerStatus: AIProviderStatus {
        status.providerStatus(for: providerId)
    }

    var body: some View {
        Form {
            providerSection
            personasSection
            if appState.personasEnabled, providerStatus.isAvailable {
                defaultPersonaSection
                appRulesSection
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .sheet(item: $editingPersona) { mode in
            PersonaEditorView(mode: mode, appState: appState)
        }
        .sheet(isPresented: $showingAppSelector) {
            AppSelectorView(appState: appState) { app in
                showingAppSelector = false
                appForRule = app
            } onDismiss: {
                showingAppSelector = false
            }
        }
        .sheet(item: $appForRule) { app in
            AppRulePickerView(app: app, appState: appState) {
                appForRule = nil
            }
        }
        .sheet(isPresented: $showingModelBrowser) {
            OpenRouterModelBrowserView(appState: appState, modelCache: modelCache) {
                showingModelBrowser = false
            }
        }
        .confirmationDialog(
            "Delete “\(personaPendingDeletion?.name ?? "persona")”?",
            isPresented: Binding(get: { personaPendingDeletion != nil }, set: {
                if !$0 {
                    personaPendingDeletion = nil
                }
            }),
            presenting: personaPendingDeletion
        ) { persona in
            Button("Delete", role: .destructive) {
                appState.deletePersona(id: persona.id)
            }
        } message: { _ in
            Text("You can't undo this.")
        }
        .dialogSuppressionToggle(isSuppressed: Binding(
            get: { !appState.showPersonaDeleteConfirmation },
            set: { appState.showPersonaDeleteConfirmation = !$0 }
        ))
        .confirmationDialog(
            "Remove the rule for \(rulePendingDeletion?.appName ?? "this app")?",
            isPresented: Binding(get: { rulePendingDeletion != nil }, set: {
                if !$0 {
                    rulePendingDeletion = nil
                }
            }),
            presenting: rulePendingDeletion
        ) { rule in
            Button("Remove", role: .destructive) {
                appState.deleteAppRule(id: rule.id)
            }
        }
        .dialogSuppressionToggle(isSuppressed: Binding(
            get: { !appState.showAppRuleDeleteConfirmation },
            set: { appState.showAppRuleDeleteConfirmation = !$0 }
        ))
        .confirmationDialog("Disconnect OpenRouter?", isPresented: $showingDisconnectConfirmation) {
            Button("Disconnect", role: .destructive, action: actions.disconnectOpenRouter)
        } message: {
            Text("You'll need to connect again to use OpenRouter models.")
        }
        .onAppear(perform: actions.refreshProviders)
        .onChange(of: appState.selectedAIProviderId) { _, _ in
            actions.refreshProviders()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("FlowstayWillTerminate"))) { _ in
            editingPersona = nil
            showingAppSelector = false
            appForRule = nil
            showingModelBrowser = false
        }
    }

    // MARK: - Provider

    private var providerSection: some View {
        Section {
            Picker(selection: Binding(get: { providerId }, set: { appState.selectedAIProviderId = $0 })) {
                Text("Apple Intelligence").tag(AIProviderIdentifier.appleIntelligence.rawValue)
                Text("Claude Code").tag(AIProviderIdentifier.claudeCode.rawValue)
                Text("OpenRouter").tag(AIProviderIdentifier.openRouter.rawValue)
            } label: {
                SettingsRow(title: "Rewrite with", symbol: "sparkles", tint: .purple, detail: privacyDescription)
            }

            switch providerId {
            case AIProviderIdentifier.openRouter.rawValue:
                openRouterRows
            case AIProviderIdentifier.claudeCode.rawValue:
                claudeCodeRows
            default:
                appleIntelligenceRows
            }
        } header: {
            Text("AI Provider")
        } footer: {
            if providerId == AIProviderIdentifier.claudeCode.rawValue, status.claudeCodeStatus.isAvailable {
                Text(claudeCodeModeDescription)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var privacyDescription: String {
        switch providerId {
        case AIProviderIdentifier.openRouter.rawValue: "Sends transcripts to OpenRouter's cloud models."
        case AIProviderIdentifier.claudeCode.rawValue: "Uses the Claude Code CLI on this Mac and your Claude account."
        default: "Private, on this Mac."
        }
    }

    @ViewBuilder
    private var appleIntelligenceRows: some View {
        switch status.appleIntelligenceStatus {
        case .available:
            SettingsNotice(kind: .success, text: "Apple Intelligence is ready.")
        case let .notConfigured(reason), let .unavailable(reason):
            HStack {
                SettingsNotice(kind: .warning, text: reason)
                Spacer()
                Button("Open Settings…") {
                    SystemSettingsHelper.openAppleIntelligenceSettings()
                }
            }
        case .rateLimited:
            SettingsNotice(kind: .warning, text: "Apple Intelligence is busy. Try again shortly.")
        }
    }

    @ViewBuilder
    private var claudeCodeRows: some View {
        switch status.claudeCodeStatus {
        case .available:
            Picker("Model", selection: Binding(
                get: { appState.selectedClaudeCodeModelId ?? "" },
                set: { appState.selectedClaudeCodeModelId = $0.isEmpty ? nil : $0 }
            )) {
                Text("Default").tag("")
                Divider()
                Text("Haiku: fastest").tag("haiku")
                Text("Sonnet: balanced").tag("sonnet")
                Text("Opus: best quality").tag("opus")
                Text("Fable: most capable, slowest").tag("fable")
            }
            Picker("Mode", selection: $appState.claudeCodeProcessingMode) {
                Text("Rewrite only").tag(ClaudeCodeProcessingMode.rewriteOnly.rawValue)
                Text("Assistant (experimental)").tag(ClaudeCodeProcessingMode.assistant.rawValue)
            }
        case let .notConfigured(reason):
            HStack {
                SettingsNotice(kind: .info, text: "\(reason). Install Claude Code, then run `claude login` in Terminal.")
                Spacer()
                Button("Check Again", action: actions.recheckClaudeCode)
            }
        case let .unavailable(reason):
            HStack {
                SettingsNotice(kind: .warning, text: reason)
                Spacer()
                Button("Check Again", action: actions.recheckClaudeCode)
            }
        case .rateLimited:
            SettingsNotice(kind: .warning, text: "Claude Code is rate limited right now.")
        }
    }

    private var claudeCodeModeDescription: String {
        if appState.claudeCodeProcessingMode == ClaudeCodeProcessingMode.assistant.rawValue {
            return "Claude can answer requests in your dictation instead of only rewriting it. Model names always use the newest version."
        }
        return "Claude only rewrites what you said, with tools turned off. Model names always use the newest version."
    }

    @ViewBuilder
    private var openRouterRows: some View {
        if status.isOpenRouterConnected {
            LabeledContent("Model") {
                Button {
                    showingModelBrowser = true
                } label: {
                    HStack(spacing: 6) {
                        Text(selectedOpenRouterModelName)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent("Account") {
                HStack {
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Disconnect…") { showingDisconnectConfirmation = true }
                }
            }
        } else {
            HStack {
                Text("Connect your OpenRouter account to use its models.")
                    .foregroundStyle(.secondary)
                Spacer()
                if status.isOpenRouterAuthenticating {
                    ProgressView().controlSize(.small)
                }
                Button(status.isOpenRouterAuthenticating ? "Connecting…" : "Connect…", action: actions.connectOpenRouter)
                    .disabled(status.isOpenRouterAuthenticating)
            }
            if let error = status.openRouterAuthError {
                SettingsNotice(kind: .warning, text: error)
            }
            if let url = URL(string: "https://openrouter.ai") {
                Link("Create a free OpenRouter account", destination: url)
            }
        }
    }

    private var selectedOpenRouterModelName: String {
        if let id = appState.selectedOpenRouterModelId, let model = modelCache.model(for: id) {
            return model.name
        }
        return "Automatic (free)"
    }

    // MARK: - Personas

    private var personasSection: some View {
        Section {
            SettingsRow(
                title: "Rewrite transcripts with a persona",
                symbol: "theatermask.and.paintbrush.fill",
                tint: .purple,
                detail: "Adjusts tone and formatting, from professional to casual."
            ) {
                Toggle("", isOn: Binding(
                    get: { appState.personasEnabled && providerStatus.isAvailable },
                    set: { appState.personasEnabled = $0 }
                ))
                .labelsHidden()
                .disabled(!providerStatus.isAvailable)
            }
        } footer: {
            if !providerStatus.isAvailable {
                Text("Set up the AI provider above to use personas.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var defaultPersonaSection: some View {
        Section {
            Picker("Default persona", selection: $appState.selectedPersonaId) {
                PersonaPickerLabel(name: "None", detail: "Paste exactly what you said", emoji: nil)
                    .tag(String?.none)
                ForEach(appState.allPersonas) { persona in
                    PersonaPickerLabel(name: persona.name, detail: persona.instruction, emoji: persona.emoji)
                        .tag(Optional(persona.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            HStack {
                Text("Default Persona")
                Spacer()
                Button {
                    editingPersona = .create
                } label: {
                    Label("New Persona", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .font(.callout)
            }
        } footer: {
            if appState.allPersonas.contains(where: { !$0.isBuiltIn }) {
                customPersonaControls
            }
        }
    }

    private var customPersonaControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your personas")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(appState.allPersonas.filter { !$0.isBuiltIn }) { persona in
                HStack {
                    Text("\(persona.emoji ?? "✦")  \(persona.name)")
                    Spacer()
                    Button("Edit") { editingPersona = .edit(persona) }
                    Button("Delete", role: .destructive) {
                        if appState.showPersonaDeleteConfirmation {
                            personaPendingDeletion = persona
                        } else {
                            appState.deletePersona(id: persona.id)
                        }
                    }
                }
                .buttonStyle(.borderless)
                .font(.callout)
            }
        }
    }

    // MARK: - App rules

    private var appRulesSection: some View {
        Section {
            SettingsRow(
                title: "Use a different persona per app",
                symbol: "square.grid.2x2.fill",
                tint: .indigo,
                detail: "Picks the persona based on the app you're dictating into."
            ) {
                Toggle("", isOn: $appState.useSmartAppDetection).labelsHidden()
            }

            if appState.useSmartAppDetection {
                ForEach(sortedRules) { rule in
                    AppRuleRow(rule: rule, personaName: personaName(for: rule)) {
                        appForRule = DetectedApp(
                            bundleId: rule.appBundleId,
                            name: rule.appName,
                            icon: rule.appIcon.flatMap(NSImage.init(data:))
                        )
                    } onDelete: {
                        if appState.showAppRuleDeleteConfirmation {
                            rulePendingDeletion = rule
                        } else {
                            appState.deleteAppRule(id: rule.id)
                        }
                    }
                }
                Button {
                    showingAppSelector = true
                } label: {
                    Label("Add App…", systemImage: "plus")
                }
            }
        } header: {
            Text("Apps")
        }
    }

    private var sortedRules: [AppRule] {
        appState.appRules.sorted { $0.appName.localizedStandardCompare($1.appName) == .orderedAscending }
    }

    private func personaName(for rule: AppRule) -> String {
        if rule.personaId == "none" {
            return "No persona"
        }
        if let persona = appState.allPersonas.first(where: { $0.id == rule.personaId }) {
            return [persona.emoji, persona.name].compactMap(\.self).joined(separator: " ")
        }
        return "Unknown persona"
    }
}

private struct PersonaPickerLabel: View {
    let name: String
    let detail: String
    let emoji: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(emoji ?? "")
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct AppRuleRow: View {
    let rule: AppRule
    let personaName: String
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var icon: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 24, height: 24)

            Text(rule.appName)
            Spacer()
            Button(action: onEdit) {
                HStack(spacing: 4) {
                    Text(personaName)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Remove rule")
        }
        // Decode the stored icon once rather than on every render.
        .task(id: rule.appIcon) {
            icon = rule.appIcon.flatMap(NSImage.init(data:))
        }
    }
}
