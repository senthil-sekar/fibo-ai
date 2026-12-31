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

struct LibrarySearchMatch: Equatable {
    enum Reason: String, Equatable {
        case name = "Name"
        case content = "Content"
        case fuzzy = "Fuzzy"
        case related = "Related"
        case semantic = "Semantic"
    }

    let score: Int
    let reason: Reason
}

/// On-device hybrid Library search combining normalized exact/filename matching,
/// bidirectional synonym/concept expansion, bounded typo-tolerant fuzzy matching,
/// and semantic similarity via `LocalVectorStore` (`NLEmbedding.sentenceEmbedding`).
enum LibrarySearch {
    private static let stopWords: Set<String> = [
        "a", "an", "and", "are", "at", "by", "for", "from", "in", "is", "it",
        "my", "of", "on", "or", "the", "to", "what", "when", "where", "which", "who",
    ]

    /// Bidirectional concept groups so e.g. "date of birth" matches "birthdate" and "DOB".
    private static let synonymGroups: [[String]] = [
        ["date of birth", "birth date", "birthdate", "birthday", "bday", "dob", "born"],
        ["mom", "mother", "mama"],
        ["dad", "father", "papa"],
        ["passport", "visa", "travel document"],
        ["driver license", "driving license", "drivers license", "license", "licence", "id card", "identification"],
        ["bill", "invoice", "receipt", "payment", "statement", "due"],
        ["flight", "airline", "boarding pass", "itinerary", "airport"],
        ["doctor", "medical", "clinic", "hospital", "appointment", "prescription", "health"],
        ["insurance", "policy", "coverage", "claim"],
        ["salary", "paystub", "payslip", "paycheck", "w2", "compensation", "income"],
        ["address", "residence", "home address", "lease", "mortgage"],
        ["tax", "taxes", "tax return", "irs", "1099"],
        ["warranty", "manual", "serial number", "support"],
    ]

