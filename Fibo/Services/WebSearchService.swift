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

    enum SearchCommand {
        case retry, useReference, switchToReference

        init?(_ message: String) {
            let text = ConversationRouter.normalizedTokens(message).joined(separator: " ")
                .replacingOccurrences(of: #"^(?:please |can you |could you )+"#, with: "", options: .regularExpression)
            if text.range(of: #"^(?:search online|search the web|look it up online|web search|search again)(?: (?:to answer |for )?(?:my |the )?(?:previous |last |original )?question| again)?$"#, options: .regularExpression) != nil {
                self = .retry
            } else if text.range(of: #"^(?:switch to|use|try) (?:free reference(?: wikipedia duckduckgo)?|duck ?duck ?go|wikipedia)(?: for online search| instead)?$"#, options: .regularExpression) != nil {
                self = text.hasPrefix("switch to ") ? .switchToReference : .useReference
            } else {
                return nil
            }
        }
    }

    /// Resolve control-only turns without ever sending assistant answers, connector
    /// results, or a summary to the network. A private turn is a boundary, not a skip.
    static func previousPublicQuestion(in history: [(role: String, content: String)]) -> String? {
        for turn in history.reversed() where turn.role == "user" {
            let text = turn.content
            if SearchCommand(text) != nil { continue }
            let words = ConversationRouter.normalizedTokens(text)
            guard let first = words.first, text.count <= 400, !text.contains("@"), !text.contains("://"),
                  !text.contains(where: \.isNewline), AssistantSafety.refusal(for: text) == nil,
                  Set(words).isDisjoint(with: ["my", "mine", "our", "i", "me", "attached", "attachment", "password", "private", "secret"]),
                  [.general, .webSearch].contains(ConversationRouter.intentPlan(for: text).kind),
                  ["who", "who's", "what", "what's", "when", "where", "why", "how", "which", "is", "are", "do", "does", "did", "can", "will"].contains(first)
                    || ConversationRouter.isExplicitSearchRequest(text) else { return nil }
            return text
        }
        return nil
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

    static func wikipediaRequest(query: String, fullIntro: Bool = false) throws -> URLRequest {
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
            .init(name: "inprop", value: "url"),
            .init(name: "format", value: "json"),
        ]
        if !fullIntro { components.queryItems?.append(.init(name: "exsentences", value: "3")) }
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

    static func decodeWikipedia(_ data: Data, office: String? = nil) throws -> [WebSearchResult] {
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
            // Office pages often list past holders first; the incumbent can be
            // near the end of the introduction, beyond the normal snippet cap.
            if let office {
                guard let match = incumbent(in: extract, office: office) else { return nil }
                return sanitizedResult(title: title, rawURL: url, snippet: match.excerpt)
            }
            return sanitizedResult(title: title, rawURL: url, snippet: extract)
        })
        guard !results.isEmpty else { throw SearchError.noResults }
        return results
    }

    /// Extract only an explicit current-tense attribution for the requested office.
    /// A page mentioning a historical holder or a related office isn't evidence.
    private static func incumbent(in text: String, office: String) -> (name: String, excerpt: String)? {
        let role = NSRegularExpression.escapedPattern(for: office)
        let name = #"(\p{Lu}[\p{L}’'-]+(?: \p{Lu}[\p{L}’'-]+){0,5})"#
        let ordinal = #"(?:\d+(?:st|nd|rd|th)\s+and\s+)?"#
        let patterns = [
            #"(?i:\b(?:current|incumbent) \#(role) is )\#(name)\b"#,
            #"(?i:\bcurrent officeholder is )\#(name)\b"#,
            #"\b\#(name)(?i:(?:, who)? (?:is|has served as|has been serving as|has been) (?:the )?\#(ordinal)(?:current|incumbent) \#(role)(?=[.,;:]|$| since | serving ))"#,
            #"\b\#(name)(?i: (?:has been serving as|has served as|has been) (?:the )?(?:\d+(?:st|nd|rd|th) )?\#(role) since \d+)"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text),
                  let excerpt = Range(match.range, in: text) else { continue }
            return (String(text[range]), String(text[excerpt]))
        }
        return nil
    }

    static func officeReply(office: String, results: [WebSearchResult]) -> String {
        let matches = results.compactMap { result in
            incumbent(in: result.snippet, office: office).map { ($0.name, result) }
        }
        if let (name, source) = matches.first, matches.allSatisfy({ $0.0 == name }) {
            let title = office.capitalized.replacingOccurrences(of: " Of ", with: " of ")
                .replacingOccurrences(of: " The ", with: " the ")
            return "The current \(title) is **\(name)** [1]." + sourceLinks([source])
        }
        return "I couldn’t verify who currently holds the office of \(office). I don’t want to guess."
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
            let office = intent.flatMap(ConversationRouter.currentOffice)
            let ddgRequest = try duckDuckGoRequest(query: cleanQuery)
            let wikiRequest = try wikipediaRequest(query: cleanQuery, fullIntro: office != nil)
            async let ddgAttempt: Result<[WebSearchResult], Error> = {
                do { return .success(try await perform(ddgRequest, transport: transport) { try decodeDuckDuckGo($0, fallbackTitle: cleanQuery) }) }
                catch { return .failure(error) }
            }()
            async let wikiAttempt: Result<[WebSearchResult], Error> = {
                do { return .success(try await perform(wikiRequest, transport: transport) { try decodeWikipedia($0, office: office) }) }
                catch { return .failure(error) }
            }()
            let (ddgResult, wikiResult) = await (ddgAttempt, wikiAttempt)
            var combined: [WebSearchResult] = []
            if case .success(let hits) = ddgResult { combined.append(contentsOf: hits) }
            if case .success(let hits) = wikiResult { combined.insert(contentsOf: hits, at: office == nil ? combined.count : 0) }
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
        You are a classifier, not a question answering assistant. Output exactly one label: LOCAL, REFERENCE or LIVE.
        Use LOCAL for general explanations, reasoning, writing, and personal questions. A date alone does not make a question live.
        Use REFERENCE for specific public facts that need verification, such as the author of an obscure paper.
        Use LIVE for actual conditions or events at a specific time, such as weather, closures, delays, news, or current prices. Use LIVE even if the user did not say "search" or "latest".
        """
        let input = """
        Request: \(String(reflecting: message))
        Which category does this request belong to?
        LOCAL (general explanation), REFERENCE (public fact), LIVE (time-sensitive status).
        Respond with one word only.
        """
        guard let output = try? await planner(prompt, input), !Task.isCancelled else { return nil }
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let decision = line.replacingOccurrences(of: #"^(?:Decision|Label):\s*"#, with: "", options: .regularExpression)
        if decision == "LOCAL" { return .local }
        let live = decision == "LIVE" || decision.hasPrefix("LIVE:")
        let reference = decision == "REFERENCE" || decision.hasPrefix("REFERENCE:")
        // Use the user's public question, not entities or details invented by the planner.
        guard let query = try? validatedQuery(message) else { return nil }
        guard !line.contains(where: \.isNewline), live || reference else {
            // A small model can answer instead of classifying. Never present an
            // invented closure or delay as a verified transport status.
            return ConversationRouter.isPublicTransitStatus(message) ? .search(query: query, live: true) : nil
        }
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
