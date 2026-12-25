import AppIntents
import Foundation
import SwiftData

// MARK: - #5 System-Level iOS Presence (Siri, Shortcuts, Action Button, Control Center)

@available(iOS 17.0, *)
struct AskFiboIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Fibo"
    static var description = IntentDescription("Open Fibo Chat with a question or request.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Question")
    var prompt: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            FiboApp.sharedAppState?.pendingChatPrompt = trimmed
        }
        FiboApp.sharedAppState?.selectedTab = .chat
        return .result()
    }
}

@available(iOS 17.0, *)
struct SaveFiboMemoryIntent: AppIntent {
    static var title: LocalizedStringResource = "Save to Fibo Memory"
    static var description = IntentDescription("Save a personal fact or note directly to your on-device Fibo memory.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Title")
    var title: String

    @Parameter(title: "Note")
    var note: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let container = FiboApp.sharedModelContainer else {
            return .result(dialog: "Open Fibo once to set up your local store.")
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanNote.isEmpty else {
            return .result(dialog: "Provide both a title and a note to save.")
        }
        let record = AssistantRecord(kind: .memory, title: cleanTitle, content: cleanNote)
        record.isConfirmed = true
        let context = container.mainContext
        context.insert(record)
        try await AssistantStore.save(record, in: context)
        return .result(dialog: "Saved \"\(cleanTitle)\" to Fibo Memory on this device.")
    }
}

@available(iOS 17.0, *)
struct CaptureFiboNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Quick Note to Fibo"
    static var description = IntentDescription("Capture a quick journal note locally on this device.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Note")
    var content: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let container = FiboApp.sharedModelContainer else {
            return .result(dialog: "Open Fibo once to set up your local store.")
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .result(dialog: "Share what you want to capture.")
        }
        let context = container.mainContext
        let entryTitle = ContinuousChatStore.suggestedTitle(from: trimmed)
        let entry = JournalEntry(title: entryTitle, content: trimmed)
        context.insert(entry)
        try context.save()
        ActionAuditStore.record(
            operation: .created,
            targetKind: "journal",
            targetID: entry.id,
            title: entryTitle,
            detail: "Captured via Shortcuts",
            sourceLabel: "App Intent"
        )
        return .result(dialog: "Saved your note to Fibo Journal.")
    }
}

@available(iOS 17.0, *)
struct BriefMyDayIntent: AppIntent {
    static var title: LocalizedStringResource = "Brief My Day"
    static var description = IntentDescription("Read your on-device Fibo Daily Brief with due tasks, conflicts, and open loops.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let container = FiboApp.sharedModelContainer else {
            return .result(dialog: "Open Fibo once to prepare your Daily Brief.")
        }
        let brief = DailyBriefService.build(in: container.mainContext)
        return .result(dialog: IntentDialog(stringLiteral: brief.spokenSummary))
    }
}

@available(iOS 17.0, *)
struct FiboShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: BriefMyDayIntent(),
            phrases: [
                "Brief my day with \(.applicationName)",
                "What's on my day in \(.applicationName)",
            ],
            shortTitle: "Brief My Day",
            systemImageName: "sun.max.fill"
        )
        AppShortcut(
            intent: AskFiboIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Open \(.applicationName) chat",
            ],
            shortTitle: "Ask Fibo",
            systemImageName: "bubble.left.and.bubble.right.fill"
        )
        AppShortcut(
            intent: SaveFiboMemoryIntent(),
            phrases: [
                "Save a memory in \(.applicationName)",
                "Remember this in \(.applicationName)",
            ],
            shortTitle: "Save Memory",
            systemImageName: "brain"
        )
        AppShortcut(
            intent: CaptureFiboNoteIntent(),
            phrases: [
                "Capture a note in \(.applicationName)",
                "Quick note to \(.applicationName)",
            ],
            shortTitle: "Quick Note",
            systemImageName: "mic.fill"
        )
    }
}
