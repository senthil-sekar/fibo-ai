//
//  LocalVectorStore.swift
//  Fibo
//
//  On-device vector store: JSON-persisted documents with vDSP cosine similarity search.
//  Used when llmMode == .localLLM to avoid any backend calls.
//

import Accelerate
import Foundation

@MainActor
final class LocalVectorStore: ObservableObject {
    static let shared = LocalVectorStore()

    struct VectorDocument: Codable, Sendable {
        let id: String
        let type: String
        let title: String
        let content: String  // full text for context snippets
        let vector: [Float]
        let indexedAt: Date
        /// Source-specific fields (thread_id, file_id, chunk, from, date…).
        /// Stringified so the store stays plain Codable.
        var metadata: [String: String] = [:]

        // Explicit decoder so stores written before `metadata` existed still load.
        init(
            id: String, type: String, title: String, content: String,
            vector: [Float], indexedAt: Date, metadata: [String: String] = [:]
        ) {
            self.id = id
            self.type = type
            self.title = title
            self.content = content
            self.vector = vector
            self.indexedAt = indexedAt
            self.metadata = metadata
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            type = try c.decode(String.self, forKey: .type)
            title = try c.decode(String.self, forKey: .title)
            content = try c.decode(String.self, forKey: .content)
            vector = try c.decode([Float].self, forKey: .vector)
            indexedAt = try c.decode(Date.self, forKey: .indexedAt)
            metadata = try c.decodeIfPresent([String: String].self, forKey: .metadata) ?? [:]
        }
    }

    @Published private(set) var documentCount: Int = 0
    /// Set when the last write to disk failed; cleared by the next successful write.
    @Published private(set) var lastPersistError: String?

    private var documents: [String: VectorDocument] = [:]
    private let storageURL: URL
    private var pendingSave: Task<Void, Never>?
    private var couldNotOpenIndex = false

    private init() {
        storageURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("fibo_vectors.json")
        loadFromDisk()
    }

    // MARK: - CRUD

    func upsert(_ doc: VectorDocument) {
        documents[doc.id] = doc
        documentCount = documents.count
        persistAsync()
    }

    func delete(id: String) {
        documents.removeValue(forKey: id)
        documentCount = documents.count
        persistAsync()
    }

    func deleteAll() {
        documents.removeAll()
        documentCount = 0
        persistAsync()
    }

    /// Removes every document whose id starts with `prefix`. Used to clear the
    /// old chunks of a re-indexed document, which would otherwise linger when
    /// the new version has fewer chunks than the old one.
    func deleteAll(withPrefix prefix: String) {
        let doomed = documents.keys.filter { $0.hasPrefix(prefix) }
        guard !doomed.isEmpty else { return }
        for key in doomed { documents.removeValue(forKey: key) }
        documentCount = documents.count
        persistAsync()
    }

    /// Atomically swap every chunk under `prefix` for `newDocs`. Callers embed
    /// the new chunks first, so a failed re-index never leaves a source
    /// missing or half-indexed.
    func replace(prefix: String, with newDocs: [VectorDocument]) {
        for key in documents.keys where key.hasPrefix(prefix) {
            documents.removeValue(forKey: key)
        }
        for doc in newDocs { documents[doc.id] = doc }
        documentCount = documents.count
        persistAsync()
    }