    static func normalizedText(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func tokens(in text: String) -> [String] {
        normalizedText(text)
            .split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    /// Expands query tokens and phrases with related terms from `synonymGroups`.
    static func relatedTerms(for query: String) -> Set<String> {
        let normQuery = normalizedText(query)
        let queryTokens = Set(tokens(in: query))
        var related: Set<String> = []
        for group in synonymGroups {
            let matched = group.contains { entry in
                let normEntry = normalizedText(entry)
                if normEntry.contains(" ") {
                    return normQuery.contains(normEntry)
                }
                return queryTokens.contains(normEntry)
            }
            if matched {
                for entry in group {
                    let normEntry = normalizedText(entry)
                    if normEntry != normQuery && !queryTokens.contains(normEntry) {
                        related.insert(normEntry)
                    }
                }
            }
        }
        return related
    }

    /// Computes best semantic cosine similarity per source ID using `LocalVectorStore.shared`.
    @MainActor
    static func semanticScores(for query: String, candidateSourceIDs: [String]) -> [String: Float] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let queryVector = try? EmbeddingService.embedLocally(trimmed) else {
            return [:]
        }
        let matches = LocalVectorStore.shared.search(queryVector: queryVector, topK: 60)
        guard !matches.isEmpty else { return [:] }
        var bestBySource: [String: Float] = [:]
        for sourceID in candidateSourceIDs {
            let prefix = VectorDBService.prefix(for: sourceID)
            for match in matches where match.id.hasPrefix(prefix) {
                let prev = bestBySource[sourceID] ?? 0
                if match.score > prev { bestBySource[sourceID] = match.score }
            }
        }
        return bestBySource
    }

    /// Scores one Library item against `query`. Returns `nil` when it does not match.
    static func match(
        query: String,
        title: String,
        content: String,
        sourceID: String,
        semanticScore: Float? = nil
    ) -> LibrarySearchMatch? {
        let normQuery = normalizedText(query)
        guard !normQuery.isEmpty else { return nil }

        let normTitle = normalizedText(title)
        let normContent = normalizedText(content)
        let titleTokens = tokens(in: title)
        let contentTokens = Array(Set(tokens(in: content)).prefix(400))
        let significantQueryTokens = tokens(in: query).filter { !stopWords.contains($0) && $0.count >= 2 }
        let activeQueryTokens = significantQueryTokens.isEmpty ? tokens(in: query) : significantQueryTokens
        let synonyms = relatedTerms(for: query)

        var score = 0
        var reason: LibrarySearchMatch.Reason?

        func record(_ points: Int, _ candidateReason: LibrarySearchMatch.Reason) {
            score += points
            if reason == nil { reason = candidateReason }
        }

        // 1. Exact phrase / normalized filename match (e.g. "date_of_birth.pdf" matches "date of birth")
        if normTitle.contains(normQuery) {
            record(120, .name)
        }
        if normContent.contains(normQuery) {
            record(80, .content)
        }

        // 2. Synonym / concept expansion (e.g. "date of birth" matches "birthdate" / "dob")
        for syn in synonyms {
            let isPhrase = syn.contains(" ")
            let inTitle = isPhrase
                ? normTitle.contains(syn)
                : titleTokens.contains(syn) || normTitle.range(of: "\\b\(NSRegularExpression.escapedPattern(for: syn))\\b", options: .regularExpression) != nil
            if inTitle {
                record(65, .related)
                break
            }
        }
        for syn in synonyms {
            let isPhrase = syn.contains(" ")
            let inContent = isPhrase
                ? normContent.contains(syn)
                : contentTokens.contains(syn)
            if inContent {
                record(50, .related)
                break
            }
        }

        // 3. Individual token exact + prefix + bounded fuzzy edit-distance match
        var matchedTitleTokenCount = 0
        var matchedContentTokenCount = 0
        for qTok in activeQueryTokens {
            if titleTokens.contains(qTok) {
                matchedTitleTokenCount += 1
                record(25, .name)
            } else if qTok.count >= 3, titleTokens.contains(where: { $0.hasPrefix(qTok) || qTok.hasPrefix($0) && $0.count >= 3 }) {
                matchedTitleTokenCount += 1
                record(18, .name)
            } else if qTok.count >= 4, titleTokens.contains(where: { $0.count >= 4 && editDistance(qTok, $0, limit: qTok.count >= 7 ? 2 : 1) != nil }) {
                matchedTitleTokenCount += 1
                record(22, .fuzzy)
            } else if contentTokens.contains(qTok) {
                matchedContentTokenCount += 1
                record(14, .content)
            } else if qTok.count >= 4, contentTokens.contains(where: { $0.count >= 4 && editDistance(qTok, $0, limit: qTok.count >= 7 ? 2 : 1) != nil }) {
                matchedContentTokenCount += 1
                record(12, .fuzzy)
            }
        }

        if matchedTitleTokenCount == activeQueryTokens.count && activeQueryTokens.count > 1 {
            score += 35
        } else if (matchedTitleTokenCount + matchedContentTokenCount) == activeQueryTokens.count && activeQueryTokens.count > 1 {
            score += 20
        }

        // 4. Vector semantic similarity from on-device NLEmbedding index
        if let semanticScore, semanticScore >= 0.35 {
            record(Int((semanticScore * 80).rounded()), .semantic)
        }

        guard score > 0, let reason else { return nil }
        return LibrarySearchMatch(score: score, reason: reason)
    }

    /// Bounded Damerau-Levenshtein distance returning `nil` if distance exceeds `limit`.
    static func editDistance(_ a: String, _ b: String, limit: Int) -> Int? {
        let s = Array(a.utf8)
        let t = Array(b.utf8)
        if abs(s.count - t.count) > limit { return nil }
        if s == t { return 0 }
        let m = s.count
        let n = t.count
        var prevPrev = Array(repeating: 0, count: n + 1)
        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)
        for i in 1...m {
            curr[0] = i
            var rowMin = curr[0]
            for j in 1...n {
                let cost = s[i - 1] == t[j - 1] ? 0 : 1
                var best = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
                if i > 1 && j > 1 && s[i - 1] == t[j - 2] && s[i - 2] == t[j - 1] {
                    best = min(best, prevPrev[j - 2] + 1)
                }
                curr[j] = best
                if best < rowMin { rowMin = best }
            }
            if rowMin > limit { return nil }
            swap(&prevPrev, &prev)
            swap(&prev, &curr)
        }
        return prev[n] <= limit ? prev[n] : nil
    }
}

