//
//  RAGService.swift
//  Fibo
//
//  On-device Retrieval-Augmented Generation. Orchestrates VectorDBService
//  (retrieval, always on-device in both AI modes) and the active LLMProvider
//  (generation — on-device MLX or OpenAI BYOK, per Settings → AI Mode).
//

import Foundation
import SwiftData

@MainActor
final class RAGService: ObservableObject {
    static let shared = RAGService()

    @Published var isProcessing = false
    @Published var processingStatus: String = ""
    @Published var lastError: String?

    private let vectorDB = VectorDBService.shared

    private init() {}

    /// Streaming events emitted while answering a query.
    enum RAGEvent {
        case sources([ChatContext])
        case token(String)
    }

    enum RAGError: LocalizedError {
        case modelsNotReady
        var errorDescription: String? {
            switch self {
            case .modelsNotReady: return "The AI model isn't ready. Check Settings → AI Mode."
            }
        }
    }

    // MARK: - Wiring

    /// No-op: retrieval (VectorDBService/LocalVectorStore) needs no SwiftData
    /// context. Kept so ContentView's launch-time call site doesn't need to change.
    private var modelContext: ModelContext?
    func configure(modelContext: ModelContext) { self.modelContext = modelContext }

    // MARK: - Readiness

    /// Whether the active AI mode's provider is ready to generate (BYOK: a key
    /// is saved; On-Device: a model is downloaded and selected).
    var isReady: Bool {
        switch Configuration.llmMode {
        case .openAI:
            return !((try? KeychainService.shared.retrieveAPIKey(for: "openai")) ?? "").isEmpty
        case .localLLM:
            let path = Configuration.BYOK.localModelPath
            guard !path.isEmpty else { return false }
            return ModelFiles.validate(at: URL(fileURLWithPath: path))
        }
    }

    // MARK: - Indexing

    func embedJournalEntry(_ entry: JournalEntry) async {
        isProcessing = true
        processingStatus = "Indexing entry…"
        do {
            _ = try await index(IndexSource(journal: entry))
            entry.isEmbedded = true
            entry.embeddingId = entry.id.uuidString
            processingStatus = "Indexed"
            lastError = nil
        } catch {
            entry.isEmbedded = false
            lastError = error.localizedDescription
            processingStatus = "Indexing failed"
        }
        isProcessing = false
    }

    func embedProfileItem(_ item: ProfileItem) async {
        isProcessing = true
        processingStatus = "Indexing profile item…"
        do {
            _ = try await index(IndexSource(profile: item))
            item.isEmbedded = true
            item.embeddingId = item.id.uuidString
            processingStatus = "Indexed"
            lastError = nil
        } catch {
            item.isEmbedded = false
            lastError = error.localizedDescription
            processingStatus = "Indexing failed"
        }
        isProcessing = false
    }

    func deleteEntry(_ entry: JournalEntry) async {
        vectorDB.deleteSource(entry.id.uuidString)
    }

    func deleteProfileItem(_ item: ProfileItem) async {
        vectorDB.deleteSource(item.id.uuidString)
    }

    /// Generic indexing entry point used by Email/Drive ingestion. Splits
    /// `fullText` into overlapping chunks, embeds every chunk, and only then
    /// swaps them in for the source's previous chunks — so a failure part-way
    /// leaves the last good version searchable. Returns the number of chunks stored.
    @discardableResult
    func index(
        sourceId: String,
        type: String,
        title: String,
        fullText: String,
        subtitle: String = "",
        sourceDate: Date? = nil
    ) async throws -> Int {
        try await index(
            IndexSource(
                sourceId: sourceId, type: type, title: title,
                fullText: fullText, subtitle: subtitle, sourceDate: sourceDate))
    }

    @discardableResult
    func index(_ source: IndexSource) async throws -> Int {
        if let modelContext, AssistantStore.excludedIDs(in: modelContext).contains(source.sourceId) {
            vectorDB.deleteSource(source.sourceId)
            return 0
        }
        let docs = try embedChunks(of: source)
        vectorDB.replaceSource(source.sourceId, with: docs)
        return docs.count
    }

    /// Chunk and embed a source without touching the store.
    private func embedChunks(of source: IndexSource) throws -> [LocalVectorStore.VectorDocument] {
        try TextChunker.chunk(source.fullText).enumerated().map { i, chunkText in
            var doc = try vectorDB.makeDocument(
                id: "\(VectorDBService.prefix(for: source.sourceId))\(i)",
                content: chunkText,
                type: source.type,
                title: source.title,
                subtitle: source.subtitle,
                sourceDate: source.sourceDate
            )
            doc.metadata["sourceVersion"] = DataProtection.fingerprint(source.fullText)
            return doc
        }
    }

