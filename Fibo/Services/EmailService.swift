//
//  EmailService.swift
//  Fibo
//
//  Created with AI assistance
//

import AuthenticationServices
import CommonCrypto
import Foundation
import SwiftData
import SwiftUI

@MainActor
class EmailService: NSObject, ObservableObject {
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    @Published var isConnecting: Bool = false
    @Published var isSyncing: Bool = false
    @Published var syncProgress: Double = 0.0
    @Published private(set) var syncStatus: String?
    @Published var lastError: String?
    /// Plain-language result of the most recent sync, shown in the email list.
    @Published var lastSyncSummary: String?

    private var modelContext: ModelContext
    private var authSession: ASWebAuthenticationSession?
    private var codeVerifier: String?
    private var syncTask: Task<Void, Error>?

    var canCancelSync: Bool { syncTask != nil }

    func cancelSync() { syncTask?.cancel() }

    // Gmail OAuth Configuration - sourced from Config.local.xcconfig via Configuration.GoogleOAuth
    private let gmailClientId = Configuration.GoogleOAuth.clientID
    private let gmailRedirectURI = Configuration.GoogleOAuth.appRedirectURI
    private let gmailAuthURL = "https://accounts.google.com/o/oauth2/v2/auth"
    private let gmailTokenURL = "https://oauth2.googleapis.com/token"
    private let gmailScope =
        "https://www.googleapis.com/auth/gmail.readonly https://www.googleapis.com/auth/userinfo.email openid"

    /// Placeholder used by @StateObject before the real modelContext is injected.
    static let placeholder: EmailService = {
        let schema = Schema([EmailAccount.self, EmailMessage.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: schema, configurations: [config])
        return EmailService(modelContext: ModelContext(container))
    }()

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        super.init()
    }

    /// Called by the view once the SwiftUI environment modelContext is available.
    func setModelContext(_ context: ModelContext) {
        self.modelContext = context
    }

    // MARK: - On-demand Gmail search

    private func connectedGmailAccounts() throws -> [EmailAccount] {
        try modelContext.fetch(FetchDescriptor<EmailAccount>(sortBy: [SortDescriptor(\.email)]))
            .filter { $0.provider == .gmail && $0.isConnected }
    }

    /// Fetch for the current answer only. No message bodies are saved or indexed here.
    func readGmail(
        _ request: GmailReadRequest,
        transport: Transport = { try await NetworkAccess.shared.data(for: $0) }
    ) async throws -> [GmailMessage] {
        try PrivacyPolicy.requireConnection()
        let accounts = try connectedGmailAccounts()
        guard !accounts.isEmpty else { throw EmailServiceError.accountNotConnected }
        let excluded = AssistantStore.excludedIDs(in: modelContext)
        let blocked = excluded.isEmpty ? [] : try modelContext.fetch(FetchDescriptor<EmailMessage>())
            .filter { excluded.contains($0.id.uuidString) }
        var messages: [GmailMessage] = []
        for account in accounts {
            try Task.checkCancellation()
            let excluded = Set(blocked.filter { $0.account?.id == account.id }.map(\.messageId))
            do {
                let token = try await currentAccessToken(for: account, transport: transport)
                func fetch(_ accessToken: String) async throws -> (messages: [GmailMessage], failedCount: Int) {
                    try await self.fetchMessages(accessToken: accessToken, limit: request.fetchLimit, query: request.query,
                                                 trackProgress: false, excluding: excluded, transport: transport)
                }
                let result: (messages: [GmailMessage], failedCount: Int)
                do {
                    result = try await fetch(token)
                } catch EmailServiceError.accessTokenRejected {
                    // Gmail can reject a token before its stored expiry. If a
                    // concurrent request refreshed it, reuse that newer token.
                    let current = try account.getAccessToken()
                    if current == token { try await refreshAccessToken(for: account, transport: transport) }
                    let fresh = try await currentAccessToken(for: account, transport: transport)
                    do { result = try await fetch(fresh) }
                    catch EmailServiceError.accessTokenRejected { throw EmailServiceError.reauthorizationRequired }
                }
                guard account.isConnected else { throw EmailServiceError.accountNotConnected }
                if result.messages.isEmpty, result.failedCount > 0 { throw EmailServiceError.fetchFailed }
                messages += result.messages
            } catch EmailServiceError.reauthorizationRequired {
                try Task.checkCancellation()
                try PrivacyPolicy.requireConnection()
                // Keep the saved account and local mail; Settings now offers Reconnect.
                if account.isConnected {
                    let previousUpdate = account.updatedAt
                    account.isConnected = false
                    account.updatedAt = Date()
                    do { try modelContext.save() }
                    catch {
                        account.isConnected = true
                        account.updatedAt = previousUpdate
                        throw error
                    }
                }
                throw EmailServiceError.reauthorizationRequired
            }
        }
        try PrivacyPolicy.requireConnection()
        return Array(messages.sorted { $0.date > $1.date }.prefix(request.fetchLimit))
    }