/// On Mac ("Designed for iPad"), SwiftUI's `TextField` triggers an empty bottom software
/// input-assistant bar that covers the floating tab bar. Mirror `MacChatInput` by clearing
/// `inputAssistantItem` and disabling inline predictions/autocorrection on Mac only.
private struct MacLibrarySearchField: UIViewRepresentable {
    @Environment(\.fiboPalette) private var palette
    @Binding var text: String
    let placeholder: String

    final class NoAssistantTextField: UITextField {
        override var inputAssistantItem: UITextInputAssistantItem {
            let item = super.inputAssistantItem
            item.leadingBarButtonGroups = []
            item.trailingBarButtonGroups = []
            return item
        }
    }

    func makeUIView(context: Context) -> NoAssistantTextField {
        let field = NoAssistantTextField()
        field.delegate = context.coordinator
        field.placeholder = placeholder
        field.tintColor = palette.uiAccent
        field.textColor = .label
        field.font = .preferredFont(forTextStyle: .body)
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        if #available(iOS 17.0, *) {
            field.inlinePredictionType = .no
        }
        field.inputAccessoryView = nil
        field.returnKeyType = .search
        field.accessibilityLabel = placeholder
        field.accessibilityIdentifier = "LibrarySearchField"
        field.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: NoAssistantTextField, context: Context) {
        context.coordinator.parent = self
        field.tintColor = palette.uiAccent
        if field.text != text { field.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: MacLibrarySearchField
        init(_ parent: MacLibrarySearchField) { self.parent = parent }

        @objc func textDidChange(_ sender: UITextField) {
            parent.text = sender.text ?? ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return true
        }
    }
}

