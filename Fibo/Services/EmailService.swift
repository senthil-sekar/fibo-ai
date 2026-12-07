//
//  EmailService.swift
//  Fibo
//
//  Created with AI assistance
//

import Foundation
import SwiftUI
import AuthenticationServices
import SwiftData
import CommonCrypto

@MainActor
class EmailService: NSObject, ObservableObject {
    @Published var isConnecting: Bool = false
    @Published var isSyncing: Bool = false
    @Published var syncProgress: Double = 0.0
    @Published var lastError: String?
    @Published var autoSyncEnabled: Bool = true 
    @Published var lastAutoSync: Date?
    /// Plain-language result of the most recent sync, shown in the email list.
    @Published var lastSyncSummary: String?
    
    private var modelContext: ModelContext
    private var authSession: ASWebAuthenticationSession?
    private var codeVerifier: String?
    private var autoSyncTimer: Timer?
    
    // Auto-sync interval (5 minutes)
    private let autoSyncInterval: TimeInterval = 5 * 60
    
    // Gmail OAuth Configuration - sourced from Config.local.xcconfig via Configuration.GoogleOAuth
    private let gmailClientId = Configuration.GoogleOAuth.clientID
    private let gmailRedirectURI = Configuration.GoogleOAuth.appRedirectURI
    private let gmailAuthURL = "https://accounts.google.com/o/oauth2/v2/auth"
    private let gmailTokenURL = "https://oauth2.googleapis.com/token"
    private let gmailScope = "https://www.googleapis.com/auth/gmail.readonly https://www.googleapis.com/auth/userinfo.email openid"
    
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
    
    // MARK: - Auto Sync
    
    /// Start auto-sync timer for an account
    func startAutoSync(for account: EmailAccount) {
        guard autoSyncEnabled else { return }
        
        stopAutoSync()
        
        print("🔄 Starting auto-sync (every \(Int(autoSyncInterval/60)) minutes)")
        
        // Capture account ID to avoid Sendable issues
        let accountId = account.id
        
        autoSyncTimer = Timer.scheduledTimer(withTimeInterval: autoSyncInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isSyncing else { return }
                
                // Re-fetch account from database
                let descriptor = FetchDescriptor<EmailAccount>()
                guard let accounts = try? self.modelContext.fetch(descriptor),
                      let currentAccount = accounts.first(where: { $0.id == accountId }) else {
                    return
                }
                
                print("⏰ Auto-sync triggered")
                try? await self.syncEmails(for: currentAccount, limit: 100)
                self.lastAutoSync = Date()
            }
        }
        
