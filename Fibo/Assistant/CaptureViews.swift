import SwiftData
import SwiftUI

struct SourcePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Binding var selection: [ChatContext]
    @Query(sort: \JournalEntry.createdAt, order: .reverse) private var journals: [JournalEntry]
    @Query private var profiles: [ProfileItem]
    @Query(sort: \EmailMessage.date, order: .reverse) private var emails: [EmailMessage]
    @Query(sort: \DriveDocument.modifiedTime, order: .reverse) private var documents: [DriveDocument]
    @Query private var records: [AssistantRecord]
    @State private var search = ""
    private var sources: [ChatContext] {
        let excluded = AssistantStore.excludedIDs(in: context)
        var refs = journals.map {
            ChatContext(
                documentId: $0.id.uuidString, documentType: "journal",
                title: $0.title.isEmpty ? "Journal entry" : $0.title,
                snippet: String($0.content.prefix(300)), relevanceScore: 1, date: $0.createdAt)
        }
        refs += profiles.map {
            ChatContext(
                documentId: $0.id.uuidString, documentType: "profile", title: $0.title,
                snippet: String($0.content.prefix(300)), relevanceScore: 1, date: $0.startDate)
        }
        refs += emails.map {
            ChatContext(
                documentId: $0.id.uuidString, documentType: "email", title: $0.subject,
                snippet: String($0.body.prefix(300)), relevanceScore: 1, date: $0.date)
        }
        refs += documents.filter { $0.extractedText != nil }.map {
            ChatContext(
                documentId: $0.fileId, documentType: "document", title: $0.name,
                snippet: String(($0.extractedText ?? "").prefix(300)), relevanceScore: 1,
                date: $0.modifiedTime)
        }
        refs += records.filter { $0.isRecallSource }.map {
            ChatContext(
                documentId: $0.sourceID, documentType: $0.kind, title: $0.title,
                snippet: String($0.content.prefix(300)), relevanceScore: 1, date: $0.updatedAt)
        }
        let filtered = refs.filter {
            !excluded.contains($0.documentId)
                && (search.isEmpty
                    || ($0.title + " " + $0.snippet).localizedCaseInsensitiveContains(search))
        }
        // Keep selected items visible even if a record isn't marked as a general recall source,
        // deduplicate identical entries (e.g. duplicate synced emails), and float selected rows first.
        let selectedIDs = Set(selection.map(\.documentId))
        var seenContent: Set<String> = []
        var unique: [ChatContext] = []
        for ref in selection + filtered {
            if !selectedIDs.contains(ref.documentId) {
                let dedupeKey = "\(ref.documentType)|\(ref.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(ref.snippet.prefix(120).lowercased())"
                guard seenContent.insert(dedupeKey).inserted else { continue }
            }
            if !unique.contains(where: { $0.documentId == ref.documentId }) {
                unique.append(ref)
            }
        }
        return unique.sorted { lhs, rhs in
            let lSel = selectedIDs.contains(lhs.documentId)
            let rSel = selectedIDs.contains(rhs.documentId)
            if lSel != rSel { return lSel }
            return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast)
        }
    }
    var body: some View {
        NavigationStack {
            List(sources, id: \.documentId) { ref in
                let isSelected = selection.contains(where: { $0.documentId == ref.documentId })
                Button {
                    if isSelected {
                        selection.removeAll { $0.documentId == ref.documentId }
                    } else if selection.count < 8 {
                        selection.append(ref)
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ref.title)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text(ref.documentType.capitalized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.4))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .scrollContentBackground(.hidden)
            .background(FiboBackdrop())
            .navigationTitle("Sources (\(selection.count)/8)")
            .searchable(text: $search)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct SourceDetailView: View {
    @Environment(\.modelContext) private var context
    let reference: ChatContext
    @State private var text = ""
    @State private var excluded = false
    @State private var changed = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(reference.title).font(.title2.bold())
                Text("Current saved original · \(reference.documentType)").font(.caption).foregroundStyle(
                    .secondary)
                if let date = reference.date { Text(date.formatted()).font(.caption) }
                if excluded { Label("Excluded from AI search", systemImage: "eye.slash") }
                if changed {
                    Label(
                        "This original changed since the answer. The text below is the current saved version.",
                        systemImage: "clock.arrow.circlepath"
                    ).font(.caption).foregroundStyle(.orange)
                }
                Text(text).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .background(FiboBackdrop())
        .navigationTitle("Source")
        .task {
            excluded = AssistantStore.excludedIDs(in: context).contains(reference.documentId)
            do {
                text = try AssistantStore.sourceText(reference, in: context)
                if let version = reference.sourceVersion { changed = version != DataProtection.fingerprint(text) }
            } catch {
                text = error.localizedDescription
            }
        }
    }
}

struct DocumentDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var document: DriveDocument
    @State private var deleting = false
    @State private var status: String?
    private var reference: ChatContext {
        ChatContext(
            documentId: document.fileId, documentType: "document", title: document.name,
            snippet: String((document.extractedText ?? "").prefix(300)), relevanceScore: 1,
            date: document.modifiedTime)
    }
    var body: some View {
        Form {
            Text(document.name).font(.title2)
            Text(document.origin ?? "Google Drive").foregroundStyle(.secondary)
            Text(
                document.isProcessedForAI
                    ? "Indexed: \(document.chunksCount) chunks" : "Saved locally; indexing pending")
            if let error = document.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
            NavigationLink("Read original text") { SourceDetailView(reference: reference) }
            NavigationLink("Save a memory from this") {
                RecordEditorView(kind: .memory, references: [reference])
            }
            Button("Retry indexing") {
                Task {
                    do {
                        if let source = IndexSource(document: document) {
                            document.chunksCount = try await RAGService.shared.index(source)
                            document.markIndexed()
                            try context.save()
                        }
                    } catch { status = error.localizedDescription }
                }
            }
            if let status { Text(status).foregroundStyle(.red) }
            Button("Delete local copy", role: .destructive) { deleting = true }
        }
        .confirmationDialog(
            "Delete the local document?", isPresented: $deleting, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                do {
                    let original = document.localOriginalName
                    let id = document.fileId
                    // Invalidate derived material and prevent future reimports from reviving it in search.
                    let removal = AssistantRecord(
                        kind: .memory, title: document.name, references: [reference])
                    context.insert(removal)
                    try AssistantStore.forget(removal, in: context)
                    context.delete(document)
                    try context.save()
                    RAGService.shared.removeSource(id)
                    if let original, AssistantRules.safeRelativePath(original) {
                        try? FileManager.default.removeItem(
                            at: DataProtection.sourceDirectory.appendingPathComponent(original))
                    }
                    dismiss()
                } catch { status = error.localizedDescription }
            }
        } message: {
            Text(
                "The cloud original is unaffected. Linked sources are excluded from AI search and chat history and generated outputs are cleared."
            )
        }
    }
}

