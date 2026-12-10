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
        return refs.filter {
            !excluded.contains($0.documentId)
                && (search.isEmpty
                    || ($0.title + " " + $0.snippet).localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        NavigationStack {
            List(sources, id: \.documentId) { ref in
                Button {
                    if selection.contains(where: { $0.documentId == ref.documentId }) {
                        selection.removeAll { $0.documentId == ref.documentId }
                    } else if selection.count < 8 {
                        selection.append(ref)
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(ref.title).foregroundStyle(.primary)
                            Text(ref.documentType.capitalized).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selection.contains(where: { $0.documentId == ref.documentId }) {
                            Image(systemName: "checkmark.circle.fill")
                        }
                    }
                }
            }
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

struct QuickCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @ObservedObject private var speech = SpeechRecognitionService.shared
    @State private var title = ""
    @State private var text = ""
    @State private var prefix = ""
    @State private var saving = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                TextEditor(text: $text).frame(minHeight: 240)
                Button(
                    speech.isRecording ? "Stop dictation" : "Dictate on device",
                    systemImage: speech.isRecording ? "stop.circle" : "mic"
                ) {
                    Task {
                        if speech.isRecording {
                            speech.stopRecording()
                            return
                        }
                        guard await speech.requestAuthorization() else {
                            error = "Allow speech and microphone access in iOS Settings."
                            return
                        }
                        prefix = text.isEmpty ? "" : text + "\n"
                        do { try speech.startRecording() } catch { self.error = error.localizedDescription }
                    }
                }
                Text("PDF, text, CSV, Markdown and image imports are also available from Library → Add.")
                    .font(.caption).foregroundStyle(.secondary)
                if let error = error ?? speech.errorMessage { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Quick capture")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        speech.stopRecording()
                        saving = true
                        Task {
                            do {
                                _ = try await DocumentCapture.store(
                                    data: Data(text.utf8), name: title.isEmpty ? "Quick note" : title,
                                    mimeType: "text/plain", in: context)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                            saving = false
                        }
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                }
            }
            .onChange(of: speech.recognizedText) { _, value in if !value.isEmpty { text = prefix + value }
            }
            .onDisappear { speech.stopRecording() }
            .interactiveDismissDisabled(saving)
        }
    }
}

struct WorkflowComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var workflow: AssistantRecord?
    @ObservedObject private var service = WorkflowService.shared
    @State private var title: String
    @State private var instruction: String
    @State private var references: [ChatContext]
    @State private var showSources = false
    @State private var output: AssistantRecord?
    @State private var error: String?
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    init(workflow: AssistantRecord? = nil) {
        self.workflow = workflow
        _title = State(initialValue: workflow?.title ?? "Journal review")
        _instruction = State(initialValue: workflow?.content ?? WorkflowService.templates[0].prompt)
        _references = State(initialValue: workflow?.references ?? [])
    }
    var body: some View {
        NavigationStack {
            Form {
                if workflow == nil {
                    Menu("Use a template") {
                        ForEach(WorkflowService.templates, id: \.title) { template in
                            Button(template.title) {
                                title = template.title
                                instruction = template.prompt
                            }
                        }
                    }
                }
                TextField("Output title", text: $title)
                TextEditor(text: $instruction).frame(minHeight: 120)
                Button("Choose sources (\(references.count)/8)") { showSources = true }
                ForEach(Array(references.enumerated()), id: \.offset) { _, ref in
                    Text(ref.title).font(.caption)
                }
                Text(
                    Configuration.llmMode == .openAI
                        ? "Cloud mode sends these sources and instructions to OpenAI. This creates a draft only."
                        : "These sources are processed on this device. This creates a draft only."
                )
                .font(.caption).foregroundStyle(.secondary)
                Button("Generate saved output") {
                    Task {
                        do {
                            output = try await service.run(
                                title: title, instruction: instruction, references: references, in: context)
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(references.isEmpty || trimmedTitle.isEmpty || service.isRunning)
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
                    }.disabled(trimmedTitle.isEmpty || service.isRunning)
                }
                if service.isRunning { ProgressView("Creating draft…") }
                if let error { Text(error).foregroundStyle(.red) }
            }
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
