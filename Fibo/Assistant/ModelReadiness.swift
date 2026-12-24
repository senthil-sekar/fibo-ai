import CryptoKit
import Foundation
import SwiftUI

struct InstalledModelManifest: Codable {
  let revision: String
  var sizes: [String: Int64]
  var hashes: [String: String]
  var complete: Bool
}

enum ModelFileAssessment: Equatable {
  case available, notSelected
  case missing(String)
  case incomplete(String)
  case unavailable(String)
  var message: String {
    switch self {
    case .available: return "Model available on this device."
    case .notSelected: return "Choose a downloaded model in Browse Models."
    case .missing(let file): return "The selected model is missing \(file). Check Browse Models."
    case .incomplete(let detail):
      return "Model files need attention: \(detail). Resume or check the model in Browse Models."
    case .unavailable(let file):
      return "Fibo couldn’t read \(file). Retry the model check with Fibo open and the device unlocked."
    }
  }
}

/// One assessment per selection, not repeated filesystem probes during rendering.
/// A resident model remains usable until its explicit unload event, even if its
/// files become temporarily inaccessible. A cold start must validate the files.
struct LocalModelAvailability {
  private var assessedPath: String?
  private var cached: ModelFileAssessment = .notSelected
  private var residentPath: String?

  var isResident: Bool { residentPath != nil }

  mutating func assessment(
    path: String, refresh: Bool = false,
    validate: (URL) -> ModelFileAssessment = ModelFiles.assessment
  ) -> ModelFileAssessment {
    guard !path.isEmpty else {
      assessedPath = ""
      cached = .notSelected
      return cached
    }
    if residentPath == path { return .available }
    if !refresh && assessedPath == path { return cached }
    assessedPath = path
    cached = validate(URL(fileURLWithPath: path))
    return cached
  }
  mutating func didLoad(path: String) {
    residentPath = path
    assessedPath = path
    cached = .available
  }
  mutating func didUnload() {
    residentPath = nil
    assessedPath = nil
  }
}

enum ModelFiles {
  static func selectedPath(_ storedPath: String, documents: URL, catalogFolders: Set<String>)
    -> String
  {
    guard !storedPath.isEmpty else { return "" }
    let folder = URL(fileURLWithPath: storedPath).lastPathComponent
    // Sandboxed container roots can change after reinstalling. Keep the same
    // selected catalog model, resolved within this installation's Documents.
    return catalogFolders.contains(folder)
      ? documents.appendingPathComponent(folder, isDirectory: true).path : storedPath
  }
  static func validate(at directory: URL) -> Bool { assessment(at: directory) == .available }

  static func assessment(at directory: URL) -> ModelFileAssessment {
    let fm = FileManager.default
    var reading = "model folder"
    do {
      reading = "config.json"
      let config = try Data(contentsOf: directory.appendingPathComponent(reading))
      guard (try? JSONSerialization.jsonObject(with: config)) is [String: Any] else {
        return .incomplete("config.json is invalid")
      }
      reading = "tokenizer.json"
      guard
        try directory.appendingPathComponent(reading).resourceValues(forKeys: [.fileSizeKey])
          .fileSize ?? 0 > 0
      else {
        return .incomplete("tokenizer.json is empty")
      }
      reading = "model folder"
      let files = try fm.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.fileSizeKey])
      let weights = files.filter { $0.pathExtension == "safetensors" }
      guard !weights.isEmpty else { return .incomplete("model weights are missing") }
      if files.contains(where: { $0.lastPathComponent == ".fibo-manifest.json" }) {
        reading = ".fibo-manifest.json"
        let data = try Data(contentsOf: directory.appendingPathComponent(reading))
        guard let manifest = try? JSONDecoder().decode(InstalledModelManifest.self, from: data),
          manifest.complete, !manifest.revision.isEmpty
        else { return .incomplete("the model download is incomplete") }
        for (path, expected) in manifest.sizes {
          guard AssistantRules.safeRelativePath(path), expected > 0 else {
            return .incomplete("the download inventory is invalid")
          }
          reading = path
          let size =
            try directory.appendingPathComponent(path).resourceValues(forKeys: [.fileSizeKey])
            .fileSize ?? 0
          guard Int64(size) == expected else {
            return .incomplete("a model file has the wrong size: \(path)")
          }
        }
      }
      if files.contains(where: { $0.lastPathComponent == "model.safetensors.index.json" }) {
        reading = "model.safetensors.index.json"
        let data = try Data(contentsOf: directory.appendingPathComponent(reading))
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let map = json["weight_map"] as? [String: String], !map.isEmpty
        else { return .incomplete("the weight index is invalid") }
        for shard in Set(map.values) {
          guard AssistantRules.safeRelativePath(shard) else {
            return .incomplete("the weight index is invalid")
          }
          reading = shard
          guard
            try directory.appendingPathComponent(shard).resourceValues(forKeys: [.fileSizeKey])
              .fileSize ?? 0 > 8
          else {
            return .incomplete("a weight shard is empty")
          }
        }
      }
      for file in weights {
        reading = file.lastPathComponent
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > 8 else {
          return .incomplete("a model weight file is empty")
        }
      }
      return .available
    } catch {
      let error = error as NSError
      if (error.domain == NSCocoaErrorDomain
        && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code))
        || (error.domain == NSPOSIXErrorDomain && error.code == 2)
      {
        return .missing(reading)
      }
      return .unavailable(reading)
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
  private static let verifiedPathKey = "verifiedModelPath"
  @Published private(set) var checking = false
  @Published private(set) var checkedPath: String?
  @Published private(set) var status =
    "Select a model and run a readiness check on this device."

  init() {
    let saved = UserDefaults.standard.string(forKey: Self.verifiedPathKey)
    if let saved, !saved.isEmpty {
      checkedPath = saved
    }
  }

  func markVerified(path: String) {
    checkedPath = path
    UserDefaults.standard.set(path, forKey: Self.verifiedPathKey)
  }

  func clearVerification(for path: String? = nil) {
    if let path, checkedPath != path { return }
    checkedPath = nil
    UserDefaults.standard.removeObject(forKey: Self.verifiedPathKey)
  }

  func check(path: String) async {
    guard !checking else { return }
    checking = true
    clearVerification()
    defer { checking = false }
    guard !path.isEmpty else {
      status = ModelFileAssessment.notSelected.message
      return
    }
    #if targetEnvironment(simulator)
      let assessment = ModelFiles.assessment(at: URL(fileURLWithPath: path))
      guard assessment == .available else {
        status = assessment.message
        return
      }
      status =
        "Model generation requires a supported iPhone or an Apple silicon Mac build. Files can be checked in Simulator; run generation on your device or Mac."
    #else
      do {
        let start = Date()
        let reply = try await LocalLLMProvider(modelPath: path).complete(
          systemPrompt: "Reply with one word only.", userMessage: "Say ready.", history: [])
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          throw LLMError.emptyResponse
        }
        markVerified(path: path)
        status =
          "Generation verified on this device (\(Int(Date().timeIntervalSince(start))) seconds)."
      } catch {
        if let failure = error as? LLMError, case .modelFilesMissing = failure {
          status = ModelFiles.assessment(at: URL(fileURLWithPath: path)).message
        } else {
          status = "Generation check failed: \(error.localizedDescription)"
        }
      }
    #endif
  }
}