    private func currentAccessToken(
        for account: EmailAccount, transport: Transport = { try await NetworkAccess.shared.data(for: $0) }
    ) async throws -> String {
        try PrivacyPolicy.requireConnection()
        try Task.checkCancellation()
        guard account.isConnected else { throw EmailServiceError.accountNotConnected }
        if let expiry = account.tokenExpiryDate, expiry <= Date().addingTimeInterval(30) {
            try await refreshAccessToken(for: account, transport: transport)
        }
        do { return try account.getAccessToken() }
        catch KeychainError.tokenNotFound {
            try await refreshAccessToken(for: account, transport: transport)
            return try account.getAccessToken()
        }
    }

    // MARK: - Configuration Validation

    func isConfigured() -> Bool {
        return !gmailClientId.isEmpty && gmailClientId.contains("apps.googleusercontent.com")
    }

    // MARK: - OAuth Authentication with PKCE

    func connectGmailAccount(presentationAnchor: ASPresentationAnchor) async throws -> EmailAccount {
        try PrivacyPolicy.requireConnection()
        isConnecting = true
        lastError = nil

        defer { isConnecting = false }

        do {
            // Generate PKCE code verifier and challenge
            let (verifier, challenge) = generatePKCEPair()
            self.codeVerifier = verifier

            // Step 1: Get authorization code with PKCE
            let authCode = try await getAuthorizationCode(
                presentationAnchor: presentationAnchor,
                codeChallenge: challenge
            )

            // Step 2: Exchange auth code for tokens
            let tokens = try await exchangeCodeForTokens(authCode: authCode, codeVerifier: verifier)

            // Step 3: Get user email from ID token or userinfo endpoint
            let userEmail = try await getUserEmail(accessToken: tokens.accessToken, idToken: tokens.idToken)

            // Reconnecting should restore the existing account and its offline copies.
            let accounts = try modelContext.fetch(FetchDescriptor<EmailAccount>())
            let existing = accounts.first { $0.provider == .gmail && $0.email == userEmail }
            let account = existing ?? EmailAccount(email: userEmail, provider: .gmail, displayName: userEmail)

            // Step 5: Save tokens securely in Keychain
            try account.saveTokens(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                idToken: tokens.idToken
            )

            account.isConnected = true
            account.tokenExpiryDate = Date().addingTimeInterval(TimeInterval(tokens.expiresIn))
            account.updatedAt = Date()
            if existing == nil { modelContext.insert(account) }
            try modelContext.save()

            return account
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    // MARK: - PKCE Implementation

    private func generatePKCEPair() -> (verifier: String, challenge: String) {
        // Generate code verifier (43-128 characters)
        let verifier = generateRandomString(length: 128)

        // Generate code challenge (SHA256 hash of verifier, base64url encoded)
        let challenge = sha256(verifier).base64URLEncoded()

        return (verifier, challenge)
    }

    private func generateRandomString(length: Int) -> String {
        let characters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        return String((0..<length).map { _ in characters.randomElement()! })
    }

    private func sha256(_ string: String) -> Data {
        let data = Data(string.utf8)
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes {
            _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash)
        }
        return Data(hash)
    }

    private func getAuthorizationCode(presentationAnchor: ASPresentationAnchor, codeChallenge: String) async throws
        -> String
    {
        return try await withCheckedThrowingContinuation { continuation in
            let state = UUID().uuidString

            var components = URLComponents(string: gmailAuthURL)!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: gmailClientId),
                URLQueryItem(name: "redirect_uri", value: gmailRedirectURI),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "scope", value: gmailScope),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "access_type", value: "offline"),
                URLQueryItem(name: "prompt", value: "consent"),
                URLQueryItem(name: "code_challenge", value: codeChallenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
            ]

