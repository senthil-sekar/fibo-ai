//
//  ModelCatalog.swift
//  Fibo
//
//  Curated list of MLX 4-bit models for iPhone 16 Plus (A18, 8 GB RAM)
//  and a download manager that streams them from HuggingFace.
//

import Foundation
import SwiftUI

// MARK: - Catalog Model

struct CatalogModel: Identifiable, Sendable {
    let id: String  // HuggingFace repo ID, e.g. "mlx-community/Llama-3.2-3B-Instruct-4bit"
    let displayName: String
    let family: String
    let parameters: String  // "1B", "3.8B", "7B"
    let approxSizeGB: Double  // approximate download size
    let description: String
    let tier: Tier
    let isRecommended: Bool

    enum Tier: String, CaseIterable, Sendable {
        case fast = "Fast"
        case balanced = "Balanced"
        case quality = "Quality"

        var tintColor: Color {
            switch self {
            case .fast: return .green
            case .balanced: return .blue
            case .quality: return .purple
            }
        }
        var systemImage: String {
            switch self {
            case .fast: return "hare.fill"
            case .balanced: return "dial.medium.fill"
            case .quality: return "star.fill"
            }
        }
    }

    var folderName: String {
        id.components(separatedBy: "/").last ?? id
    }

    var sizeString: String {
        approxSizeGB >= 1
            ? String(format: "%.1f GB", approxSizeGB)
            : String(format: "%.0f MB", approxSizeGB * 1000)
    }

    var hfAPIURL: URL {
        URL(string: "https://huggingface.co/api/models/\(id)?blobs=true")!
    }

    func resolveURL(for filename: String) -> URL {
        URL(string: "https://huggingface.co/\(id)/resolve/main/\(filename)")!
    }

    var localDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    var isInstalled: Bool {
        ModelFiles.validate(at: localDirectory)
    }
}

// MARK: - Catalog
// All models are 4-bit quantized MLX format from mlx-community on HuggingFace.
// Tested size range fits comfortably within iPhone 16 Plus 8 GB unified memory.

enum ModelCatalog {
    static let models: [CatalogModel] = [
        CatalogModel(
            id: "mlx-community/Llama-3.2-1B-Instruct-4bit",
            displayName: "Llama 3.2 1B",
            family: "Llama",
            parameters: "1B",
            approxSizeGB: 0.7,
            description: "Fastest option. Great for quick Q&A, tagging, and simple summaries.",
            tier: .fast,
            isRecommended: false
        ),
        CatalogModel(
            id: "mlx-community/gemma-3-1b-it-4bit",
            displayName: "Gemma 3 1B",
            family: "Gemma",
            parameters: "1B",
            approxSizeGB: 0.8,
            description: "Google's compact 1B instruction model. Fast with good quality.",
            tier: .fast,
            isRecommended: false
        ),
        CatalogModel(
            id: "mlx-community/Qwen3-1.7B-4bit",
            displayName: "Qwen 3 1.7B",
            family: "Qwen",
            parameters: "1.7B",
            approxSizeGB: 1.0,
            description: "Compact Qwen 3 model. Strong instruction following and JSON accuracy on iPhone.",
            tier: .fast,
            isRecommended: false
        ),
        CatalogModel(
            id: "mlx-community/Llama-3.2-3B-Instruct-4bit",
            displayName: "Llama 3.2 3B",
            family: "Llama",
            parameters: "3B",
            approxSizeGB: 1.8,
            description: "Best speed-quality balance. Ideal for journal reflection and RAG queries.",
            tier: .balanced,
            isRecommended: false
        ),
        CatalogModel(
            id: "mlx-community/Phi-4-mini-instruct-4bit",
            displayName: "Phi 4 Mini",
            family: "Phi",
            parameters: "3.8B",
            approxSizeGB: 2.2,
            description: "Microsoft's newer 3.8B reasoning model with strong structured output.",
            tier: .balanced,
            isRecommended: false
        ),
        CatalogModel(
            id: "mlx-community/Qwen3-4B-4bit",
            displayName: "Qwen 3 4B",
            family: "Qwen",
            parameters: "4B",
            approxSizeGB: 2.3,
            description: "Recommended default: Alibaba's Qwen 3 4B model with strong tool calling, JSON accuracy, and reasoning on iPhone.",
            tier: .balanced,
            isRecommended: true
        ),
        CatalogModel(
            id: "mlx-community/Qwen2.5-3B-Instruct-4bit",
            displayName: "Qwen 2.5 3B",
            family: "Qwen",
            parameters: "3B",
            approxSizeGB: 1.9,
            description: "Alibaba's multilingual 3B model. Strong structured reasoning.",
            tier: .balanced,
            isRecommended: false
        ),
        CatalogModel(
            id: "mlx-community/gemma-3-4b-it-4bit",
            displayName: "Gemma 3 4B",
            family: "Gemma",
            parameters: "4B",
            approxSizeGB: 2.5,
            description: "Google's capable 4B model. High quality outputs across diverse topics.",
            tier: .balanced,
            isRecommended: false
        ),
        CatalogModel(
            id: "mlx-community/Mistral-7B-Instruct-v0.3-4bit",
            displayName: "Mistral 7B",
            family: "Mistral",
            parameters: "7B",
            approxSizeGB: 4.1,
            description: "Highest quality on-device option. Needs ~5 GB free RAM.",
            tier: .quality,
            isRecommended: false
        ),
    ]
}

