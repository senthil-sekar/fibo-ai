import CoreLocation
import Foundation
import MapKit
import SwiftUI

struct WebSearchResult: Equatable {
    let title: String
    let url: URL
    let snippet: String
    var score: Double? = nil
    var publishedDate: String? = nil
}

struct TavilySearchOptions: Equatable {
    let searchDepth: String
    let topic: String
    let timeRange: String?
    let chunksPerSource: Int?

    static func infer(query: String, intent: String? = nil, deep: Bool = false) -> TavilySearchOptions {
        let combined = ((intent ?? "") + " " + query).lowercased()
        let topic = inferTopic(for: combined)
        let timeRange = inferTimeRange(for: combined)
        let wantsDeep = deep || [
            "compare", "versus", " vs ", "pros and cons", "deep dive",
            "analysis", "breakdown", "overview", "tradeoff", "trade-off",
        ].contains(where: combined.contains)
        let depth = wantsDeep ? "advanced" : "fast"
        let chunks = wantsDeep ? 3 : 2
        return TavilySearchOptions(
            searchDepth: depth,
            topic: topic,
            timeRange: timeRange,
            chunksPerSource: chunks
        )
    }

    static func inferTopic(for lower: String) -> String {
        let financeSignals = [
            "stock", "ticker", "share price", "earnings", "market cap",
            "gold price", "gold rate", "silver price", "crypto", "bitcoin", "ethereum",
            "exchange rate", "usd to", "eur to", "inr", "inflation", "interest rate",
            "fed rate", "s&p", "nasdaq", "dow jones", "forex",
        ]
        if financeSignals.contains(where: lower.contains) { return "finance" }

        let newsSignals = [
            "news", "headline", "breaking", "latest", "announced", "announcement",
            "election", "update on", "outage", "delay", "released today",
            "what happened", "current events",
        ]
        if newsSignals.contains(where: lower.contains) { return "news" }
        return "general"
    }

    static func inferTimeRange(for lower: String) -> String? {
        let daySignals = ["today", "tonight", "right now", "live ", "breaking", "current price", "currently"]
        if daySignals.contains(where: lower.contains) { return "day" }
        let weekSignals = ["this week", "past week", "latest", "recent", "recently"]
        if weekSignals.contains(where: lower.contains) { return "week" }
        let monthSignals = ["this month", "past month"]
        if monthSignals.contains(where: lower.contains) { return "month" }
        return nil
    }
}

enum WebSearchService {
    static let tavilyKeyAccount = "tavily-search"
    static let modeKey = "webSearchMode"
    static let missingTavilyCaution = "⚠️ No Tavily key — answer may be outdated or incorrect. Add one in **Settings → Online search**.\n\n"
    private static let userAgent = "Fibo/1.0 (https://github.com/senthil-sekar/fibo-ai; local-first iOS assistant)"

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

    enum ResearchModel: String, Equatable {
        case mini
        case pro
    }

    enum ResearchStreamEvent: Equatable {
        case status(String)
        case token(String)
        case sources([WebSearchResult])
    }

    enum SearchCommand: Equatable {
        case retry, useReference, switchToReference
        case deepResearch(query: String, pro: Bool)

