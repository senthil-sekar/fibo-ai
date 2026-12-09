//
//  DriveService.swift
//  Fibo
//
//  Google Drive integration service for fetching and processing documents
//

import Foundation
import SwiftData
import AuthenticationServices
import CommonCrypto
import PDFKit
import CryptoKit

@MainActor
class DriveService: NSObject, ObservableObject {
    static let shared = DriveService()
    
    // MARK: - Published Properties
    @Published var isAuthenticated = false
    @Published var isLoading = false
    @Published var lastError: String?
    @Published var syncStatus: String = ""
    /// True while an import batch runs; a second batch is refused rather than
    /// racing the first and double-indexing files.
    @Published private(set) var isImporting = false
    @Published private(set) var importProgress: (current: Int, total: Int) = (0, 0)
    @Published private(set) var lastImportHadFailures = false
    @Published var currentFolder: DriveFolder = .root
    @Published var files: [DriveFileItem] = []
    
    // MARK: - Private Properties
    private var accessToken: String?
    private var refreshToken: String?
    
    // OAuth Configuration - sourced from Config.local.xcconfig via Configuration.GoogleOAuth
    private let clientId = Configuration.GoogleOAuth.clientID
    private let redirectUri = Configuration.GoogleOAuth.driveRedirectURI
    private let scope = "https://www.googleapis.com/auth/drive.readonly"
    
    private let tokenKey = "google_drive_token"
    private let refreshTokenKey = "google_drive_refresh_token"
    
    // PKCE code verifier for secure OAuth
    private var codeVerifier: String?
    
    // MARK: - Initialization
    override init() {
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
        try PrivacyPolicy.requireConnection()
        guard !clientId.isEmpty else {
            throw DriveError.configurationMissing("Google OAuth Client ID not configured")
        }
        
        // Generate PKCE code verifier and challenge
        codeVerifier = generateCodeVerifier()
        let codeChallenge = generateCodeChallenge(from: codeVerifier!)
        
        // Build OAuth URL with PKCE
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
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
            ) { callbackURL, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                
                guard let callbackURL = callbackURL,
                      let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                      let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
                    continuation.resume(throwing: DriveError.authenticationFailed("No authorization code received"))
                    return
                }
                