            guard let authURL = components.url else {
                continuation.resume(throwing: EmailServiceError.invalidURL)
                return
            }

            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: Configuration.GoogleOAuth.appURLScheme
            ) { [weak self] callbackURL, error in
                self?.authSession = nil
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }

                guard let callbackURL = callbackURL,
                    let code = Configuration.GoogleOAuth.validatedAuthorizationCode(
                        from: callbackURL,
                        expectedScheme: Configuration.GoogleOAuth.appURLScheme,
                        expectedState: state
                    )
                else {
                    continuation.resume(throwing: EmailServiceError.authorizationFailed)
                    return
                }

                continuation.resume(returning: code)
            }

            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            session.start()

            self.authSession = session
        }
    }

    private func exchangeCodeForTokens(authCode: String, codeVerifier: String) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: gmailTokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let bodyParams = [
            "code": authCode,
            "client_id": gmailClientId,
            "redirect_uri": gmailRedirectURI,
            "grant_type": "authorization_code",
            "code_verifier": codeVerifier,
        ]

        request.httpBody =
            bodyParams
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await NetworkAccess.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
            (200...299).contains(httpResponse.statusCode)
        else {
            throw EmailServiceError.tokenExchangeFailed
        }

        let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
        return tokenResponse
    }

    private func getUserEmail(accessToken: String, idToken: String?) async throws -> String {
        // Try to get email from ID token first (OpenID Connect)
        if let idToken = idToken, let email = decodeEmailFromIDToken(idToken) {
            return email
        }

        // Fallback to userinfo endpoint
        let url = URL(string: "https://www.googleapis.com/oauth2/v1/userinfo?alt=json")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await NetworkAccess.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
            (200...299).contains(httpResponse.statusCode)
        else {
            throw EmailServiceError.userInfoFailed
        }

        let userInfo = try JSONDecoder().decode(UserInfo.self, from: data)
        return userInfo.email
    }

    private func decodeEmailFromIDToken(_ idToken: String) -> String? {
        // ID token is a JWT with format: header.payload.signature
        let segments = idToken.components(separatedBy: ".")
        guard segments.count == 3 else { return nil }

        // Decode the payload (second segment)
        var payload = segments[1]

        // Add padding if needed for base64 decoding
        let remainder = payload.count % 4
        if remainder > 0 {
            payload += String(repeating: "=", count: 4 - remainder)
        }

        guard let data = Data(base64Encoded: payload),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let email = json["email"] as? String
        else {
            return nil
        }

        return email
    }

    // MARK: - Email Syncing

    /// Process existing emails that are already in the local database and send them to the backend
    func processExistingEmails(for account: EmailAccount, limit: Int? = nil) async throws {

        isSyncing = true
        syncProgress = 0.0
        lastError = nil
        defer { isSyncing = false }

        // Fetch all emails from database for this account
        let descriptor = FetchDescriptor<EmailMessage>()
        let allEmails = try modelContext.fetch(descriptor)

        // Filter for this account's emails that aren't processed yet
        var emails = allEmails.filter { email in
            email.account?.id == account.id && !email.isProcessedForAI
        }

        // Limit if specified
        if let limit = limit {
            emails = Array(emails.prefix(limit))
        }

        guard !emails.isEmpty else {
            return
        }

        for (index, emailMessage) in emails.enumerated() {
            // Embed + store locally (no backend).
            do {
                try await RAGService.shared.index(IndexSource(email: emailMessage))
                emailMessage.isProcessedForAI = true
                try modelContext.save()
            } catch {
            }

            syncProgress = Double(index + 1) / Double(emails.count)
        }

    }

    /// Fetch the newest `limit` messages and add any that aren't stored yet.
    ///
    /// A sync only ever *adds*: the fetched page is the newest slice of the
    /// mailbox, so a stored email missing from it is usually just older, not
    /// deleted. Removing emails deleted in Gmail is the explicit
    /// `cleanupDeletedEmails`, which checks each message individually.
    ///
    /// Returns without doing anything if a sync is already running, so the
    /// auto-sync timer and a manual refresh can't import the same messages twice.
    func syncEmails(for account: EmailAccount, limit: Int = 50) async throws {
        guard !isSyncing else { return }
        try await runCancellableSync(for: account, limit: limit)
    }

    private func runCancellableSync(for account: EmailAccount, limit: Int) async throws {
        let task = Task { try await runSync(for: account, limit: limit) }
        syncTask = task
        isSyncing = true
        defer {
            syncTask = nil
            syncStatus = nil
            isSyncing = false
        }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func runSync(for account: EmailAccount, limit: Int) async throws {
        guard account.isConnected else {
            throw EmailServiceError.accountNotConnected
        }

        syncProgress = 0.0
        syncStatus = "Checking Gmail…"
        lastSyncSummary = nil
        lastError = nil

        do {
            try Task.checkCancellation()
            try PrivacyPolicy.requireConnection()
            let accessToken = try await currentAccessToken(for: account)
            let fetch = try await fetchMessages(accessToken: accessToken, limit: limit)
            syncStatus = "Preparing local import…"
            syncProgress = 0.65

            // Skip anything already stored for this account, and any repeat
            // within this batch.
            let descriptor = FetchDescriptor<EmailMessage>()
            let existingEmails = try modelContext.fetch(descriptor)
            var knownIds = Set(existingEmails.filter { $0.account?.id == account.id }.map { $0.messageId })
            var newMessages: [GmailMessage] = []
            for message in fetch.messages where knownIds.insert(message.id).inserted {
                newMessages.append(message)
            }
            var indexFailed = 0
            for (index, message) in newMessages.enumerated() {
                try Task.checkCancellation()
                try PrivacyPolicy.requireConnection()
                syncStatus = "Saving and indexing \(index + 1) of \(newMessages.count)…"
                let emailMessage = EmailMessage(
                    messageId: message.id,
                    threadId: message.threadId,
                    subject: message.subject,
                    from: message.from,
                    fromName: message.fromName,
                    to: message.to,
                    body: message.body,
                    bodySnippet: message.snippet,
                    isHTML: message.isHTML,
                    date: message.date,
                    isRead: message.isRead,
                    labels: message.labels,
                    hasAttachments: message.hasAttachments
                )
                emailMessage.account = account

                // Save the email first, so it's kept even if indexing fails;
                // unindexed emails are retried by "Index new items".
                modelContext.insert(emailMessage)
                try modelContext.save()

                do {
                    try await RAGService.shared.index(IndexSource(email: emailMessage))
                    emailMessage.isProcessedForAI = true
                    try modelContext.save()
                } catch {
                    indexFailed += 1
                }

                syncProgress = 0.65 + Double(index + 1) / Double(newMessages.count) * 0.34
                await Task.yield()
            }

            try Task.checkCancellation()
            account.lastSyncDate = Date()
            account.updatedAt = Date()
            try modelContext.save()

            lastSyncSummary = Self.syncSummary(
                checked: fetch.messages.count, added: newMessages.count,
                indexFailed: indexFailed, fetchFailed: fetch.failedCount)
            if indexFailed > 0 || fetch.failedCount > 0 {
                lastError = lastSyncSummary
            }
            syncProgress = 1.0
        } catch {
            if Task.isCancelled {
                lastSyncSummary = "Sync stopped. Emails already saved were kept."
                throw CancellationError()
            }
            lastError = error.localizedDescription
            lastSyncSummary = "Sync failed: \(error.localizedDescription). Emails already saved were kept."
            throw error
        }
    }

    static func syncSummary(checked: Int, added: Int, indexFailed: Int, fetchFailed: Int) -> String {
        var parts = ["Checked \(checked) recent", added == 0 ? "no new emails" : "\(added) new"]
        if indexFailed > 0 { parts.append("\(indexFailed) not yet searchable") }
        if fetchFailed > 0 { parts.append("\(fetchFailed) couldn't be downloaded") }
        return parts.joined(separator: " · ")
    }

    /// Full cleanup: Verify each local email still exists in Gmail and remove deleted ones
    /// Checks every stored email individually, so only messages Gmail reports as gone are removed
    func cleanupDeletedEmails(for account: EmailAccount) async throws {
        guard account.isConnected else {
            throw EmailServiceError.accountNotConnected
        }
        guard !isSyncing else { return }

        isSyncing = true
        syncProgress = 0.0
        lastError = nil
        defer { isSyncing = false }

        // Refresh token if needed
        if let expiryDate = account.tokenExpiryDate, expiryDate < Date() {
            try await refreshAccessToken(for: account)
        }

        let accessToken = try account.getAccessToken()

        // Fetch all local emails for this account
        let descriptor = FetchDescriptor<EmailMessage>()
        let allLocalEmails = try modelContext.fetch(descriptor)
        let accountEmails = allLocalEmails.filter { $0.account?.id == account.id }

        var deletedCount = 0

        for (index, email) in accountEmails.enumerated() {
            syncProgress = Double(index) / Double(accountEmails.count)

            // Check if this email still exists in Gmail
            let exists = await checkEmailExists(messageId: email.messageId, accessToken: accessToken)

            if !exists {

                // Remove from the on-device index
                if email.isProcessedForAI {
                    RAGService.shared.removeSource(email.id.uuidString)
                }

                // Remove from local DB
                modelContext.delete(email)
                deletedCount += 1
            }
        }

        try modelContext.save()
        syncProgress = 1.0
        lastSyncSummary =
            deletedCount == 0
            ? "Checked \(accountEmails.count) saved emails · none deleted in Gmail"
            : "Removed \(deletedCount) email\(deletedCount == 1 ? "" : "s") deleted in Gmail"
    }

    /// Clear ALL emails from local DB and vector DB, then resync fresh
    func clearAllEmailsAndResync(for account: EmailAccount) async throws {
        guard account.isConnected else {
            throw EmailServiceError.accountNotConnected
        }
        guard !isSyncing else { return }

        isSyncing = true
        syncProgress = 0.0
        lastError = nil
        defer { isSyncing = false }

        // Step 1: Delete all local emails for this account
        let descriptor = FetchDescriptor<EmailMessage>()
        let allLocalEmails = try modelContext.fetch(descriptor)
        let accountEmails = allLocalEmails.filter { $0.account?.id == account.id }

        for (index, email) in accountEmails.enumerated() {
            syncProgress = Double(index) / Double(accountEmails.count) * 0.3

            // Remove from the on-device index if processed
            if email.isProcessedForAI {
                RAGService.shared.removeSource(email.id.uuidString)
            }

            // Delete from local DB
            modelContext.delete(email)
        }

        try modelContext.save()

        syncProgress = 0.4

        // Step 3: Resync fresh (isSyncing is already held by this method)
        try await runCancellableSync(for: account, limit: 100)

    }

    /// Check if an email exists in Gmail
    private func checkEmailExists(messageId: String, accessToken: String) async -> Bool {
        let url = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(messageId)?format=minimal")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        do {
            let (_, response) = try await NetworkAccess.shared.data(for: request)
            if let httpResponse = response as? HTTPURLResponse {
                // Only a definite "not found" means deleted. Auth errors, rate
                // limits and server errors must never delete the local copy.
                return !(httpResponse.statusCode == 404 || httpResponse.statusCode == 410)
            }
        } catch {
        }

        return true  // Assume exists if we can't check
    }

    /// Fetch up to `limit` of the newest messages, following page tokens.
    /// Skip deleted or malformed messages; surface connection and API failures.
    func fetchMessages(
        accessToken: String, limit: Int, query: String? = nil, trackProgress: Bool = true,
        excluding excludedIDs: Set<String> = [],
        transport: (URLRequest) async throws -> (Data, URLResponse) = { try await NetworkAccess.shared.data(for: $0) }
    ) async throws
        -> (messages: [GmailMessage], failedCount: Int)
    {
        guard limit > 0 else { return ([], 0) }
        try PrivacyPolicy.requireConnection()
        var ids: [String] = []
        var pageToken: String?
        var seenPageTokens = Set<String>()
        if trackProgress { syncStatus = "Getting message list…" }
        repeat {
            try Task.checkCancellation()
            var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
            components.queryItems = [URLQueryItem(name: "maxResults", value: String(min(limit - ids.count, 500)))]
            if let query { components.queryItems?.append(URLQueryItem(name: "q", value: query)) }
            if let pageToken { components.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            var listRequest = URLRequest(url: components.url!)
            listRequest.timeoutInterval = 15
            listRequest.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (listData, listResponse) = try await transport(listRequest)
            try Task.checkCancellation()
            try Self.validateGmailResponse(listResponse, data: listData)

            let page = try JSONDecoder().decode(GmailMessageList.self, from: listData)
            ids += (page.messages ?? []).map(\.id).filter { !excludedIDs.contains($0) }
            pageToken = page.nextPageToken
            if let pageToken, !seenPageTokens.insert(pageToken).inserted {
                throw EmailServiceError.fetchFailed
            }
        } while pageToken != nil && ids.count < limit

        var messages: [GmailMessage] = []
        var failedCount = 0
        let batch = ids.prefix(limit)
        for (index, id) in batch.enumerated() {
            try Task.checkCancellation()
            try PrivacyPolicy.requireConnection()
            if trackProgress { syncStatus = "Downloading \(index + 1) of \(batch.count) emails…" }
            let messageURL = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!.appendingPathComponent(id)
            var messageRequest = URLRequest(url: messageURL)
            messageRequest.timeoutInterval = 15
            messageRequest.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            do {
                let (messageData, response) = try await transport(messageRequest)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else { throw EmailServiceError.fetchFailed }
                if http.statusCode == 404 || http.statusCode == 410 {
                    failedCount += 1
                } else {
                    try Self.validateGmailResponse(http, data: messageData)
                    let detail = try JSONDecoder().decode(GmailMessageDetail.self, from: messageData)
                    messages.append(parseGmailMessage(detail))
                }
            } catch is DecodingError {
                failedCount += 1
            }
            if trackProgress { syncProgress = 0.65 * Double(index + 1) / Double(batch.count) }
        }
        return (messages, failedCount)
    }

    private static func validateGmailResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw EmailServiceError.fetchFailed }
        switch http.statusCode {
        case 200...299: return
        case 401: throw EmailServiceError.accessTokenRejected
        case 429, 500...599: throw EmailServiceError.gmailTemporarilyUnavailable
        case 403:
            let payload = try? JSONDecoder().decode(GmailAPIErrorEnvelope.self, from: data)
            let reasons = payload?.error.errors?.compactMap(\.reason) ?? []
            if reasons.contains("insufficientPermissions")
                || payload?.error.details?.contains(where: { $0.reason == "ACCESS_TOKEN_SCOPE_INSUFFICIENT" }) == true {
                throw EmailServiceError.reauthorizationRequired
            }
            if reasons.contains(where: { ["rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded"].contains($0) }) {
                throw EmailServiceError.gmailTemporarilyUnavailable
            }
            throw EmailServiceError.gmailAccessDenied
        default: throw EmailServiceError.fetchFailed
        }
    }

    private func parseGmailMessage(_ detail: GmailMessageDetail) -> GmailMessage {
        let headers = detail.payload.headers

        let subject = headers.first(where: { $0.name.lowercased() == "subject" })?.value ?? "(No Subject)"
        let from = headers.first(where: { $0.name.lowercased() == "from" })?.value ?? ""
        let to = headers.first(where: { $0.name.lowercased() == "to" })?.value.components(separatedBy: ",") ?? []

        let date: Date
        if let milliseconds = detail.internalDate.flatMap(Double.init) {
            date = Date(timeIntervalSince1970: milliseconds / 1000)
        } else if let dateString = headers.first(where: { $0.name.lowercased() == "date" })?.value {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
            date = formatter.date(from: dateString) ?? Date()
        } else {
            date = Date()
        }

        // Extract and decode body from Gmail API
        // Gmail can put body in: payload.body.data OR payload.parts[].body.data
        let rawBody = extractEmailBody(from: detail.payload)
        let cleanedBody = rawBody?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = cleanedBody.isEmpty ? Self.cleanEmailBody(detail.snippet, isHTML: true) : cleanedBody

        let isRead = !detail.labelIds.contains("UNREAD")

        return GmailMessage(
            id: detail.id,
            threadId: detail.threadId,
            subject: subject,
            from: from,
            fromName: nil,
            to: to,
            body: body,
            snippet: detail.snippet,
            isHTML: detail.payload.mimeType?.contains("html") ?? false,
            date: date,
            isRead: isRead,
            labels: detail.labelIds,
            hasAttachments: detail.payload.parts?.contains(where: { $0.filename != nil && !$0.filename!.isEmpty })
                ?? false
        )
    }

    /// Prefer inline plain text, including nested multipart alternatives. Skip attachments.
    private func extractEmailBody(from payload: GmailPayload) -> String? {
        if let text = payload.body.data?.base64URLDecoded(), !text.isEmpty {
            let isPlain = payload.mimeType == "text/plain"
            return Self.cleanEmailBody(text, isHTML: !isPlain)
        }
        let parts = payload.parts ?? []
        if let plain = inlineText(in: parts, mimeType: "text/plain") {
            let cleaned = Self.cleanEmailBody(plain, isHTML: false)
            if !cleaned.isEmpty { return cleaned }
        }
        return inlineText(in: parts, mimeType: "text/html").map { Self.cleanEmailBody($0, isHTML: true) }
    }

    private func inlineText(in parts: [GmailPart], mimeType: String) -> String? {
        for part in parts where part.filename?.isEmpty != false {
            if part.mimeType == mimeType,
               let text = part.body?.data?.base64URLDecoded(), !text.isEmpty { return text }
            if let nested = part.parts, let text = inlineText(in: nested, mimeType: mimeType) { return text }
        }
        return nil
    }

    /// Removes HTML, embedded `<style>`/`<script>`/`<head>` blocks, zero-width spacer chars, and noisy long URLs.
    static func cleanEmailBody(_ raw: String, isHTML: Bool) -> String {
        var text = raw
        if isHTML {
            for block in [
                #"(?is)<head\b[^>]*>.*?</head>"#,
                #"(?is)<style\b[^>]*>.*?</style>"#,
                #"(?is)<script\b[^>]*>.*?</script>"#,
                #"(?is)<!--.*?-->"#,
            ] {
                text = text.replacingOccurrences(of: block, with: " ", options: .regularExpression)
            }
            text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            for (entity, replacement) in [
                ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
                ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
                ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&rdquo;", "”"), ("&ldquo;", "“"),
                ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"),
            ] {
                text = text.replacingOccurrences(of: entity, with: replacement)
            }
        }
        for invisible in ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}", "\u{034F}", "\u{00AD}"] {
            text = text.replacingOccurrences(of: invisible, with: "")
        }
        text = text.replacingOccurrences(of: #"https?://\S{50,}"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refreshAccessToken(
        for account: EmailAccount, transport: Transport = { try await NetworkAccess.shared.data(for: $0) }
    ) async throws {
        try PrivacyPolicy.requireConnection()
        let refreshToken: String
        do { refreshToken = try account.getRefreshToken() }
        catch KeychainError.tokenNotFound { throw EmailServiceError.reauthorizationRequired }

        var request = URLRequest(url: URL(string: gmailTokenURL)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let bodyParams = [
            "refresh_token": refreshToken,
            "client_id": gmailClientId,
            "grant_type": "refresh_token",
        ]

        var form = URLComponents()
        form.queryItems = bodyParams.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)

        let (data, response) = try await transport(request)
        try Task.checkCancellation()
        try PrivacyPolicy.requireConnection()

        guard let httpResponse = response as? HTTPURLResponse,
            (200...299).contains(httpResponse.statusCode)
        else {
            let oauthError = try? JSONDecoder().decode(OAuthRefreshError.self, from: data)
            if oauthError?.error == "invalid_grant" { throw EmailServiceError.reauthorizationRequired }
            if let status = (response as? HTTPURLResponse)?.statusCode, status == 429 || status >= 500 {
                throw EmailServiceError.gmailTemporarilyUnavailable
            }
            throw EmailServiceError.tokenRefreshFailed
        }

        let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
        try Task.checkCancellation()
        guard account.isConnected else { throw EmailServiceError.accountNotConnected }

        // Save new access token to Keychain
        try account.saveTokens(accessToken: tokenResponse.accessToken, refreshToken: tokenResponse.refreshToken, idToken: nil)

        // Update expiry date
        account.tokenExpiryDate = Date().addingTimeInterval(TimeInterval(tokenResponse.expiresIn))
        account.updatedAt = Date()

        try modelContext.save()
    }

    // MARK: - Disconnect

    func disconnectAccount(_ account: EmailAccount) throws {
        account.isConnected = false
        account.tokenExpiryDate = nil
        account.updatedAt = Date()

        // Delete tokens from Keychain
        try account.deleteTokens()

        try modelContext.save()
    }
}