    /// Remove all chunks for a source (journal/profile/email/document).
    func removeSource(_ sourceId: String) {
        vectorDB.deleteSource(sourceId)
    }

    /// Wipe the entire on-device index (used by "Clear AI Data").
    func clearIndex() {
        vectorDB.deleteAll()
    }

    // MARK: - Retrieval + Generation (streaming)

    /// Stream an answer: first a `.sources` event with the retrieved citations
    /// (empty when nothing was searched or matched), then `.token` events as
    /// the model generates.
    ///
    /// Greetings and small talk skip retrieval. Other messages search the
    /// user's records; when nothing matches, the model still answers, under
    /// instructions to say what isn't saved rather than invent personal facts.
    func streamResponse(
        to query: String,
        history: [(role: String, content: String)] = [],
        sourceType: String? = nil, since: Date? = nil, until: Date? = nil
    ) -> AsyncThrowingStream<RAGEvent, Error> {
        AsyncThrowingStream { continuation in
            let recallRevision = AssistantStore.recallRevision
            let task = Task {
                guard isReady else {
                    continuation.finish(throwing: RAGError.modelsNotReady)
                    return
                }
                do {
                    let route = ConversationRouter.route(query)
                    var hits: [RetrievedChunk] = []
                    var retrievalFailed = false

                    if route == .retrieve {
                        let previousUserMessage =
                            history
                            .last(where: { $0.role == MessageRole.user.rawValue })?.content
                        let searchText = ConversationRouter.retrievalQuery(
                            for: query, previousUserMessage: previousUserMessage)
                        do {
                            hits = try await vectorDB.search(
                                query: searchText, type: sourceType, since: since, until: until,
                                excludedIDs: modelContext.map { AssistantStore.excludedIDs(in: $0) } ?? [])
                        } catch {
                            // Don't block ordinary conversation on a search failure.
                            retrievalFailed = true
                            lastError = error.localizedDescription
                        }
                    }

                    if let modelContext {
                        let excluded = AssistantStore.excludedIDs(in: modelContext)
                        hits.removeAll { excluded.contains($0.sourceId) }
                    }
                    let usedHits = Array(hits.prefix(Configuration.RAG.maxContextChunks))
                    let contexts = usedHits.map { hit in
                        ChatContext(
                            documentId: hit.sourceId,
                            documentType: hit.type,
                            title: hit.title,
                            snippet: hit.text.count > 300
                                ? String(hit.text.prefix(300)) + "…"
                                : hit.text,
                            relevanceScore: hit.score,
                            date: hit.sourceDate, sourceVersion: hit.sourceVersion, chunkID: hit.id
                        )
                    }
                    continuation.yield(.sources(contexts))

                    let systemPrompt: String
                    let userMessage: String
                    if !usedHits.isEmpty {
                        systemPrompt = Configuration.LLM.groundedPrompt
                        userMessage = "CONTEXT:\n\(Self.buildContextBlock(usedHits))\n\nQUESTION: \(query)"
                    } else {
                        userMessage = query
                        switch (route, retrievalFailed) {
                        case (.smallTalk, _): systemPrompt = Configuration.LLM.conversationPrompt
                        case (.retrieve, true): systemPrompt = Configuration.LLM.retrievalUnavailablePrompt
                        case (.retrieve, false): systemPrompt = Configuration.LLM.noContextPrompt
                        }
                    }
                    let providerHistory = history.suffix(10).map {
                        ["role": $0.role, "content": String($0.content.prefix(800))]
                    }

                    let stream = LLMService.activeProvider.streamComplete(
                        systemPrompt: systemPrompt,
                        userMessage: userMessage,
                        history: providerHistory
                    )
                    for try await delta in stream {
                        guard recallRevision == AssistantStore.recallRevision else { throw CancellationError() }
                        continuation.yield(.token(delta))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Non-streaming convenience kept for existing callers: collects the full
    /// streamed answer and its sources.
    func generateResponse(to query: String) async -> (String, [ChatContext]) {
        var text = ""
        var contexts: [ChatContext] = []
        do {
            for try await event in streamResponse(to: query) {
                switch event {
                case .sources(let c): contexts = c
                case .token(let t): text += t
                }
            }
        } catch {
            lastError = error.localizedDescription
            text = "Sorry — \(error.localizedDescription)"
        }
        return (text, contexts)
    }

    // MARK: - Batch (re)index

    /// Index anything not yet embedded: journal entries, profile items, and
    /// imported emails/documents whose earlier indexing failed. Called when
    /// models become ready, or from "Index new items".
    @discardableResult
    func syncAllEntries(
        entries: [JournalEntry],
        items: [ProfileItem],
        emails: [EmailMessage] = [],
        documents: [DriveDocument] = []
    ) async -> (success: Int, failed: Int) {
        isProcessing = true
        var success = 0
        var failed = 0
        let pendingEmails = emails.filter { !$0.isProcessedForAI }
        let pendingDocs = documents.filter { !$0.isProcessedForAI && $0.extractedText != nil }
        let total =
            entries.filter { !$0.isEmbedded }.count
            + items.filter { !$0.isEmbedded }.count
            + pendingEmails.count + pendingDocs.count
        var index = 0

        for entry in entries where !entry.isEmbedded {
            index += 1
            processingStatus = "Indexing \(index)/\(total)…"
            await embedJournalEntry(entry)
            entry.isEmbedded ? (success += 1) : (failed += 1)
        }
        for item in items where !item.isEmbedded {
            index += 1
            processingStatus = "Indexing \(index)/\(total)…"
            await embedProfileItem(item)
            item.isEmbedded ? (success += 1) : (failed += 1)
        }
        for email in pendingEmails {
            index += 1
            processingStatus = "Indexing \(index)/\(total)…"
            do {
                try await self.index(IndexSource(email: email))
                email.isProcessedForAI = true
                success += 1
            } catch {
                failed += 1
            }
        }
        for doc in pendingDocs {
            guard let source = IndexSource(document: doc) else { continue }
            index += 1
            processingStatus = "Indexing \(index)/\(total)…"
            do {
                doc.chunksCount = try await self.index(source)
                doc.markIndexed()
                success += 1
            } catch {
                doc.lastError = error.localizedDescription
                failed += 1
            }
        }

        if let modelContext {
            for record in (try? AssistantStore.records(in: modelContext)) ?? [] where record.isRecallSource {
                do {
                    try await self.index(
                        sourceId: record.sourceID, type: record.kind, title: record.title,
                        fullText: record.recallText, sourceDate: record.updatedAt)
                    success += 1
                } catch { failed += 1 }
            }
        }
        processingStatus =
            failed == 0
            ? "Index up to date"
            : "Indexed \(success), \(failed) failed — try again later"
        isProcessing = false
        return (success, failed)
    }

    struct RebuildReport {
        /// Sources re-embedded from their saved local copy.
        var rebuilt = 0
        /// Sources that failed to re-embed; their previous chunks were kept.
        var failed = 0
        /// Indexed sources with no saved local copy to rebuild from; left as they were.
        var carriedOver = 0
        /// Set when nothing could be rebuilt; the old index was left untouched.
        var abortedReason: String?

        var summary: String {
            if let abortedReason { return abortedReason }
            var parts = ["Rebuilt \(rebuilt) item\(rebuilt == 1 ? "" : "s")"]
            if failed > 0 { parts.append("\(failed) failed (previous version kept)") }
            if carriedOver > 0 { parts.append("\(carriedOver) kept as-is (no saved copy)") }
            return parts.joined(separator: " · ")
        }
    }

    /// Rebuild the search index from saved local sources, entirely offline.
    ///
    /// The replacement is built off to the side and swapped in at the end, so
    /// search keeps working throughout and a failure never empties the index:
    /// a source that fails to re-embed keeps its previous chunks, and indexed
    /// sources with no saved original (e.g. documents imported before local
    /// copies were kept) are carried over unchanged.
    @discardableResult
    func rebuildIndex(
        entries: [JournalEntry],
        items: [ProfileItem],
        emails: [EmailMessage],
        documents: [DriveDocument]
    ) async -> RebuildReport {
        guard !isProcessing else {
            return RebuildReport(
                abortedReason: "Indexing is already running. Try again when it finishes.")
        }
        isProcessing = true
        defer { isProcessing = false }

        var sources: [IndexSource] = []
        sources += entries.map(IndexSource.init(journal:))
        sources += items.map(IndexSource.init(profile:))
        sources += emails.map(IndexSource.init(email:))
        sources += documents.compactMap(IndexSource.init(document:))

        if let modelContext {
            let excluded = AssistantStore.excludedIDs(in: modelContext)
            sources += ((try? AssistantStore.records(in: modelContext)) ?? [])
                .filter { $0.isRecallSource }
                .map {
                    IndexSource(
                        sourceId: $0.sourceID, type: $0.kind, title: $0.title,
                        fullText: $0.recallText, sourceDate: $0.updatedAt)
                }
            sources.removeAll { excluded.contains($0.sourceId) }
        }
        var report = RebuildReport()
        var rebuiltChunks: [String: [LocalVectorStore.VectorDocument]] = [:]
        for (i, source) in sources.enumerated() {
            processingStatus = "Rebuilding \(i + 1)/\(sources.count)…"
            do {
                rebuiltChunks[source.sourceId] = try embedChunks(of: source)
                report.rebuilt += 1
            } catch {
                report.failed += 1
            }
            await Task.yield()  // keep the UI responsive between sources
        }

        if !sources.isEmpty && report.rebuilt == 0 {
            report.abortedReason =
                "Couldn't rebuild the index (on-device embedding unavailable). "
                + "Your existing index was kept."
            processingStatus = report.abortedReason ?? ""
            return report
        }

        // Start from the index as it is *now* (it may have changed while we
        // were embedding), then overlay every successfully rebuilt source.
        var merged = Dictionary(
            grouping: LocalVectorStore.shared.allDocuments,
            by: { VectorDBService.sourceId(ofChunk: $0.id) })
        let rebuildable = Set(sources.map(\.sourceId))
        report.carriedOver = merged.keys.filter { !rebuildable.contains($0) }.count
        for (sourceId, docs) in rebuiltChunks { merged[sourceId] = docs }
        if let modelContext {
            let excluded = AssistantStore.excludedIDs(in: modelContext)
            for id in excluded { merged.removeValue(forKey: id) }
        }
        LocalVectorStore.shared.replaceAll(with: merged.values.flatMap { $0 })

        // Bring per-source flags in line with what is now in the index.
        for entry in entries where rebuiltChunks[entry.id.uuidString] != nil {
            entry.isEmbedded = true
            entry.embeddingId = entry.id.uuidString
        }
        for item in items where rebuiltChunks[item.id.uuidString] != nil {
            item.isEmbedded = true
            item.embeddingId = item.id.uuidString
        }
        for email in emails where rebuiltChunks[email.id.uuidString] != nil {
            email.isProcessedForAI = true
        }
        for doc in documents {
            if let chunks = rebuiltChunks[doc.fileId] {
                doc.chunksCount = chunks.count
                doc.markIndexed()
            }
        }

        processingStatus = report.summary
        lastError = report.failed > 0 ? report.summary : nil
        return report
    }

    // MARK: - Insights

    func generateInsights(from entries: [JournalEntry]) async -> String? {
        guard !entries.isEmpty, isReady else { return nil }
        isProcessing = true
        processingStatus = "Analyzing your journal…"
        defer { isProcessing = false }

        let recent = entries.prefix(20).map { $0.fullText }.joined(separator: "\n\n---\n\n")
        let prompt = """
            Based on these recent journal entries, share 3–5 specific, actionable \
            insights about patterns, growth, or recurring themes.

            Entries:
            \(recent)
            """
        do {
            return try await LLMService.activeProvider.complete(
                systemPrompt: Configuration.LLM.persona,
                userMessage: prompt,
                history: []
            )
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    // MARK: - Prompt building

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        return f
    }()

    private static func buildContextBlock(_ hits: [RetrievedChunk]) -> String {
        hits.prefix(Configuration.RAG.maxContextChunks).enumerated().map { index, hit in
            let label: String
            switch hit.type {
            case "email":
                label =
                    "Email — \"\(hit.title)\""
                    + (hit.subtitle.isEmpty ? "" : " from \(hit.subtitle)")
            case "journal": label = "Journal — \"\(hit.title)\""
            case "profile": label = "Profile — \(hit.title)"
            case "document": label = "Document — \(hit.title)"
            default: label = hit.title
            }
            let dateStr = hit.sourceDate.map { " [\(dateFormatter.string(from: $0))]" } ?? ""
            return "[\(index + 1)] \(label)\(dateStr)\n\(hit.text)"
        }
        .joined(separator: "\n\n")
    }
}

// MARK: - Index sources

/// Everything needed to (re)index one source. Built from the durable local
/// record (SwiftData), so the index can be rebuilt without the network.
struct IndexSource {
    let sourceId: String
    let type: String
    let title: String
    let fullText: String
    var subtitle: String = ""
    var sourceDate: Date?
}

extension IndexSource {
    init(journal entry: JournalEntry) {
        self.init(
            sourceId: entry.id.uuidString, type: "journal",
            title: entry.title.isEmpty ? "Journal Entry" : entry.title,
            fullText: entry.fullText, subtitle: entry.category,
            sourceDate: entry.createdAt)
    }

    init(profile item: ProfileItem) {
        self.init(
            sourceId: item.id.uuidString, type: "profile",
            title: item.title.isEmpty ? item.type : item.title,
            fullText: item.fullText, subtitle: item.subtitle ?? item.type,
            sourceDate: item.startDate)
    }

    init(email: EmailMessage) {
        self.init(
            sourceId: email.id.uuidString, type: "email",
            title: email.subject, fullText: email.indexText,
            subtitle: email.from, sourceDate: email.date)
    }

    /// `nil` when no local copy of the document's text was kept.
    init?(document: DriveDocument) {
        guard let text = document.extractedText, !text.isEmpty else { return nil }
        self.init(
            sourceId: document.fileId, type: "document",
            title: document.name, fullText: text,
            subtitle: document.origin ?? "Google Drive", sourceDate: document.modifiedTime)
    }
}
