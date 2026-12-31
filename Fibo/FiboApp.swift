//
//  FiboApp.swift
//  Fibo - Personal AI Journal Assistant
//
//  Created with AI assistance
//

import BackgroundTasks
import OSLog
import SwiftData
import SwiftUI
import UserNotifications

@main
struct FiboApp: App {
    static var sharedModelContainer: ModelContainer?
    static weak var sharedAppState: AppState?

    let modelContainer: ModelContainer
    @StateObject private var appState = AppState()
    @AppStorage(FiboPalette.storageKey) private var palette = FiboPalette.defaultPalette
    @Environment(\.scenePhase) private var scenePhase

    private static var isEvaluationRun: Bool {
        #if DEBUG
        AssistantReplayEvaluation.isRequested
        #else
        false
        #endif
    }

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--reset-privacy-consent") {
            PrivacyPolicyConsent.reset()
        }
        #endif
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
                isStoredInMemoryOnly: Self.isEvaluationRun,
                cloudKitDatabase: .none
            )

            modelContainer = try ModelContainer(
                for: schema,
                configurations: [modelConfiguration]
            )
            Self.sharedModelContainer = modelContainer
            if !Self.isEvaluationRun { try DataProtection.protectExistingFiles() }
        } catch {
            fatalError("Could not initialize ModelContainer: \(error)")
        }
        if !Self.isEvaluationRun, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            DiagnosticsService.shared.start()
            UNUserNotificationCenter.current().delegate = FiboNotificationDelegate.shared
            let container = modelContainer
            BGTaskScheduler.shared.register(
                forTaskWithIdentifier: LocalScheduleService.refreshTaskIdentifier, using: nil
            ) { task in
                guard let refresh = task as? BGAppRefreshTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                let runner = Task { @MainActor in
                    _ = await LocalScheduleService.runDueSchedules(
                        in: container.mainContext, allowGeneration: false)
                    Self.scheduleBackgroundRefresh(in: container.mainContext)
                    refresh.setTaskCompleted(success: true)
                }
                refresh.expirationHandler = { runner.cancel() }
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if Self.isEvaluationRun {
                Text("Running synthetic Fibo evaluation")
                    .task { exit(await AssistantReplayEvaluation.run()) }
            } else {
                mainContent
            }
            #else
            mainContent
            #endif
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) { _, newPhase in
            guard !Self.isEvaluationRun else { return }
            if newPhase == .active {
                DiagnosticsService.shared.recordBreadcrumb("active")
                Task { @MainActor in
                    await BackgroundModelRelease.shared.becameActive()
                    _ = await LocalScheduleService.runDueSchedules(
                        in: modelContainer.mainContext, allowGeneration: true)
                    WidgetSnapshotStore.refresh(in: modelContainer.mainContext)
                }
            } else if newPhase == .background {
                DiagnosticsService.shared.recordBreadcrumb("background")
                WidgetSnapshotStore.refresh(in: modelContainer.mainContext)
                BackgroundModelRelease.shared.enteredBackground()
                SpeechRecognitionService.shared.stopRecording()
                TextToSpeechService.shared.stop()
                // Persist any writes still sitting in LocalVectorStore's debounce
                // window before iOS can suspend or terminate the process.
                Task { await LocalVectorStore.shared.flush() }
                if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                    Self.scheduleBackgroundRefresh(in: modelContainer.mainContext)
                }
            }
        }
    }

    private var mainContent: some View {
        ContentView()
            .environmentObject(appState)
            .modifier(PrivacyShield())
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                DiagnosticsService.shared.recordBreadcrumb("terminated")
            }
            .tint(palette.accent)
            .environment(\.fiboPalette, palette)
            .modifier(FiboDisplayPreferences())
            .onOpenURL { url in
                handleDeepLink(url)
            }
            .onAppear {
                Self.sharedAppState = appState
                WidgetSnapshotStore.refresh(in: modelContainer.mainContext)
                FiboNotificationDelegate.shared.onOpenSchedule = {
                    appState.selectedTab = .today
                    Task { @MainActor in
                        _ = await LocalScheduleService.runDueSchedules(
                            in: modelContainer.mainContext, allowGeneration: true)
                    }
                }
            }
    }

    @MainActor
    private func handleDeepLink(_ url: URL) {
        guard let link = FiboDeepLink(url: url) else { return }
        switch link {
        case .chat:
            appState.selectedTab = .chat
        case .today:
            appState.selectedTab = .today
        case .library:
            appState.selectedTab = .library
        case .trackers:
            appState.pendingLibraryDestination = .trackers
            appState.selectedTab = .library
        case .history:
            appState.pendingLibraryDestination = .history
            appState.selectedTab = .library
        case .ask(let prompt):
            appState.pendingChatPrompt = prompt
            appState.selectedTab = .chat
        }
    }

    @MainActor
    private static func scheduleBackgroundRefresh(in context: ModelContext) {
        let records = (try? AssistantStore.records(in: context)) ?? []
        let nextDate = records.compactMap { $0.schedule?.isEnabled == true ? $0.schedule?.nextRunAt : nil }.min()
        guard let nextDate else { return }
        let request = BGAppRefreshTaskRequest(identifier: LocalScheduleService.refreshTaskIdentifier)
        request.earliestBeginDate = max(nextDate, Date().addingTimeInterval(15 * 60))
        try? BGTaskScheduler.shared.submit(request)
    }
}

final class FiboNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = FiboNotificationDelegate()
    var onOpenSchedule: (() -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run {
            onOpenSchedule?()
        }
    }
}

// MARK: - App State
@MainActor
class AppState: ObservableObject {
    enum LibraryDestination: Equatable {
        case trackers
        case history
    }

    @Published var isOnboarded: Bool = UserDefaults.standard.bool(forKey: "isOnboarded")
    @Published var selectedTab: Tab = .chat
    @Published var pendingChatPrompt: String?
    @Published var pendingLibraryDestination: LibraryDestination?

    enum Tab: String, CaseIterable {
        case chat = "AI Chat"
        case today = "Today"
        case library = "Library"

        var icon: String {
            switch self {
            case .today: return "sun.max.fill"
            case .library: return "square.stack.3d.up.fill"
            case .chat: return "bubble.left.and.bubble.right.fill"
            }
        }
    }

    func completeOnboarding() {
        isOnboarded = true
        UserDefaults.standard.set(true, forKey: "isOnboarded")
    }
}
