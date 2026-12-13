import Foundation
import SwiftUI

struct WebSearchResult: Equatable {
    let title: String
    let url: URL
    let snippet: String
}

enum WebSearchService {
    enum SearchError: LocalizedError {
        case setup, invalidQuery, unavailable, noResults
        var errorDescription: String? {
            switch self {
            case .setup: return "Add a Brave Search API key in the web-search screen first."
            case .invalidQuery: return "Use a search query of 1–400 characters."
            case .unavailable: return "Web search couldn't complete. Check your key, quota and connection, then try again."
            case .noResults: return "No usable web results were returned. Try a more specific query."
            }
        }
    }

    static func request(query: String, key: String) throws -> URLRequest {
        try PrivacyPolicy.requireConnection()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 400 else { throw SearchError.invalidQuery }
        guard !key.isEmpty else { throw SearchError.setup }
        var components = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
        components.queryItems = [
            .init(name: "q", value: query), .init(name: "count", value: "5"),
            .init(name: "safesearch", value: "strict"), .init(name: "text_decorations", value: "false"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        return request
    }

    static func decode(_ data: Data) throws -> [WebSearchResult] {
        struct Envelope: Decodable {
            struct Web: Decodable {
                struct Hit: Decodable { let title: String; let url: String; let description: String? }
                let results: [Hit]?
            }
            let web: Web?
        }
        guard data.count <= 2 * 1024 * 1024 else { throw SearchError.unavailable }
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        var seen = Set<String>()
        let results = (decoded.web?.results ?? []).prefix(20).compactMap { hit -> WebSearchResult? in
            guard let url = URL(string: hit.url), url.scheme == "https",
                let host = url.host?.lowercased(), host.contains("."),
                !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
                host.range(of: #"^[0-9.:]+$"#, options: .regularExpression) == nil,
                url.user == nil, url.password == nil, seen.insert(url.absoluteString).inserted else { return nil }
            let title = String(hit.title.prefix(180))
            let snippet = String((hit.description ?? "").prefix(1200))
            return WebSearchResult(title: title, url: url, snippet: snippet)
        }
        guard !results.isEmpty else { throw SearchError.noResults }
        return Array(results.prefix(5))
    }

    static func search(query: String, key: String,
                       transport: (URLRequest) async throws -> (Data, URLResponse) = { try await NetworkAccess.shared.data(for: $0) }) async throws -> [WebSearchResult] {
        if let refusal = AssistantSafety.refusal(for: query) {
            throw NSError(domain: "FiboSafety", code: 1, userInfo: [NSLocalizedDescriptionKey: refusal])
        }
        let request = try request(query: query, key: key)
        let (data, response) = try await transport(request)
        try PrivacyPolicy.requireConnection()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw SearchError.unavailable }
        return try decode(data)
    }

    static func sourceLinks(_ results: [WebSearchResult]) -> String {
        "\n\n**Web sources**\n" + results.enumerated().map { index, result in
            // Titles come from the internet, not Markdown instructions.
            let title = result.title.replacingOccurrences(of: #"[\[\]\\\r\n]"#, with: "", options: .regularExpression)
            return "\(index + 1). [\(title)](\(result.url.absoluteString.replacingOccurrences(of: ")", with: "%29")))"
        }.joined(separator: "\n")
    }
}

struct WebSearchReview: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("strictLocalMode") private var strictLocal = true
    @State var query: String
    @State private var key = ""
    @State private var hasSavedKey = false
    @State private var error: String?
    let onSearch: (String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Review your search") {
                    TextField("Search query", text: $query, axis: .vertical)
                    Text("Only this query goes to Brave Search. Your files, journal and chat history are not included. Results are web excerpts, not a full-page review.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if strictLocal {
                    Section {
                        Text("Strict Local blocks web search. You can keep chatting offline, or change your privacy settings explicitly.")
                        NavigationLink("Privacy settings") { SettingsView() }
                    }
                }
                Section("Brave Search API key") {
                    SecureField(hasSavedKey ? "Key saved — enter to replace" : "Enter your API key", text: $key)
                    Text("Your key is stored in Keychain. Brave's API plan and query charges apply.").font(.footnote)
                    if hasSavedKey {
                        Button("Remove saved search key", role: .destructive) {
                            do { try KeychainService.shared.deleteAPIKey(for: "brave-search"); hasSavedKey = false }
                            catch { self.error = "Couldn't remove the key. Try again." }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button("Search this query") {
                    do {
                        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleanKey.isEmpty { try KeychainService.shared.saveAPIKey(cleanKey, for: "brave-search") }
                        let stored = (try? KeychainService.shared.retrieveAPIKey(for: "brave-search")) ?? ""
                        _ = try WebSearchService.request(query: query, key: stored)
                        onSearch(query.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .disabled(strictLocal || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || query.count > 400 || (key.isEmpty && !hasSavedKey))
            }
            .navigationTitle("Search the web")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { hasSavedKey = ((try? KeychainService.shared.retrieveAPIKey(for: "brave-search")) ?? "").isEmpty == false }
        }
    }
}
