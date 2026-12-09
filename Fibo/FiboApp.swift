//
//  FiboApp.swift
//  Fibo - Personal AI Journal Assistant
//
//  Created with AI assistance
//

import SwiftData
import SwiftUI

@main
struct FiboApp: App {
    let modelContainer: ModelContainer
    @Environment(\.scenePhase) private var scenePhase

    init() {
        do {
            let schema = Schema([
                AssistantRecord.self,
                JournalEntry.self,
                ProfileItem.self,
                ChatMessage.self,
                Conversation.self,
                EmailAccount.self,
                EmailMessage.self,
                // Durable local record of each imported document, incl. its
                // extracted text, so search can be rebuilt offline.
                DriveDocument.self,
            ])

            let modelConfiguration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )

            modelContainer = try ModelContainer(
                for: schema,
                configurations: [modelConfiguration]
            )
            try DataProtection.protectExistingFiles()
        } catch {
            fatalError("Could not initialize ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(AppState())
                .modifier(PrivacyShield())
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                SpeechRecognitionService.shared.stopRecording()
                TextToSpeechService.shared.stop()
                // Persist any writes still sitting in LocalVectorStore's debounce
                // window before iOS can suspend or terminate the process.
                Task { await LocalVectorStore.shared.flush() }
            }
        }
    }
}

// MARK: - App State
@MainActor
class AppState: ObservableObject {
    @Published var isOnboarded: Bool = UserDefaults.standard.bool(forKey: "isOnboarded")
    @Published var selectedTab: Tab = .today

    enum Tab: String, CaseIterable {
        case today = "Today"
        case library = "Library"
        case journal = "Journal"
        case chat = "AI Chat"
        case email = "Email"
        case drive = "Drive"
        case profile = "Profile"

        var icon: String {
            switch self {
            case .today: return "sun.max.fill"
            case .library: return "square.stack.3d.up.fill"
            case .journal: return "book.fill"
            case .chat: return "bubble.left.and.bubble.right.fill"
            case .email: return "envelope.fill"
            case .drive: return "externaldrive.fill"
            case .profile: return "person.fill"
            }
        }
    }

    func completeOnboarding() {
        isOnboarded = true
        UserDefaults.standard.set(true, forKey: "isOnboarded")
    }
}
