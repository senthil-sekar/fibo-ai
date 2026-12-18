//
//  LLMProvider.swift
//  Fibo
//
//  On-device LLM provider abstraction. Fibo runs inference strictly on this device.
//

import Foundation

// MARK: - Provider Protocol

protocol LLMProvider: Sendable {
    func complete(
        systemPrompt: String,
        userMessage: String,
        history: [[String: String]]
    ) async throws -> String

    func streamComplete(
        systemPrompt: String,
        userMessage: String,
        history: [[String: String]]
    ) -> AsyncThrowingStream<String, Error>

    func streamComplete(
        systemPrompt: String,
        userMessage: String,
        history: [[String: String]],
        temperature: Double?
    ) -> AsyncThrowingStream<String, Error>
}

extension LLMProvider {
    func streamComplete(
        systemPrompt: String,
        userMessage: String,
        history: [[String: String]],
        temperature: Double?
    ) -> AsyncThrowingStream<String, Error> {
        streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history)
    }
}

// MARK: - Local LLM Provider  (MLX Swift — on-device inference)
//
// To activate on-device inference (one-time Xcode step), add TWO package
// dependencies — File → Add Package Dependencies… for each:
//
//   1. https://github.com/ml-explore/mlx-swift-lm        (Up to Next Major, from 3.31.3)
//      → add the "MLXLLM", "MLXLMCommon", and "MLXHuggingFace" library products.
//
//   2. https://github.com/huggingface/swift-transformers  (Up to Next Major, from 1.3.4)
//      → add the "Tokenizers" library product.
//
// The second package is easy to miss: mlx-swift-lm's tokenizer loader
// (#huggingFaceTokenizerLoader(), from MLXHuggingFace) expands to code that
// calls Tokenizers.AutoTokenizer directly, so swift-transformers has to be
// linked too even though nothing here imports it explicitly by name in the
// package graph — mlx-swift-lm does not declare it as a dependency.
//
// Once both are added, the #if canImport(MLXLMCommon) block below activates
// automatically — nothing else to change.
//
// Requires Xcode 26+ (mlx-swift-lm is swift-tools-version 6.2) and iOS 17+.
// Inference runs on the GPU via Metal, so an A17 Pro or newer device is
// recommended; older devices will run but slowly.
//
// ⚠️ MLX cannot run in the iOS Simulator at all — it needs a Metal MTLGPUFamily
// the Simulator doesn't provide. Trying anyway fails with:
//   "Dispatch Threads with Non-Uniform Threadgroup Size is not supported on this device"
// Test on a physical device, or add the "Mac (Designed for iPad)" destination
// and run on Apple Silicon. (github.com/ml-explore/mlx-swift — running-on-ios.md)
//
// Larger catalog models (Gemma 3 4B, Mistral 7B) may need the Increased Memory
// Limit entitlement to avoid iOS jetsam-killing the app while loading weights:
// target → Signing & Capabilities → + Capability → "Increased Memory Limit".
//
// Models are downloaded in-app via Settings → On-Device Model → Browse Models.

#if canImport(MLXLMCommon)
    #if canImport(MLX)
        import MLX
    #endif
    import MLXLLM
    import MLXLMCommon
    import MLXHuggingFace
    import Tokenizers

    /// Keeps one model resident between messages — weights are multi-gigabyte,
    /// so reloading per request would make chat unusable.
    actor MLXModelCache {
        static let shared = MLXModelCache()

        private var loadedPath: String?
        private var loaded: ModelContainer?

        func containsModel(at path: String) -> Bool { loaded != nil && loadedPath == path }

        func container(forModelAt path: String) async throws -> ModelContainer {
            if let loaded, loadedPath == path { return loaded }
            #if canImport(MLX)
                // Bound Metal buffer cache so back-to-back replies don't trigger iOS jetsam kills.
                MLX.Memory.cacheLimit = 20 * 1024 * 1024
            #endif
            // Evict any prior weights before loading new ones so two models don't coexist in RAM.
            loaded = nil
            loadedPath = nil
            #if canImport(MLX)
                MLX.Memory.clearCache()
            #endif
            DiagnosticsService.shared.recordBreadcrumb("model-loading", modelPath: path)
            let fresh = try await loadModelContainer(
                from: URL(fileURLWithPath: path),
                using: #huggingFaceTokenizerLoader()
            )
            loaded = fresh
            loadedPath = path
            DiagnosticsService.shared.recordBreadcrumb("model-loaded", modelPath: path)
            await RAGService.shared.didLoadLocalModel(at: path)
            return fresh
        }

        /// Free the weights, e.g. when the user switches or deletes a model.
        func evict() {
            loaded = nil
            loadedPath = nil
            #if canImport(MLX)
                MLX.Memory.clearCache()
            #endif
        }
    }
#endif

/// Always-available entry point for controlling on-device model residency,
/// so callers don't need their own `#if canImport` guards.
actor LocalGenerationGate {
    static let shared = LocalGenerationGate()
    private var busy = false

    func begin() throws {
        guard !busy else { throw LLMError.generationBusy }
        busy = true
    }

    func end() { busy = false }

    var isBusy: Bool { busy }

    func run(_ generate: @Sendable () async throws -> Void) async throws {
        // Wait briefly if a cancelling follow-up or prior generation is unwinding.
        for _ in 0..<25 where busy {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(100))
        }
        try begin()
        defer {
            #if canImport(MLXLMCommon) && canImport(MLX)
                MLX.Memory.clearCache()
            #endif
            end()
        }
        try await generate()
    }
}

