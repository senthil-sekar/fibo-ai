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

    func streamComplete(
        systemPrompt: String,
        userMessage: String,
        history: [[String: String]],
        temperature: Double?,
        thinking: Bool?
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

    func streamComplete(
        systemPrompt: String,
        userMessage: String,
        history: [[String: String]],
        temperature: Double?,
        thinking: Bool?
    ) -> AsyncThrowingStream<String, Error> {
        streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, temperature: temperature)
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

/// Hides internal Qwen blocks, including incomplete tags across stream chunks.
struct QwenAnswerFilter {
    private var pending = ""
    private var inReasoning = false

    mutating func consume(_ chunk: String) -> String {
        var text = pending + chunk
        pending = ""
        var visible = ""
        while !text.isEmpty {
            let tag = inReasoning ? "</think>" : "<think>"
            if let match = text.range(of: tag, options: .caseInsensitive) {
                if !inReasoning { visible += text[..<match.lowerBound] }
                text = String(text[match.upperBound...])
                inReasoning.toggle()
                continue
            }
            let limit = min(tag.count - 1, text.count)
            let suffixLength = (0...limit).reversed().first {
                tag.hasPrefix(text.suffix($0).lowercased())
            } ?? 0
            if !inReasoning { visible += text.dropLast(suffixLength) }
            pending = String(text.suffix(suffixLength))
            break
        }
        return visible
    }
}

struct LocalLLMProvider: LLMProvider {
    let modelPath: String

    private struct ModelArchitecture: Decodable {
        let model_type: String
    }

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
        streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, maxOutputTokens: nil, temperature: temperature, thinking: nil)
    }

    func streamComplete(
        systemPrompt: String, userMessage: String, history: [[String: String]], temperature: Double?, thinking: Bool?
    ) -> AsyncThrowingStream<String, Error> {
        streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, maxOutputTokens: nil, temperature: temperature, thinking: thinking)
    }

    private func streamComplete(
        systemPrompt: String, userMessage: String, history: [[String: String]], maxOutputTokens: Int?, temperature: Double? = nil, thinking: Bool? = nil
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
                            let architecture = (try? Data(contentsOf: dir.appendingPathComponent("config.json")))
                                .flatMap { try? JSONDecoder().decode(ModelArchitecture.self, from: $0) }
                            let isQwen3 = architecture?.model_type.hasPrefix("qwen3") == true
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

                            let requestedThinking = thinking ?? (LLMService.thinkingMode == .on)
                            let enableThinking = isQwen3 && requestedThinking
                            let targetMaxTokens = enableThinking
                                ? max(inference.maxOutputTokens, 900)
                                : min(maxOutputTokens ?? inference.maxOutputTokens, inference.maxOutputTokens)
                            let session = ChatSession(
                                container, instructions: systemPrompt, history: prior,
                                generateParameters: GenerateParameters(
                                    maxTokens: targetMaxTokens,
                                    maxKVSize: inference.tokenWindow,
                                    temperature: Float(temperature ?? inference.temperature),
                                    topP: Float(inference.topP),
                                    topK: inference.topK),
                                additionalContext: isQwen3 ? ["enable_thinking": enableThinking] : nil)
                            var hasContent = false
                            var boundary = TurnBoundary()
                            var answerFilter = QwenAnswerFilter()
                            for try await chunk in session.streamResponse(to: userMessage) {
                                try Task.checkCancellation()
                                let text = boundary.consume(chunk)
                                let output = isQwen3 ? answerFilter.consume(text) : text
                                if !hasContent { hasContent = output.contains { !$0.isWhitespace } }
                                attempt.sampleMemory()
                                if !output.isEmpty, case .terminated = continuation.yield(output) { throw CancellationError() }
                                if boundary.stopped { break }
                            }
                            try Task.checkCancellation()
                            let trailing = isQwen3 ? answerFilter.consume(boundary.pending) : boundary.pending
                            if !trailing.isEmpty { continuation.yield(trailing) }
                            guard hasContent || !trailing.isEmpty else { throw LLMError.emptyResponse }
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

// MARK: - Apple FoundationModels Provider (iOS 26+ / macOS 26+ on-device guided generation)

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Availability probe usable from iOS 17.6+ code without `@available` call-site noise.
enum FoundationModelsRuntime {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
            if #available(iOS 26.0, macOS 26.0, *) {
                if case .available = SystemLanguageModel.default.availability {
                    return true
                }
            }
        #endif
        return false
    }

    static var statusDescription: String {
        #if canImport(FoundationModels)
            if #available(iOS 26.0, macOS 26.0, *) {
                switch SystemLanguageModel.default.availability {
                case .available:
                    return "Ready on this device · zero download"
                case .unavailable(let reason):
                    return "Unavailable: \(String(describing: reason))"
                @unknown default:
                    return "Unavailable on this device"
                }
            }
        #endif
        return "Requires iOS 26+ with Apple Intelligence"
    }
}

