import Foundation
import SwiftUI

struct WebSearchResult: Equatable {
    let title: String
    let url: URL
    let snippet: String
}

enum WebSearchService {
    static let tavilyKeyAccount = "tavily-search"
    static let modeKey = "webSearchMode"
    private static let userAgent = "Fibo/1.0 (local-first iOS assistant)"

    static var savedMode: SearchMode {
        let raw = UserDefaults.standard.string(forKey: modeKey) ?? SearchMode.automatic.rawValue
        return SearchMode(rawValue: raw) ?? .automatic
    }

    enum SearchMode: String, CaseIterable, Identifiable {
        case automatic = "auto"
        case reference = "reference"
        case tavily = "tavily"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .automatic: return "Auto (Free reference, Tavily for live)"
            case .reference: return "Free reference (Wikipedia & DuckDuckGo)"
            case .tavily: return "Live web (Tavily API key)"
            }
        }
    }

    enum Provider: Equatable {
        case reference
        case tavily
    }

    enum SearchError: LocalizedError, Equatable {
        case setup, invalidQuery, unavailable, noResults
        var errorDescription: String? {
            switch self {
            case .setup:
                return "Live web search needs a Tavily API key (1,000 free searches/month, no credit card). Add one in Search the web, or switch to Free reference (Wikipedia & DuckDuckGo)."
            case .invalidQuery: return "Use a search query of 1–400 characters."
            case .unavailable: return "Web search couldn't complete. Check your connection (and Tavily key/quota if using live search), then try again."
            case .noResults: return "No usable results were returned. Try a more specific query, or use a Tavily key for live web search."
            }
        }
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static func resolveProvider(query: String, intent: String? = nil, mode: SearchMode = .automatic) -> Provider {
        switch mode {
        case .automatic:
            let wantsLive = ConversationRouter.needsCurrentInformation(query)
                || intent.map { ConversationRouter.needsCurrentInformation($0) } == true
            return wantsLive ? .tavily : .reference
        case .reference:
            return .reference
        case .tavily:
            return .tavily
        }
    }

    static func validatedQuery(_ query: String) throws -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 400 else { throw SearchError.invalidQuery }
        return trimmed
    }

    // MARK: - Requests

    static func wikipediaRequest(query: String) throws -> URLRequest {
        try PrivacyPolicy.requireConnection()
        let clean = try validatedQuery(query)
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        components.queryItems = [
            .init(name: "action", value: "query"),
            .init(name: "generator", value: "search"),
            .init(name: "gsrsearch", value: clean),
            .init(name: "gsrlimit", value: "5"),
            .init(name: "prop", value: "extracts|info"),
            .init(name: "exintro", value: "1"),
            .init(name: "explaintext", value: "1"),
            .init(name: "exsentences", value: "3"),
            .init(name: "inprop", value: "url"),
            .init(name: "format", value: "json"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        return request
    }

    static func duckDuckGoRequest(query: String) throws -> URLRequest {
        try PrivacyPolicy.requireConnection()
        let clean = try validatedQuery(query)
        var components = URLComponents(string: "https://api.duckduckgo.com/")!
        components.queryItems = [
            .init(name: "q", value: clean),
            .init(name: "format", value: "json"),
            .init(name: "no_html", value: "1"),
            .init(name: "skip_disambig", value: "1"),
            .init(name: "t", value: "fibo"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        return request
    }

    static func tavilyRequest(query: String, key: String) throws -> URLRequest {
        try PrivacyPolicy.requireConnection()
        let clean = try validatedQuery(query)
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw SearchError.setup }
        struct Payload: Encodable {
            let query: String
            let search_depth: String
            let max_results: Int
            let include_answer: Bool
            let include_raw_content: Bool
        }
        var request = URLRequest(url: URL(string: "https://api.tavily.com/search")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Payload(
            query: clean, search_depth: "basic", max_results: 5,
            include_answer: false, include_raw_content: false))
        request.timeoutInterval = 20
        return request
    }

    /// Validates that a query can be executed under the selected mode and key before leaving the review sheet.
    static func validateRequest(query: String, mode: SearchMode = .automatic, key: String) throws {
        try PrivacyPolicy.requireConnection()
        _ = try validatedQuery(query)
        if resolveProvider(query: query, mode: mode) == .tavily {
            guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SearchError.setup }
        }
    }

    // MARK: - Response Decoding

    static func validatedPublicHTTPSURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), url.scheme == "https",
            let host = url.host?.lowercased(), host.contains("."),
            !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
            host.range(of: #"^[0-9.:]+$"#, options: .regularExpression) == nil,
            url.user == nil, url.password == nil else { return nil }
        return url
    }

    private static func sanitizedResult(title: String, rawURL: String, snippet: String) -> WebSearchResult? {
        guard let url = validatedPublicHTTPSURL(rawURL) else { return nil }
        let cleanTitle = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        let cleanSnippet = String(snippet.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1200))
        guard !cleanTitle.isEmpty, !cleanSnippet.isEmpty else { return nil }
        return WebSearchResult(title: cleanTitle, url: url, snippet: cleanSnippet)
    }

    private static func deduplicated(_ candidates: [WebSearchResult], limit: Int = 5) -> [WebSearchResult] {
        var seen = Set<String>()
        var output: [WebSearchResult] = []
        for item in candidates where seen.insert(item.url.absoluteString).inserted {
            output.append(item)
            if output.count >= limit { break }
        }
        return output
    }

    static func decodeWikipedia(_ data: Data) throws -> [WebSearchResult] {
        struct Envelope: Decodable {
            struct Query: Decodable {
                struct Page: Decodable {
                    let title: String?
                    let index: Int?
                    let extract: String?
                    let fullurl: String?
                }
                let pages: [String: Page]?
            }
            let query: Query?
        }
        guard data.count <= 2 * 1024 * 1024 else { throw SearchError.unavailable }
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        let sorted = (decoded.query?.pages?.values ?? [:].values)
            .sorted { ($0.index ?? Int.max) < ($1.index ?? Int.max) }
        let results = deduplicated(sorted.prefix(10).compactMap { page in
            guard let title = page.title, let url = page.fullurl, let extract = page.extract else { return nil }
            return sanitizedResult(title: title, rawURL: url, snippet: extract)
        })
        guard !results.isEmpty else { throw SearchError.noResults }
        return results
    }

    static func decodeDuckDuckGo(_ data: Data, fallbackTitle: String = "DuckDuckGo Instant Answer") throws -> [WebSearchResult] {
        struct Topic: Decodable {
            let Text: String?
            let FirstURL: String?
            let Topics: [Topic]?
        }
        struct Envelope: Decodable {
            let Heading: String?
            let AbstractText: String?
            let AbstractURL: String?
            let Definition: String?
            let DefinitionURL: String?
            let RelatedTopics: [Topic]?
        }
        guard data.count <= 2 * 1024 * 1024 else { throw SearchError.unavailable }
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        var candidates: [WebSearchResult] = []
        if let abstract = decoded.AbstractText, let url = decoded.AbstractURL {
            let heading = (decoded.Heading ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let hit = sanitizedResult(title: heading.isEmpty ? fallbackTitle : heading, rawURL: url, snippet: abstract) {
                candidates.append(hit)
            }
        }
        if let definition = decoded.Definition, let url = decoded.DefinitionURL {
            let heading = (decoded.Heading ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let hit = sanitizedResult(title: heading.isEmpty ? fallbackTitle : heading, rawURL: url, snippet: definition) {
                candidates.append(hit)
            }
        }
        let flatTopics = (decoded.RelatedTopics ?? []).flatMap { item -> [Topic] in
            if let nested = item.Topics { return nested }
            return [item]
        }
        for topic in flatTopics.prefix(8) {
            guard let text = topic.Text, let url = topic.FirstURL else { continue }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = clean.components(separatedBy: " - ").first ?? clean
            if let hit = sanitizedResult(title: String(title.prefix(80)), rawURL: url, snippet: clean) {
                candidates.append(hit)
            }
        }
        let results = deduplicated(candidates)
        guard !results.isEmpty else { throw SearchError.noResults }
        return results
    }

    static func decodeTavily(_ data: Data) throws -> [WebSearchResult] {
        struct Envelope: Decodable {
            struct Hit: Decodable {
                let title: String?
                let url: String?
                let content: String?
            }
            let results: [Hit]?
        }
        guard data.count <= 2 * 1024 * 1024 else { throw SearchError.unavailable }
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        let results = deduplicated((decoded.results ?? []).prefix(20).compactMap { hit in
            guard let title = hit.title, let url = hit.url, let content = hit.content else { return nil }
            return sanitizedResult(title: title, rawURL: url, snippet: content)
        })
        guard !results.isEmpty else { throw SearchError.noResults }
        return results
    }

    // MARK: - Search Execution

    private static func perform(
        _ request: URLRequest,
        transport: Transport,
        decode: (Data) throws -> [WebSearchResult]
    ) async throws -> [WebSearchResult] {
        let (data, response) = try await transport(request)
        try PrivacyPolicy.requireConnection()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SearchError.unavailable
        }
        do {
            return try decode(data)
        } catch let error as SearchError {
            throw error
        } catch {
            throw SearchError.unavailable
        }
    }

    static func search(
        query: String,
        intent: String? = nil,
        mode: SearchMode = .automatic,
        key: String = "",
        transport: @escaping Transport = { try await NetworkAccess.shared.data(for: $0) }
    ) async throws -> [WebSearchResult] {
        if let refusal = AssistantSafety.refusal(for: query) {
            throw NSError(domain: "FiboSafety", code: 1, userInfo: [NSLocalizedDescriptionKey: refusal])
        }
        let cleanQuery = try validatedQuery(query)
        try PrivacyPolicy.requireConnection()

        switch resolveProvider(query: cleanQuery, intent: intent, mode: mode) {
        case .tavily:
            let request = try tavilyRequest(query: cleanQuery, key: key)
            return try await perform(request, transport: transport, decode: decodeTavily)
        case .reference:
            let ddgRequest = try duckDuckGoRequest(query: cleanQuery)
            let wikiRequest = try wikipediaRequest(query: cleanQuery)
            async let ddgAttempt: Result<[WebSearchResult], Error> = {
                do { return .success(try await perform(ddgRequest, transport: transport) { try decodeDuckDuckGo($0, fallbackTitle: cleanQuery) }) }
                catch { return .failure(error) }
            }()
            async let wikiAttempt: Result<[WebSearchResult], Error> = {
                do { return .success(try await perform(wikiRequest, transport: transport, decode: decodeWikipedia)) }
                catch { return .failure(error) }
            }()
            let (ddgResult, wikiResult) = await (ddgAttempt, wikiAttempt)
            var combined: [WebSearchResult] = []
            if case .success(let hits) = ddgResult { combined.append(contentsOf: hits) }
            if case .success(let hits) = wikiResult { combined.append(contentsOf: hits) }
            let merged = deduplicated(combined)
            if !merged.isEmpty { return merged }
            if case .failure(let error) = wikiResult, case .failure(let ddgError) = ddgResult {
                if let policy = error as? PrivacyPolicy.PolicyError { throw policy }
                if let policy = ddgError as? PrivacyPolicy.PolicyError { throw policy }
                if (error as? SearchError) == .noResults || (ddgError as? SearchError) == .noResults {
                    throw SearchError.noResults
                }
            }
            throw SearchError.unavailable
        }
    }

    enum LookupDecision: Equatable {
        case local
        case search(query: String, live: Bool)
    }

    /// The planner receives only the current message, never private sources or chat history.
    static func decideLookup(
        for message: String, planner: (String, String) async throws -> String
    ) async -> LookupDecision? {
        guard !PrivacyPolicy.isStrict, AssistantSafety.refusal(for: message) == nil,
              !message.contains("@"),
              [.general, .followUp].contains(ConversationRouter.intentPlan(for: message).kind) else { return nil }
        let prompt = """
        Choose whether answering the user's question needs a public lookup. Do not answer the question.
        Reply on exactly one line: LOCAL, REFERENCE: <short public search query>, or LIVE: <short public search query>.
        Use LOCAL for general explanations, reasoning, writing, and personal questions. A date alone does not make a question live.
        Use REFERENCE for specific public facts that need verification, such as the author of an obscure paper.
        Use LIVE for actual conditions or events at a specific time, such as weather, closures, delays, news, or current prices. Use LIVE even if the user did not say "search" or "latest".
        Examples:
        Why is the sky blue on Thursday, December 24, 2026? → LOCAL
        Is the Bay Bridge open this evening? → LIVE: Bay Bridge traffic closures this evening
        Did it rain in Boston yesterday? → LIVE: Boston rainfall yesterday
        """
        let input = """
        Classify the question, do not answer it. Use LIVE: <public query> for actual conditions at a specific time, REFERENCE: <public query> for a fact that needs verification, or LOCAL for an explanation.

        Question: \(message)
        Decision (one line):
        """
        guard let output = try? await planner(prompt, input), !Task.isCancelled else { return nil }
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.contains(where: \.isNewline) else { return nil }
        let decision = line.hasPrefix("Decision:") ? line.dropFirst("Decision:".count).trimmingCharacters(in: .whitespaces) : line
        if decision == "LOCAL" { return .local }
        let live = decision == "LIVE" || decision.hasPrefix("LIVE:")
        let reference = decision == "REFERENCE" || decision.hasPrefix("REFERENCE:")
        // Use the user's public question, not entities or details invented by the planner.
        guard live || reference, let query = try? validatedQuery(message) else { return nil }
        return .search(query: query, live: live)
    }

    static func buildSearchQuery(
        for message: String,
        history: [(role: String, content: String)] = [],
        planner: ((String, String) async throws -> String)? = nil
    ) async -> String? {
        guard AssistantSafety.refusal(for: message) == nil, !PrivacyPolicy.isStrict,
              ConversationRouter.route(message) != .smallTalk else { return nil }
        let explicit = ConversationRouter.isExplicitSearchRequest(message)
        let live = ConversationRouter.needsCurrentInformation(message)
        if let planner {
            let prompt = """
            Convert the user's message into a short 2 to 6 word web or encyclopedia search query.
            Rules:
            - Output ONLY the search query, or NONE if no external lookup is needed (such as greetings, creative writing, coding help, or personal advice).
            - Never include private personal details unless the user explicitly asked to look them up.
            - Do not include quotes, labels, or explanations.
            """
            let recent = history.suffix(2).map { "\($0.role): \($0.content.prefix(200))" }.joined(separator: "\n")
            let input = recent.isEmpty ? message : "Recent context:\n\(recent)\n\nUser message: \(message)"
            if let raw = try? await planner(prompt, input), let cleaned = sanitizedGeneratedQuery(raw) {
                if cleaned.uppercased() == "NONE" {
                    return (explicit || live) ? fallbackNonEmptyQuery(for: message) : nil
                }
                return cleaned
            }
        }
        return fallbackNonEmptyQuery(for: message)
    }

    private static func sanitizedGeneratedQuery(_ raw: String) -> String? {
        let firstLine = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        var cleaned = firstLine
        for prefix in ["Query:", "Search query:", "query:", "search query:"] {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`“”"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(120))
    }

    private static func fallbackNonEmptyQuery(for message: String) -> String? {
        let fallback = ConversationRouter.fallbackSearchQuery(from: message)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fallback.isEmpty else { return nil }
        return String(fallback.prefix(120))
    }

    static func sourceLinks(_ results: [WebSearchResult]) -> String {
        "\n\n**Web sources**\n" + results.enumerated().map { index, result in
            // Titles come from the internet, not Markdown instructions.
            let title = result.title.replacingOccurrences(of: #"[\[\]\\\r\n]"#, with: "", options: .regularExpression)
            let url = result.url.absoluteString.replacingOccurrences(of: "(", with: "%28")
                .replacingOccurrences(of: ")", with: "%29")
            return "\(index + 1). [\(title)](\(url))"
        }.joined(separator: "\n")
    }
}

struct OnlineSearchForm: View {
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocal = PrivacyPolicy.strictLocalDefault
    @AppStorage(WebSearchService.modeKey) private var modeRaw = WebSearchService.SearchMode.automatic.rawValue
    @State private var key = ""
    @State private var hasSavedKey = false
    @State private var notice: String?
    @State private var error: String?

    private var mode: WebSearchService.SearchMode {
        WebSearchService.SearchMode(rawValue: modeRaw) ?? .automatic
    }

    private var modeBinding: Binding<WebSearchService.SearchMode> {
        Binding(
            get: { mode },
            set: { modeRaw = $0.rawValue }
        )
    }

    private var sourceDescription: String {
        switch mode {
        case .automatic:
            return "Fibo automatically builds a concise search query from your chat message when local sources aren't enough—using free Wikipedia & DuckDuckGo for reference topics, and Tavily for live web results when a key is saved. Your files, journal, and chat history stay private."
        case .reference:
            return "Uses free, keyless Wikipedia and DuckDuckGo Instant Answer APIs for external lookups built from your chat message. Your files, journal, and chat history stay private."
        case .tavily:
            return "Uses Tavily live web search for external lookups built from your chat message. Your files, journal, and chat history stay private."
        }
    }

    var body: some View {
        Form {
            if strictLocal {
                Section("Privacy status") {
                    Text("Strict Local blocks online search. Fibo answers using only your local sources and on-device model until you turn off Strict Local mode.")
                }
            }
            Section("Automatic online search") {
                Picker("Source", selection: modeBinding) {
                    ForEach(WebSearchService.SearchMode.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                Text(sourceDescription)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Tavily API key (optional — live web search)") {
                SecureField(hasSavedKey ? "Key saved — enter to replace" : "Optional for live search (tvly-...)", text: $key)
                Text("Wikipedia & DuckDuckGo reference lookups are free with no key. Tavily's free Researcher tier gives 1,000 live web searches/month with no credit card, stored in Keychain.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Save Tavily key") {
                    let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanKey.isEmpty else { return }
                    do {
                        try KeychainService.shared.saveAPIKey(cleanKey, for: WebSearchService.tavilyKeyAccount)
                        key = ""
                        hasSavedKey = true
                        error = nil
                        notice = "Tavily key saved in Keychain."
                    } catch {
                        self.error = "Couldn't save the key. Try again."
                    }
                }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if hasSavedKey {
                    Button("Remove saved Tavily key", role: .destructive) {
                        do {
                            try KeychainService.shared.deleteAPIKey(for: WebSearchService.tavilyKeyAccount)
                            hasSavedKey = false
                            notice = "Saved Tavily key removed."
                            error = nil
                        } catch { self.error = "Couldn't remove the key. Try again." }
                    }
                }
            }
            if let notice { Text(notice).foregroundStyle(.secondary).font(.footnote) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .onAppear { hasSavedKey = ((try? KeychainService.shared.retrieveAPIKey(for: WebSearchService.tavilyKeyAccount)) ?? "").isEmpty == false }
    }
}