enum LocalModelRuntime {
    /// Releases resident model weights (gigabytes of RAM). Call when the user
    /// switches to a different model or deletes the loaded one.
    static func unloadModel() async {
        #if canImport(MLXLMCommon)
            await MLXModelCache.shared.evict()
        #endif
        await RAGService.shared.didUnloadLocalModel()
    }

    static func handleMemoryWarning() async {
        DiagnosticsService.shared.recordBreadcrumb("memory-warning")
        #if canImport(MLXLMCommon) && canImport(MLX)
            MLX.Memory.clearCache()
        #endif
        if await !LocalGenerationGate.shared.isBusy {
            await unloadModel()
        }
    }
}

struct LocalLLMProvider: LLMProvider {
    let modelPath: String

    func complete(systemPrompt: String, userMessage: String, history: [[String: String]]) async throws -> String {
        try await complete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, maxOutputTokens: nil, temperature: nil)
    }

    func complete(systemPrompt: String, userMessage: String, history: [[String: String]], maxOutputTokens: Int?, temperature: Double? = nil) async throws -> String {
        var result = ""
        for try await chunk in streamComplete(
            systemPrompt: systemPrompt, userMessage: userMessage, history: history, maxOutputTokens: maxOutputTokens, temperature: temperature
        ) {
            result += chunk
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LLMError.emptyResponse }
        return trimmed
    }

    func streamComplete(
        systemPrompt: String, userMessage: String, history: [[String: String]]
    ) -> AsyncThrowingStream<String, Error> {
        streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, maxOutputTokens: nil, temperature: nil)
    }

    func streamComplete(
        systemPrompt: String, userMessage: String, history: [[String: String]], temperature: Double?
    ) -> AsyncThrowingStream<String, Error> {
        streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, maxOutputTokens: nil, temperature: temperature)
    }

    private func streamComplete(
        systemPrompt: String, userMessage: String, history: [[String: String]], maxOutputTokens: Int?, temperature: Double? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                guard !modelPath.isEmpty else {
                    continuation.finish(throwing: LLMError.noModelSelected)
                    return
                }
                let dir = URL(fileURLWithPath: modelPath)
                #if canImport(MLXLMCommon)
                    let resident = await MLXModelCache.shared.containsModel(at: modelPath)
                #else
                    let resident = false
                #endif
                guard resident || ModelFiles.validate(at: dir) else {
                    await RAGService.shared.refreshReadiness()
                    continuation.finish(throwing: LLMError.modelFilesMissing)
                    return
                }

                #if canImport(MLXLMCommon)
                    do {
                        try await LocalGenerationGate.shared.run {
                            try Task.checkCancellation()
                            DiagnosticsService.shared.recordBreadcrumb("generating-start", modelPath: modelPath)
                            defer {
                                DiagnosticsService.shared.recordBreadcrumb("generating-end", modelPath: modelPath)
                            }
                            let container = try await MLXModelCache.shared.container(forModelAt: modelPath)

                            let inference = Configuration.LLM.inference
                            let boundedHistory = inference.trimHistory(
                                history, systemPrompt: systemPrompt, userMessage: userMessage)
                            let prior: [Chat.Message] = boundedHistory.compactMap { entry in
                                guard let role = entry["role"],
                                    let content = entry["content"], !content.isEmpty
                                else { return nil }
                                switch role {
                                case "assistant": return .assistant(content)
                                case "system": return .system(content)
                                default: return .user(content)
                                }
                            }

                            let session = ChatSession(
                                container, instructions: systemPrompt, history: prior,
                                generateParameters: GenerateParameters(
                                    maxTokens: min(maxOutputTokens ?? inference.maxOutputTokens, inference.maxOutputTokens),
                                    maxKVSize: inference.tokenWindow,
                                    temperature: Float(temperature ?? inference.temperature),
                                    topP: Float(inference.topP),
                                    topK: inference.topK))
                            for try await chunk in session.streamResponse(to: userMessage) {
                                continuation.yield(chunk)
                            }
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                #else
                    continuation.finish(throwing: LLMError.mlxPackageNotInstalled)
                #endif
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - LLM Errors

enum LLMError: LocalizedError {
    case generationBusy
    case emptyResponse
    case noModelSelected
    case modelFilesMissing
    case mlxPackageNotInstalled

    var errorDescription: String? {
        switch self {
        case .generationBusy:
            return "Another on-device response is running. Wait for it to finish before starting a new one."
        case .emptyResponse:
            return "The model returned an empty response."
        case .noModelSelected:
            return "No local model selected. Choose a model in Settings → On-Device Model."
        case .modelFilesMissing:
            return
                "The selected model's files are missing or incomplete. Re-download it in Settings → On-Device Model → Browse Models."
        case .mlxPackageNotInstalled:
            return
                "On-device inference isn't linked yet. In Xcode → Add Package Dependencies, add mlx-swift-lm (MLXLLM, MLXLMCommon, MLXHuggingFace) and swift-transformers (Tokenizers)."
        }
    }
}