/// Typed extraction payload used by inbox briefings across all providers.
struct StructuredEmailBrief: Codable, Equatable, Sendable {
    var summary: String
    /// One of: "action", "billing", "meeting", "update"
    var category: String
    var amount: String?
    var dueDate: String?
    var actionItem: String?
}

#if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    @Generable
    struct GeneratedEmailBrief {
        @Guide(description: "Concise 1-sentence factual summary of this email only. Never invent details.")
        var summary: String

        @Guide(description: "Exactly one category: action, billing, meeting, or update.")
        var category: String

        @Guide(description: "Exact payment amount mentioned in this email, or empty/null if none. Never write 'nil' or 'N/A'.")
        var amount: String?

        @Guide(description: "Exact due date or event date mentioned in this email, or empty/null if none. Never write 'nil' or 'N/A'.")
        var dueDate: String?

        @Guide(description: "Short actionable follow-up Fibo can turn into a task or reminder (under 12 words, no URLs), or empty/null if no action is needed.")
        var actionItem: String?
    }

    @available(iOS 26.0, macOS 26.0, *)
    struct FoundationModelsProvider: LLMProvider {
        func complete(systemPrompt: String, userMessage: String, history: [[String: String]]) async throws -> String {
            try await complete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, temperature: nil)
        }

        func complete(systemPrompt: String, userMessage: String, history: [[String: String]], temperature: Double?) async throws -> String {
            let prompt = Self.buildPrompt(userMessage: userMessage, history: history)
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: systemPrompt)
            let options = temperature.map { GenerationOptions(temperature: $0) } ?? GenerationOptions()
            let response = try await session.respond(to: prompt, options: options)
            let trimmed = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw LLMError.emptyResponse }
            return trimmed
        }

        /// Grammar-constrained single-email extraction using Apple `@Generable` guided generation.
        func extractEmailBrief(subject: String, sender: String, body: String) async throws -> StructuredEmailBrief {
            let instructions = """
            Summarize ONE email accurately from its text only. Never invent amounts, dates, or tasks.
            Classify as "action" if the user must reply/confirm/fix something, "billing" for bills/invoices/receipts, "meeting" for appointments/interviews, or "update" for informational notices.
            """
            let input = "From: \(sender)\nSubject: \(subject)\n\n\(String(body.prefix(3_000)))"
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            let options = GenerationOptions(temperature: 0.1)
            let result = try await session.respond(to: input, generating: GeneratedEmailBrief.self, options: options).content
            return StructuredEmailBrief(
                summary: result.summary.trimmingCharacters(in: .whitespacesAndNewlines),
                category: result.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                amount: result.amount?.trimmingCharacters(in: .whitespacesAndNewlines),
                dueDate: result.dueDate?.trimmingCharacters(in: .whitespacesAndNewlines),
                actionItem: result.actionItem?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        func streamComplete(
            systemPrompt: String, userMessage: String, history: [[String: String]]
        ) -> AsyncThrowingStream<String, Error> {
            streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, temperature: nil)
        }

        func streamComplete(
            systemPrompt: String, userMessage: String, history: [[String: String]], temperature: Double?
        ) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        let prompt = Self.buildPrompt(userMessage: userMessage, history: history)
                        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: systemPrompt)
                        let options = temperature.map { GenerationOptions(temperature: $0) } ?? GenerationOptions()
                        var emitted = ""
                        for try await snapshot in session.streamResponse(to: prompt, options: options) {
                            try Task.checkCancellation()
                            let current = snapshot.content
                            if current.hasPrefix(emitted) {
                                let delta = String(current.dropFirst(emitted.count))
                                if !delta.isEmpty {
                                    emitted = current
                                    if case .terminated = continuation.yield(delta) { throw CancellationError() }
                                }
                            } else if current != emitted {
                                emitted = current
                            }
                        }
                        try Task.checkCancellation()
                        guard !emitted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            throw LLMError.emptyResponse
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        private static func buildPrompt(userMessage: String, history: [[String: String]]) -> String {
            let trimmedHistory = history.suffix(6).compactMap { entry -> String? in
                guard let content = entry["content"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !content.isEmpty else { return nil }
                let role = entry["role"] == "assistant" ? "Assistant" : "User"
                return "\(role): \(String(content.prefix(800)))"
            }
            guard !trimmedHistory.isEmpty else { return userMessage }
            return "Prior conversation:\n\(trimmedHistory.joined(separator: "\n"))\n\nUser: \(userMessage)"
        }
    }
#endif

// MARK: - Opt-in BYO Cloud LLM Provider (OpenAI-compatible & Anthropic SSE streaming)