// MARK: - ASWebAuthenticationPresentationContextProviding

extension EmailService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        return ASPresentationAnchor()
    }
}

// MARK: - Supporting Types

struct TokenResponse: Codable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int
    let tokenType: String
    let idToken: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case tokenType = "token_type"
        case idToken = "id_token"
    }
}

struct UserInfo: Codable {
    let email: String
}

struct GmailMessageList: Codable {
    let messages: [GmailMessageItem]?
    let nextPageToken: String?
}

struct GmailMessageItem: Codable {
    let id: String
    let threadId: String
}

struct GmailMessageDetail: Codable {
    let id: String
    let threadId: String
    let labelIds: [String]
    let snippet: String
    let payload: GmailPayload
    let internalDate: String?
}

struct GmailPayload: Codable {
    let headers: [GmailHeader]
    let body: GmailBody
    let mimeType: String?
    let parts: [GmailPart]?
}

struct GmailHeader: Codable {
    let name: String
    let value: String
}

struct GmailBody: Codable {
    let data: String?
}

struct GmailPart: Codable {
    let mimeType: String?
    let filename: String?
    let body: GmailBody?
    let parts: [GmailPart]?
}

struct GmailMessage {
    let id: String
    let threadId: String
    let subject: String
    let from: String
    let fromName: String?
    let to: [String]
    let body: String
    let snippet: String
    let isHTML: Bool
    let date: Date
    let isRead: Bool
    let labels: [String]
    let hasAttachments: Bool
}

