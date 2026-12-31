//
//  DriveService.swift
//  Fibo
//
//  Google Drive integration service for fetching and processing documents
//

import Foundation
import AuthenticationServices
import CommonCrypto

@MainActor
class DriveService: NSObject, ObservableObject {
    static let shared = DriveService()
    /// Google Drive OAuth (`drive.readonly`) is disabled for v1.0 in favor of local Files / Share Sheet import.
    static let isEnabled = false
    
    // MARK: - Published Properties
    @Published var isAuthenticated = false
    
    // MARK: - Private Properties
    private var accessToken: String?
    private var refreshToken: String?
    
    // OAuth Configuration - sourced from Config.local.xcconfig via Configuration.GoogleOAuth
    private let clientId = Configuration.GoogleOAuth.clientID
    private let redirectUri = Configuration.GoogleOAuth.driveRedirectURI
    private let scope = ""
    
    private let tokenKey = "google_drive_token"
    private let refreshTokenKey = "google_drive_refresh_token"
    private let keychainAccount: String
    private let keychain: KeychainService
    private let legacyDefaults: UserDefaults
    
    // PKCE code verifier and active auth session for secure OAuth
    private var codeVerifier: String?
    private var authSession: ASWebAuthenticationSession?
    
    // MARK: - Initialization
    override convenience init() {
        self.init(keychainAccount: "google_drive")
    }

    init(
        keychainAccount: String,
        keychain: KeychainService = .shared,
        legacyDefaults: UserDefaults = .standard
    ) {
        self.keychainAccount = keychainAccount
        self.keychain = keychain
        self.legacyDefaults = legacyDefaults
        super.init()
        loadSavedToken()
    }
    
    // MARK: - PKCE Helpers
    
    private func generateCodeVerifier() -> String {
        var buffer = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, buffer.count, &buffer)
        return Data(buffer).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    
    private func generateCodeChallenge(from verifier: String) -> String {
        guard let data = verifier.data(using: .utf8) else { return "" }
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes {
            _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash)
        }
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    
    // MARK: - Authentication
    