    /// Swap the whole index in one step (used by a full rebuild, which builds
    /// its replacement off to the side so the old index stays usable until then).
    @discardableResult
    func replaceAll(with newDocs: [VectorDocument]) -> Bool {
        lastPersistError = Self.write(newDocs, to: storageURL)
        guard lastPersistError == nil else { return false }
        pendingSave?.cancel()
        pendingSave = nil
        couldNotOpenIndex = false
        documents = Dictionary(newDocs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        documentCount = documents.count
        return true
    }

    /// Snapshot of every stored chunk.
    var allDocuments: [VectorDocument] { Array(documents.values) }

    // MARK: - Search

    struct SearchMatch {
        let id: String
        let type: String
        let title: String
        let content: String
        let score: Float
        let metadata: [String: String]
    }

    func search(queryVector: [Float], topK: Int, typeFilter: String? = nil) -> [SearchMatch] {
        let candidates =
            typeFilter.map { t in documents.values.filter { $0.type == t } }
            ?? Array(documents.values)

        return
            candidates
            .map { doc in
                SearchMatch(
                    id: doc.id,
                    type: doc.type,
                    title: doc.title,
                    content: doc.content,
                    score: cosineSimilarity(queryVector, doc.vector),
                    metadata: doc.metadata
                )
            }
            .filter { $0.score >= Configuration.RAG.minRelevanceScore }
            .sorted { $0.score > $1.score }
            .prefix(topK)
            .map { $0 }
    }

    // MARK: - Persistence

    func retryOpeningIndex() {
        if couldNotOpenIndex && documents.isEmpty { loadFromDisk() }
    }

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let bytes = try Data(contentsOf: storageURL)
            let legacy = bytes.first == UInt8(ascii: "[")
            let data = try legacy ? bytes : DataProtection.open(bytes)
            let docs = try JSONDecoder().decode([VectorDocument].self, from: data)
            documents = Dictionary(docs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            documentCount = documents.count
            couldNotOpenIndex = false
            lastPersistError = legacy ? Self.write(docs, to: storageURL) : nil
        } catch {
            couldNotOpenIndex = true
            lastPersistError =
                "The search index could not be opened. Unlock your device or rebuild it from saved sources."
        }

    }

    /// Coalesces bursts of upserts into a single write.
    ///
    /// Indexing a Drive document or an email sync fires one upsert per chunk;
    /// writing the whole store each time is O(n²) in bytes. Worse, unordered
    /// concurrent writes let an older snapshot land after a newer one and
    /// silently drop documents. Cancelling the pending task keeps writes
    /// serialized and always persists the latest state.
    private func persistAsync() {
        guard !couldNotOpenIndex else { return }
        pendingSave?.cancel()
        let docs = Array(documents.values)
        let url = storageURL
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            let error = Self.write(docs, to: url)
            self?.lastPersistError = error
            self?.pendingSave = nil
        }
    }

    /// Write the store immediately, bypassing the debounce. Call before the app
    /// backgrounds so an in-flight coalesce window can't lose the last change.
    func flush() async {
        guard !couldNotOpenIndex else { return }
        pendingSave?.cancel()
        pendingSave = nil
        lastPersistError = Self.write(Array(documents.values), to: storageURL)
    }

    /// Returns a user-readable error instead of silently dropping it, so the
    /// UI can say the index wasn't saved. The write is atomic: a failure
    /// leaves the previous file intact.
    private static func write(_ docs: [VectorDocument], to url: URL) -> String? {
        do {
            let data = try JSONEncoder().encode(docs)
            try DataProtection.write(DataProtection.seal(data), to: url)
            return nil
        } catch {
            return "The search index couldn't be saved: \(error.localizedDescription)"
        }
    }

    // MARK: - Cosine Similarity (Accelerate)

    private func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        // Never compare across dimensions. Truncating to the shorter vector
        // yields plausible-looking but meaningless scores if the store ever
        // mixes embeddings from different models (e.g. 512-dim NLEmbedding
        // alongside the backend's 384-dim all-MiniLM-L6-v2).
        guard a.count == b.count else { return 0 }
        let n = vDSP_Length(a.count)
        guard n > 0 else { return 0 }
        var dot: Float = 0
        var sumSqA: Float = 0
        var sumSqB: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, n)
        vDSP_svesq(a, 1, &sumSqA, n)
        vDSP_svesq(b, 1, &sumSqB, n)
        let denom = sqrt(sumSqA) * sqrt(sumSqB)
        guard denom > 1e-8 else { return 0 }
        return dot / denom
    }
}
