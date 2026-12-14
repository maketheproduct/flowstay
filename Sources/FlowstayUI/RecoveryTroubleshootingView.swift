import AppKit
import FlowstayCore
import SwiftUI

enum RecoveryCardStyle {
    case actionable
    case limitation
    case info
}

struct RecoveryActionPresentation: Identifiable {
    let action: RecoveryAction
    let title: String
    let detail: String

    var id: String {
        action.id
    }
}

struct RecoveryPresentationCard: Identifiable {
    let id: String
    let title: String
    let message: String
    let style: RecoveryCardStyle
    let actions: [RecoveryActionPresentation]
}

@MainActor
final class RecoveryTroubleshootingViewModel: ObservableObject {
    @Published private(set) var snapshot: StartupRecoverySnapshot
    @Published private(set) var diagnostics: RecoveryDiagnostics
    @Published var statusMessage: String?
    @Published var lastReportDestination: RecoveryReportDestination?
    @Published var isShowingAdvancedDetails = false

    private let defaults: UserDefaults
    private unowned let appState: AppState

    init(
        appState: AppState,
        defaults: UserDefaults = .standard
    ) {
        self.appState = appState
        self.defaults = defaults
        let initialSnapshot = StartupRecoveryManager.shared.snapshot
        snapshot = initialSnapshot
        diagnostics = RecoveryDiagnosticsService.collect(snapshot: initialSnapshot, defaults: defaults)
    }

    var primaryTitle: String {
        autoPresentedTitle
    }

    var primaryMessage: String {
        autoPresentedMessage
    }

    var summaryRows: [(title: String, message: String)] {
        [
            (
                "What happened",
                "Flowstay had trouble finishing startup, so it opened in a safer mode for this launch."
            ),
            (
                "What is limited right now",
                temporaryLimitationsSummary
            ),
            (
                "What to do next",
                recommendedActions.isEmpty
                    ? "Restart Flowstay when you're ready to leave the safer startup mode, or share a support report if something still feels off."
                    : "Use Fix and Restart to repair the settings most likely to block a normal startup."
            ),
        ]
    }

    var actionableCards: [RecoveryPresentationCard] {
        presentedCards.filter { $0.style == .actionable }
    }

    var limitationCards: [RecoveryPresentationCard] {
        presentedCards.filter { $0.style != .actionable }
    }

    var recommendedActions: [RecoveryAction] {
        uniqueActions(from: diagnostics.highlightedChecks.filter { $0.status == .repairable })
    }

    var primaryActionTitle: String {
        recommendedActions.isEmpty ? "Restart Flowstay" : "Fix and Restart"
    }

    var canRestartNormally: Bool {
        snapshot.isDegradedLaunch || !recommendedActions.isEmpty
    }

    var additionalActions: [RecoveryActionPresentation] {
        let recommendedIDs = Set(recommendedActions.map(\.id))
        return allActionPresentations.filter { !recommendedIDs.contains($0.id) }
    }

    var advancedChecks: [RecoveryCheckResult] {
        diagnostics.highlightedChecks
    }

    var skippedSubsystemsDescription: String {
        if snapshot.skippedSubsystems.isEmpty {
            return "No startup features were paused for this launch."
        }

        return snapshot.skippedSubsystems.map(\.displayName).joined(separator: ", ")
    }

    func refresh() {
        snapshot = StartupRecoveryManager.shared.snapshot
        diagnostics = RecoveryDiagnosticsService.collect(snapshot: snapshot, defaults: defaults)
    }

    func apply(_ action: RecoveryAction) {
        _ = RecoveryRepairService.apply(action, defaults: defaults, appState: appState)
        statusMessage = friendlyCompletionMessage(for: action)
        refresh()
    }

    func applyRecommendedRepairs() {
        let actions = recommendedActions
        for action in actions {
            _ = RecoveryRepairService.apply(action, defaults: defaults, appState: appState)
        }
        _ = RecoveryRepairService.apply(.clearRecoveryMarkers, defaults: defaults, appState: appState)

        let prefix: String
        if actions.isEmpty {
            prefix = "Restarting Flowstay so it can leave the safer startup mode."
        } else {
            let count = actions.count
            let fixSummary = count == 1 ? "Applied 1 recommended fix." : "Applied \(count) recommended fixes."
            prefix = "\(fixSummary) Restarting Flowstay now."
        }

        statusMessage = prefix
        refresh()
        relaunchApplication()
    }

