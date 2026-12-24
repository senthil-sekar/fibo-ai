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

#if canImport(MLXLMCommon) && !targetEnvironment(simulator)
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
            if URL(fileURLWithPath: path).lastPathComponent.lowercased().contains("gemma-3") {
                await fresh.update { context in
                    context.configuration.extraEOSTokens.insert(TurnBoundary.marker)
                }
            }
            loaded = fresh
            loadedPath = path
            DiagnosticsService.shared.recordBreadcrumb("model-loaded", modelPath: path)
            await RAGService.shared.didLoadLocalModel(at: path)
            return fresh
        }

        /// Free the weights, e.g. when the user switches or deletes a model.
        @discardableResult
        func evict() -> Bool {
            let wasResident = loaded != nil
            loaded = nil
            loadedPath = nil
            #if canImport(MLX)
                MLX.Memory.clearCache()
            #endif
            return wasResident
        }
    }
#endif

/// Always-available entry point for controlling on-device model residency,
/// so callers don't need their own `#if canImport` guards.
actor LocalGenerationGate {
    static let shared = LocalGenerationGate()
    private var busy = false
    private var pendingRelease = false
    private let release: @Sendable () async -> Void

    init(release: @escaping @Sendable () async -> Void = { await LocalModelRuntime.unloadModel() }) {
        self.release = release
    }

    func begin() throws {
        guard !busy else { throw LLMError.generationBusy }
        busy = true
    }

    func end() async {
        if pendingRelease {
            await release()
            pendingRelease = false
        }
        busy = false
    }

    func releaseWhenIdle() async {
        guard !busy else {
            pendingRelease = true
            return
        }
        busy = true
        await release()
        pendingRelease = false
        busy = false
    }

    func run(_ generate: @Sendable () async throws -> Void) async throws {
        // Wait briefly if a cancelling follow-up or prior generation is unwinding.
        for _ in 0..<25 where busy {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(100))
        }
        try begin()
        do {
            try await generate()
        } catch {
            await finishGeneration()
            throw error
        }
        await finishGeneration()
    }

    private func finishGeneration() async {
        #if canImport(MLXLMCommon) && canImport(MLX) && !targetEnvironment(simulator)
            MLX.Memory.clearCache()
        #endif
        await end()
    }
}

@MainActor
final class BackgroundModelRelease {
    static let shared = BackgroundModelRelease()
    private let delay: Duration
    private let gate: LocalGenerationGate
    private var deadline: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?

    init(delay: Duration = .seconds(300), gate: LocalGenerationGate = .shared) {
        self.delay = delay
        self.gate = gate
    }

    func enteredBackground(now: ContinuousClock.Instant = .now) {
        guard deadline == nil else { return }
        let expiry = now.advanced(by: delay)
        deadline = expiry
        timer = Task { [weak self] in
            do { try await Task.sleep(until: expiry, clock: .continuous) }
            catch { return }
            guard let self, self.deadline == expiry else { return }
            self.deadline = nil
            await self.gate.releaseWhenIdle()
        }
    }

    func becameActive(now: ContinuousClock.Instant = .now) async {
        // A suspended process may not run the timer until it returns to the foreground.
        timer?.cancel()
        timer = nil
        guard let expiry = deadline else { return }
        deadline = nil
        if now >= expiry { await gate.releaseWhenIdle() }
    }
}

enum LocalModelRuntime {
    static var supportsInference: Bool {
        #if canImport(MLXLMCommon) && !targetEnvironment(simulator)
            true
        #else
            false
        #endif
    }

    /// Releases resident model weights (gigabytes of RAM). Call when the user
    /// switches to a different model or deletes the loaded one.
    static func unloadModel() async {
        #if canImport(MLXLMCommon) && !targetEnvironment(simulator)
            if await MLXModelCache.shared.evict() {
                DiagnosticsService.shared.recordBreadcrumb("model-unloaded")
            }
        #endif
        await RAGService.shared.didUnloadLocalModel()
    }