                continuation.resume(returning: code)
            }
            
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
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
        
        accessToken = tokenResponse.access_token
        refreshToken = tokenResponse.refresh_token
        
        saveTokens()
    }
    
    func disconnect() {
        accessToken = nil
        refreshToken = nil
        isAuthenticated = false
        files = []
        
        UserDefaults.standard.removeObject(forKey: tokenKey)
        UserDefaults.standard.removeObject(forKey: refreshTokenKey)
    }
    
    private func loadSavedToken() {
        accessToken = UserDefaults.standard.string(forKey: tokenKey)
        refreshToken = UserDefaults.standard.string(forKey: refreshTokenKey)
        isAuthenticated = accessToken != nil
    }
    
    private func saveTokens() {
        if let accessToken = accessToken {
            UserDefaults.standard.set(accessToken, forKey: tokenKey)
        }
        if let refreshToken = refreshToken {
            UserDefaults.standard.set(refreshToken, forKey: refreshTokenKey)
        }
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
        accessToken = tokenResponse.access_token
        saveTokens()
    }
    
    // MARK: - File Operations
    
    func listFiles(folderId: String = "root") async throws -> [DriveFileItem] {
        guard let accessToken = accessToken else {
            throw DriveError.notAuthenticated
        }
        
        isLoading = true
        defer { isLoading = false }
        
        var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        
        let query = "'\(folderId)' in parents and trashed = false"
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: "files(id,name,mimeType,size,modifiedTime,webViewLink,parents)"),
            URLQueryItem(name: "pageSize", value: "100"),
            URLQueryItem(name: "orderBy", value: "folder,name")
        ]
        
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        do {
            let (data, response) = try await NetworkAccess.shared.data(for: request)
            
            // Debug: Print the response
            
            if let httpResponse = response as? HTTPURLResponse {
                
                if httpResponse.statusCode == 401 {
                    // Token expired, try refresh
                    try await refreshAccessToken()
                    return try await listFiles(folderId: folderId)
                }
                
                if httpResponse.statusCode != 200 {
                    // Try to parse error response
                    if let errorJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let error = errorJson["error"] as? [String: Any],
                       let message = error["message"] as? String {
                        throw DriveError.authenticationFailed(message)
                    }
                    throw DriveError.authenticationFailed("HTTP \(httpResponse.statusCode)")
                }
            }
            
            let decoder = JSONDecoder()
            let filesResponse = try decoder.decode(DriveFilesResponse.self, from: data)
            
            let items = (filesResponse.files ?? []).map { file in
                DriveFileItem(
                    id: file.id,
                    name: file.name,
                    mimeType: file.mimeType,
                    size: Int64(file.size ?? "0") ?? 0,
                    modifiedTime: ISO8601DateFormatter().date(from: file.modifiedTime ?? "") ?? Date(),
                    webViewLink: file.webViewLink
                )
            }
            
            files = items
            return items
            
        } catch let decodingError as DecodingError {
            lastError = "Failed to parse Drive response"
            throw DriveError.processingFailed("JSON decoding failed: \(decodingError.localizedDescription)")
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }
    
    func downloadFile(fileId: String) async throws -> Data {
        guard let accessToken = accessToken else {
            throw DriveError.notAuthenticated
        }
        
        // First get file metadata to check mime type
        let metadataURL = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)?fields=mimeType,name")!
        var metadataRequest = URLRequest(url: metadataURL)
        metadataRequest.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        let (metadataData, _) = try await NetworkAccess.shared.data(for: metadataRequest)
        let metadata = try JSONDecoder().decode(DriveFileMetadata.self, from: metadataData)
        
        // Determine download URL based on file type
        let downloadURL: URL
        
        if metadata.mimeType.starts(with: "application/vnd.google-apps.") {
            // Google Docs need to be exported
            let exportMimeType: String
            switch metadata.mimeType {
            case "application/vnd.google-apps.document":
                exportMimeType = "application/pdf"
            case "application/vnd.google-apps.spreadsheet":
                exportMimeType = "text/csv"
            case "application/vnd.google-apps.presentation":
                exportMimeType = "application/pdf"
            default:
                exportMimeType = "text/plain"
            }
            
            var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files/\(fileId)/export")!
            components.queryItems = [URLQueryItem(name: "mimeType", value: exportMimeType)]
            downloadURL = components.url!
        } else {
            // Regular files can be downloaded directly
            downloadURL = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)?alt=media")!
        }
        
        var request = URLRequest(url: downloadURL)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        let (data, response) = try await NetworkAccess.shared.data(for: request)
        
        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 401 {
            try await refreshAccessToken()
            return try await downloadFile(fileId: fileId)
        }

        // Never treat an error body (e.g. a 403/404 JSON payload) as file contents.
        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw DriveError.downloadFailed("HTTP \(httpResponse.statusCode)")
        }

        return data
    }
    
    // MARK: - Import into the local library

    enum ImportOutcome {
        case indexed(chunks: Int)
        case noText
        case failed(String)
    }

    struct ImportSummary {
        var indexed = 0
        var noText = 0
        var failed = 0

        var text: String {
            var parts = ["Indexed \(indexed)"]
            if noText > 0 { parts.append("\(noText) with no readable text") }
            if failed > 0 { parts.append("\(failed) failed") }
            return parts.joined(separator: " · ")
        }
    }

    /// Import several files one after another, with progress and a summary.
    /// Returns `nil` (and does nothing) if an import is already running.
    @discardableResult
    func importDocuments(_ files: [DriveFileItem], into context: ModelContext) async -> ImportSummary? {
        guard !isImporting else { return nil }
        isImporting = true
        defer { isImporting = false }

        let candidates = files.filter { !$0.isFolder && $0.isSupported }
        importProgress = (0, candidates.count)
        var summary = ImportSummary()
        for file in candidates {
            switch await importDocument(file, into: context) {
            case .indexed: summary.indexed += 1
            case .noText: summary.noText += 1
            case .failed: summary.failed += 1
            }
            importProgress.current += 1
        }
        lastImportHadFailures = summary.failed > 0
        syncStatus = summary.text
        return summary
    }

    /// Download one file, extract its text on-device, index it, and keep a
    /// durable local record. Re-importing a file updates its existing record
    /// (keyed by Drive file ID) instead of creating a duplicate, and its search
    /// chunks are replaced, not appended.
    func importDocument(_ file: DriveFileItem, into context: ModelContext) async -> ImportOutcome {
        let record = Self.record(for: file, in: context)

        do {
            syncStatus = "Downloading \(file.name)…"
            let data = try await downloadFile(fileId: file.id)

            syncStatus = "Reading \(file.name)…"
            let text = try await DocumentCapture.extract(data: data, mimeType: Self.exportedMimeType(for: file.mimeType))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            record.processedAt = Date()
            guard !text.isEmpty else {
                // A new empty scan must not destroy a previously searchable local copy.
                record.lastError = "No readable text in this version; previous local text and index were kept."
                try context.save()
                syncStatus = record.lastError ?? "No readable text"
                return .noText
            }

            let originalName = "drive-" + SHA256.hash(data: Data(file.id.utf8) + data).map { String(format: "%02x", $0) }.joined()
            try FileManager.default.createDirectory(at: DataProtection.sourceDirectory, withIntermediateDirectories: true)
            try DataProtection.write(data, to: DataProtection.sourceDirectory.appendingPathComponent(originalName))
            let oldOriginal = record.localOriginalName
            record.localOriginalName = originalName
            record.origin = "Google Drive"
            // Save the text first: if indexing fails, it can be retried offline.

            record.extractedText = text
            record.isProcessedForAI = false
            try context.save()
            if let oldOriginal, oldOriginal != originalName {
                try? FileManager.default.removeItem(at: DataProtection.sourceDirectory.appendingPathComponent(oldOriginal))
            }

            syncStatus = "Indexing \(file.name)…"
            guard let source = IndexSource(document: record) else { return .noText }
            record.chunksCount = try await RAGService.shared.index(source)
            record.markIndexed()
            try? context.save()
            syncStatus = "Indexed \(file.name)"
            return .indexed(chunks: record.chunksCount)
        } catch {
            // Any chunks from an earlier successful import stay searchable.
            record.lastError = error.localizedDescription
            try? context.save()
            syncStatus = "Couldn't import \(file.name): \(error.localizedDescription)"
            return .failed(error.localizedDescription)
        }
    }

    /// The existing record for a Drive file, refreshed from its metadata, or a new one.
    private static func record(for file: DriveFileItem, in context: ModelContext) -> DriveDocument {
        let fileId = file.id
        let descriptor = FetchDescriptor<DriveDocument>(predicate: #Predicate { $0.fileId == fileId })
        let record: DriveDocument
        if let existing = try? context.fetch(descriptor).first {
            record = existing
        } else {
            record = DriveDocument(fileId: file.id, name: file.name, mimeType: file.mimeType)
            context.insert(record)
        }
        record.name = file.name
        record.mimeType = file.mimeType
        record.size = file.size
        record.modifiedTime = file.modifiedTime
        record.webViewLink = file.webViewLink
        return record
    }

    /// Google-native files are exported (see `downloadFile`); map them to the
    /// format we actually receive.
    private static func exportedMimeType(for mimeType: String) -> String {
        switch mimeType {
        case "application/vnd.google-apps.document", "application/vnd.google-apps.presentation":
            return "application/pdf"
        case "application/vnd.google-apps.spreadsheet":
            return "text/csv"
        default:
            return mimeType
        }
    }

    /// Extract plain text from a downloaded document. PDFs (incl. exported Google
    /// Docs/Slides) are parsed with PDFKit; text/CSV/Markdown are decoded directly.
    /// Binary formats like .docx aren't extractable on-device without extra
    /// dependencies and are skipped.
    private static func extractText(from data: Data, mimeType: String) -> String {
        if mimeType.contains("pdf") {
            guard let doc = PDFDocument(data: data) else { return "" }
            var text = ""
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i), let s = page.string {
                    text += s + "\n"
                }
            }
            return text
        }
        if mimeType.hasPrefix("text/") || mimeType.contains("csv") || mimeType.contains("markdown") {
            return String(data: data, encoding: .utf8) ?? ""
        }
        // Unsupported binary format (e.g. .docx) — skip rather than index garbage.
        return ""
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