    func reportProblem() {
        let report = RecoveryReportBuilder.build(snapshot: snapshot, diagnostics: diagnostics)

        if let githubURL = RecoveryReportBuilder.githubIssueURL(for: report),
           NSWorkspace.shared.open(githubURL)
        {
            lastReportDestination = .github(githubURL)
            statusMessage = "Opened a support report in GitHub with startup diagnostics."
            return
        }

        if let emailURL = RecoveryReportBuilder.emailURL(for: report),
           NSWorkspace.shared.open(emailURL)
        {
            lastReportDestination = .email(emailURL)
            statusMessage = "Opened an email draft with the startup report."
            return
        }

        do {
            let exportedURL = try RecoveryReportBuilder.export(report)
            NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
            lastReportDestination = .exportedFile(exportedURL)
            statusMessage = "Saved the startup report so you can share it manually."
        } catch {
            statusMessage = "Could not prepare a support report: \(error.localizedDescription)"
        }
    }

    private var presentedCards: [RecoveryPresentationCard] {
        diagnostics.highlightedChecks.compactMap(presentationCard(for:))
    }

    private var allActionPresentations: [RecoveryActionPresentation] {
        var presentations = uniqueActions(from: diagnostics.highlightedChecks)
            .map(actionPresentation(for:))

        let resetPresentation = actionPresentation(for: .clearRecoveryMarkers)
        if !presentations.contains(where: { $0.id == resetPresentation.id }) {
            presentations.append(resetPresentation)
        }
        return presentations
    }

    private var temporaryLimitationsSummary: String {
        guard !snapshot.skippedSubsystems.isEmpty else {
            return "A few startup protections are in place until you review the suggested fixes."
        }

        let names = userFacingSubsystemList(snapshot.skippedSubsystems)
        return "\(names) are temporarily paused for this launch so Flowstay can stay open."
    }

    private var autoPresentedTitle: String {
        autoPresentedMessage.contains("safer mode") ? "Flowstay had trouble starting" : "Fix startup issues"
    }

    private var autoPresentedMessage: String {
        "We started Flowstay in a safer mode so you can keep using the app while we check a few saved settings."
    }

    private func presentationCard(for check: RecoveryCheckResult) -> RecoveryPresentationCard? {
        switch check.id {
        case "launch-recovery":
            RecoveryPresentationCard(
                id: check.id,
                title: "Flowstay switched to a safer startup path",
                message: "We detected a startup problem from the last launch and opened with extra protections turned on.",
                style: .info,
                actions: []
            )

        case "skipped-subsystems":
            RecoveryPresentationCard(
                id: check.id,
                title: "Some features are temporarily limited",
                message: temporaryLimitationsSummary,
                style: .limitation,
                actions: []
            )

        case "automatic-repairs":
            RecoveryPresentationCard(
                id: check.id,
                title: "Flowstay already repaired a few saved settings",
                message: "We cleaned up some obviously broken startup settings automatically. You only need to act if something still looks wrong.",
                style: .info,
                actions: []
            )

        case "toggle-shortcut":
            RecoveryPresentationCard(
                id: check.id,
                title: "Your main shortcut settings look broken",
                message: "The shortcut you use to start dictation may not work correctly until it is reset.",
                style: .actionable,
                actions: check.actions.map(actionPresentation(for:))
            )

        case "hold-shortcut":
            RecoveryPresentationCard(
                id: check.id,
                title: "Hold-to-talk needs attention",
                message: "Hold-to-talk is expecting a shortcut that is missing or unreadable.",
                style: .actionable,
                actions: check.actions.map(actionPresentation(for:))
            )

        case "selected-persona":
            RecoveryPresentationCard(
                id: check.id,
                title: "A saved persona is no longer available",
                message: "Flowstay found a previously selected persona that no longer exists and can clear that choice for you.",
                style: .actionable,
                actions: check.actions.map(actionPresentation(for:))
            )

        case "user-personas":
            RecoveryPresentationCard(
                id: check.id,
                title: "Some custom personas could not be read",
                message: "One or more saved custom personas look broken and may need to be removed so startup can return to normal.",
                style: .actionable,
                actions: check.actions.map(actionPresentation(for:))
            )

        case "app-rules":
            RecoveryPresentationCard(
                id: check.id,
                title: "Some app-specific writing rules need attention",
                message: "A saved rule points to a missing persona or could not be read cleanly.",
                style: .actionable,
                actions: check.actions.map(actionPresentation(for:))
            )

        case "bundle-state":
            RecoveryPresentationCard(
                id: check.id,
                title: "This copy of Flowstay may be running from a temporary location",
                message: "That can confuse startup services after an update. If problems continue, reinstall or report the issue.",
                style: .limitation,
                actions: []
            )

        case "diagnostics-log":
            RecoveryPresentationCard(
                id: check.id,
                title: "Startup logs may be incomplete",
                message: "Flowstay could not fully confirm its startup log location for this launch.",
                style: .info,
                actions: []
            )

        default:
            RecoveryPresentationCard(
                id: check.id,
                title: check.title,
                message: check.detail,
                style: check.status == .repairable ? .actionable : .info,
                actions: check.actions.map(actionPresentation(for:))
            )
        }
    }