enum EmailServiceError: LocalizedError {
    case invalidURL
    case authorizationFailed
    case tokenExchangeFailed
    case tokenRefreshFailed
    case userInfoFailed
    case accountNotConnected
    case noRefreshToken
    case fetchFailed
    case accessTokenRejected
    case reauthorizationRequired
    case gmailAccessDenied
    case gmailTemporarilyUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL"
        case .authorizationFailed:
            return "Authorization failed"
        case .tokenExchangeFailed:
            return "Failed to exchange authorization code for tokens"
        case .tokenRefreshFailed:
            return "Failed to refresh access token"
        case .userInfoFailed:
            return "Failed to fetch user information"
        case .accountNotConnected:
            return "Email account is not connected"
        case .noRefreshToken:
            return "No refresh token available"
        case .fetchFailed:
            return "Failed to fetch emails"
        case .accessTokenRejected, .reauthorizationRequired:
            return "Gmail needs you to sign in again. Open Settings → Email Accounts, select your Gmail account, and tap Reconnect Gmail."
        case .gmailAccessDenied:
            return "Google denied this Gmail request. Check that your account is allowed to use Fibo and that Gmail read access was granted."
        case .gmailTemporarilyUnavailable:
            return "Gmail is temporarily unavailable or rate-limited. Try again in a moment."
        }
    }
}