struct DriveFilesResponse: Codable {
    let files: [DriveFile]?
    
    // Handle case where "files" key might be missing
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        files = try container.decodeIfPresent([DriveFile].self, forKey: .files)
    }
    
    enum CodingKeys: String, CodingKey {
        case files
    }
}

struct DriveFile: Codable {
    let id: String
    let name: String
    let mimeType: String
    let size: String?
    let modifiedTime: String?
    let webViewLink: String?
    let parents: [String]?
}

struct DriveFileMetadata: Codable {
    let mimeType: String
    let name: String
}

struct DriveFileItem: Identifiable {
    let id: String
    let name: String
    let mimeType: String
    let size: Int64
    let modifiedTime: Date
    let webViewLink: String?
    
    var isFolder: Bool {
        mimeType == "application/vnd.google-apps.folder"
    }
    
    var isSupported: Bool {
        DriveFormats.isSupported(mimeType)
    }
    
    var iconName: String {
        switch mimeType {
        case "application/pdf":
            return "doc.fill"
        case "application/vnd.google-apps.document",
             "application/vnd.openxmlformats-officedocument.wordprocessingml.document":
            return "doc.text.fill"
        case "application/vnd.google-apps.spreadsheet":
            return "tablecells.fill"
        case "text/plain", "text/markdown":
            return "doc.plaintext.fill"
        case "application/vnd.google-apps.folder":
            return "folder.fill"
        default:
            return "doc"
        }
    }
    
    var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
}

struct DocumentUpsertResponse: Codable {
    let success: Bool
    let message: String
    let chunks_created: Int
    let filename: String?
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