    static func handleMemoryWarning() async {
        DiagnosticsService.shared.recordBreadcrumb("memory-warning")
        #if canImport(MLXLMCommon) && canImport(MLX) && !targetEnvironment(simulator)
            MLX.Memory.clearCache()
        #endif
        await LocalGenerationGate.shared.releaseWhenIdle()
    }
}

/// Some Gemma exports emit the turn boundary as ordinary text across several chunks.
struct TurnBoundary {
    static let marker = "<end_of_turn>"
    private(set) var stopped = false
    private(set) var pending = ""

    mutating func consume(_ chunk: String) -> String {
        guard !stopped else { return "" }
        let text = pending + chunk
        pending = ""
        if let boundary = text.range(of: Self.marker) {
            stopped = true
            return String(text[..<boundary.lowerBound])
        }
        if let start = text.lastIndex(of: "<"), Self.marker.hasPrefix(text[start...]) {
            pending = String(text[start...])
            return String(text[..<start])
        }
        return text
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
        try Task.checkCancellation()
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
                let diagnostics = DiagnosticsService.shared
                let attempt = diagnostics.beginGeneration(modelPath: modelPath)
                do {
                    try Task.checkCancellation()
                    guard !modelPath.isEmpty else { throw LLMError.noModelSelected }
                    let dir = URL(fileURLWithPath: modelPath)
                    #if canImport(MLXLMCommon) && !targetEnvironment(simulator)
                        let resident = await MLXModelCache.shared.containsModel(at: modelPath)
                    #else
                        let resident = false
                    #endif
                    guard resident || ModelFiles.validate(at: dir) else {
                        await RAGService.shared.refreshReadiness()
                        throw LLMError.modelFilesMissing
                    }

                    #if canImport(MLXLMCommon) && !targetEnvironment(simulator)
                        try await LocalGenerationGate.shared.run {
                            try Task.checkCancellation()
                            let container = try await MLXModelCache.shared.container(forModelAt: modelPath)
                            attempt.sampleMemory()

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
                            var hasContent = false
                            var boundary = TurnBoundary()
                            for try await chunk in session.streamResponse(to: userMessage) {
                                try Task.checkCancellation()
                                let output = boundary.consume(chunk)
                                if !hasContent { hasContent = output.contains { !$0.isWhitespace } }
                                attempt.sampleMemory()
                                if !output.isEmpty, case .terminated = continuation.yield(output) { throw CancellationError() }
                                if boundary.stopped { break }
                            }
                            try Task.checkCancellation()
                            if !boundary.pending.isEmpty { continuation.yield(boundary.pending) }
                            guard hasContent || !boundary.pending.isEmpty else { throw LLMError.emptyResponse }
                        }
                        try Task.checkCancellation()
                        diagnostics.finishGeneration(attempt, outcome: .success)
                        continuation.finish()
                    #elseif targetEnvironment(simulator)
                        throw LLMError.simulatorInferenceUnavailable
                    #else
                        throw LLMError.mlxPackageNotInstalled
                    #endif
                } catch {
                    let cancelled = error is CancellationError || Task.isCancelled
                    diagnostics.finishGeneration(attempt, outcome: cancelled ? .cancelled : .failure,
                                                 errorType: cancelled ? nil : String(describing: type(of: error)))
                    continuation.finish(throwing: error)
                }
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
    case simulatorInferenceUnavailable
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
        case .simulatorInferenceUnavailable:
            return "The iOS Simulator can check model files but cannot run them. Use a supported iPhone or the Apple silicon Mac build for AI replies."
        case .mlxPackageNotInstalled:
            return
                "On-device inference isn't linked yet. In Xcode → Add Package Dependencies, add mlx-swift-lm (MLXLLM, MLXLMCommon, MLXHuggingFace) and swift-transformers (Tokenizers)."
        }
    }
}
