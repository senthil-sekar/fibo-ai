//
//  LLMService.swift
//  Fibo
//
//  Resolves the active LLM provider (On-Device MLX, Apple Intelligence, or opt-in BYO Cloud API).
//

import Foundation

enum AIBackend: String, CaseIterable, Identifiable, Sendable {
    case localMLX = "local_mlx"
    case appleIntelligence = "apple_intelligence"
    case cloudAPI = "cloud_api"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localMLX: return "On-Device MLX"
        case .appleIntelligence: return "Apple Intelligence"
        case .cloudAPI: return "Cloud API (BYO Key)"
        }
    }

    var subtitle: String {
        switch self {
        case .localMLX: return "Offline open-weight model downloaded to this device"
        case .appleIntelligence: return "Built-in iOS 26+ model with guided generation · zero download"
        case .cloudAPI: return "Opt-in OpenAI, Anthropic, Gemini, or OpenRouter key (blocked in Strict Local)"
        }
    }
}

enum CloudProviderPreset: String, CaseIterable, Identifiable, Sendable {
    case openAI = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case openRouter = "openrouter"
    case custom = "custom"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Google Gemini"
        case .openRouter: return "OpenRouter"
        case .custom: return "Custom (OpenAI-compatible)"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .custom: return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .anthropic: return "claude-sonnet-4-20250514"
        case .gemini: return "gemini-2.5-flash"
        case .openRouter: return "openai/gpt-4o-mini"
        case .custom: return ""
        }
    }

    var keychainAccount: String { "cloud-llm-\(rawValue)" }
}

struct CloudLLMConfig: Equatable, Sendable {
    let preset: CloudProviderPreset
    let baseURL: String
    let model: String
    let apiKey: String

    var isUsable: Bool {
        !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoopbackEndpoint)
    }

    var isLoopbackEndpoint: Bool {
        guard let host = URL(string: baseURL)?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1"
    }
}

enum LLMService {
    static let backendKey = "selectedAIBackend"
    static let cloudPresetKey = "cloudLLMPreset"
    static let cloudModelKey = "cloudLLMModel"
    static let cloudCustomURLKey = "cloudLLMCustomBaseURL"
    static let thinkingModeKey = "assistantThinkingMode"
    static let thinkingModeValueKey = "assistantThinkingModeValue"

    enum ThinkingMode: String, CaseIterable, Identifiable, Sendable {
        case auto
        case on
        case off

        var id: String { rawValue }

        var title: String {
            switch self {
            case .auto: return "Auto"
            case .on: return "On"
            case .off: return "Off"
            }
        }

        var icon: String {
            switch self {
            case .auto: return "sparkles"
            case .on: return "brain.fill"
            case .off: return "bolt.fill"
            }
        }

        var subtitle: String {
            switch self {
            case .auto: return "Think only when needed"
            case .on: return "Think before every reply (slower)"
            case .off: return "Fast replies (no thinking)"
            }
        }

        var next: ThinkingMode {
            switch self {
            case .auto: return .on
            case .on: return .off
            case .off: return .auto
            }
        }
    }

