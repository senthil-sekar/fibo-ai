import Foundation
import LocalAuthentication
import SwiftUI

/// Network access is denied at the service boundary, including direct provider calls.
enum PrivacyPolicy {
    static let strictLocalKey = "strictLocalMode"
    static let strictLocalDefault = false

    static var isStrict: Bool {
        (UserDefaults.standard.object(forKey: strictLocalKey) as? Bool) ?? strictLocalDefault
    }
    static func requireConnection() throws {
        if isStrict { throw PolicyError.localOnly }
    }
    enum PolicyError: LocalizedError {
        case localOnly
        var errorDescription: String? {
            "Strict Local mode blocks network connections. Enable connected services in Settings to continue. AI can still run on this device."
        }
    }
}

/// Tracks explicit first-install Privacy Policy, Terms of Use & AI Disclaimer acceptance before users enter the app.
enum PrivacyPolicyConsent {
    static let acceptedKey = "hasAcceptedPrivacyPolicy"
    static let acceptedVersionKey = "acceptedPrivacyPolicyVersion"
    static let currentVersion = "2026-12-30"

    static var isAccepted: Bool {
        UserDefaults.standard.bool(forKey: acceptedKey)
            && UserDefaults.standard.string(forKey: acceptedVersionKey) == currentVersion
    }

    static func accept() {
        UserDefaults.standard.set(true, forKey: acceptedKey)
        UserDefaults.standard.set(currentVersion, forKey: acceptedVersionKey)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: acceptedKey)
        UserDefaults.standard.removeObject(forKey: acceptedVersionKey)
    }
}

/// Separate ephemeral sessions let switching to Strict Local cancel remote work.
/// Model downloads use a distinct session and only start from an explicit user action.
final class NetworkAccess: @unchecked Sendable {
    static let shared = NetworkAccess()
    private let lock = NSLock()
    private var remote = URLSession(configuration: .ephemeral)
    #if DEBUG
    private var evaluationModelHost: String?
    func allowEvaluationModelHost(_ host: String?) {
        lock.lock()
        defer { lock.unlock() }
        evaluationModelHost = host
    }
    #endif

    private init() {}
    private func connectedSession(for url: URL?) throws -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        try PrivacyPolicy.requireConnection()
        #if DEBUG
        if AssistantReplayEvaluation.isRequested {
            guard AssistantReplayEvaluation.isHost, let evaluationModelHost,
                  url?.scheme == "https", url?.host == evaluationModelHost
            else { throw PrivacyPolicy.PolicyError.localOnly }
        }
        #endif
        return remote
    }
    func cancelRemoteRequests() {
        lock.lock()
        defer { lock.unlock() }
        remote.invalidateAndCancel()
        remote = URLSession(configuration: .ephemeral)
    }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await connectedSession(for: request.url).data(for: request)
    }
    func data(from url: URL) async throws -> (Data, URLResponse) {
        try await data(for: URLRequest(url: url))
    }
    func bytes(for request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        try await connectedSession(for: request.url).bytes(for: request)
    }
}

@MainActor
final class AppLock: ObservableObject {
    static let shared = AppLock()
    @Published var unlocked = false
    @Published var error: String?
    @discardableResult
    func unlock() async -> Bool {
        let context = LAContext()
        do {
            let didUnlock = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock your private Fibo library")
            unlocked = didUnlock
            error = nil
            return didUnlock
        } catch {
            self.error = "Could not unlock. Try again with Face ID, Touch ID, or your device passcode."
            return false
        }
    }
}

struct PrivacyShield: ViewModifier {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appLockEnabled") private var enabled = false
    @ObservedObject private var lock = AppLock.shared
    private var shouldPromptUnlock: Bool {
        enabled && !lock.unlocked && scenePhase == .active
    }
    func body(content: Content) -> some View {
        ZStack {
            content
                .disabled(enabled && !lock.unlocked)
                .accessibilityHidden(scenePhase != .active || (enabled && !lock.unlocked))
            if scenePhase != .active || (enabled && !lock.unlocked) {
                Color(.systemBackground).ignoresSafeArea()
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(palette.accent)
                    Text("Your private Fibo").font(.title2)
                    if scenePhase == .active {
                        Button("Unlock") { Task { await lock.unlock() } }.buttonStyle(.borderedProminent)
                        if let error = lock.error { Text(error).font(.caption) }
                    }
                }.padding()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { lock.unlocked = false }
        }
        .task(id: shouldPromptUnlock) {
            if shouldPromptUnlock { await lock.unlock() }
        }
    }
}