        // Run immediately on first start
        Task {
            try? await syncEmails(for: account, limit: 100)
            lastAutoSync = Date()
        }
    }
    
    /// Stop auto-sync timer
    func stopAutoSync() {
        autoSyncTimer?.invalidate()
        autoSyncTimer = nil
    }
    
    /// Toggle auto-sync on/off
    func toggleAutoSync(for account: EmailAccount) {
        autoSyncEnabled.toggle()
        if autoSyncEnabled {
            startAutoSync(for: account)
        } else {
            stopAutoSync()
        }
    }
    
    // MARK: - Configuration Validation
    
    func isConfigured() -> Bool {
        return !gmailClientId.isEmpty && gmailClientId.contains("apps.googleusercontent.com")
    }
    
    // MARK: - OAuth Authentication with PKCE
    
    func connectGmailAccount(presentationAnchor: ASPresentationAnchor) async throws -> EmailAccount {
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
            
            // Step 4: Create and save account
            let account = EmailAccount(
                email: userEmail,
                provider: .gmail,
                displayName: userEmail,
                isConnected: true,
                tokenExpiryDate: Date().addingTimeInterval(TimeInterval(tokens.expiresIn))
            )
            
            // Step 5: Save tokens securely in Keychain
            try account.saveTokens(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                idToken: tokens.idToken
            )
            
            modelContext.insert(account)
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
    
    private func getAuthorizationCode(presentationAnchor: ASPresentationAnchor, codeChallenge: String) async throws -> String {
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
                URLQueryItem(name: "code_challenge_method", value: "S256")
            ]
            
            guard let authURL = components.url else {
                continuation.resume(throwing: EmailServiceError.invalidURL)
                return
            }
            
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: "com.fibo.app"
            ) { callbackURL, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                
                guard let callbackURL = callbackURL,
                      let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                      let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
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
            "code_verifier": codeVerifier
        ]
        
        request.httpBody = bodyParams
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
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
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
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
              let email = json["email"] as? String else {
            return nil
        }
        
        return email
    }
    
    // MARK: - Email Syncing
    
    /// Process existing emails that are already in the local database and send them to the backend
    func processExistingEmails(for account: EmailAccount, limit: Int? = nil) async throws {
        print("🔄 Processing existing emails for AI indexing...")
        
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
        
        print("📧 Found \(emails.count) unprocessed emails to index")
        
        guard !emails.isEmpty else {
            print("✅ All emails already processed!")
            return
        }
        
        for (index, emailMessage) in emails.enumerated() {
            // Embed + store locally (no backend).
            do {
                try await RAGService.shared.index(IndexSource(email: emailMessage))
                emailMessage.isProcessedForAI = true
                try modelContext.save()
            } catch {
                print("❌ Failed to index email \(index + 1)/\(emails.count): \(error.localizedDescription)")
            }

            syncProgress = Double(index + 1) / Double(emails.count)
        }
        
        print("✨ Finished processing \(emails.count) emails")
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
        isSyncing = true
        defer { isSyncing = false }
        try await runSync(for: account, limit: limit)
    }

    private func runSync(for account: EmailAccount, limit: Int) async throws {
        guard account.isConnected else {
            throw EmailServiceError.accountNotConnected
        }

        syncProgress = 0.0
        lastError = nil

        do {
            // Refresh token if needed
            if let expiryDate = account.tokenExpiryDate, expiryDate < Date() {
                try await refreshAccessToken(for: account)
            }

            let accessToken = try account.getAccessToken()

            let fetch = try await fetchMessages(accessToken: accessToken, limit: limit)
            syncProgress = 0.3

            // Skip anything already stored for this account, and any repeat
            // within this batch.
            let descriptor = FetchDescriptor<EmailMessage>()
            let existingEmails = try modelContext.fetch(descriptor)
            var knownIds = Set(existingEmails.filter { $0.account?.id == account.id }.map { $0.messageId })
            var newMessages: [GmailMessage] = []
            for message in fetch.messages where knownIds.insert(message.id).inserted {
                newMessages.append(message)
            }
            syncProgress = 0.4

            var indexFailed = 0
            for (index, message) in newMessages.enumerated() {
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
                    print("❌ Failed to index email \(index + 1)/\(newMessages.count): \(error.localizedDescription)")
                }

                syncProgress = 0.4 + (Double(index + 1) / Double(max(newMessages.count, 1))) * 0.5
            }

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
            print("❌ Email sync failed: \(error.localizedDescription)")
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
        
        print("🧹 Starting full email cleanup...")
        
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
        
        print("📧 Checking \(accountEmails.count) local emails against Gmail...")
        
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
        lastSyncSummary = deletedCount == 0
            ? "Checked \(accountEmails.count) saved emails · none deleted in Gmail"
            : "Removed \(deletedCount) email\(deletedCount == 1 ? "" : "s") deleted in Gmail"
        print("🧹 Cleanup complete: Removed \(deletedCount) deleted emails")
    }
    
    /// Clear ALL emails from local DB and vector DB, then resync fresh
    func clearAllEmailsAndResync(for account: EmailAccount) async throws {
        guard account.isConnected else {
            throw EmailServiceError.accountNotConnected
        }
        guard !isSyncing else { return }
        
        print("🗑️ Clearing all emails and resyncing fresh...")
        
        isSyncing = true
        syncProgress = 0.0
        lastError = nil
        defer { isSyncing = false }
        
        // Step 1: Delete all local emails for this account
        let descriptor = FetchDescriptor<EmailMessage>()
        let allLocalEmails = try modelContext.fetch(descriptor)
        let accountEmails = allLocalEmails.filter { $0.account?.id == account.id }

        print("🗑️ Deleting \(accountEmails.count) local emails...")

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
        print("✅ Cleared all local emails and their indexed chunks")

        syncProgress = 0.4
        
        // Step 3: Resync fresh (isSyncing is already held by this method)
        print("🔄 Resyncing emails fresh...")
        try await runSync(for: account, limit: 100)
        
        print("✨ Clear and resync complete!")
    }
    
    /// Check if an email exists in Gmail
    private func checkEmailExists(messageId: String, accessToken: String) async -> Bool {
        let url = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(messageId)?format=minimal")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let httpResponse = response as? HTTPURLResponse {
                // Only a definite "not found" means deleted. Auth errors, rate
                // limits and server errors must never delete the local copy.
                return !(httpResponse.statusCode == 404 || httpResponse.statusCode == 410)
            }
        } catch {
            print("    ⚠️ Error checking email \(messageId): \(error.localizedDescription)")
        }
        
        return true // Assume exists if we can't check
    }
    
    /// Fetch up to `limit` of the newest messages, following page tokens.
    /// A message whose details can't be downloaded is counted and skipped
    /// instead of aborting the whole sync.
    private func fetchMessages(accessToken: String, limit: Int) async throws
        -> (messages: [GmailMessage], failedCount: Int) {
        var ids: [String] = []
        var pageToken: String?
        repeat {
            var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
            components.queryItems = [URLQueryItem(name: "maxResults", value: String(min(limit - ids.count, 500)))]
            if let pageToken { components.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            var listRequest = URLRequest(url: components.url!)
            listRequest.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (listData, listResponse) = try await URLSession.shared.data(for: listRequest)
            guard let httpResponse = listResponse as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                if let errorJson = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
                   let error = errorJson["error"] as? [String: Any],
                   let message = error["message"] as? String {
                    print("Gmail API Error: \(message)")
                }
                throw EmailServiceError.fetchFailed
            }

            let page = try JSONDecoder().decode(GmailMessageList.self, from: listData)
            ids += (page.messages ?? []).map(\.id)
            pageToken = page.nextPageToken
        } while pageToken != nil && ids.count < limit

        var messages: [GmailMessage] = []
        var failedCount = 0
        for id in ids.prefix(limit) {
            let messageURL = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(id)")!
            var messageRequest = URLRequest(url: messageURL)
            messageRequest.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            do {
                let (messageData, response) = try await URLSession.shared.data(for: messageRequest)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw EmailServiceError.fetchFailed
                }
                let detail = try JSONDecoder().decode(GmailMessageDetail.self, from: messageData)
                messages.append(parseGmailMessage(detail))
            } catch {
                failedCount += 1
            }
        }
        return (messages, failedCount)
    }
    
    private func parseGmailMessage(_ detail: GmailMessageDetail) -> GmailMessage {
        let headers = detail.payload.headers
        
        let subject = headers.first(where: { $0.name.lowercased() == "subject" })?.value ?? "(No Subject)"
        let from = headers.first(where: { $0.name.lowercased() == "from" })?.value ?? ""
        let to = headers.first(where: { $0.name.lowercased() == "to" })?.value.components(separatedBy: ",") ?? []
        
        let date: Date
        if let dateString = headers.first(where: { $0.name.lowercased() == "date" })?.value {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
            date = formatter.date(from: dateString) ?? Date()
        } else {
            date = Date()
        }
        
        // Extract and decode body from Gmail API
        // Gmail can put body in: payload.body.data OR payload.parts[].body.data
        let body = extractEmailBody(from: detail.payload) ?? detail.snippet
        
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
            hasAttachments: detail.payload.parts?.contains(where: { $0.filename != nil && !$0.filename!.isEmpty }) ?? false
        )
    }
    
    /// Extracts and decodes email body from Gmail payload
    /// Gmail stores body either in payload.body.data or in nested payload.parts
    private func extractEmailBody(from payload: GmailPayload) -> String? {
        // First try: direct body data
        if let bodyData = payload.body.data, !bodyData.isEmpty {
            if let decoded = bodyData.base64URLDecoded() {
                return stripHTML(decoded)
            }
        }
        
        // Second try: look in parts (multipart emails)
        if let parts = payload.parts {
            // Prefer plain text over HTML
            for part in parts {
                if let mimeType = part.mimeType, mimeType == "text/plain" {
                    if let data = part.body?.data, !data.isEmpty {
                        if let decoded = data.base64URLDecoded() {
                            return decoded
                        }
                    }
                }
            }
            
            // Fall back to HTML if no plain text
            for part in parts {
                if let mimeType = part.mimeType, mimeType == "text/html" {
                    if let data = part.body?.data, !data.isEmpty {
                        if let decoded = data.base64URLDecoded() {
                            return stripHTML(decoded)
                        }
                    }
                }
            }
            
            // Try any part with body data
            for part in parts {
                if let data = part.body?.data, !data.isEmpty {
                    if let decoded = data.base64URLDecoded() {
                        return stripHTML(decoded)
                    }
                }
            }
        }
        
        return nil
    }
    
    /// Strips HTML tags from content for better AI processing
    private func stripHTML(_ html: String) -> String {
        // Remove HTML tags
        var text = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        // Replace HTML entities
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        text = text.replacingOccurrences(of: "&#39;", with: "'")
        // Collapse multiple whitespaces
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private func refreshAccessToken(for account: EmailAccount) async throws {
        let refreshToken = try account.getRefreshToken()
        
        var request = URLRequest(url: URL(string: gmailTokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        
        let bodyParams = [
            "refresh_token": refreshToken,
            "client_id": gmailClientId,
            "grant_type": "refresh_token"
        ]
        
        request.httpBody = bodyParams
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw EmailServiceError.tokenRefreshFailed
        }
        
        let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
        
        // Save new access token to Keychain
        try KeychainService.shared.saveToken(
            tokenResponse.accessToken,
            for: account.email,
            type: .accessToken
        )
        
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
        }
    }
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
        var base64 = self
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        
        // Add padding if needed
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        
        // Decode base64
        guard let data = Data(base64Encoded: base64),
              let decodedString = String(data: data, encoding: .utf8) else {
            return nil
        }
        
        return decodedString
    }
}