struct WorkflowComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var workflow: AssistantRecord?
    var parentID: UUID?
    @ObservedObject private var service = WorkflowService.shared
    @State private var title: String
    @State private var instruction: String
    @State private var references: [ChatContext]
    @State private var showSources = false
    @State private var output: AssistantRecord?
    @State private var error: String?
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    init(workflow: AssistantRecord? = nil, parentID: UUID? = nil) {
        self.workflow = workflow
        self.parentID = parentID
        _title = State(initialValue: workflow?.title ?? "Journal review")
        _instruction = State(initialValue: workflow?.content ?? WorkflowService.templates[0].prompt)
        _references = State(initialValue: workflow?.references ?? [])
    }
    var body: some View {
        NavigationStack {
            Form {
                if workflow == nil {
                    Section {
                        Menu("Use a template") {
                            ForEach(WorkflowService.templates, id: \.title) { template in
                                Button(template.title) {
                                    title = template.title
                                    instruction = template.prompt
                                }
                            }
                        }
                    }
                }
                Section("Plan Title") {
                    TextField("Output title", text: $title, axis: .vertical)
                        .lineLimit(1...3)
                }
                Section("Instructions") {
                    TextEditor(text: $instruction)
                        .frame(minHeight: 110)
                }
                Section("Sources (\(references.count)/8)") {
                    Button {
                        showSources = true
                    } label: {
                        Label("Choose sources", systemImage: "doc.text.magnifyingglass")
                    }
                    ForEach(Array(references.enumerated()), id: \.offset) { _, ref in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.tint)
                            Text(ref.title)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        }
                    }
                }
                Section {
                    Button("Generate saved output") {
                        Task {
                            do {
                                output = try await service.run(
                                    title: title,
                                    instruction: instruction,
                                    references: references,
                                    parentID: parentID,
                                    in: context
                                )
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(references.isEmpty || trimmedTitle.isEmpty || service.isRunning)
                    if workflow == nil {
                        Button("Save as reusable workflow") {
                            guard !trimmedTitle.isEmpty else { return }
                            let item = AssistantRecord(
                                kind: .workflow, title: trimmedTitle, content: instruction, references: references)
                            context.insert(item)
                            do {
                                try context.save()
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                        .disabled(trimmedTitle.isEmpty || service.isRunning)
                    }
                    if service.isRunning { ProgressView("Creating draft…") }
                    if let error { Text(error).foregroundStyle(.red) }
                } footer: {
                    Text("Processed on this device. Creates a draft only — review each step before creating tasks.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(FiboBackdrop())
            .navigationTitle("Review workflow")
            .toolbar { Button("Done") { dismiss() }.disabled(service.isRunning) }
            .sheet(isPresented: $showSources) { SourcePickerView(selection: $references) }
            .sheet(item: $output) { item in
                NavigationStack {
                    RecordDetailView(record: item).toolbar { Button("Done") { output = nil } }
                }
            }
            .interactiveDismissDisabled(service.isRunning)
        }
    }
}