        init?(_ message: String) {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            for (prefix, isPro) in [
                ("pro research:", true),
                ("pro research on ", true),
                ("deep research:", false),
                ("deep research on ", false),
                ("research in depth:", false),
            ] where lower.hasPrefix(prefix) {
                let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty, rest.count <= 400 {
                    self = .deepResearch(query: rest, pro: isPro)
                    return
                }
            }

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
        case apiError(status: Int, detail: String?)
        var errorDescription: String? {
            switch self {
            case .setup:
                return "No Tavily key — answer may be outdated or incorrect. Add a free key in Settings → Online search, or use Free reference."
            case .invalidQuery: return "Use a search query of 1–400 characters."
            case .unavailable: return "Web search couldn't complete. Check your connection (and Tavily key/quota if using live search), then try again."
            case .noResults: return "No usable results were returned. Try a more specific query, or use a Tavily key for live web search."
            case .apiError(let status, let detail):
                if status == 401 || status == 403 {
                    return "Tavily rejected the API key (HTTP \(status)). Check or replace your key in Settings → Online Search."
                }
                if status == 429 || status == 432 {
                    return "Tavily rate limit or monthly quota reached (HTTP \(status)). Try Free reference or check your Tavily account."
                }
                if let detail, !detail.isEmpty {
                    return "Tavily returned HTTP \(status): \(detail)"
                }
                return "Web search failed (HTTP \(status)). Try again shortly."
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

    static func tavilyRequest(
        query: String,
        key: String,
        intent: String? = nil,
        deep: Bool = false,
        minimal: Bool = false
    ) throws -> URLRequest {
        try PrivacyPolicy.requireConnection()
        let clean = try validatedQuery(query)
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw SearchError.setup }
        var body: [String: Any]
        if minimal {
            body = [
                "query": clean,
                "search_depth": "basic",
                "max_results": 5,
                "include_answer": false,
                "include_raw_content": false,
            ]
        } else {
            let options = TavilySearchOptions.infer(query: clean, intent: intent, deep: deep)
            body = [
                "query": clean,
                "search_depth": options.searchDepth,
                "topic": options.topic,
                "max_results": 5,
                "include_answer": false,
                "include_raw_content": false,
            ]
            if let timeRange = options.timeRange {
                body["time_range"] = timeRange
            }
            if let chunks = options.chunksPerSource {
                body["chunks_per_source"] = chunks
            }
        }
        var request = URLRequest(url: URL(string: "https://api.tavily.com/search")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 20
        return request
    }

    static func publicHTTPSURLs(in text: String, limit: Int = 3) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        var seen: Set<String> = []
        var urls: [URL] = []
        for match in detector.matches(in: text, options: [], range: range) {
            guard let raw = match.url?.absoluteString,
                  let valid = validatedPublicHTTPSURL(raw),
                  seen.insert(valid.absoluteString).inserted else { continue }
            urls.append(valid)
            if urls.count >= limit { break }
        }
        return urls
    }

    static func tavilyExtractRequest(urls: [URL], key: String, depth: String = "basic") throws -> URLRequest {
        try PrivacyPolicy.requireConnection()
        let validURLs = urls.compactMap { validatedPublicHTTPSURL($0.absoluteString) }.prefix(3)
        guard !validURLs.isEmpty else { throw SearchError.invalidQuery }
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw SearchError.setup }
        let body: [String: Any] = [
            "urls": validURLs.map(\.absoluteString),
            "extract_depth": depth,
            "format": "markdown",
        ]
        var request = URLRequest(url: URL(string: "https://api.tavily.com/extract")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 25
        return request
    }

    static func looksLikeJSShell(_ results: [WebSearchResult]) -> Bool {
        guard !results.isEmpty else { return true }
        let shellPhrases = [
            "requires javascript", "enable javascript", "javascript is required",
            "turn on javascript", "please enable js", "browser does not support javascript",
            "markdown version of",
        ]
        return results.allSatisfy { item in
            let lower = item.snippet.lowercased()
            return shellPhrases.contains(where: lower.contains)
        }
    }

    static func markdownAlternateURL(for url: URL, in results: [WebSearchResult] = []) -> URL? {
        // 1. Check for an explicit `.md` link embedded in the extracted stub.
        for item in results {
            if let range = item.snippet.range(of: #"https://[^\s"'<>()]+\.md\b"#, options: .regularExpression),
               let alt = validatedPublicHTTPSURL(String(item.snippet[range])) {
                return alt
            }
        }
        // 2. For Apple Developer Documentation URLs, append `.md` directly (official Markdown endpoint).
        if url.host?.lowercased() == "developer.apple.com",
           url.path.hasPrefix("/documentation/"),
           !url.path.lowercased().hasSuffix(".md") {
            let trimmedPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return validatedPublicHTTPSURL("https://developer.apple.com/\(trimmedPath).md")
        }
        return nil
    }

    private static func stripLeadingHTMLComment(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<!--"),
              let end = trimmed.range(of: "-->") else { return trimmed }
        return trimmed[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func tavilyResearchRequest(
        input: String,
        model: ResearchModel = .mini,
        key: String
    ) throws -> URLRequest {
        try PrivacyPolicy.requireConnection()
        let clean = try validatedQuery(input)
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw SearchError.setup }
        let body: [String: Any] = [
            "input": clean,
            "model": model.rawValue,
            "stream": true,
        ]
        var request = URLRequest(url: URL(string: "https://api.tavily.com/research")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 120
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

    private static func sanitizedResult(
        title: String,
        rawURL: String,
        snippet: String,
        score: Double? = nil,
        publishedDate: String? = nil,
        maxSnippetLength: Int = 1200
    ) -> WebSearchResult? {
        guard let url = validatedPublicHTTPSURL(rawURL) else { return nil }
        let cleanTitle = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        let cleanSnippet = String(snippet.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxSnippetLength))
        guard !cleanTitle.isEmpty, !cleanSnippet.isEmpty else { return nil }
        let cleanDate = publishedDate?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(20)
            .nilIfEmpty
        return WebSearchResult(
            title: cleanTitle,
            url: url,
            snippet: cleanSnippet,
            score: score,
            publishedDate: cleanDate
        )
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
                guard let match = incumbent(in: extract, office: office, title: title) else { return nil }
                return sanitizedResult(title: title, rawURL: url, snippet: match.excerpt)
            }
            return sanitizedResult(title: title, rawURL: url, snippet: extract)
        })
        guard !results.isEmpty else { throw SearchError.noResults }
        return results
    }

    /// Extract only an explicit current-tense attribution for the requested office.
    /// A page mentioning a historical holder or a related office isn't evidence.
    private static func incumbent(in text: String, office: String, title: String = "") -> (name: String, excerpt: String)? {
        var roles = [office]
        let lowerTitle = title.lowercased()
        let lowerText = text.lowercased()
        let lowerOffice = office.lowercased()
        // Wikipedia's office articles (e.g. "President of India") often drop "of India" in the
        // incumbent sentence ("Droupadi Murmu is the 15th and current president, having taken office...").
        if let ofRange = lowerOffice.range(of: " of "),
           (lowerTitle == lowerOffice || lowerText.contains(lowerOffice)) {
            roles.append(String(office[..<ofRange.lowerBound]))
        }

        let name = #"(\p{Lu}[\p{L}’'-]+(?: \p{Lu}[\p{L}’'-]+){0,5})"#
        let ordinal = #"(?:\d+(?:st|nd|rd|th)\s+(?:and\s+)?)?"#
        let roleSuffix = #"(?=[.,;:]|$| since | serving |,?\s+having taken office)"#
        for candidateRole in roles {
            let role = NSRegularExpression.escapedPattern(for: candidateRole)
            let patterns = [
                #"(?i:\b(?:current|incumbent) \#(role) is )\#(name)\b"#,
                #"(?i:\bcurrent officeholder is )\#(name)\b"#,
                #"\b\#(name)(?i:(?:, who)? (?:is|is serving as|has served as|has been serving as|has been) (?:the )?\#(ordinal)(?:current|incumbent) \#(role)\#(roleSuffix))"#,
                #"\b\#(name)(?i: (?:has been serving as|has served as|is serving as|has been) (?:the )?(?:\d+(?:st|nd|rd|th) )?\#(role)(?: since \d+|,?\s+having taken office))"#,
            ]
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                      let range = Range(match.range(at: 1), in: text),
                      let excerpt = Range(match.range, in: text) else { continue }
                let rawName = String(text[range])
                let cleanName = rawName.replacingOccurrences(
                    of: #"^(?:Democrat|Democratic|Republican|Conservative|Labour|Liberal|Independent|Incumbent|Former)\s+"#,
                    with: "",
                    options: [.regularExpression, .caseInsensitive]
                )
                return (cleanName, String(text[excerpt]))
            }
        }
        return nil
    }

    static func verifiedOfficeReply(office: String, results: [WebSearchResult]) -> String? {
        let matches = results.compactMap { result in
            incumbent(in: result.snippet, office: office, title: result.title).map { ($0.name, result) }
        }
        if let (name, source) = matches.first, matches.allSatisfy({ $0.0 == name }) {
            let title = office.capitalized.replacingOccurrences(of: " Of ", with: " of ")
                .replacingOccurrences(of: " The ", with: " the ")
            return "The current \(title) is **\(name)** [1]." + sourceLinks([source])
        }
        return nil
    }

    static func officeReply(office: String, results: [WebSearchResult]) -> String {
        verifiedOfficeReply(office: office, results: results)
            ?? "I couldn’t verify who currently holds the office of \(office). I don’t want to guess."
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

    static func decodeTavily(_ data: Data, minScore: Double = 0.25) throws -> [WebSearchResult] {
        struct Envelope: Decodable {
            struct Hit: Decodable {
                let title: String?
                let url: String?
                let content: String?
                let score: Double?
                let published_date: String?
            }
            let results: [Hit]?
        }
        guard data.count <= 2 * 1024 * 1024 else { throw SearchError.unavailable }
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        let filtered = (decoded.results ?? []).prefix(20).compactMap { hit -> WebSearchResult? in
            if let score = hit.score, score < minScore { return nil }
            guard let title = hit.title, let url = hit.url, let content = hit.content else { return nil }
            return sanitizedResult(
                title: title,
                rawURL: url,
                snippet: content,
                score: hit.score,
                publishedDate: hit.published_date
            )
        }
        let sorted = filtered.enumerated().sorted { lhs, rhs in
            let lScore = lhs.element.score ?? 0.5
            let rScore = rhs.element.score ?? 0.5
            return lScore == rScore ? lhs.offset < rhs.offset : lScore > rScore
        }.map(\.element)
        let results = deduplicated(sorted)
        guard !results.isEmpty else { throw SearchError.noResults }
        return results
    }

    static func decodeTavilyExtract(_ data: Data) throws -> [WebSearchResult] {
        struct Envelope: Decodable {
            struct Item: Decodable {
                let url: String?
                let raw_content: String?
            }
            let results: [Item]?
        }
        guard data.count <= 4 * 1024 * 1024 else { throw SearchError.unavailable }
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        let items = (decoded.results ?? []).prefix(5).compactMap { item -> WebSearchResult? in
            guard let rawURL = item.url,
                  let content = item.raw_content,
                  let url = validatedPublicHTTPSURL(rawURL) else { return nil }
            let title = url.host ?? rawURL
            return sanitizedResult(title: title, rawURL: rawURL, snippet: content, maxSnippetLength: 2_400)
        }
        let results = deduplicated(items, limit: 3)
        guard !results.isEmpty else { throw SearchError.noResults }
        return results
    }

    /// Parses one SSE line from Tavily's OpenAI-compatible `/research` stream.
    static func parseResearchSSELine(_ line: String) -> [ResearchStreamEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return [] }
        let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty, payload != "[DONE]",
              let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var events: [ResearchStreamEvent] = []
        if let choices = json["choices"] as? [[String: Any]],
           let first = choices.first,
           let delta = first["delta"] as? [String: Any] {
            if let content = delta["content"] as? String, !content.isEmpty {
                events.append(.token(content))
            }
            if let toolCalls = delta["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                let toolName = ((toolCalls.first?["function"] as? [String: Any])?["name"] as? String) ?? "web research"
                events.append(.status("Running \(toolName)…"))
            }
        }
        if let statusText = json["status"] as? String, !statusText.isEmpty, events.isEmpty {
            events.append(.status(statusText))
        }
        if let rawSources = json["sources"] as? [[String: Any]] {
            let parsed = deduplicated(rawSources.prefix(12).compactMap { src -> WebSearchResult? in
                guard let url = src["url"] as? String else { return nil }
                let title = (src["title"] as? String) ?? URL(string: url)?.host ?? url
                let snippet = (src["content"] as? String) ?? (src["snippet"] as? String) ?? title
                return sanitizedResult(
                    title: title,
                    rawURL: url,
                    snippet: snippet,
                    score: src["score"] as? Double,
                    publishedDate: src["published_date"] as? String
                )
            }, limit: 8)
            if !parsed.isEmpty {
                events.append(.sources(parsed))
            }
        }
        return events
    }

    static func extract(
        urls: [URL],
        key: String,
        transport: @escaping Transport = { try await NetworkAccess.shared.data(for: $0) }
    ) async throws -> [WebSearchResult] {
        try PrivacyPolicy.requireConnection()
        // If a URL has a known official Markdown alternate (e.g. Apple Developer docs),
        // fetch it directly — fast, clean, and bypasses JS-only shells without extra credits.
        if urls.count == 1, let first = urls.first,
           first.host?.lowercased() == "developer.apple.com",
           let mdURL = markdownAlternateURL(for: first),
           let mdResult = try? await fetchMarkdown(url: mdURL, displayURL: first, transport: transport) {
            return [mdResult]
        }

        let basicReq = try tavilyExtractRequest(urls: urls, key: key, depth: "basic")
        let basicResults = try await perform(basicReq, transport: transport, decode: decodeTavilyExtract)
        guard looksLikeJSShell(basicResults) else { return basicResults }

        if let first = urls.first, let mdURL = markdownAlternateURL(for: first, in: basicResults),
           let mdResult = try? await fetchMarkdown(url: mdURL, displayURL: first, transport: transport) {
            return [mdResult]
        }

        let advancedReq = try tavilyExtractRequest(urls: urls, key: key, depth: "advanced")
        if let advancedResults = try? await perform(advancedReq, transport: transport, decode: decodeTavilyExtract),
           !looksLikeJSShell(advancedResults) {
            return advancedResults
        }
        throw SearchError.noResults
    }

    private static func fetchMarkdown(
        url mdURL: URL,
        displayURL: URL,
        transport: Transport
    ) async throws -> WebSearchResult {
        try PrivacyPolicy.requireConnection()
        guard let safeURL = validatedPublicHTTPSURL(mdURL.absoluteString) else {
            throw SearchError.invalidQuery
        }
        var request = URLRequest(url: safeURL)
        request.setValue("text/markdown, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await transport(request)
        try PrivacyPolicy.requireConnection()
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count <= 2 * 1024 * 1024,
              let raw = String(data: data, encoding: .utf8) else {
            throw SearchError.unavailable
        }
        let cleaned = stripLeadingHTMLComment(raw)
        guard !cleaned.isEmpty,
              let result = sanitizedResult(
                  title: displayURL.lastPathComponent.isEmpty ? (displayURL.host ?? displayURL.absoluteString) : displayURL.lastPathComponent.capitalized,
                  rawURL: displayURL.absoluteString,
                  snippet: cleaned,
                  maxSnippetLength: 2_400
              ) else {
            throw SearchError.noResults
        }
        return result
    }

    static func streamResearch(
        input: String,
        model: ResearchModel = .mini,
        key: String
    ) -> AsyncThrowingStream<ResearchStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let refusal = AssistantSafety.refusal(for: input) {
                        throw NSError(domain: "FiboSafety", code: 1, userInfo: [NSLocalizedDescriptionKey: refusal])
                    }
                    try PrivacyPolicy.requireConnection()
                    let request = try tavilyResearchRequest(input: input, model: model, key: key)
                    let (bytes, response) = try await NetworkAccess.shared.bytes(for: request)
                    try PrivacyPolicy.requireConnection()
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        throw SearchError.unavailable
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        for event in parseResearchSSELine(line) {
                            if case .terminated = continuation.yield(event) { throw CancellationError() }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Search Execution

    private static func tavilyErrorDetail(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let detail = json["detail"] as? [String: Any], let msg = detail["error"] as? String {
            return String(msg.prefix(160))
        }
        if let detail = json["detail"] as? String {
            return String(detail.prefix(160))
        }
        if let msg = json["error"] as? String {
            return String(msg.prefix(160))
        }
        return nil
    }

    private static func perform(
        _ request: URLRequest,
        transport: Transport,
        decode: (Data) throws -> [WebSearchResult]
    ) async throws -> [WebSearchResult] {
        let (data, response) = try await transport(request)
        try PrivacyPolicy.requireConnection()
        guard let http = response as? HTTPURLResponse else {
            throw SearchError.unavailable
        }
        guard http.statusCode == 200 else {
            if request.url?.host == "api.tavily.com" {
                throw SearchError.apiError(status: http.statusCode, detail: tavilyErrorDetail(from: data))
            }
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
            let request = try tavilyRequest(query: cleanQuery, key: key, intent: intent)
            do {
                return try await perform(request, transport: transport, decode: { try decodeTavily($0) })
            } catch let error as SearchError {
                if case .apiError(let status, _) = error, status == 400 || status == 422 {
                    let fallback = try tavilyRequest(query: cleanQuery, key: key, minimal: true)
                    return try await perform(fallback, transport: transport, decode: { try decodeTavily($0) })
                }
                throw error
            }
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
            let dateSuffix = result.publishedDate.map { " · \($0)" } ?? ""
            return "\(index + 1). [\(title)](\(url))\(dateSuffix)"
        }.joined(separator: "\n")
    }
}

private extension Substring {
    var nilIfEmpty: String? { isEmpty ? nil : String(self) }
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
                Text("Wikipedia & DuckDuckGo reference lookups are free with no key. A Tavily key (1,000 free searches/month, stored in Keychain) unlocks smart live search, pasted-link extraction, and `Deep research: …` streaming reports.")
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

// MARK: - On-Device Location & Nearby Store Search (Apple Maps, Privacy-Gated)

enum NearbyPlaceSearchService {
    static let clarificationPrompt = "What store or product are you looking for nearby?"

    static func isNearbyPlaceFollowUp(message: String, history: [(role: String, content: String)]) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 60,
              !trimmed.contains("?"),
              !ConversationRouter.isGreeting(trimmed),
              ConversationRouter.directReply(for: trimmed) == nil,
              !PrivateSourceAgent.mentionsConnector(trimmed),
              !ReminderTiming.isSchedulingRequest(trimmed),
              ConversationRouter.route(trimmed) != .smallTalk else { return false }
        guard let lastAssistant = history.last(where: { $0.role == MessageRole.assistant.rawValue })?.content else {
            return false
        }
        let assistantTrimmed = lastAssistant.trimmingCharacters(in: .whitespacesAndNewlines)
        return assistantTrimmed == clarificationPrompt
            || assistantTrimmed.hasPrefix("I didn’t find nearby places matching")
            || assistantTrimmed.hasPrefix("I didn't find nearby places matching")
            || assistantTrimmed.contains("Try a store type or product name")
            || assistantTrimmed.contains("Try a broader store category")
    }

    static func isNearbyPlaceQuery(_ message: String) -> Bool {
        let lower = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let signals = [
            "nearby store", "nearby stores", "a nearby store", "nearby shop", "nearby shops",
            "stores near me", "store near me", "shops near me", "shop near me",
            "where can i buy", "buy nearby", "close to me", "near my location",
            "grocery store near", "pharmacy near", "hardware store near", "electronics store near",
            "best buy near", "target near", "walmart near", "costco near", "apple store near",
            "places near me", "find near me",
        ]
        if signals.contains(where: lower.contains) { return true }
        return lower.range(
            of: #"\b(?:find|show|where(?:'s| is| can i buy| to buy))\b.{0,35}\b(?:nearby|near me|around me)\b"#,
            options: .regularExpression
        ) != nil
    }

    static func searchQuery(for message: String, history: [(role: String, content: String)]) -> String? {
        var cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripPatterns = [
            #"(?i)\b(?:can you|could you|please|find|show|me|a|an|the|where can i buy|where to buy|nearby|near me|around me|close to me|near my location)\b"#,
            #"[?!.,]+"#,
        ]
        for pattern in stripPatterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        cleaned = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let generic = Set(["store", "stores", "shop", "shops", "place", "places", "buy", "it", "this", "that", "one", "them", "some"])
        let words = cleaned.lowercased().split(separator: " ").map(String.init)
        let isGeneric = words.isEmpty || words.allSatisfy(generic.contains)
        if isGeneric {
            let questionPrefixes = [
                "do ", "did ", "does ", "is ", "are ", "was ", "were ", "what ", "what's ",
                "who ", "when ", "where ", "why ", "how ", "can ", "could ", "should ",
                "will ", "would ", "have ", "has ", "tell ", "check ", "summarize ", "summarise ",
                "find my ", "show my ", "list my ",
            ]
            // Pull only a real product/shopping topic from recent user turns — never emails, dates, questions, or commands.
            for turn in history.reversed() where turn.role == MessageRole.user.rawValue {
                let candidate = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = candidate.lowercased()
                guard !candidate.isEmpty,
                      !candidate.contains("?"),
                      !isNearbyPlaceQuery(candidate),
                      !ConversationRouter.isGreeting(candidate),
                      !PrivateSourceAgent.mentionsConnector(candidate),
                      !ReminderTiming.isSchedulingRequest(candidate),
                      ConversationRouter.directReply(for: candidate) == nil,
                      ConversationRouter.route(candidate) != .smallTalk,
                      !questionPrefixes.contains(where: lower.hasPrefix) else { continue }
                let trimmedTopic = String(candidate.prefix(60))
                return "\(trimmedTopic) store"
            }
            return nil
        }
        return String(cleaned.prefix(80))
    }

    @MainActor
    static func searchReply(for message: String, history: [(role: String, content: String)]) async -> String {
        guard !PrivacyPolicy.isStrict else {
            return "Strict Local mode is on, so nearby store lookup is paused. Turn off Strict Local in **Settings → Privacy** to search Apple Maps."
        }
        guard let query = searchQuery(for: message, history: history) else {
            return clarificationPrompt
        }
        let locationResult = await OneShotLocationProvider.requestCurrentLocation()
        guard let location = locationResult.location else {
            switch locationResult.status {
            case .denied, .restricted:
                return "Location access is off for Fibo. Enable it in **iOS Settings → Privacy & Security → Location Services → Fibo** to find nearby stores for **\(query)**."
            default:
                return "I couldn’t get your current location right now to search nearby for **\(query)**. Check Location Services and try again, or tell me your city/ZIP code."
            }
        }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(
            center: location.coordinate,
            latitudinalMeters: 25_000,
            longitudinalMeters: 25_000
        )
        do {
            let response = try await MKLocalSearch(request: request).start()
            let items = Array(response.mapItems.prefix(5))
            guard !items.isEmpty else {
                return "I didn’t find nearby places matching **\(query)** within 25 km. Try a broader store category (like *electronics store* or *hardware store*) or a city name."
            }
            let lines = items.enumerated().map { idx, item -> String in
                let name = item.name ?? "Store"
                let placemark = item.placemark
                let addrParts = [placemark.subThoroughfare, placemark.thoroughfare, placemark.locality, placemark.administrativeArea]
                    .compactMap { $0 }
                let address = addrParts.joined(separator: " ")
                let coord = placemark.coordinate
                let meters = location.distance(from: CLLocation(latitude: coord.latitude, longitude: coord.longitude))
                let distanceStr = String(format: "%.1f mi", meters / 1609.34)
                let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Store"
                let mapsURL = "https://maps.apple.com/?q=\(encodedName)&ll=\(coord.latitude),\(coord.longitude)"
                if address.isEmpty {
                    return "\(idx + 1). [\(name)](\(mapsURL)) · \(distanceStr)"
                }
                return "\(idx + 1). [\(name)](\(mapsURL)) — \(address) · \(distanceStr)"
            }
            return "### Nearby stores for \(query)\n" + lines.joined(separator: "\n")
        } catch {
            if let mkError = error as? MKError, mkError.code == .placemarkNotFound {
                return "I didn’t find nearby places matching **\(query)**. Try a store type or product name (like *Target*, *grocery store*, or *electronics store*)."
            }
            return "Apple Maps search couldn’t complete for **\(query)** (\(error.localizedDescription)). Please try again shortly."
        }
    }
}

@MainActor
private final class OneShotLocationProvider: NSObject, CLLocationManagerDelegate {
    struct Outcome {
        let location: CLLocation?
        let status: CLAuthorizationStatus
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Outcome, Never>?
    private var timeoutTask: Task<Void, Never>?

    static func requestCurrentLocation() async -> Outcome {
        let status = CLLocationManager().authorizationStatus
        if status == .denied || status == .restricted {
            return Outcome(location: nil, status: status)
        }
        return await withCheckedContinuation { continuation in
            let provider = OneShotLocationProvider()
            provider.continuation = continuation
            provider.manager.delegate = provider
            provider.manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            // Retain self until completion.
            provider.timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(10))
                provider.finish(location: nil)
            }
            if status == .notDetermined {
                provider.manager.requestWhenInUseAuthorization()
            } else {
                provider.manager.requestLocation()
            }
        }
    }

    private func finish(location: CLLocation?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: Outcome(location: location, status: manager.authorizationStatus))
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.continuation != nil else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                manager.requestLocation()
            case .denied, .restricted:
                self.finish(location: nil)
            case .notDetermined:
                break
            @unknown default:
                self.finish(location: nil)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor in
            self.finish(location: latest)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(location: nil)
        }
    }
}