    private func actionPresentation(for action: RecoveryAction) -> RecoveryActionPresentation {
        switch action.kind {
        case .resetToggleShortcut:
            RecoveryActionPresentation(
                action: action,
                title: "Reset toggle shortcut",
                detail: "Restore the main dictation shortcut to the default Option-Space binding."
            )
        case .resetHoldToTalkConfiguration:
            RecoveryActionPresentation(
                action: action,
                title: "Switch hold-to-talk back to Fn",
                detail: "Clear the broken hold-to-talk shortcut and use the Function key instead."
            )
        case .clearSelectedPersona:
            RecoveryActionPresentation(
                action: action,
                title: "Clear missing persona selection",
                detail: "Remove the saved persona choice that no longer exists."
            )
        case .clearAppRules:
            RecoveryActionPresentation(
                action: action,
                title: "Remove broken custom rules",
                detail: "Delete app-specific writing rules that point to missing or unreadable personas."
            )
        case .clearUserPersonas:
            RecoveryActionPresentation(
                action: action,
                title: "Remove broken custom personas",
                detail: "Delete unreadable custom personas so Flowstay can start cleanly."
            )
        case .clearRecoveryMarkers:
            RecoveryActionPresentation(
                action: action,
                title: "Reset startup recovery state",
                detail: "Clear Flowstay's saved recovery markers so the next launch starts fresh."
            )
        }
    }

    private func friendlyCompletionMessage(for action: RecoveryAction) -> String {
        switch action.kind {
        case .resetToggleShortcut:
            "Reset the main dictation shortcut. Restart Flowstay when you're ready to leave the safer startup mode."
        case .resetHoldToTalkConfiguration:
            "Switched hold-to-talk back to the Function key. Restart Flowstay when you're ready to leave the safer startup mode."
        case .clearSelectedPersona:
            "Cleared the missing persona selection. Restart Flowstay when you're ready to leave the safer startup mode."
        case .clearAppRules:
            "Removed the broken app-specific rules. Restart Flowstay when you're ready to leave the safer startup mode."
        case .clearUserPersonas:
            "Removed the broken custom personas. Restart Flowstay when you're ready to leave the safer startup mode."
        case .clearRecoveryMarkers:
            "Startup recovery will start fresh on the next launch."
        }
    }

    private func relaunchApplication() {
        let bundlePath = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "sleep 1; /usr/bin/open -n \"$1\"",
            "relaunch",
            bundlePath,
        ]

        do {
            try process.run()
        } catch {
            statusMessage = "Applied the fixes, but Flowstay could not restart automatically: \(error.localizedDescription)"
            refresh()
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NSApplication.shared.terminate(nil)
        }
    }

    private func userFacingSubsystemList(_ subsystems: [RecoverySkippedSubsystem]) -> String {
        let names = subsystems.map {
            switch $0 {
            case .globalShortcuts:
                "Shortcuts"
            case .autoUpdate:
                "automatic updates"
            }
        }

        if names.count == 1 {
            return names[0]
        }

        if names.count == 2 {
            return "\(names[0]) and \(names[1])"
        }

        return names.joined(separator: ", ")
    }

    private func uniqueActions(from checks: [RecoveryCheckResult]) -> [RecoveryAction] {
        var seen = Set<String>()
        return checks
            .flatMap(\.actions)
            .filter { seen.insert($0.id).inserted }
    }
}

public struct RecoveryTroubleshootingView: View {
    @StateObject private var viewModel: RecoveryTroubleshootingViewModel
    private let autoPresented: Bool
    private let onContinue: () -> Void

