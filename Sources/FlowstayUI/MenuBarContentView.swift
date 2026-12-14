import AppKit
import FlowstayCore
import Observation
import SwiftUI

/// What the menu bar popover shows about the app, kept separate from the engine so the popover
/// only redraws when one of these values changes (not on every audio buffer). Updated on the main thread.
@Observable
public final class MenuBarStatus {
    public var isRecording = false
    public var isModelsReady = false
    public var criticalPermissionsGranted = true
    public var onboardingComplete = true
    public var recoveryNeeded = false
    public var recoverySummary = ""
    /// Display string for the start/stop shortcut, e.g. "⌥Space".
    public var shortcut: String?

    public init() {}

    public static func recoverySummary(for snapshot: StartupRecoverySnapshot) -> String {
        let names = snapshot.skippedSubsystems.map {
            switch $0 {
            case .globalShortcuts: "shortcuts"
            case .autoUpdate: "automatic updates"
            }
        }
        switch names.count {
        case 0: return "Some features are limited until you review the suggested fixes."
        case 1: return "\(names[0].capitalized) are limited until you review the suggested fixes."
        default: return "Some features like \(names.joined(separator: " and ")) are limited."
        }
    }
}

/// Actions the popover can trigger. Defaults route through `MenuBarHelper`.
public struct MenuBarActions {
    public var toggleTranscription: () -> Void
    public var openSettings: () -> Void
    public var openOnboarding: () -> Void
    public var openRecovery: () -> Void
    public var quit: () -> Void

    public init(
        toggleTranscription: @escaping () -> Void = { MenuBarHelper.toggleTranscription() },
        openSettings: @escaping () -> Void = { MenuBarHelper.openSettings() },
        openOnboarding: @escaping () -> Void = { MenuBarHelper.openOnboarding() },
        openRecovery: @escaping () -> Void = { MenuBarHelper.openRecovery() },
        quit: @escaping () -> Void = {
            // Let open sheets and modals dismiss before terminating.
            NotificationCenter.default.post(name: Notification.Name("FlowstayWillTerminate"), object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApplication.shared.terminate(nil)
            }
        }
    ) {
        self.toggleTranscription = toggleTranscription
        self.openSettings = openSettings
        self.openOnboarding = openOnboarding
        self.openRecovery = openRecovery
        self.quit = quit
    }
}

/// The menu bar popover: status, recent transcripts and the main actions.
public struct MenuBarView: View {
    public static let popoverWidth: CGFloat = 340
    private static let historyLimit = 10

    @Bindable var appState: AppState
    let status: MenuBarStatus
    let actions: MenuBarActions

    public init(appState: AppState, status: MenuBarStatus, actions: MenuBarActions = MenuBarActions()) {
        self.appState = appState
        self.status = status
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)