enum CloudLLMError: LocalizedError, Equatable {
    case invalidEndpoint
    case unauthorized
    case rateLimited
    case httpFailure(Int)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "The configured Cloud API URL isn't valid. Check Settings → AI Engine."
        case .unauthorized:
            return "Your Cloud API key was rejected (401). Update it in Settings → AI Engine."
        case .rateLimited:
            return "Cloud API rate limit or quota reached (429). Try again shortly or switch to On-Device."
        case .httpFailure(let code):
            return "Cloud API returned HTTP \(code). Check your model name and key in Settings → AI Engine."
        }
    }
}

struct CloudLLMProvider: LLMProvider {
    let config: CloudLLMConfig

    static func validatedEndpointURL(_ base: String, path: String) -> URL? {
        var clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasSuffix("/") { clean.removeLast() }
        guard let url = URL(string: clean + path),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && isLocal) else { return nil }
        return url
    }

    static func parseOpenAISSELine(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", !payload.isEmpty,
              let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let content = delta["content"] as? String, !content.isEmpty else { return nil }
        return content
    }

    static func parseAnthropicSSELine(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty,
              let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["type"] as? String == "content_block_delta",
              let delta = json["delta"] as? [String: Any],
              let text = delta["text"] as? String, !text.isEmpty else { return nil }
        return text
    }

    func complete(systemPrompt: String, userMessage: String, history: [[String: String]]) async throws -> String {
        var out = ""
        for try await delta in streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, temperature: 0.25) {
            out += delta
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LLMError.emptyResponse }
        return trimmed
    }

    func streamComplete(
        systemPrompt: String, userMessage: String, history: [[String: String]]
    ) -> AsyncThrowingStream<String, Error> {
        streamComplete(systemPrompt: systemPrompt, userMessage: userMessage, history: history, temperature: nil)
    }

    func streamComplete(
        systemPrompt: String, userMessage: String, history: [[String: String]], temperature: Double?
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try PrivacyPolicy.requireConnection()
                    let request = try buildRequest(
                        systemPrompt: systemPrompt, userMessage: userMessage, history: history, temperature: temperature)
                    let (bytes, response) = try await NetworkAccess.shared.bytes(for: request)
                    try PrivacyPolicy.requireConnection()
                    if let http = response as? HTTPURLResponse {
                        switch http.statusCode {
                        case 200...299: break
                        case 401, 403: throw CloudLLMError.unauthorized
                        case 429: throw CloudLLMError.rateLimited
                        default: throw CloudLLMError.httpFailure(http.statusCode)
                        }
                    }
                    var emitted = false
                    let isAnthropic = config.preset == .anthropic
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        let delta = isAnthropic
                            ? Self.parseAnthropicSSELine(line)
                            : Self.parseOpenAISSELine(line)
                        if let delta {
                            emitted = true
                            if case .terminated = continuation.yield(delta) { throw CancellationError() }
                        }
                    }
                    guard emitted else { throw LLMError.emptyResponse }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func buildRequest(
        systemPrompt: String, userMessage: String, history: [[String: String]], temperature: Double?
    ) throws -> URLRequest {
        if config.preset == .anthropic {
            guard let url = Self.validatedEndpointURL(config.baseURL, path: "/messages") else {
                throw CloudLLMError.invalidEndpoint
            }
            var messages: [[String: String]] = history.suffix(10).compactMap { entry in
                guard let content = entry["content"], !content.isEmpty else { return nil }
                return ["role": entry["role"] == "assistant" ? "assistant" : "user", "content": content]
            }
            messages.append(["role": "user", "content": userMessage])
            var body: [String: Any] = [
                "model": config.model,
                "max_tokens": 1024,
                "system": systemPrompt,
                "messages": messages,
                "stream": true,
            ]
            if let temperature { body["temperature"] = temperature }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.timeoutInterval = 45
            return req
        } else {
            guard let url = Self.validatedEndpointURL(config.baseURL, path: "/chat/completions") else {
                throw CloudLLMError.invalidEndpoint
            }
            var messages: [[String: String]] = [["role": "system", "content": systemPrompt]]
            for entry in history.suffix(10) {
                if let content = entry["content"], !content.isEmpty {
                    messages.append(["role": entry["role"] == "assistant" ? "assistant" : "user", "content": content])
                }
            }
            messages.append(["role": "user", "content": userMessage])
            var body: [String: Any] = [
                "model": config.model,
                "messages": messages,
                "stream": true,
            ]
            if let temperature { body["temperature"] = temperature }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !config.apiKey.isEmpty {
                req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
            }
            if config.preset == .openRouter {
                req.setValue("Fibo iOS Assistant", forHTTPHeaderField: "X-Title")
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.timeoutInterval = 45
            return req
        }
    }
}