    public init(
        appState: AppState,
        autoPresented: Bool,
        onContinue: @escaping () -> Void
    ) {
        self.autoPresented = autoPresented
        self.onContinue = onContinue
        _viewModel = StateObject(wrappedValue: RecoveryTroubleshootingViewModel(appState: appState))
    }

    public var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    header
                }

                Section {
                    ForEach(Array(viewModel.summaryRows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.title)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(row.message)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                }

                if !viewModel.actionableCards.isEmpty {
                    Section("Recommended Fixes") {
                        ForEach(viewModel.actionableCards) { card in
                            cardRow(card)
                        }
                    }
                }

                if !viewModel.limitationCards.isEmpty {
                    Section("For This Launch") {
                        ForEach(viewModel.limitationCards) { card in
                            cardRow(card)
                        }
                    }
                }

                if !viewModel.additionalActions.isEmpty {
                    Section("More Options") {
                        ForEach(viewModel.additionalActions) { action in
                            LabeledContent {
                                Button("Run") { viewModel.apply(action.action) }
                            } label: {
                                Text(action.title)
                                Text(
                                    action.action.requiresRestart
                                        ? "\(action.detail) Only use this if you want the next launch to start fresh."
                                        : action.detail
                                )
                            }
                        }
                    }
                }

                Section {
                    DisclosureGroup("Technical Details", isExpanded: $viewModel.isShowingAdvancedDetails) {
                        technicalDetails
                    }
                } footer: {
                    Text("Report a Problem shares these startup diagnostics with support.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(minWidth: 640, minHeight: 560)
        .onAppear {
            viewModel.refresh()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.orange.gradient, in: .rect(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(viewModel.primaryTitle)
                    .font(.albertSans(22, weight: .semibold))
                Text(autoPresented ? viewModel.primaryMessage : "Review the suggested fixes. Technical details are below if you need them.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var technicalDetails: some View {
        if let context = viewModel.snapshot.launchContext {
            LabeledContent("Build", value: context.buildIdentifier)
            LabeledContent("Startup step", value: context.previousIncompleteStage?.rawValue ?? "unknown")
            LabeledContent("Safer startup", value: context.recoveryMode ? "On" : "Off")
            LabeledContent("Recovery count", value: "\(context.crashLoopCount)")
        }
        LabeledContent("Paused features", value: viewModel.skippedSubsystemsDescription)
        if let logPath = viewModel.snapshot.diagnosticsLogURL?.path {
            LabeledContent("Diagnostics log") {
                Text(logPath).textSelection(.enabled)
            }
        }
        ForEach(viewModel.snapshot.automaticRepairs) { repair in
            LabeledContent("Repaired") {
                Text("\(repair.title): \(repair.detail)").textSelection(.enabled)
            }
        }
        ForEach(viewModel.advancedChecks) { check in
            LabeledContent {
                statusBadge(for: check.status)
            } label: {
                Text(check.title)
                Text(check.detail).textSelection(.enabled)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let statusMessage = viewModel.statusMessage {
                Text(statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Not Now", action: onContinue)
                .keyboardShortcut(.cancelAction)
            Button("Report a Problem…") { viewModel.reportProblem() }
            Button(viewModel.primaryActionTitle) { viewModel.applyRecommendedRepairs() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canRestartNormally)
        }
        .controlSize(.large)
    }

    private func cardRow(_ card: RecoveryPresentationCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(card.title).font(.headline)
                Spacer()
                cardBadge(for: card.style)
            }
            Text(card.message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !card.actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(card.actions) { action in
                        Button(action.title) { viewModel.apply(action.action) }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func cardBadge(for style: RecoveryCardStyle) -> some View {
        let (title, tint): (String, Color) = switch style {
        case .actionable: ("Can fix", .orange)
        case .limitation: ("Temporary", .blue)
        case .info: ("Info", .secondary)
        }
        return Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: .capsule)
    }

    private func statusBadge(for status: RecoveryCheckStatus) -> some View {
        Text(status.displayName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(statusColor(for: status))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(statusColor(for: status).opacity(0.14), in: .capsule)
    }

    private func statusColor(for status: RecoveryCheckStatus) -> Color {
        switch status {
        case .healthy: .green
        case .warning: .orange
        case .repairable: .red
        case .unknown: .secondary
        }
    }
}