            if !notices.isEmpty {
                VStack(spacing: 6) {
                    ForEach(notices) { notice in
                        MenuBarNoticeRow(notice: notice)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }

            history

            VStack(spacing: 10) {
                recordButton
                footer
            }
            .padding(12)
        }
        .frame(width: Self.popoverWidth)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            FlowstayAppIcon(size: 34)

            VStack(alignment: .leading, spacing: 1) {
                Text("Flowstay")
                    .font(.albertSans(15, weight: .semibold))
                statusLine
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var statusLine: some View {
        if status.isRecording {
            Label("Transcribing…", systemImage: "circle.fill")
                .labelStyle(StatusLabelStyle(tint: .red))
        } else if !status.criticalPermissionsGranted {
            Label("Permissions needed", systemImage: "circle.fill")
                .labelStyle(StatusLabelStyle(tint: .orange))
        } else if !status.isModelsReady {
            Label("Loading speech model…", systemImage: "circle.dotted")
                .labelStyle(StatusLabelStyle(tint: .secondary))
        } else if let shortcut = status.shortcut {
            Text("Ready · press \(shortcut) in any app")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text("Ready")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Notices

    private var notices: [MenuBarNotice] {
        var notices: [MenuBarNotice] = []
        if !status.criticalPermissionsGranted {
            notices.append(MenuBarNotice(
                id: "permissions",
                symbol: "exclamationmark.triangle.fill",
                tint: .orange,
                title: "Permissions needed",
                detail: "Flowstay needs microphone access to transcribe.",
                actionTitle: "Fix",
                action: actions.openOnboarding
            ))
        } else if !status.onboardingComplete {
            notices.append(MenuBarNotice(
                id: "setup",
                symbol: "sparkles",
                tint: .flowstayBlue,
                title: status.isModelsReady ? "Finish setting up" : "Setup paused",
                detail: nil,
                actionTitle: "Resume",
                action: actions.openOnboarding
            ))
        }
        if status.recoveryNeeded {
            notices.append(MenuBarNotice(
                id: "recovery",
                symbol: "wrench.and.screwdriver.fill",
                tint: .orange,
                title: "Startup issue detected",
                detail: status.recoverySummary,
                actionTitle: "Fix",
                action: actions.openRecovery
            ))
        }
        return notices
    }

    // MARK: - History

    private var history: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Recent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !appState.recentTranscripts.isEmpty {
                    Button("Clear") {
                        appState.recentTranscripts.removeAll()
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2)

            if appState.recentTranscripts.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(emptyHistoryHint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity)
                .frame(height: 150)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(appState.recentTranscripts.prefix(Self.historyLimit)) { transcript in
                            TranscriptRow(
                                transcript: transcript,
                                persona: persona(for: transcript)
                            )
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .scrollIndicators(.automatic)
                .frame(maxHeight: 290)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var emptyHistoryHint: String {
        if let shortcut = status.shortcut {
            return "Press \(shortcut) in any app to start transcribing."
        }
        return "Use your Flowstay shortcut to start transcribing in any app."
    }

    private func persona(for transcript: TranscriptItem) -> Persona? {
        guard transcript.wasProcessed, let personaId = transcript.personaId else { return nil }
        return appState.allPersonas.first { $0.id == personaId }
    }

    // MARK: - Actions

    private var recordButton: some View {
        Button(action: actions.toggleTranscription) {
            HStack(spacing: 8) {
                Image(systemName: status.isRecording ? "stop.fill" : "mic.fill")
                    .contentTransition(.symbolEffect(.replace))
                Text(status.isRecording ? "Stop Transcription" : "Start Transcription")
                Spacer(minLength: 0)
                if let shortcut = status.shortcut {
                    Text(shortcut)
                        .font(.callout.monospaced())
                        .opacity(0.75)
                }
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.flowstayProminent(tint: status.isRecording ? .red : .flowstayBlue))
        .disabled(!status.criticalPermissionsGranted)
    }

    private var footer: some View {
        HStack {
            Button("Settings…", action: actions.openSettings)
                .keyboardShortcut(",", modifiers: .command)
            Spacer()
            Button("Quit Flowstay", action: actions.quit)
                .keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}

// MARK: - Notices

private struct MenuBarNotice: Identifiable {
    let id: String
    let symbol: String
    let tint: Color
    let title: String
    let detail: String?
    let actionTitle: String
    let action: () -> Void
}

private struct MenuBarNoticeRow: View {
    let notice: MenuBarNotice

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: notice.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(notice.tint)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title)
                    .font(.callout.weight(.medium))
                if let detail = notice.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            Button(notice.actionTitle, action: notice.action)
                .buttonStyle(.glass)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(notice.tint.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
    }
}

private struct StatusLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
                .font(.system(size: 7))
                .foregroundStyle(tint)
            configuration.title
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Transcript Row

struct TranscriptRow: View {
    let transcript: TranscriptItem
    let persona: Persona?

    @State private var isHovered = false
    @State private var isExpanded = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    private var isExpandable: Bool {
        persona != nil || transcript.text.count > 90 || transcript.text.contains("\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(transcript.text)
                .font(.callout)
                .lineLimit(isExpanded ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

            HStack(spacing: 6) {
                TimelineView(.everyMinute) { _ in
                    Text(Self.relativeFormatter.localizedString(for: transcript.timestamp, relativeTo: .now))
                }
                if let persona {
                    Text("·")
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                        Text(persona.name)
                    }
                    .foregroundStyle(.blue)
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if isExpanded, let original = transcript.originalText, persona != nil {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Original")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        CopyButton(text: original)
                    }
                    Text(original)
                        .font(.caption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(isHovered ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if isHovered {
                CopyButton(text: transcript.text)
                    .padding(6)
                    .transition(.opacity)
            }
        }
        .contentShape(.rect)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onTapGesture {
            guard isExpandable else { return }
            withAnimation(.snappy(duration: 0.22)) {
                isExpanded.toggle()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isExpandable ? .isButton : [])
        .accessibilityHint(isExpandable ? (isExpanded ? "Collapse" : "Expand") : "")
    }
}

private struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.glass)
        .controlSize(.mini)
        .help("Copy")
        .accessibilityLabel(copied ? "Copied" : "Copy")
    }
}
