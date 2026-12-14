import AppKit
import FlowstayCore
import SwiftUI

/// Where the History screen reads and deletes records. Defaults to the on-disk store.
public struct HistoryDataSource: Sendable {
    public var load: @Sendable () async -> [TranscriptionRecord]
    public var delete: @Sendable (UUID) async -> Void
    public var deleteAll: @Sendable () async -> Void

    public init(
        load: @escaping @Sendable () async -> [TranscriptionRecord],
        delete: @escaping @Sendable (UUID) async -> Void,
        deleteAll: @escaping @Sendable () async -> Void
    ) {
        self.load = load
        self.delete = delete
        self.deleteAll = deleteAll
    }

    public nonisolated static var live: HistoryDataSource {
        HistoryDataSource(
            load: { await TranscriptionHistoryStore.shared.getAllOrEmpty() },
            delete: { await TranscriptionHistoryStore.shared.deleteIgnoringErrors($0) },
            deleteAll: { _ = await TranscriptionHistoryStore.shared.deleteAll() }
        )
    }
}

struct HistoryTab: View {
    @Bindable var appState: AppState
    var dataSource: HistoryDataSource = .live

    @State private var records: [TranscriptionRecord] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var showingClearConfirmation = false

    private static let retentionOptions: [(label: String, days: Int)] = [
        ("Forever", 0), ("1 day", 1), ("1 week", 7), ("2 weeks", 14), ("30 days", 30), ("90 days", 90), ("1 year", 365),
    ]

    private var filteredRecords: [TranscriptionRecord] {
        guard !searchText.isEmpty else { return records }
        return records.filter { record in
            record.processedText.localizedCaseInsensitiveContains(searchText)
                || record.rawText.localizedCaseInsensitiveContains(searchText)
                || (record.appName?.localizedCaseInsensitiveContains(searchText) ?? false)
                || (record.personaName?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    /// Records grouped by calendar day, newest first.
    private var groupedRecords: [(day: Date, records: [TranscriptionRecord])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: filteredRecords) { calendar.startOfDay(for: $0.timestamp) }
        return groups
            .map { (day: $0.key, records: $0.value.sorted { $0.timestamp > $1.timestamp }) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if records.isEmpty {
                ContentUnavailableView(
                    "No Transcripts Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Your transcripts appear here after you record them.")
                )
            } else if filteredRecords.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                List {
                    ForEach(groupedRecords, id: \.day) { group in
                        Section(Self.dayTitle(group.day)) {
                            ForEach(group.records) { record in
                                HistoryRow(record: record) {
                                    delete(record)
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .alternatingRowBackgrounds(.disabled)
            }
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search transcripts")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Keep transcripts for", selection: $appState.historyRetentionDays) {
                        ForEach(Self.retentionOptions, id: \.days) { option in
                            Text(option.label).tag(option.days)
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button("Delete All Transcripts…", role: .destructive) {
                        showingClearConfirmation = true
                    }
                    .disabled(records.isEmpty)
                } label: {
                    Label("History Options", systemImage: "ellipsis.circle")
                }
                .help("Retention and clearing")
            }
        }
        .navigationSubtitle(isLoading ? "" : "\(records.count) transcripts")
        .confirmationDialog("Delete all transcripts?", isPresented: $showingClearConfirmation) {
            Button("Delete All", role: .destructive) {
                Task {
                    await dataSource.deleteAll()
                    records = []
                }
            }
        } message: {
            Text("This permanently deletes your transcript history.")
        }
        .task {
            records = await dataSource.load()
            isLoading = false
        }
    }

    private func delete(_ record: TranscriptionRecord) {
        withAnimation {
            records.removeAll { $0.id == record.id }
        }
        Task {
            await dataSource.delete(record.id)
        }
    }

    private static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) {
            return "Today"
        }
        if calendar.isDateInYesterday(day) {
            return "Yesterday"
        }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

private struct HistoryRow: View {
    let record: TranscriptionRecord
    let onDelete: () -> Void

    @State private var showsOriginal = false
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(showsOriginal ? record.rawText : record.processedText)
                .font(.body)
                .lineLimit(showsOriginal ? nil : 4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Text(record.timestamp, format: .dateTime.hour().minute())
                if let appName = record.appName {
                    Text("·")
                    Text(appName)
                }
                Text("·")
                Text(Duration.seconds(record.duration), format: .units(allowed: [.minutes, .seconds], width: .narrow))
                if record.wasProcessed {
                    Text("·")
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            showsOriginal.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: showsOriginal ? "text.quote" : "sparkles")
                            Text(showsOriginal ? "Original" : (record.personaName ?? "Persona"))
                        }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.blue)
                    .help(showsOriginal ? "Show the rewritten text" : "Show what you originally said")
                }
                Spacer()
                if isHovered {
                    Button {
                        copy(showsOriginal ? record.rawText : record.processedText)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Copy") { copy(record.processedText) }
            if record.wasProcessed {
                Button("Copy Original") { copy(record.rawText) }
            }
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