struct AssistantLibraryView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appState: AppState
    @Query(sort: \AssistantRecord.updatedAt, order: .reverse) private var records: [AssistantRecord]
    @Query(sort: \DriveDocument.modifiedTime, order: .reverse) private var documents: [DriveDocument]
    private enum SortOrder: String, CaseIterable, Identifiable {
        case newest = "Newest"
        case name = "Name A–Z"
        case type = "Type"
        var id: String { rawValue }
    }

    @State private var query = ""
    @State private var semanticScores: [String: Float] = [:]
    @State private var filter = "All"
    @State private var sortOrder: SortOrder = .newest
    @State private var isSelecting = false
    @State private var selectedRecordIDs: Set<UUID> = []
    @State private var selectedDocIDs: Set<String> = []
    @State private var showBulkDeleteConfirm = false
    @State private var showClearFilteredConfirm = false
    @State private var notice: String?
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
    private var selectedCount: Int {
        selectedRecordIDs.count + selectedDocIDs.count
    }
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
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if ProcessInfo.processInfo.isiOSAppOnMac {
                                MacLibrarySearchField(text: $query, placeholder: "Search names, content, or meaning…")
                                    .frame(minHeight: 22)
                            } else {
                                TextField("Search names, content, or meaning…", text: $query)
                                    .textFieldStyle(.plain)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .accessibilityIdentifier("LibrarySearchField")
                            }
                            if !query.isEmpty {
                                Button {
                                    query = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear search")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))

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
                        if let notice {
                            FiboCard {
                                HStack(spacing: 8) {
                                    Image(systemName: "info.circle.fill")
                                        .foregroundStyle(palette.accent)
                                    Text(notice)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Button { self.notice = nil } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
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

                        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        let recordEntries = filteredRecordEntries(trimmedQuery: trimmedQuery)
                        let docEntries = filteredDocEntries(trimmedQuery: trimmedQuery)
                        let matchedRecords = recordEntries.map(\.item)
                        let matchedDocs = docEntries.map(\.item)
                        let recordReasons = Dictionary(uniqueKeysWithValues: recordEntries.compactMap { entry in
                            entry.match.map { (entry.item.id, $0.reason) }
                        })
                        let docReasons = Dictionary(uniqueKeysWithValues: docEntries.compactMap { entry in
                            entry.match.map { (entry.item.fileId, $0.reason) }
                        })
                        let totalMatched = matchedRecords.count + matchedDocs.count

                        if totalMatched > 0 || isSelecting {
                            HStack(spacing: 8) {
                                Text("\(totalMatched) \(totalMatched == 1 ? "item" : "items") · Duplicates auto-skipped")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                if isSelecting {
                                    Button(selectedCount == totalMatched && totalMatched > 0 ? "Deselect all" : "Select all") {
                                        if selectedCount == totalMatched && totalMatched > 0 {
                                            selectedRecordIDs.removeAll()
                                            selectedDocIDs.removeAll()
                                        } else {
                                            selectedRecordIDs = Set(matchedRecords.map(\.id))
                                            selectedDocIDs = Set(matchedDocs.map(\.fileId))
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                } else {
                                    Menu {
                                        Picker("Sort", selection: $sortOrder) {
                                            ForEach(SortOrder.allCases) { option in
                                                Text(option.rawValue).tag(option)
                                            }
                                        }
                                    } label: {
                                        Label(sortOrder.rawValue, systemImage: "arrow.up.arrow.down")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                    }
                                }
                            }
                            .padding(.horizontal, 4)
                        }

                        if isSelecting {
                            HStack(spacing: 10) {
                                Button(role: .destructive) {
                                    showBulkDeleteConfirm = true
                                } label: {
                                    Label("Delete Selected (\(selectedCount))", systemImage: "trash")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                                .disabled(selectedCount == 0)

                                Spacer()

                                Button("Clear Shown", role: .destructive) {
                                    showClearFilteredConfirm = true
                                }
                                .font(.caption.weight(.semibold))
                                .disabled(totalMatched == 0)
                            }
                            .padding(10)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                        }

                        ForEach(matchedRecords) { record in
                            let card = FiboCard {
                                HStack(spacing: 12) {
                                    if isSelecting {
                                        Image(systemName: selectedRecordIDs.contains(record.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(selectedRecordIDs.contains(record.id) ? palette.accent : .secondary)
                                    }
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
                                            if let reason = recordReasons[record.id], !trimmedQuery.isEmpty {
                                                Text(reason.rawValue)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(palette.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(palette.accent.opacity(0.12), in: Capsule())
                                            }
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
                                    if !isSelecting {
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            if isSelecting {
                                Button {
                                    if selectedRecordIDs.contains(record.id) {
                                        selectedRecordIDs.remove(record.id)
                                    } else {
                                        selectedRecordIDs.insert(record.id)
                                    }
                                } label: { card }
                                .buttonStyle(.plain)
                            } else {
                                NavigationLink {
                                    RecordDetailView(record: record)
                                } label: { card }
                                .buttonStyle(.plain)
                            }
                        }

                        ForEach(matchedDocs) { doc in
                            let matchReason = docReasons[doc.fileId]
                            if isSelecting {
                                Button {
                                    if selectedDocIDs.contains(doc.fileId) {
                                        selectedDocIDs.remove(doc.fileId)
                                    } else {
                                        selectedDocIDs.insert(doc.fileId)
                                    }
                                } label: {
                                    FiboCard {
                                        HStack(spacing: 12) {
                                            Image(systemName: selectedDocIDs.contains(doc.fileId) ? "checkmark.circle.fill" : "circle")
                                                .font(.title3)
                                                .foregroundStyle(selectedDocIDs.contains(doc.fileId) ? palette.accent : .secondary)
                                            FiboIconTile(icon: doc.iconName)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(doc.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                HStack(spacing: 6) {
                                                    Text(doc.origin ?? "Google Drive")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                    if let matchReason, !trimmedQuery.isEmpty {
                                                        Text(matchReason.rawValue)
                                                            .font(.caption2.weight(.semibold))
                                                            .foregroundStyle(palette.accent)
                                                            .padding(.horizontal, 6)
                                                            .padding(.vertical, 2)
                                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                                    }
                                                }
                                            }
                                            Spacer(minLength: 0)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            } else {
                                NavigationLink {
                                    DocumentDetailView(document: doc)
                                } label: {
                                    FiboCard {
                                        HStack(spacing: 12) {
                                            FiboIconTile(icon: doc.iconName)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(doc.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                HStack(spacing: 6) {
                                                    Text(doc.origin ?? "Google Drive")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                    if let matchReason, !trimmedQuery.isEmpty {
                                                        Text(matchReason.rawValue)
                                                            .font(.caption2.weight(.semibold))
                                                            .foregroundStyle(palette.accent)
                                                            .padding(.horizontal, 6)
                                                            .padding(.vertical, 2)
                                                            .background(palette.accent.opacity(0.12), in: Capsule())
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
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Library")
            .task(id: query) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    semanticScores = [:]
                    return
                }
                let ids = records.map(\.sourceID) + documents.map(\.fileId)
                semanticScores = LibrarySearch.semanticScores(for: trimmed, candidateSourceIDs: ids)
            }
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelecting ? "Done" : "Select") {
                        isSelecting.toggle()
                        if !isSelecting {
                            selectedRecordIDs.removeAll()
                            selectedDocIDs.removeAll()
                        }
                    }
                    .accessibilityIdentifier("LibrarySelectButton")
                }
                if !isSelecting {
                    ToolbarItem(placement: .topBarTrailing) {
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
                }
            }
            .confirmationDialog(
                "Delete \(selectedCount) selected \(selectedCount == 1 ? "item" : "items")?",
                isPresented: $showBulkDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete \(selectedCount)", role: .destructive) {
                    deleteSelectedItems(
                        recordIDs: selectedRecordIDs,
                        docIDs: selectedDocIDs
                    )
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Selected files and records will be removed from this device and search index. Deleting memories also clears chat history.")
            }
            .confirmationDialog(
                "Clear all shown items in \"\(filter)\"?",
                isPresented: $showClearFilteredConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear Shown", role: .destructive) {
                    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let recIDs = Set(filteredRecordEntries(trimmedQuery: trimmed).map(\.item.id))
                    let docIDs = Set(filteredDocEntries(trimmedQuery: trimmed).map(\.item.fileId))
                    deleteSelectedItems(recordIDs: recIDs, docIDs: docIDs)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently removes the currently visible items from this device.")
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
                        var duplicates: [String] = []
                        for url in urls {
                            do {
                                let stored = try await DocumentCapture.importFileWithStatus(url, in: context)
                                if stored.isDuplicate {
                                    duplicates.append(url.lastPathComponent)
                                }
                            } catch {
                                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                            }
                        }
                        if !duplicates.isEmpty {
                            notice = duplicates.count == 1
                                ? "Skipped duplicate (already in Library): \(duplicates[0])"
                                : "Skipped \(duplicates.count) duplicate files already in Library."
                        }
                        error = failures.isEmpty ? nil : failures.joined(separator: "\n")
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
    private func filteredRecordEntries(trimmedQuery: String) -> [(item: AssistantRecord, match: LibrarySearchMatch?)] {
        let base = records.filter { $0.kind != "excluded" && (filter == "All" || $0.recordKind.title == filter) }
        guard !trimmedQuery.isEmpty else {
            return sortedRecords(base).map { ($0, nil) }
        }
        let scored: [(item: AssistantRecord, match: LibrarySearchMatch)] = base.compactMap { record in
            guard let m = LibrarySearch.match(
                query: trimmedQuery,
                title: record.title,
                content: record.content + " " + record.recordKind.title,
                sourceID: record.sourceID,
                semanticScore: semanticScores[record.sourceID]
            ) else { return nil }
            return (item: record, match: m)
        }
        return scored.sorted { lhs, rhs in
            if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
            return lhs.item.updatedAt > rhs.item.updatedAt
        }.map { ($0.item, $0.match) }
    }

    private func filteredDocEntries(trimmedQuery: String) -> [(item: DriveDocument, match: LibrarySearchMatch?)] {
        guard filter == "All" || filter == "Documents" else { return [] }
        guard !trimmedQuery.isEmpty else {
            return sortedDocs(documents).map { ($0, nil) }
        }
        let scored: [(item: DriveDocument, match: LibrarySearchMatch)] = documents.compactMap { doc in
            guard let m = LibrarySearch.match(
                query: trimmedQuery,
                title: doc.name,
                content: (doc.origin ?? "") + " " + (doc.extractedText ?? ""),
                sourceID: doc.fileId,
                semanticScore: semanticScores[doc.fileId]
            ) else { return nil }
            return (item: doc, match: m)
        }
        return scored.sorted { lhs, rhs in
            if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
            return (lhs.item.modifiedTime ?? .distantPast) > (rhs.item.modifiedTime ?? .distantPast)
        }.map { ($0.item, $0.match) }
    }

    private func matches(_ record: AssistantRecord) -> Bool {
        guard record.kind != "excluded" else { return false }
        return filter == "All" || record.recordKind.title == filter
    }

    private func sortedRecords(_ items: [AssistantRecord]) -> [AssistantRecord] {
        switch sortOrder {
        case .newest: items
        case .name: items.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .type: items.sorted {
            let cmp = $0.recordKind.title.localizedCaseInsensitiveCompare($1.recordKind.title)
            return cmp == .orderedSame ? $0.updatedAt > $1.updatedAt : cmp == .orderedAscending
        }
        }
    }

    private func sortedDocs(_ items: [DriveDocument]) -> [DriveDocument] {
        switch sortOrder {
        case .newest: items
        case .name: items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .type: items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private func deleteSelectedItems(recordIDs: Set<UUID>, docIDs: Set<String>) {
        var deletedCount = 0
        do {
            for doc in documents where docIDs.contains(doc.fileId) {
                let original = doc.localOriginalName
                let fileId = doc.fileId
                context.delete(doc)
                RAGService.shared.removeSource(fileId)
                if let original, AssistantRules.safeRelativePath(original) {
                    try? FileManager.default.removeItem(
                        at: DataProtection.sourceDirectory.appendingPathComponent(original))
                }
                deletedCount += 1
            }
            try context.save()
            let targets = records.filter { recordIDs.contains($0.id) }
            let nonMemories = targets.filter { $0.kind != "memory" }
            let memories = targets.filter { $0.kind == "memory" }
            for record in nonMemories where record.modelContext != nil {
                try AssistantStore.deleteRecord(record, in: context)
                deletedCount += 1
            }
            for record in memories where record.modelContext != nil {
                try AssistantStore.deleteRecord(record, in: context)
                deletedCount += 1
            }
            selectedRecordIDs.removeAll()
            selectedDocIDs.removeAll()
            isSelecting = false
            notice = deletedCount == 1 ? "Deleted 1 item." : "Deleted \(deletedCount) items."
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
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
    @State private var isDraftingSteps = false
    @State private var draftedSteps: [String] = []
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Text(record.title).font(.title2.bold())
                let trimmedContent = record.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedContent.isEmpty
                    && trimmedContent.caseInsensitiveCompare(record.title.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame {
                    Text(record.content).textSelection(.enabled)
                }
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
                    let childTasks = records.filter { $0.parentID == record.id && $0.kind == "task" }
                    let childDrafts = records.filter { $0.parentID == record.id && $0.kind == "output" }
                    Section("Next steps") {
                        ForEach(childTasks) { step in
                            NavigationLink {
                                RecordDetailView(record: step)
                            } label: {
                                Label(
                                    step.title,
                                    systemImage: step.isCompleted ? "checkmark.circle.fill" : "circle"
                                )
                            }
                        }
                        ForEach(childDrafts) { draft in
                            NavigationLink {
                                RecordDetailView(record: draft)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(draft.title)
                                    Text("Saved AI draft")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button("Add next step") { addStep = true }
                        if isDraftingSteps {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Drafting next steps…")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Button {
                                Task { await draftNextSteps() }
                            } label: {
                                Label("Draft next steps with AI", systemImage: "sparkles")
                            }
                        }
                    }
                    if !draftedSteps.isEmpty {
                        Section("Suggested steps — tap to add") {
                            ForEach(draftedSteps, id: \.self) { step in
                                Button {
                                    addSuggestedStep(step)
                                } label: {
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(.tint)
                                        Text(step)
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            HStack {
                                Button("Add all") {
                                    for step in draftedSteps { addSuggestedStep(step) }
                                }
                                .fontWeight(.semibold)
                                Spacer()
                                Button("Dismiss", role: .cancel) { draftedSteps = [] }
                                    .foregroundStyle(.secondary)
                            }
                        }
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
                        kind: .task, title: record.title, content: record.content,
                        references: record.references, parentID: record.parentID)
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
        .sheet(isPresented: $addStep) { RecordEditorView(kind: .task, parentID: record.id) }
        .confirmationDialog(
            record.kind == "memory" ? "Forget this memory?" : "Delete this record?",
            isPresented: $deleting, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                do {
                    try AssistantStore.deleteRecord(record, in: context)
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        } message: {
            Text(
                record.kind == "memory"
                    ? "This removes the memory, excludes its linked originals from AI search, and clears chat history and generated outputs that may repeat it. Original journals and imported files are kept."
                    : (record.isRecallSource
                        ? "This removes the record from the library and AI search. Your chats and saved outputs are kept."
                        : "This removes the local record."))
        }
    }
    private func save() {
        record.updatedAt = Date()
        Task {
            do { try await AssistantStore.save(record, in: context) } catch { self.error = error.localizedDescription }
        }
    }

    private func draftNextSteps() async {
        isDraftingSteps = true
        error = nil
        defer { isDraftingSteps = false }
        let details = record.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let goalText = details.isEmpty || details.caseInsensitiveCompare(record.title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
            ? record.title
            : "\(record.title)\n\(details)"
        do {
            let reply = try await LLMService.activeProvider.complete(
                systemPrompt: "Suggest 3 to 5 short, concrete next steps for the user's goal. Return ONLY a numbered list, one short action per line, with no intro, no outro, and no invented deadlines.",
                userMessage: String(goalText.prefix(600)),
                history: []
            )
            let steps = Self.parseDraftedSteps(reply)
            if steps.isEmpty {
                self.error = "Couldn't generate steps right now. Try adding one manually or try again."
            } else {
                draftedSteps = steps
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func addSuggestedStep(_ step: String) {
        let trimmed = step.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let task = AssistantRecord(kind: .task, title: String(trimmed.prefix(120)), content: "")
        task.parentID = record.id
        context.insert(task)
        do {
            try context.save()
            draftedSteps.removeAll { $0 == step }
            Task { await LocalScheduleService.syncNotifications(for: task) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func parseDraftedSteps(_ text: String) -> [String] {
        let sanitized = ChatMarkdownParser.sanitizeForDisplay(text)
        var out: [String] = []
        for rawLine in sanitized.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let stripped = trimmed
                .replacingOccurrences(of: #"^(?:\d+[.)]\s+|[-*•]\s+)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard stripped.count >= 4,
                  !stripped.hasSuffix(":"),
                  !stripped.lowercased().hasPrefix("here are"),
                  !stripped.lowercased().hasPrefix("sure") else { continue }
            if !out.contains(where: { $0.caseInsensitiveCompare(stripped) == .orderedSame }) {
                out.append(stripped)
            }
            if out.count >= 5 { break }
        }
        return out
    }
}
