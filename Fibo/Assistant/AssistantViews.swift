import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct TodayView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appState: AppState
    @Query(sort: \AssistantRecord.updatedAt, order: .reverse) private var records: [AssistantRecord]
    @State private var refreshed = Date()
    @State private var showingSettings = false
    @State private var runningSchedules = false
    @State private var isRefreshingBrief = false
    @State private var dailyBrief: DailyBriefSnapshot?
    @State private var error: String?
    private var tasks: [AssistantRecord] { records.filter { $0.kind == "task" && !$0.isCompleted } }
    private var scheduledRecords: [AssistantRecord] {
        records.filter { !$0.isCompleted && $0.schedule?.isEnabled == true }
    }
    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    statusCard

                    if let dailyBrief {
                        DailyBriefCard(
                            brief: dailyBrief,
                            isRefreshing: isRefreshingBrief,
                            onRefresh: {
                                isRefreshingBrief = true
                                self.dailyBrief = DailyBriefService.build(in: context)
                                refreshed = Date()
                                isRefreshingBrief = false
                            },
                            onAskFibo: { prompt in
                                appState.pendingChatPrompt = prompt
                                appState.selectedTab = .chat
                            },
                            onError: { error = $0 }
                        )
                    }

                    FiboSectionGroup(title: "Due and overdue") {
                        let due = tasks.filter { AssistantRules.isDue($0.dueDate, now: refreshed) }
                        if due.isEmpty {
                            emptyRow(icon: "checkmark.circle", text: "No confirmed deadlines due today.")
                        } else {
                            ForEach(due) { record in taskRow(record) }
                        }
                    }

                    if !scheduledRecords.isEmpty {
                        FiboSectionGroup(title: "Scheduled") {
                            ForEach(scheduledRecords) { record in
                                NavigationLink {
                                    RecordDetailView(record: record)
                                } label: {
                                    FiboCard {
                                        HStack(spacing: 12) {
                                            FiboIconTile(icon: "calendar.badge.clock")
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(record.title)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundStyle(.primary)
                                                    if record.schedule?.isDueToRun(now: refreshed) == true {
                                                        Text("Due")
                                                            .font(.caption2.weight(.semibold))
                                                            .foregroundStyle(palette.accent)
                                                            .padding(.horizontal, 6)
                                                            .padding(.vertical, 2)
                                                            .background(palette.accent.opacity(0.14), in: Capsule())
                                                    }
                                                }
                                                if let summary = record.schedule?.summaryText {
                                                    Text(summary).font(.caption).foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer(minLength: 8)
                                            Image(systemName: "chevron.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            if scheduledRecords.contains(where: { $0.kind == "workflow" && $0.schedule?.isDueToRun(now: refreshed) == true }) {
                                Button {
                                    runningSchedules = true
                                    Task {
                                        _ = await LocalScheduleService.runDueSchedules(in: context, allowGeneration: true)
                                        refreshed = Date()
                                        runningSchedules = false
                                    }
                                } label: {
                                    Label(runningSchedules ? "Running due routines…" : "Run due routines now", systemImage: "play.circle.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(palette.accent.opacity(0.11), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(runningSchedules)
                            }
                        }
                    }

                    FiboSectionGroup(title: "Next steps") {
                        let upcoming = Array(tasks.filter { !AssistantRules.isDue($0.dueDate, now: refreshed) }.prefix(10))
                        if upcoming.isEmpty {
                            emptyRow(icon: "sparkles", text: "Ask Fibo in Chat to add a task or reminder.")
                        } else {
                            ForEach(upcoming) { record in taskRow(record) }
                        }
                    }

                    FiboSectionGroup(title: "Goals") {
                        let activeGoals = records.filter { $0.kind == "goal" && !$0.isCompleted }
                        if activeGoals.isEmpty {
                            emptyRow(icon: "target", text: "Ask Fibo in Chat to set a goal.")
                        } else {
                            ForEach(activeGoals) { goal in
                                NavigationLink {
                                    RecordDetailView(record: goal)
                                } label: {
                                    let steps = records.filter { $0.kind == "task" && $0.parentID == goal.id }
                                    let completed = steps.filter(\.isCompleted).count
                                    FiboCard {
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack(spacing: 12) {
                                                FiboIconTile(icon: "target")
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(goal.title)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundStyle(.primary)
                                                    Text("\(completed) of \(steps.count) steps complete")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer(minLength: 8)
                                                Image(systemName: "chevron.right")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.tertiary)
                                            }
                                            if !steps.isEmpty {
                                                ProgressView(value: Double(completed), total: Double(steps.count))
                                                    .tint(palette.accent)
                                            }
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let error {
                        FiboCard {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .background(FiboBackdrop())
            .navigationTitle("Today")
            .refreshable {
                _ = await LocalScheduleService.runDueSchedules(in: context, allowGeneration: true)
                dailyBrief = DailyBriefService.build(in: context)
                refreshed = Date()
            }
            .onAppear {
                refreshed = Date()
                dailyBrief = DailyBriefService.build(in: context)
                Task {
                    _ = await LocalScheduleService.runDueSchedules(in: context, allowGeneration: true)
                    dailyBrief = DailyBriefService.build(in: context)
                    refreshed = Date()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.body.weight(.medium))
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            FiboCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        FiboIconTile(
                            icon: PrivacyPolicy.isStrict ? "lock.shield.fill" : "globe",
                            tint: PrivacyPolicy.isStrict ? .green : palette.accent
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                PrivacyPolicy.isStrict
                                    ? "Strict Local · AI on this device" : "Connected · AI on this device"
                            )
                            .font(.subheadline.weight(.semibold))
                            Text("Updated \(refreshed.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    if !RAGService.shared.isReady {
                        NavigationLink("Set up an on-device model") {
                            ModelBrowserView()
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }

    private func emptyRow(icon: String, text: String) -> some View {
        FiboCard {
            HStack(spacing: 12) {
                FiboIconTile(icon: icon, tint: .secondary)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }

    private func taskRow(_ record: AssistantRecord) -> some View {
        FiboCard {
            HStack(spacing: 12) {
                Button {
                    record.isCompleted = true
                    record.updatedAt = Date()
                    Task {
                        do { try await AssistantStore.save(record, in: context) } catch {
                            self.error = error.localizedDescription
                        }
                    }
                } label: {
                    Image(systemName: "circle")
                        .font(.title3)
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Complete \(record.title)")

                NavigationLink {
                    RecordDetailView(record: record)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let due = record.dueDate {
                                Text(due.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct AssistantLibraryView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appState: AppState
    @Query(sort: \AssistantRecord.updatedAt, order: .reverse) private var records: [AssistantRecord]
    @Query(sort: \DriveDocument.modifiedTime, order: .reverse) private var documents: [DriveDocument]
    @State private var query = ""
    @State private var filter = "All"
    @State private var editorKind: RecordKind?
    @State private var showImport = false
    @State private var showWorkflow = false
    @State private var showTrackers = false
    @State private var showActionHistory = false
    @State private var importing = false
    @State private var error: String?
    private let filters = [
        "All", "Memories", "Goals", "Tasks", "Saved outputs", "Workflows", "Documents", "Activity",
    ]
    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    FiboSectionGroup(title: "Collections") {
                        NavigationLink {
                            JournalView()
                        } label: {
                            FiboCardRow(icon: "book.fill", title: "Journal", subtitle: "Entries, reflections & tags")
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            ProfileView()
                        } label: {
                            FiboCardRow(icon: "person.fill", title: "Profile", subtitle: "Skills, experience & education")
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            SharedInboxView()
                        } label: {
                            FiboCardRow(icon: "tray.and.arrow.down.fill", title: "Shared captures", subtitle: "Review files & links sent to Fibo")
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            LifeTrackersView()
                        } label: {
                            FiboCardRow(icon: "chart.bar.doc.horizontal.fill", title: "Life Trackers", subtitle: "Bills, trips, deliveries & renewals")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("LibraryLifeTrackersRow")

                        NavigationLink {
                            ActionHistoryView()
                        } label: {
                            FiboCardRow(icon: "clock.arrow.circlepath", title: "Action History", subtitle: "Audit log with one-tap undo")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("LibraryActionHistoryRow")
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(filters, id: \.self) { option in
                                    let active = filter == option
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.15)) { filter = option }
                                    } label: {
                                        Text(option)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(active ? .white : .primary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(
                                                active ? AnyShapeStyle(palette.fill) : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)),
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule().strokeBorder(Color.primary.opacity(active ? 0 : 0.08), lineWidth: 0.5)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 2)
                        }

                        if importing {
                            FiboCard {
                                HStack(spacing: 10) {
                                    ProgressView()
                                    Text("Saving and reading on this device…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if let error {
                            FiboCard {
                                Label(error, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }

                        let matchedRecords = records.filter(matches)
                        let matchedDocs = (filter == "All" || filter == "Documents")
                            ? documents.filter {
                                query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                                    || ($0.extractedText ?? "").localizedCaseInsensitiveContains(query)
                            }
                            : []

                        ForEach(matchedRecords) { record in
                            NavigationLink {
                                RecordDetailView(record: record)
                            } label: {
                                FiboCard {
                                    HStack(spacing: 12) {
                                        FiboIconTile(icon: record.recordKind.icon)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(record.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .strikethrough(record.isCompleted)
                                                .multilineTextAlignment(.leading)
                                            HStack(spacing: 6) {
                                                Text(record.recordKind.title)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                if !record.isConfirmed {
                                                    Text("Needs confirmation")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(.orange)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(Color.orange.opacity(0.14), in: Capsule())
                                                }
                                            }
                                        }
                                        Spacer(minLength: 8)
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(matchedDocs) { doc in
                            NavigationLink {
                                DocumentDetailView(document: doc)
                            } label: {
                                FiboCardRow(
                                    icon: doc.iconName,
                                    title: doc.name,
                                    subtitle: doc.origin ?? "Google Drive"
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if matchedRecords.isEmpty && matchedDocs.isEmpty {
                            FiboCard {
                                HStack(spacing: 12) {
                                    FiboIconTile(icon: "square.stack.3d.up", tint: .secondary)
                                    Text("Capture a note, save a memory, or import a document to get started.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .background(FiboBackdrop())
            .navigationTitle("Library")
            .searchable(text: $query, prompt: "Search titles and saved text")
            .navigationDestination(isPresented: $showTrackers) { LifeTrackersView() }
            .navigationDestination(isPresented: $showActionHistory) { ActionHistoryView() }
            .onAppear {
                if let dest = appState.pendingLibraryDestination {
                    appState.pendingLibraryDestination = nil
                    showTrackers = dest == .trackers
                    showActionHistory = dest == .history
                }
            }
            .onChange(of: appState.pendingLibraryDestination) { _, dest in
                guard let dest else { return }
                appState.pendingLibraryDestination = nil
                showTrackers = dest == .trackers
                showActionHistory = dest == .history
            }
            .toolbar {
                Menu {
                    Button("Import file or scan", systemImage: "square.and.arrow.down") { showImport = true }
                    ForEach([RecordKind.memory, .goal, .task]) { kind in
                        Button("Add \(kind.rawValue)", systemImage: kind.icon) { editorKind = kind }
                    }
                    Button("Run a workflow", systemImage: "sparkles") { showWorkflow = true }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
            .sheet(item: $editorKind) { RecordEditorView(kind: $0) }
            .sheet(isPresented: $showWorkflow) { WorkflowComposerView() }
            .fileImporter(
                isPresented: $showImport, allowedContentTypes: DocumentCapture.supportedTypes,
                allowsMultipleSelection: true
            ) { result in
                Task {
                    importing = true
                    defer { importing = false }
                    do {
                        let urls = try result.get()
                        var failures: [String] = []
                        for url in urls {
                            do { _ = try await DocumentCapture.importFile(url, in: context) } catch {
                                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                            }
                        }
                        error = failures.isEmpty ? nil : failures.joined(separator: "\n")
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
    private func matches(_ record: AssistantRecord) -> Bool {
        guard record.kind != "excluded" else { return false }
        return (filter == "All" || record.recordKind.title == filter)
            && (query.isEmpty
                || (record.title + " " + record.content).localizedCaseInsensitiveContains(query))
    }
}

struct RecordEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var allRecords: [AssistantRecord]
    let kind: RecordKind
    var record: AssistantRecord?
    @State private var title: String
    @State private var content: String
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var parentID: UUID?
    @State private var confirmed: Bool
    @State private var references: [ChatContext]
    @State private var hasSchedule: Bool
    @State private var scheduleFrequency: ScheduleRule.Frequency
    @State private var scheduleDate: Date
    @State private var scheduleWeekday: Int
    @State private var notifyUser: Bool
    @State private var showSources = false
    @State private var error: String?
    @State private var saving = false
    init(
        kind: RecordKind, record: AssistantRecord? = nil, title: String = "", content: String = "",
        references: [ChatContext] = [], parentID: UUID? = nil
    ) {
        self.kind = kind
        self.record = record
        _title = State(initialValue: record?.title ?? title)
        _content = State(initialValue: record?.content ?? content)
        _hasDate = State(initialValue: record?.dueDate != nil)
        _date = State(initialValue: record?.dueDate ?? Date())
        _parentID = State(initialValue: record?.parentID ?? parentID)
        _confirmed = State(initialValue: record?.isConfirmed ?? true)
        _references = State(initialValue: record?.references ?? references)
        let existingSchedule = record?.schedule
        let defaultTime = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
        let initialTime: Date = {
            if let s = existingSchedule {
                return Calendar.current.date(bySettingHour: s.hour, minute: s.minute, second: 0, of: s.nextRunAt) ?? s.nextRunAt
            }
            return record?.dueDate ?? defaultTime
        }()
        _hasSchedule = State(initialValue: existingSchedule?.isEnabled ?? false)
        _scheduleFrequency = State(initialValue: existingSchedule?.frequency ?? .daily)
        _scheduleDate = State(initialValue: initialTime)
        _scheduleWeekday = State(initialValue: existingSchedule?.weekday ?? Calendar.current.component(.weekday, from: initialTime))
        _notifyUser = State(initialValue: existingSchedule?.notifyUser ?? true)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Section(kind == .workflow ? "Instructions for a draft" : "Details") {
                    TextEditor(text: $content).frame(minHeight: 160)
                }
                if kind == .memory {
                    Toggle("Confirmed by me", isOn: $confirmed)
                    Text(
                        "Only confirmed memories are used for AI recall. Saving a confirmed memory makes older memories with the same title unconfirmed."
                    )
                    .font(.caption)
                }
                if kind == .task || kind == .goal {
                    Toggle("Confirmed deadline", isOn: $hasDate)
                    if hasDate { DatePicker("Due", selection: $date) }
                    if kind == .task {
                        Picker("Goal", selection: $parentID) {
                            Text("No goal").tag(nil as UUID?)
                            ForEach(allRecords.filter { $0.kind == "goal" }) {
                                Text($0.title).tag(Optional($0.id))
                            }
                        }
                    }
                }
                if kind == .task || kind == .workflow {
                    Section("Schedule & Notification") {
                        Toggle(kind == .workflow ? "Scheduled routine" : "Scheduled reminder", isOn: $hasSchedule)
                        if hasSchedule {
                            Picker("Frequency", selection: $scheduleFrequency) {
                                ForEach(ScheduleRule.Frequency.allCases) { freq in
                                    Text(freq.title).tag(freq)
                                }
                            }
                            if scheduleFrequency == .once {
                                DatePicker("Run at", selection: $scheduleDate)
                            } else {
                                DatePicker("Time", selection: $scheduleDate, displayedComponents: .hourAndMinute)
                            }
                            if scheduleFrequency == .weekly {
                                Picker("Day", selection: $scheduleWeekday) {
                                    ForEach(Array(Calendar.current.weekdaySymbols.enumerated()), id: \.offset) { idx, name in
                                        Text(name).tag(idx + 1)
                                    }
                                }
                            }
                            Toggle("Send local notification", isOn: $notifyUser)
                            Text("Notifications alert you on schedule. Routines generate drafts when Fibo opens.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Sources") {
                    Button("Choose sources (\(references.count))") { showSources = true }
                    ForEach(Array(references.enumerated()), id: \.offset) { _, ref in
                        Text(ref.title).font(.caption)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden)
            .background(FiboBackdrop())
            .navigationTitle(record == nil ? "New \(kind.rawValue)" : "Edit \(kind.rawValue)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(
                        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                }
            }
            .sheet(isPresented: $showSources) { SourcePickerView(selection: $references) }
            .interactiveDismissDisabled(saving)
        }
    }
    private func save() {
        saving = true
        Task {
            let item = record ?? AssistantRecord(kind: kind, title: title)
            let wasNew = record == nil
            let previous = (
                item.title, item.content, item.dueDate, item.parentID, item.isConfirmed, item.references, item.scheduleData, item.updatedAt
            )
            if wasNew { context.insert(item) }
            item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            item.content = content
            item.dueDate = hasDate ? date : nil
            item.parentID = parentID
            item.isConfirmed = confirmed
            item.references = references
            if kind == .task || kind == .workflow {
                if hasSchedule {
                    let cal = Calendar.current
                    let parts = cal.dateComponents([.hour, .minute], from: scheduleDate)
                    var rule = ScheduleRule(
                        isEnabled: true,
                        frequency: scheduleFrequency,
                        hour: parts.hour ?? 9,
                        minute: parts.minute ?? 0,
                        weekday: scheduleFrequency == .weekly ? scheduleWeekday : nil,
                        nextRunAt: scheduleDate,
                        lastRunAt: record?.schedule?.lastRunAt,
                        notifyUser: notifyUser
                    )
                    if scheduleFrequency != .once {
                        rule.nextRunAt = rule.nextOccurrence(after: Date(), calendar: cal) ?? scheduleDate
                    }
                    item.schedule = rule
                } else {
                    item.schedule = nil
                }
            }
            do {
                if (kind == .task || kind == .workflow), hasSchedule, notifyUser {
                    try await LocalScheduleService.requestPermission()
                }
                try await AssistantStore.save(item, in: context)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                if wasNew {
                    context.delete(item)
                } else {
                    item.title = previous.0
                    item.content = previous.1
                    item.dueDate = previous.2
                    item.parentID = previous.3
                    item.isConfirmed = previous.4
                    item.references = previous.5
                    item.scheduleData = previous.6
                    item.updatedAt = previous.7
                }
            }
            saving = false
        }
    }
}

struct RecordDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var records: [AssistantRecord]
    @Bindable var record: AssistantRecord
    @State private var editing = false
    @State private var deleting = false
    @State private var showAction = false
    @State private var showWorkflow = false
    @State private var addStep = false
    @State private var showPlan = false
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Text(record.title).font(.title2.bold())
                Text(record.content).textSelection(.enabled)
                Text("Updated \(record.updatedAt.formatted())").font(.caption).foregroundStyle(.secondary)
                if record.kind == "memory" {
                    Label(
                        record.isConfirmed ? "Confirmed memory" : "Needs confirmation", systemImage: "brain")
                }
                if let date = record.dueDate { Text("Confirmed deadline: \(date.formatted())") }
                if let schedule = record.schedule, schedule.isEnabled {
                    Label(schedule.summaryText, systemImage: "calendar.badge.clock")
                    Text(schedule.notifyUser ? "Local notifications enabled" : "Silent schedule (no notification)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let last = schedule.lastRunAt {
                        Text("Last run: \(last.formatted())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if record.kind == "goal" || record.kind == "task" {
                Toggle("Completed", isOn: $record.isCompleted).onChange(of: record.isCompleted) { _, _ in
                    save()
                }
                if record.kind == "goal" {
                    Section("Next steps") {
                        ForEach(records.filter { $0.parentID == record.id && $0.kind == "task" }) { step in
                            NavigationLink(step.title) { RecordDetailView(record: step) }
                        }
                        Button("Add next step") { addStep = true }
                        Button("Draft next steps with AI") { showPlan = true }
                    }
                } else {
                    Button("Review calendar or reminder action") { showAction = true }
                    if record.externalID != nil {
                        Label(
                            "Already exported as \(record.externalKind ?? "an action")",
                            systemImage: "checkmark.circle")
                    }
                }
            }
            if record.kind == "output" {
                NavigationLink("Create a task from this draft") {
                    RecordEditorView(
                        kind: .task, title: record.title, content: record.content, references: record.references)
                }
            }
            if record.kind == "workflow" { Button("Review sources and run") { showWorkflow = true } }
            if !record.references.isEmpty {
                Section("Sources") {
                    ForEach(Array(record.references.enumerated()), id: \.offset) { _, ref in
                        NavigationLink(ref.title) { SourceDetailView(reference: ref) }
                    }
                }
            }
            ShareLink(item: record.title + "\n\n" + record.content) {
                Label("Share text", systemImage: "square.and.arrow.up")
            }
            Section {
                Button(record.kind == "memory" ? "Forget memory" : "Delete", role: .destructive) {
                    deleting = true
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle(record.recordKind.title)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) { RecordEditorView(kind: record.recordKind, record: record) }
        .sheet(isPresented: $showAction) { NativeActionReviewView(task: record) }
        .sheet(isPresented: $showWorkflow) { WorkflowComposerView(workflow: record) }
        .sheet(isPresented: $showPlan) {
            let ref = ChatContext(
                documentId: record.sourceID, documentType: "goal", title: record.title,
                snippet: record.content, relevanceScore: 1, date: record.updatedAt)
            let plan = AssistantRecord(
                kind: .workflow, title: "Plan: " + record.title,
                content:
                    "Suggest a short numbered plan for this goal. Separate proposals from confirmed commitments. Never invent deadlines. The user will review each step before creating tasks.",
                references: [ref])
            WorkflowComposerView(workflow: plan)
        }
        .sheet(isPresented: $addStep) { RecordEditorView(kind: .task, parentID: record.id) }
        .confirmationDialog(
            record.kind == "memory" ? "Forget this memory?" : "Delete this record?",
            isPresented: $deleting, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                do {
                    if record.isRecallSource {
                        try AssistantStore.forget(record, in: context)
                    } else {
                        context.delete(record)
                        try context.save()
                    }
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        } message: {
            Text(
                record.kind == "memory"
                    ? "This removes the memory, excludes its linked originals from AI search, and clears chat history and generated outputs that may repeat it. Original journals and imported files are kept."
                    : (record.isRecallSource
                        ? "This removes the record from the library and AI search, and clears chat history and generated outputs that may repeat it."
                        : "This removes the local record."))
        }
    }
    private func save() {
        record.updatedAt = Date()
        Task {
            do { try await AssistantStore.save(record, in: context) } catch { self.error = error.localizedDescription }
        }
    }
}