/// Maps connector errors to messages the assistant can explain to the user.
enum GmailChatFailure {
    static let strictLocal = "Strict Local is on, so I couldn't check Gmail."
    static let notConnected = "Connect Gmail in Settings → Email Accounts to search your inbox."
    static let offline = "I couldn’t reach Gmail. Check your internet connection and try again."
    static let unavailable = "I couldn't check Gmail right now. Check your connection or reconnect Gmail in Settings."
    private static let savedMailNotice = " I’m using saved emails, which may be out of date."

    static func reply(for error: Error) -> String {
        switch error {
        case is PrivacyPolicy.PolicyError: return strictLocal
        case EmailServiceError.accountNotConnected: return notConnected
        case EmailServiceError.reauthorizationRequired, EmailServiceError.gmailAccessDenied,
             EmailServiceError.gmailTemporarilyUnavailable: return error.localizedDescription
        case let urlError as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(urlError.code):
            return offline
        case let keychainError as KeychainError: return keychainError.localizedDescription
        default: return unavailable
        }
    }

    static func withSavedMailNotice(_ reply: String) -> String {
        reply + savedMailNotice + "\n\n"
    }

}

private struct OAuthRefreshError: Decodable {
    let error: String
}

private struct GmailAPIErrorEnvelope: Decodable {
    struct Failure: Decodable {
        struct Detail: Decodable { let reason: String? }
        let errors: [Detail]?
        let details: [Detail]?
    }
    let error: Failure
}

// MARK: - Data Extension for PKCE

extension Data {
    func base64URLEncoded() -> String {
        return base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - String Extension for Base64URL Decoding

extension String {
    func base64URLDecoded() -> String? {
        // Convert base64url to base64
        var base64 =
            self
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        // Add padding if needed
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }

        // Decode base64
        guard let data = Data(base64Encoded: base64),
            let decodedString = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        return decodedString
    }
}
