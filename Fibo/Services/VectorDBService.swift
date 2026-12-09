//
//  VectorDBService.swift
//  Fibo
//
//  Thin wrapper around LocalVectorStore: handles embedding text before storage
//  and shaping search results as RetrievedChunk. Chunking is owned by the
//  caller (RAGService) — this stays a one-document-in, one-document-out API.
//

import Foundation

/// A chunk returned from a similarity search, with its relevance score.
struct RetrievedChunk: Identifiable {
    let id: String
    let sourceId: String
    let type: String
    let title: String
    let text: String
    let subtitle: String
    let sourceDate: Date?
    let score: Float
    let sourceVersion: String?
}

@MainActor
class VectorDBService: ObservableObject {
    static let shared = VectorDBService()

    @Published var lastError: String?

    private static let sourceDateKey = "sourceDate"
    private static let subtitleKey = "subtitle"

    private init() {}

    // MARK: - Upsert

    /// Embed one chunk without storing it. `id` should be `"\(sourceId)#\(index)"`
    /// so `deleteSource` / `replaceSource` can address all of a source's chunks.
    func makeDocument(
        id: String,
        content: String,
        type: String,
        title: String,
        subtitle: String = "",
        sourceDate: Date? = nil
    ) throws -> LocalVectorStore.VectorDocument {
        let vector = (try? EmbeddingService.embedLocally(content)) ?? []
        var metadata: [String: String] = [:]
        if !subtitle.isEmpty { metadata[Self.subtitleKey] = subtitle }
        if let sourceDate {
            metadata[Self.sourceDateKey] = ISO8601DateFormatter().string(from: sourceDate)
        }
        return LocalVectorStore.VectorDocument(
            id: id, type: type, title: title,
            content: content, vector: vector, indexedAt: Date(),
            metadata: metadata
        )
    }

    /// Embed and store a single chunk.
    func upsert(
        id: String,
        content: String,
        type: String,
        title: String,
        subtitle: String = "",
        sourceDate: Date? = nil
    ) async throws {
        let doc = try makeDocument(
            id: id, content: content, type: type, title: title,
            subtitle: subtitle, sourceDate: sourceDate)
        LocalVectorStore.shared.upsert(doc)
        lastError = nil
    }

    /// Replace all of a source's chunks with already-embedded ones in one step.
    func replaceSource(_ sourceId: String, with docs: [LocalVectorStore.VectorDocument]) {
        LocalVectorStore.shared.replace(prefix: Self.prefix(for: sourceId), with: docs)
    }

    /// The source a chunk id belongs to (`"<sourceId>#<n>"` → `"<sourceId>"`).
    nonisolated static func sourceId(ofChunk id: String) -> String {
        id.split(separator: "#", maxSplits: 1).first.map(String.init) ?? id
    }

    nonisolated static func prefix(for sourceId: String) -> String { "\(sourceId)#" }

    // MARK: - Delete

    func delete(id: String) {
        LocalVectorStore.shared.delete(id: id)
    }

    /// Remove every chunk belonging to a source (all ids sharing its `"\(sourceId)#"` prefix).
    func deleteSource(_ sourceId: String) {
        LocalVectorStore.shared.deleteAll(withPrefix: Self.prefix(for: sourceId))
    }

    func deleteAll() {
        LocalVectorStore.shared.deleteAll()
    }

    // MARK: - Search

    func search(
        query: String,
        type: String? = nil,
        topK: Int = Configuration.RAG.topK,
        since: Date? = nil, until: Date? = nil, excludedIDs: Set<String> = []
    ) async throws -> [RetrievedChunk] {
        let queryVector = (try? EmbeddingService.embedLocally(query)) ?? []
        let semantic = LocalVectorStore.shared.search(
            queryVector: queryVector, topK: Int.max, typeFilter: type)
        let scores = Dictionary(semantic.map { ($0.id, $0.score) }, uniquingKeysWith: max)
        var ranked: [LocalVectorStore.SearchMatch] = []
        for doc in LocalVectorStore.shared.allDocuments {
            if let type, doc.type != type { continue }
            if excludedIDs.contains(Self.sourceId(ofChunk: doc.id)) { continue }
            let date = doc.metadata[Self.sourceDateKey].flatMap { ISO8601DateFormatter().date(from: $0) }
            if let since { guard let date, date >= since else { continue } }
            if let until { guard let date, date < until else { continue } }
            let lexical = AssistantRules.lexicalScore(query: query, text: doc.title + " " + doc.content)
            let semanticScore: Float = scores[doc.id] ?? 0
            let score: Float = max(lexical, semanticScore * 0.8 + lexical * 0.2)
            if score >= Configuration.RAG.minRelevanceScore {
                ranked.append(
                    .init(
                        id: doc.id, type: doc.type, title: doc.title, content: doc.content, score: score,
                        metadata: doc.metadata))
            }
        }
        ranked.sort { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }
        let matches = Array(ranked.prefix(topK))
        lastError = nil
        return matches.map { match in
            let sourceDate = match.metadata[Self.sourceDateKey]
                .flatMap { ISO8601DateFormatter().date(from: $0) }
            let sourceId = Self.sourceId(ofChunk: match.id)
            return RetrievedChunk(
                id: match.id,
                sourceId: sourceId,
                type: match.type,
                title: match.title,
                text: match.content,
                subtitle: match.metadata[Self.subtitleKey] ?? "",
                sourceDate: sourceDate,
                score: match.score, sourceVersion: match.metadata["sourceVersion"]
            )
        }
    }

    /// Count of indexed chunks (for stats / debugging).
    func chunkCount() -> Int {
        LocalVectorStore.shared.documentCount
    }
}