    func authenticate() async throws {
        guard Self.isEnabled else {
            throw DriveError.configurationMissing("Google Drive isn’t enabled in this version of Fibo. Import files in Library instead.")
        }
        try PrivacyPolicy.requireConnection()
        guard !clientId.isEmpty else {
            throw DriveError.configurationMissing("Google OAuth Client ID not configured")
        }
        
        // Generate PKCE code verifier, challenge, and anti-CSRF state
        codeVerifier = generateCodeVerifier()
        let codeChallenge = generateCodeChallenge(from: codeVerifier!)
        let state = UUID().uuidString
        
        // Build OAuth URL with PKCE + state
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        
        guard let authURL = components.url else {
            throw DriveError.invalidURL
        }
        
        // Present authentication session
        // The callback URL scheme should be the reversed client ID
        let callbackURLScheme = Configuration.GoogleOAuth.reversedClientID
        
        let code = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: callbackURLScheme
            ) { [weak self] callbackURL, error in
                self?.authSession = nil
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                
                guard let callbackURL = callbackURL,
                      let code = Configuration.GoogleOAuth.validatedAuthorizationCode(
                        from: callbackURL,
                        expectedScheme: callbackURLScheme,
                        expectedState: state
                      ) else {
                    continuation.resume(throwing: DriveError.authenticationFailed("Invalid OAuth response or state mismatch"))
                    return
                }
                
                continuation.resume(returning: code)
            }
            
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            session.start()
        }
        
        // Exchange code for tokens
        try await exchangeCodeForTokens(code: code)
        
        isAuthenticated = true
    }
    
    private func exchangeCodeForTokens(code: String) async throws {
        guard let codeVerifier = codeVerifier else {
            throw DriveError.authenticationFailed("Missing code verifier")
        }
        
        let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
        
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        
        let body = [
            "code": code,
            "client_id": clientId,
            "redirect_uri": redirectUri,
            "grant_type": "authorization_code",
            "code_verifier": codeVerifier
        ]
        
        request.httpBody = body
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        
        let (data, response) = try await NetworkAccess.shared.data(for: request)
        
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DriveError.authenticationFailed("Invalid response")
        }
        
        if httpResponse.statusCode != 200 {
            // Try to parse error
            if let errorJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let errorDesc = errorJson["error_description"] as? String {
                throw DriveError.authenticationFailed(errorDesc)
            }
            throw DriveError.authenticationFailed("Token exchange failed with status \(httpResponse.statusCode)")
        }
        
        let tokenResponse = try JSONDecoder().decode(DriveTokenResponse.self, from: data)
        applyTokens(accessToken: tokenResponse.access_token, refreshToken: tokenResponse.refresh_token)
    }
    
    func disconnect() {
        accessToken = nil
        refreshToken = nil
        isAuthenticated = false

        try? keychain.deleteAllTokens(for: keychainAccount)
        legacyDefaults.removeObject(forKey: tokenKey)
        legacyDefaults.removeObject(forKey: refreshTokenKey)
    }

    func applyTokens(
        accessToken: String,
        refreshToken: String?,
        preserveExistingRefreshToken: Bool = false
    ) {
        self.accessToken = accessToken
        if let refreshToken {
            self.refreshToken = refreshToken
        } else if !preserveExistingRefreshToken {
            self.refreshToken = nil
        }
        self.isAuthenticated = true
        saveTokens()
    }
    
    private func loadSavedToken() {
        accessToken = try? keychain.retrieveToken(for: keychainAccount, type: .accessToken)
        refreshToken = try? keychain.retrieveToken(for: keychainAccount, type: .refreshToken)

        // Migrate any tokens saved in UserDefaults by earlier builds, then scrub them.
        if accessToken == nil, let legacyAccess = legacyDefaults.string(forKey: tokenKey) {
            if (try? keychain.saveToken(legacyAccess, for: keychainAccount, type: .accessToken)) != nil {
                accessToken = legacyAccess
                legacyDefaults.removeObject(forKey: tokenKey)
            }
        } else if accessToken != nil {
            legacyDefaults.removeObject(forKey: tokenKey)
        }

        if refreshToken == nil, let legacyRefresh = legacyDefaults.string(forKey: refreshTokenKey) {
            if (try? keychain.saveToken(legacyRefresh, for: keychainAccount, type: .refreshToken)) != nil {
                refreshToken = legacyRefresh
                legacyDefaults.removeObject(forKey: refreshTokenKey)
            }
        } else if refreshToken != nil {
            legacyDefaults.removeObject(forKey: refreshTokenKey)
        }

        isAuthenticated = accessToken != nil
    }
    
    private func saveTokens() {
        if let accessToken {
            try? keychain.saveToken(accessToken, for: keychainAccount, type: .accessToken)
        } else {
            try? keychain.deleteToken(for: keychainAccount, type: .accessToken)
        }

        if let refreshToken {
            try? keychain.saveToken(refreshToken, for: keychainAccount, type: .refreshToken)
        } else {
            try? keychain.deleteToken(for: keychainAccount, type: .refreshToken)
        }

        legacyDefaults.removeObject(forKey: tokenKey)
        legacyDefaults.removeObject(forKey: refreshTokenKey)
    }
    
    private func refreshAccessToken() async throws {
        guard let refreshToken = refreshToken else {
            throw DriveError.authenticationFailed("No refresh token available")
        }
        
        let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
        
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        
        let body = [
            "refresh_token": refreshToken,
            "client_id": clientId,
            "grant_type": "refresh_token"
        ]
        
        request.httpBody = body
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        
        let (data, response) = try await NetworkAccess.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            // Refresh failed, need to re-authenticate
            isAuthenticated = false
            throw DriveError.authenticationFailed("Token refresh failed")
        }
        
        let tokenResponse = try JSONDecoder().decode(DriveTokenResponse.self, from: data)
        try Task.checkCancellation()
        guard isAuthenticated else { throw DriveError.notAuthenticated }
        applyTokens(
            accessToken: tokenResponse.access_token,
            refreshToken: tokenResponse.refresh_token,
            preserveExistingRefreshToken: true)
    }
    
    // MARK: - On-demand reads

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var request = request
        for attempt in 0...1 {
            try Task.checkCancellation()
            guard let accessToken, isAuthenticated else { throw DriveError.notAuthenticated }
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            let result = try await NetworkAccess.shared.data(for: request)
            try Task.checkCancellation()
            guard isAuthenticated else { throw DriveError.notAuthenticated }
            guard (result.1 as? HTTPURLResponse)?.statusCode == 401 else { return result }
            guard attempt == 0 else { break }
            try await refreshAccessToken()
        }
        throw DriveError.notAuthenticated
    }

    func readFiles(_ request: DriveReadRequest, excluding excludedIDs: Set<String>) async throws -> [DriveExcerpt] {
        try await Self.fetchMatchingFiles(request, excluding: excludedIDs, transport: send)
    }

    /// Uses only the read-only Drive endpoints. Neither the bytes nor the extracted text are persisted.
    static func fetchMatchingFiles(
        _ request: DriveReadRequest,
        excluding excludedIDs: Set<String> = [],
        transport: (URLRequest) async throws -> (Data, URLResponse)
    ) async throws -> [DriveExcerpt] {
        let api = URL(string: "https://www.googleapis.com/drive/v3/files")!
        let baseClauses = ["trashed = false", "mimeType != 'application/vnd.google-apps.folder'"]
        let subjectTerms = DriveReadRequest.subjectTerms(from: request.terms)

        func escape(_ term: String) -> String {
            term.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        }

        // 1. Search matching folder names first (e.g. "Mom", "Mom's Passport") so family/topic
        //    folders beat unrelated files whose text merely contains "DOB" or "birth".
        var folderNamesByID: [String: String] = [:]
        var folderIDsInOrder: [String] = []
        var subjectMatchedFolderIDs: Set<String> = []
        if !request.terms.isEmpty {
            let folderSearchTerms = subjectTerms.isEmpty ? request.terms : subjectTerms + request.terms.filter { t in
                !subjectTerms.contains { $0.caseInsensitiveCompare(t) == .orderedSame }
            }
            let nameClauses = folderSearchTerms.prefix(6).map { "name contains '\(escape($0))'" }
            let folderQuery = "trashed = false and mimeType = 'application/vnd.google-apps.folder' and ("
                + nameClauses.joined(separator: " or ") + ")"
            if let folderData = try? await fetch(api, query: [
                URLQueryItem(name: "q", value: folderQuery),
                URLQueryItem(name: "fields", value: "files(id,name,mimeType)"),
                URLQueryItem(name: "pageSize", value: "8"),
            ], transport: transport),
               let folders = try? JSONDecoder().decode(DriveFilesResponse.self, from: folderData).files {
                let loweredSubjects = subjectTerms.map { $0.lowercased() }
                for folder in folders where !excludedIDs.contains(folder.id) {
                    if folderNamesByID[folder.id] == nil {
                        folderIDsInOrder.append(folder.id)
                    }
                    folderNamesByID[folder.id] = folder.name
                    let fname = folder.name.lowercased()
                    if loweredSubjects.contains(where: { fname.contains($0) }) {
                        subjectMatchedFolderIDs.insert(folder.id)
                    }
                }
            }
        }

        // 2. Fetch non-trashed files inside matched folders (prioritizing subject-matched folders).
        var seenMatchIDs: Set<String> = []
        var matches: [DriveFile] = []
        let orderedFolderIDs = folderIDsInOrder.enumerated().sorted { lhs, rhs in
            let lSub = subjectMatchedFolderIDs.contains(lhs.element) ? 1 : 0
            let rSub = subjectMatchedFolderIDs.contains(rhs.element) ? 1 : 0
            return lSub == rSub ? lhs.offset < rhs.offset : lSub > rSub
        }.map(\.element).prefix(4)
        for folderID in orderedFolderIDs {
            let inFolderQuery = "'\(escape(folderID))' in parents and trashed = false and mimeType != 'application/vnd.google-apps.folder'"
            if let childData = try? await fetch(api, query: [
                URLQueryItem(name: "q", value: inFolderQuery),
                URLQueryItem(name: "fields", value: "files(id,name,mimeType,size,modifiedTime,parents)"),
                URLQueryItem(name: "pageSize", value: "8"),
                URLQueryItem(name: "orderBy", value: "modifiedTime desc"),
            ], transport: transport),
               let children = try? JSONDecoder().decode(DriveFilesResponse.self, from: childData).files {
                for child in children where !excludedIDs.contains(child.id) && seenMatchIDs.insert(child.id).inserted {
                    matches.append(child)
                }
            }
        }

        // 3. Direct file search across names & fullText.
        var clauses = baseClauses
        if !request.terms.isEmpty {
            let termClauses = request.terms.map { term in
                let escaped = escape(term)
                return "(name contains '\(escaped)' or fullText contains '\(escaped)')"
            }
            clauses.append(termClauses.count == 1 ? termClauses[0] : "(" + termClauses.joined(separator: " or ") + ")")
        }
        let list = try await fetch(api, query: [
            URLQueryItem(name: "q", value: clauses.joined(separator: " and ")),
            URLQueryItem(name: "fields", value: "files(id,name,mimeType,size,modifiedTime,parents)"),
            URLQueryItem(name: "pageSize", value: "16"),
            URLQueryItem(name: "orderBy", value: "modifiedTime desc"),
        ], transport: transport)
        let directFiles = (try JSONDecoder().decode(DriveFilesResponse.self, from: list).files ?? [])
            .filter { !excludedIDs.contains($0.id) }
        for file in directFiles where seenMatchIDs.insert(file.id).inserted {
            matches.append(file)
        }

        // Scanned PDFs/images often lack Drive server-side fullText matches; fall back to recent readable files.
        var usedFallback = false
        if matches.isEmpty, !request.terms.isEmpty {
            usedFallback = true
            let recentList = try await fetch(api, query: [
                URLQueryItem(name: "q", value: baseClauses.joined(separator: " and ")),
                URLQueryItem(name: "fields", value: "files(id,name,mimeType,size,modifiedTime,parents)"),
                URLQueryItem(name: "pageSize", value: "12"),
                URLQueryItem(name: "orderBy", value: "modifiedTime desc"),
            ], transport: transport)
            matches = (try JSONDecoder().decode(DriveFilesResponse.self, from: recentList).files ?? [])
                .filter { !excludedIDs.contains($0.id) && DriveFormats.readingMimeType($0.mimeType) != nil }
        }

        // Once a readable file has the requested family member in its name
        // or folder, don't send unrelated owners' files to the model.
        let relationships: Set<String> = [
            "mom", "mother", "dad", "father", "wife", "husband", "son", "daughter", "brother", "sister"
        ]
        let requestedPeople = Set(subjectTerms.map { $0.lowercased() }).intersection(relationships)
        func identifiesFamilyMember(_ value: String) -> Bool {
            ConversationRouter.normalizedTokens(value).contains { term in
                if requestedPeople.contains(term) { return true }
                if term.hasSuffix("'s") { return requestedPeople.contains(String(term.dropLast(2))) }
                return false
            }
        }
        let personMatches = requestedPeople.isEmpty || request.comparesFiles ? [] : matches.filter { file in
            guard DriveFormats.readingMimeType(file.mimeType) != nil else { return false }
            return identifiesFamilyMember(file.name) || (file.parents ?? []).contains { parent in
                folderNamesByID[parent].map(identifiesFamilyMember) ?? false
            }
        }
        let rankedMatches = rankDriveFiles(
            personMatches.isEmpty ? matches : personMatches,
            terms: request.terms,
            subjectTerms: subjectTerms,
            folderNamesByID: folderNamesByID,
            subjectMatchedFolderIDs: subjectMatchedFolderIDs,
            prioritizeReadable: usedFallback)
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let datesWithoutFractions = ISO8601DateFormatter()
        var results: [DriveExcerpt] = []
        let candidateLimit = rankedMatches.prefix(usedFallback ? 5 : 4)
        for file in candidateLimit {
            try Task.checkCancellation()
            var text = "This file matched the search, but its contents could not be read."
            if let mime = DriveFormats.readingMimeType(file.mimeType),
               (Int64(file.size ?? "") ?? 0) <= 25 * 1024 * 1024 {
                let fileURL = api.appendingPathComponent(file.id)
                let native = file.mimeType.hasPrefix("application/vnd.google-apps.")
                do {
                    let bytes = try await fetch(
                        native ? fileURL.appendingPathComponent("export") : fileURL,
                        query: [native ? URLQueryItem(name: "mimeType", value: mime) : URLQueryItem(name: "alt", value: "media")],
                        transport: transport)
                    let extracted = try await DocumentCapture.extract(data: bytes, mimeType: mime)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !extracted.isEmpty { text = extracted }
                } catch let error as PrivacyPolicy.PolicyError {
                    throw error
                } catch DriveError.notAuthenticated {
                    throw DriveError.notAuthenticated
                } catch {
                    try Task.checkCancellation()
                    // A matched file can still be cited by name even if it cannot be downloaded or read.
                }
            }
            let parentName = file.parents?.compactMap { folderNamesByID[$0] }.first
            results.append(.init(
                id: file.id, name: file.name, text: text,
                modifiedAt: file.modifiedTime.flatMap { dates.date(from: $0) ?? datesWithoutFractions.date(from: $0) },
                folderName: parentName))
        }
        try Task.checkCancellation()
        try PrivacyPolicy.requireConnection()
        return results
    }

    private static func rankDriveFiles(
        _ files: [DriveFile],
        terms: [String],
        subjectTerms: [String],
        folderNamesByID: [String: String],
        subjectMatchedFolderIDs: Set<String>,
        prioritizeReadable: Bool
    ) -> [DriveFile] {
        guard !terms.isEmpty else { return files }
        let loweredTerms = terms.map { $0.lowercased() }
        let loweredSubjects = subjectTerms.map { $0.lowercased() }
        return files.enumerated().sorted { lhs, rhs in
            let lScore = driveMatchScore(
                lhs.element, terms: loweredTerms, subjectTerms: loweredSubjects,
                folderNamesByID: folderNamesByID, subjectMatchedFolderIDs: subjectMatchedFolderIDs,
                prioritizeReadable: prioritizeReadable)
            let rScore = driveMatchScore(
                rhs.element, terms: loweredTerms, subjectTerms: loweredSubjects,
                folderNamesByID: folderNamesByID, subjectMatchedFolderIDs: subjectMatchedFolderIDs,
                prioritizeReadable: prioritizeReadable)
            return lScore == rScore ? lhs.offset < rhs.offset : lScore > rScore
        }.map(\.element)
    }

    private static func driveMatchScore(
        _ file: DriveFile,
        terms: [String],
        subjectTerms: [String],
        folderNamesByID: [String: String],
        subjectMatchedFolderIDs: Set<String>,
        prioritizeReadable: Bool
    ) -> Int {
        let name = file.name.lowercased()
        let parents = file.parents ?? []
        let subjectFolderBonus = parents.contains(where: { subjectMatchedFolderIDs.contains($0) }) ? 60 : 0
        let anyFolderBonus = (subjectFolderBonus == 0 && parents.contains(where: { folderNamesByID[$0] != nil })) ? 25 : 0
        let subjectNameBonus = subjectTerms.filter { name.contains($0) }.count * 30
        let nameHits = terms.filter { name.contains($0) }.count * 10
        let total = subjectFolderBonus + anyFolderBonus + subjectNameBonus + nameHits
        guard prioritizeReadable else { return total }
        let readableBonus = DriveFormats.readingMimeType(file.mimeType) != nil ? 2 : 0
        let pdfBonus = file.mimeType.contains("pdf") ? 1 : 0
        return total + readableBonus + pdfBonus
    }

    private static func fetch(
        _ url: URL, query: [URLQueryItem],
        transport: (URLRequest) async throws -> (Data, URLResponse)
    ) async throws -> Data {
        try PrivacyPolicy.requireConnection()
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = query
        let request = URLRequest(url: components.url!, timeoutInterval: 20)
        let (data, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw DriveError.downloadFailed("Google Drive returned HTTP \(status)")
        }
        return data
    }
}