    static var thinkingMode: ThinkingMode {
        get {
            if let raw = UserDefaults.standard.string(forKey: thinkingModeValueKey),
               let parsed = ThinkingMode(rawValue: raw) {
                return parsed
            }
            // Migrate legacy boolean toggle if explicitly saved previously.
            if let legacy = UserDefaults.standard.object(forKey: thinkingModeKey) as? Bool {
                return legacy ? .on : .off
            }
            return .auto
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: thinkingModeValueKey)
            UserDefaults.standard.set(newValue == .on, forKey: thinkingModeKey)
        }
    }

    static var thinkingEnabled: Bool {
        get { thinkingMode == .on }
        set { thinkingMode = newValue ? .on : .off }
    }

    /// Decides whether the assistant should use deeper thinking for this specific turn.
    static func shouldThink(
        for query: String,
        mode: ThinkingMode = thinkingMode,
        route: ConversationRouter.Route? = nil,
        hasAttachments: Bool = false,
        hasPrivateSources: Bool = false
    ) -> Bool {
        switch mode {
        case .on: return true
        case .off: return false
        case .auto:
            let effectiveRoute = route ?? ConversationRouter.route(query)
            if effectiveRoute == .smallTalk { return false }
            if ConversationRouter.isSimpleMathQuery(query) { return false }
            if ConversationRouter.directReply(for: query) != nil { return false }
            if hasAttachments || hasPrivateSources { return true }
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 120 || trimmed.filter({ $0 == "?" }).count >= 2 { return true }
            let lower = trimmed.lowercased()
            let reasoningSignals = [
                " vs ", "versus", "compare", "pros and cons", "tradeoff", "trade-off",
                "difference between", "which is better", "which one", "best option",
                "should i buy", "worth buying", "worth it", "recommend", "decide",
                "step by step", "debug", "analyze", "analyse", "why does", "why did",
                "explain why", "calculate", "budget", "conflict", "that's mine", "thats mine",
                "not mine", "wrong one", "instead", "spouses", "spouse's",
            ]
            if reasoningSignals.contains(where: lower.contains) { return true }
            if effectiveRoute == .writing { return trimmed.count >= 45 }
            return false
        }
    }

    static var selectedBackend: AIBackend {
        get {
            let raw = UserDefaults.standard.string(forKey: backendKey) ?? AIBackend.appleIntelligence.rawValue
            return AIBackend(rawValue: raw) ?? .appleIntelligence
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: backendKey)
        }
    }

    static var cloudPreset: CloudProviderPreset {
        get {
            let raw = UserDefaults.standard.string(forKey: cloudPresetKey) ?? CloudProviderPreset.openAI.rawValue
            return CloudProviderPreset(rawValue: raw) ?? .openAI
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: cloudPresetKey)
        }
    }

    static var cloudModel: String {
        get {
            let saved = UserDefaults.standard.string(forKey: cloudModelKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return saved.isEmpty ? cloudPreset.defaultModel : saved
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: cloudModelKey)
        }
    }

    static var cloudCustomBaseURL: String {
        get { UserDefaults.standard.string(forKey: cloudCustomURLKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: cloudCustomURLKey) }
    }

    static func cloudAPIKey(for preset: CloudProviderPreset = cloudPreset) -> String {
        (try? KeychainService.shared.retrieveAPIKey(for: preset.keychainAccount)) ?? ""
    }

    static func savedCloudConfig() -> CloudLLMConfig? {
        let preset = cloudPreset
        let baseURL = preset == .custom ? cloudCustomBaseURL : preset.defaultBaseURL
        let model = cloudModel
        let key = cloudAPIKey(for: preset)
        let config = CloudLLMConfig(preset: preset, baseURL: baseURL, model: model, apiKey: key)
        return config.isUsable ? config : nil
    }

    /// Resolves the active backend while guaranteeing Strict Local never routes to a cloud API.
    static var resolvedBackend: AIBackend {
        switch selectedBackend {
        case .appleIntelligence:
            return FoundationModelsRuntime.isAvailable ? .appleIntelligence : .localMLX
        case .cloudAPI:
            guard !PrivacyPolicy.isStrict, savedCloudConfig() != nil else {
                return FoundationModelsRuntime.isAvailable && !LocalModelRuntime.supportsInference
                    ? .appleIntelligence
                    : .localMLX
            }
            return .cloudAPI
        case .localMLX:
            return .localMLX
        }
    }

    static var activeBackendLabel: String {
        switch resolvedBackend {
        case .appleIntelligence: return "Apple Intelligence"
        case .cloudAPI:
            let preset = cloudPreset
            return "\(preset.title) · \(cloudModel)"
        case .localMLX:
            return "On-Device MLX"
        }
    }

    static var isNonMLXBackendReady: Bool {
        switch resolvedBackend {
        case .appleIntelligence: return FoundationModelsRuntime.isAvailable
        case .cloudAPI: return !PrivacyPolicy.isStrict && savedCloudConfig() != nil
        case .localMLX: return false
        }
    }

    /// Returns the active LLM provider honoring Strict Local privacy boundaries.
    static var activeProvider: any LLMProvider {
        switch resolvedBackend {
        case .appleIntelligence:
            #if canImport(FoundationModels)
                if #available(iOS 26.0, macOS 26.0, *) {
                    return FoundationModelsProvider()
                }
            #endif
            return LocalLLMProvider(modelPath: Configuration.LocalModel.path)
        case .cloudAPI:
            if !PrivacyPolicy.isStrict, let config = savedCloudConfig() {
                return CloudLLMProvider(config: config)
            }
            return LocalLLMProvider(modelPath: Configuration.LocalModel.path)
        case .localMLX:
            return LocalLLMProvider(modelPath: Configuration.LocalModel.path)
        }
    }
}
