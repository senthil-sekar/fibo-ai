import CryptoKit
import Foundation
import SwiftUI

struct InstalledModelManifest: Codable {
    let revision: String
    var sizes: [String: Int64]
    var hashes: [String: String]
    var complete: Bool
}

enum ModelFiles {
    static func validate(at directory: URL) -> Bool {
        let fm = FileManager.default
        guard let config = try? Data(contentsOf: directory.appendingPathComponent("config.json")),
            (try? JSONSerialization.jsonObject(with: config)) is [String: Any],
            let tokenizer = try? directory.appendingPathComponent("tokenizer.json").resourceValues(
                forKeys: [.fileSizeKey]).fileSize,
            tokenizer > 0,
            let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
            files.contains(where: { $0.pathExtension == "safetensors" })
        else { return false }
        if let data = try? Data(contentsOf: directory.appendingPathComponent(".fibo-manifest.json")) {
            guard let manifest = try? JSONDecoder().decode(InstalledModelManifest.self, from: data),
                manifest.complete,
                !manifest.revision.isEmpty
            else { return false }
            for (path, expected) in manifest.sizes {
                guard AssistantRules.safeRelativePath(path), expected > 0,
                    let size = try? directory.appendingPathComponent(path).resourceValues(forKeys: [
                        .fileSizeKey
                    ]).fileSize,
                    Int64(size) == expected
                else { return false }
            }
        }
        // Validate shard inventory for legacy downloads too.
        if let index = try? Data(
            contentsOf: directory.appendingPathComponent("model.safetensors.index.json")),
            let json = try? JSONSerialization.jsonObject(with: index) as? [String: Any],
            let map = json["weight_map"] as? [String: String]
        {
            for shard in Set(map.values) {
                guard AssistantRules.safeRelativePath(shard),
                    fm.fileExists(atPath: directory.appendingPathComponent(shard).path)
                else { return false }
            }
        }
        return files.filter { $0.pathExtension == "safetensors" }.allSatisfy {
            ((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 8
        }
    }
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class ModelReadiness: ObservableObject {
    static let shared = ModelReadiness()
    @Published private(set) var checking = false
    @Published private(set) var checkedPath: String?
    @Published private(set) var status =
        "Select a model and run a readiness check on a physical device."
    func check(path: String) async {
        guard !checking else { return }
        checking = true
        checkedPath = nil
        defer { checking = false }
        guard ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            status = "Required model files are missing or incomplete. Resume the download."
            return
        }
        #if targetEnvironment(simulator)
            status =
                "Model generation requires a supported physical device. Files can be checked here; run the generation test on your phone."
        #else
            do {
                let start = Date()
                let reply = try await LocalLLMProvider(modelPath: path).complete(
                    systemPrompt: "Reply with one word only.", userMessage: "Say ready.", history: [])
                guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw LLMError.emptyResponse
                }
                checkedPath = path
                status =
                    "Generation verified on this device (\(Int(Date().timeIntervalSince(start))) seconds)."
            } catch { status = "Generation check failed: \(error.localizedDescription)" }
        #endif
    }
}
