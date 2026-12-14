import FlowstayCore
import SwiftUI

/// The settings window: a sidebar of sections, each a native grouped form.
public struct SettingsWindowView: View {
    @Bindable var appState: AppState
    let status: SettingsStatus
    let actions: SettingsActions
    let historyDataSource: HistoryDataSource
    @State private var selection: SettingsSection

    public init(appState: AppState, bridge: SettingsLiveBridge) {
        self.init(appState: appState, status: bridge.status, actions: bridge.actions)
    }

    public init(
        appState: AppState,
        status: SettingsStatus,
        actions: SettingsActions,
        historyDataSource: HistoryDataSource = .live,
        initialSection: SettingsSection = .general
    ) {
        self.appState = appState
        self.status = status
        self.actions = actions
        self.historyDataSource = historyDataSource
        _selection = State(initialValue: initialSection)
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(SettingsSection.allCases) { section in
                    NavigationLink(value: section) {
                        Label {
                            Text(section.title)
                        } icon: {
                            SettingsSidebarIcon(symbol: section.symbol, tint: section.tint)
                        }
                    }
                    .badge(badge(for: section))
                    .tag(section)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .top) {
                SettingsSidebarHeader()
            }
        } detail: {
            detail
                .navigationTitle(selection.title)
        }
        .frame(minWidth: 760, minHeight: 540)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("FlowstayShowSettingsSection"))) { note in
            if let raw = note.object as? String, let section = SettingsSection(rawValue: raw) {
                selection = section
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .general:
            GeneralSettingsView(appState: appState, status: status, actions: actions)
        case .shortcuts:
            ShortcutSettingsView(appState: appState)
        case .personas:
            PersonasSettingsView(appState: appState, status: status, actions: actions)
        case .history:
            HistoryTab(appState: appState, dataSource: historyDataSource)
        case .permissions:
            PermissionsSettingsView(status: status, actions: actions)
        }
    }

    private func badge(for section: SettingsSection) -> Text? {
        guard section == .permissions, !status.criticalPermissionsGranted else { return nil }
        return Text("!")
    }
}

private struct SettingsSidebarHeader: View {
    var body: some View {
        HStack(spacing: 10) {
            FlowstayAppIcon(size: 32)
            Text("Flowstay")
                .font(.albertSans(17, weight: .semibold))
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }
}

/// Coloured rounded-square icon, like System Settings' sidebar.
struct SettingsSidebarIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(tint.gradient, in: .rect(cornerRadius: 6, style: .continuous))
    }
}

/// A row in a grouped form with a coloured icon, title, optional explanation and a trailing control.
struct SettingsRow<Trailing: View>: View {
    let title: String
    var symbol: String?
    var tint: Color = .gray
    var detail: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        LabeledContent {
            trailing()
        } label: {
            HStack(spacing: 10) {
                if let symbol {
                    SettingsSidebarIcon(symbol: symbol, tint: tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(title: String, symbol: String? = nil, tint: Color = .gray, detail: String? = nil) {
        self.init(title: title, symbol: symbol, tint: tint, detail: detail) { EmptyView() }
    }
}

/// Inline status message used inside forms.
struct SettingsNotice: View {
    enum Kind {
        case info
        case warning
        case success

        var symbol: String {
            switch self {
            case .info: "info.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .success: "checkmark.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .info: .blue
            case .warning: .orange
            case .success: .green
            }
        }
    }

    let kind: Kind
    let text: String

    var body: some View {
        Label {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: kind.symbol)
                .foregroundStyle(kind.tint)
        }
    }
}

struct StatusBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