// MARK: - ASWebAuthenticationPresentationContextProviding

extension DriveService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = scene.windows.first else {
            return ASPresentationAnchor()
        }
        return window
    }
}

// MARK: - Supporting Types

struct DriveTokenResponse: Codable {
    let access_token: String
    let refresh_token: String?
    let expires_in: Int
    let token_type: String
}

private struct DriveFilesResponse: Decodable {
    let files: [DriveFile]?
}

private struct DriveFile: Decodable {
    let id: String
    let name: String
    let mimeType: String
    let size: String?
    let modifiedTime: String?
    let parents: [String]?
}

struct DriveExcerpt {
    let id: String
    let name: String
    let text: String
    let modifiedAt: Date?
    var folderName: String? = nil
}

enum DriveError: LocalizedError {
    case notAuthenticated
    case authenticationFailed(String)
    case invalidURL
    case configurationMissing(String)
    case processingFailed(String)
    case downloadFailed(String)
    
    var errorDescription: String? {
        switch self {
        case .notAuthenticated:
            return "Not authenticated with Google Drive"
        case .authenticationFailed(let message):
            return "Authentication failed: \(message)"
        case .invalidURL:
            return "Invalid URL"
        case .configurationMissing(let message):
            return "Configuration missing: \(message)"
        case .processingFailed(let message):
            return "Processing failed: \(message)"
        case .downloadFailed(let message):
            return "Download failed: \(message)"
        }
    }
}