// MARK: - Download Manager

// File-scope so the nonisolated download code can reach them without hopping
// to the main actor (static members of a @MainActor type are actor-isolated).

private let keepExtensions: Set<String> = ["json", "safetensors", "model", "tiktoken"]

private struct HFSibling: Decodable {
    let rfilename: String
    let size: Int64?
    let lfs: HFLFS?
}

private struct HFLFS: Decodable { let sha256: String? }

private struct HFModelInfo: Decodable {
    let sha: String
    let siblings: [HFSibling]
}

/// Streams a file download via a session-level `URLSessionDownloadDelegate` so
/// redirected HuggingFace LFS transfers report live byte progress.
private final class DownloadSessionRunner: NSObject, URLSessionDownloadDelegate,
    @unchecked Sendable
{
    private let onWrite: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var lastReportTime: TimeInterval = 0
    private var lastReportedBytes: Int64 = -1
    private var movedTempURL: URL?
    private var moveError: Error?
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?

    init(onWrite: @escaping @Sendable (Int64, Int64) -> Void) {
        self.onWrite = onWrite
    }

    func download(from url: URL) async throws -> (URL, URLResponse) {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.continuation = continuation
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = Date.timeIntervalSinceReferenceDate
        let shouldReport: Bool = lock.withLock {
            let elapsed = now - lastReportTime
            let delta = totalBytesWritten - lastReportedBytes
            let finished = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
            guard elapsed >= 0.15 || delta >= 512 * 1024 || finished else { return false }
            lastReportTime = now
            lastReportedBytes = totalBytesWritten
            return true
        }
        if shouldReport {
            onWrite(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("fibo-dl-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: staged)
            lock.withLock { movedTempURL = staged }
        } catch {
            lock.withLock { moveError = error }
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        defer { session.finishTasksAndInvalidate() }
        let (cont, staged, capturedMoveError): (
            CheckedContinuation<(URL, URLResponse), Error>?, URL?, Error?
        ) = lock.withLock {
            let c = continuation
            continuation = nil
            return (c, movedTempURL, moveError)
        }
        guard let cont else {
            if let staged { try? FileManager.default.removeItem(at: staged) }
            return
        }
        if let error {
            if let staged { try? FileManager.default.removeItem(at: staged) }
            cont.resume(throwing: error)
        } else if let capturedMoveError {
            cont.resume(throwing: capturedMoveError)
        } else if let staged, let response = task.response {
            cont.resume(returning: (staged, response))
        } else {
            cont.resume(throwing: URLError(.cannotOpenFile))
        }
    }
}

@MainActor
final class ModelDownloadManager: ObservableObject {
    static let shared = ModelDownloadManager()

    struct DownloadProgress: Sendable {
        var fileIndex: Int = 0
        var totalFiles: Int = 0
        var bytesDownloaded: Int64 = 0
        var totalBytes: Int64 = 0
        var currentFileName: String = ""

        var fraction: Double {
            guard totalBytes > 0 else {
                guard totalFiles > 0 else { return 0 }
                return Double(fileIndex) / Double(totalFiles)
            }
            return min(Double(bytesDownloaded) / Double(totalBytes), 1.0)
        }

        var statusText: String {
            guard totalBytes > 0 else { return "File \(fileIndex) of \(totalFiles)…" }
            let dl = ByteCountFormatter.string(fromByteCount: bytesDownloaded, countStyle: .file)
            let tot = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            return "\(dl) / \(tot)"
        }
    }

    @Published var activeDownloads: [String: DownloadProgress] = [:]
    @Published var downloadErrors: [String: String] = [:]

    /// Live download tasks, kept so cancellation actually cancels.
    private var tasks: [String: Task<Void, Never>] = [:]
    private var requestIDs: [String: UUID] = [:]

    private init() {}

    // MARK: - Public

    func startDownload(for model: CatalogModel) {
        guard tasks[model.id] == nil else { return }
        activeDownloads[model.id] = DownloadProgress()
        downloadErrors.removeValue(forKey: model.id)

        let modelID = model.id
        let requestID = UUID()
        requestIDs[modelID] = requestID
        tasks[modelID] = Task.detached(priority: .utility) { [self] in
            do {
                try await downloadModel(model) { progress in
                    await self.applyProgress(id: modelID, requestID: requestID, progress: progress)
                }
                await self.finalize(id: modelID, requestID: requestID, error: nil)
            } catch is CancellationError {
                await self.finalize(id: modelID, requestID: requestID, error: nil)
            } catch {
                await self.finalize(id: modelID, requestID: requestID, error: error)
            }
        }
    }

    func cancelDownload(for model: CatalogModel) {
        tasks[model.id]?.cancel()
        // Keep the handle until cancellation finishes; a retry must not race a writer.
        activeDownloads.removeValue(forKey: model.id)
    }

    func uninstall(_ model: CatalogModel) throws {
        cancelDownload(for: model)
        try FileManager.default.removeItem(at: model.localDirectory)
    }

    // MARK: - Private

    private func applyProgress(id: String, requestID: UUID, progress: DownloadProgress) {
        guard requestIDs[id] == requestID else { return }
        guard activeDownloads[id] != nil else { return }  // cancelled while in flight
        activeDownloads[id] = progress
    }

    private func finalize(id: String, requestID: UUID, error: Error?) {
        guard requestIDs[id] == requestID else { return }
        activeDownloads.removeValue(forKey: id)
        tasks.removeValue(forKey: id)
        requestIDs.removeValue(forKey: id)
        if let error { downloadErrors[id] = error.localizedDescription }
    }
}

// MARK: - Download implementation (nonisolated — never touches the main actor)

/// Downloads every weight/config file for `model` into its Documents folder.
/// Resumable: files already present at their expected size are skipped.
private func downloadModel(
    _ model: CatalogModel,
    onProgress: @escaping @Sendable (ModelDownloadManager.DownloadProgress) async -> Void
) async throws {
    // 1. File list (blobs=true gives per-file sizes)
    let manifestURL = model.localDirectory.appendingPathComponent(".fibo-manifest.json")
    let previous = (try? Data(contentsOf: manifestURL)).flatMap {
        try? JSONDecoder().decode(InstalledModelManifest.self, from: $0)
    }
    let listURL =
        previous.map {
            URL(
                string: "https://huggingface.co/api/models/\(model.id)/revision/\($0.revision)?blobs=true")!
        } ?? model.hfAPIURL
    let (listData, listResponse) = try await URLSession.shared.data(from: listURL)
    guard let http = listResponse as? HTTPURLResponse, http.statusCode == 200 else {
        throw URLError(.badServerResponse)
    }
    let info = try JSONDecoder().decode(HFModelInfo.self, from: listData)

    let files = info.siblings.filter { s in
        let ext = URL(fileURLWithPath: s.rfilename).pathExtension.lowercased()
        return AssistantRules.safeRelativePath(s.rfilename) && keepExtensions.contains(ext)
            && !s.rfilename.lowercased().contains("readme")
    }
    guard !files.isEmpty, files.contains(where: { $0.rfilename == "config.json" }),
        files.contains(where: { $0.rfilename == "tokenizer.json" }),
        info.sha.range(of: "^[0-9a-f]{40,64}$", options: .regularExpression) != nil
    else { throw URLError(.cannotParseResponse) }

    let totalBytes = files.compactMap(\.size).reduce(0, +)
    let fileCount = files.count

    let fm = FileManager.default
    try fm.createDirectory(at: model.localDirectory, withIntermediateDirectories: true)

    var manifest = InstalledModelManifest(
        revision: info.sha, sizes: [:], hashes: [:], complete: false)
    try DataProtection.write(try JSONEncoder().encode(manifest), to: manifestURL)
    await onProgress(.init(totalFiles: fileCount, totalBytes: totalBytes))

    // Bytes from files already finished. Only mutated between files, never
    // from inside the progress closure.
    var completedBytes: Int64 = 0

    for (index, sibling) in files.enumerated() {
        try Task.checkCancellation()

        let fileIndex = index + 1
        let fileName = URL(fileURLWithPath: sibling.rfilename).lastPathComponent
        let base = completedBytes

        await onProgress(
            .init(
                fileIndex: fileIndex, totalFiles: fileCount,
                bytesDownloaded: base, totalBytes: totalBytes, currentFileName: fileName
            ))

        // Preserve any subdirectory structure inside the model folder
        let dst = model.localDirectory.appendingPathComponent(sibling.rfilename)
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Resume: only skip a file whose size matches what the Hub reports.
        // A truncated file from an interrupted run must be re-fetched, or the
        // model loads as corrupt much later with a confusing error.
        if let onDisk = (try? dst.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) {
            if let expected = sibling.size, onDisk == expected, previous?.revision == info.sha,
                previous?.hashes[sibling.rfilename] == (try ModelFiles.sha256(of: dst))
            {
                manifest.sizes[sibling.rfilename] = onDisk
                manifest.hashes[sibling.rfilename] = previous?.hashes[sibling.rfilename]
                completedBytes += onDisk
                await onProgress(
                    .init(
                        fileIndex: fileIndex, totalFiles: fileCount,
                        bytesDownloaded: completedBytes, totalBytes: totalBytes,
                        currentFileName: fileName
                    ))
                continue
            }
            try? fm.removeItem(at: dst)  // truncated or unknown size — refetch
        }

        let runner = DownloadSessionRunner { written, expected in
            let knownFileTotal = sibling.size ?? (expected > 0 ? expected : 0)
            let updatedTotal = max(totalBytes, base + max(written, knownFileTotal))
            Task {
                await onProgress(
                    .init(
                        fileIndex: fileIndex, totalFiles: fileCount,
                        bytesDownloaded: base + written, totalBytes: updatedTotal,
                        currentFileName: fileName
                    ))
            }
        }

        let (tempURL, response) = try await runner.download(
            from: URL(
                string: "https://huggingface.co/\(model.id)/resolve/\(info.sha)/\(sibling.rfilename)")!
        )
        try Task.checkCancellation()

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? fm.removeItem(at: tempURL)
            throw URLError(.badServerResponse)
        }

        try? fm.removeItem(at: dst)
        try fm.moveItem(at: tempURL, to: dst)

        let written =
            (try? dst.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            ?? sibling.size ?? 0
        guard written > 0, sibling.size == nil || sibling.size == written else {
            throw URLError(.cannotDecodeContentData)
        }
        let hash = try ModelFiles.sha256(of: dst)
        if let expected = sibling.lfs?.sha256, hash != expected {
            throw URLError(.cannotDecodeContentData)
        }
        manifest.sizes[sibling.rfilename] = written
        manifest.hashes[sibling.rfilename] = hash
        try DataProtection.write(try JSONEncoder().encode(manifest), to: manifestURL)
        completedBytes += written
    }
    manifest.complete = true
    try DataProtection.write(try JSONEncoder().encode(manifest), to: manifestURL)
    guard ModelFiles.validate(at: model.localDirectory) else { throw LLMError.modelFilesMissing }
}
