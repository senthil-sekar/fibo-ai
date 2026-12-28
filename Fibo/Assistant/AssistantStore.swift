import Foundation
import SwiftData

@MainActor
enum AssistantStore {
    static private(set) var recallRevision = 0
    static func invalidateRecall() {
        recallRevision += 1
        ActionAuditStore.clear()
        NotificationCenter.default.post(name: .fiboRecallInvalidated, object: nil)
    }
    static func records(in context: ModelContext) throws -> [AssistantRecord] {
        try context.fetch(
            FetchDescriptor<AssistantRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
    }

    static func wakeScheduleReply(in context: ModelContext) throws -> String {
        let wakeTitles: Set<String> = ["wake up", "wakeup", "wake up reminder", "wake up alarm", "morning alarm"]
        let schedules = try records(in: context).compactMap { record -> ScheduleRule? in
            guard record.kind == RecordKind.task.rawValue, record.isConfirmed, !record.isCompleted,
                  wakeTitles.contains(ConversationRouter.normalizedTokens(record.title).joined(separator: " ")),
                  let rule = record.schedule, rule.isEnabled, rule.frequency != .once else { return nil }
            return rule
        }
        let times = Set(schedules.map(\.summaryText)).sorted()
        guard !times.isEmpty else {
            return "I don’t see a recurring wake-up reminder in Fibo. For a one-time reminder, you can say, “Remind me tomorrow at 7 AM to wake up.”"
        }
        let scheduledTimes = times.map { "- \($0)" }.joined(separator: "\n")
        return "Your recurring wake-up reminders in Fibo:\n\(scheduledTimes)\n\nThese are reminder times, not a record of when you actually wake up."
    }

    static func dayPlanReply(in context: ModelContext, now: Date = Date()) throws -> String {
        let allRecords = try records(in: context)
        let dueTasks = allRecords.filter {
            $0.kind == RecordKind.task.rawValue && $0.isConfirmed && !$0.isCompleted
                && (AssistantRules.isDue($0.dueDate, now: now)
                    || ($0.schedule?.isEnabled == true && $0.schedule?.frequency != .once))
        }
        let openTasks = dueTasks.isEmpty
            ? allRecords.filter { $0.kind == RecordKind.task.rawValue && $0.isConfirmed && !$0.isCompleted }
            : dueTasks
        let goals = allRecords.filter { $0.kind == RecordKind.goal.rawValue && $0.isConfirmed && !$0.isCompleted }

        guard !openTasks.isEmpty || !goals.isEmpty else {
            return "You don’t have any tasks or reminders saved for today yet. Tell me 1–3 things you want to focus on today (and any times you want a reminder), and I’ll put together a simple plan."
        }

        var lines: [String] = []
        if !openTasks.isEmpty {
            lines.append(dueTasks.isEmpty ? "Here are your open tasks in Fibo:" : "Here’s what you have lined up for today:")
            for task in openTasks.prefix(5) {
                if let schedule = task.schedule, schedule.isEnabled {
                    lines.append("- \(task.title) (\(schedule.summaryText))")
                } else if let due = task.dueDate {
                    lines.append("- \(task.title) (\(due.formatted(date: .abbreviated, time: .shortened)))")
                } else {
                    lines.append("- \(task.title)")
                }
            }
        }
        if !goals.isEmpty {
            let activeGoals = goals.prefix(3).map(\.title).joined(separator: ", ")
            lines.append("Active goals: \(activeGoals).")
        }
        lines.append("Pick your top one or two to tackle first, or tell me what else you want to add today.")
        return lines.joined(separator: "\n")
    }
    static func excludedIDs(in context: ModelContext) -> Set<String> {
        let records = (try? records(in: context)) ?? []
        return Set(records.filter { $0.kind == "excluded" }.map(\.content))
            .union(records.filter { $0.kind == "memory" && !$0.isConfirmed }.map(\.sourceID))
    }
    static func save(_ record: AssistantRecord, in context: ModelContext) async throws {
        guard !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AssistantError.emptyTitle
        }
        if record.kind == "memory" {
            let others = try records(in: context)
            guard
                !others.contains(where: {
                    $0.id != record.id && $0.kind == "memory"
                        && AssistantRules.normalized($0.content) == AssistantRules.normalized(record.content)
                        && AssistantRules.normalized($0.title) == AssistantRules.normalized(record.title)
                })
            else { throw AssistantError.duplicate }
        }
        let previous = try records(in: context).filter {
            record.kind == "memory" && record.isConfirmed && $0.isConfirmed
                && $0.id != record.id && $0.kind == "memory"
                && AssistantRules.normalized($0.title) == AssistantRules.normalized(record.title)
        }
        for memory in previous { memory.isConfirmed = false }
        let existingSnapshot: ActionAuditEntry.Snapshot? = record.persistentModelID.storeIdentifier != nil
            ? ActionAuditStore.snapshot(of: record)
            : nil
        let wasInserted = record.persistentModelID.storeIdentifier == nil
        record.updatedAt = Date()
        do { try context.save() } catch {
            for memory in previous { memory.isConfirmed = true }
            throw error
        }
        if record.kind != "excluded" && record.kind != "activity" {
            let op: ActionAuditEntry.Operation = wasInserted
                ? .created
                : (record.isCompleted && existingSnapshot?.isCompleted == false ? .completed : .updated)
            ActionAuditStore.record(
                operation: op,
                targetKind: record.kind,
                targetID: record.id,
                title: record.title,
                detail: op == .created ? "Saved \(record.kind)" : (op == .completed ? "Marked complete" : "Updated \(record.kind)"),
                sourceLabel: "Fibo",
                previousState: wasInserted ? nil : existingSnapshot
            )
        }
        WidgetSnapshotStore.refresh(in: context)
        for memory in previous { RAGService.shared.removeSource(memory.sourceID) }
        if record.isRecallSource {
            _ = try? await RAGService.shared.index(
                sourceId: record.sourceID, type: record.kind,
                title: record.title, fullText: record.recallText,
                sourceDate: record.updatedAt)
        } else {
            RAGService.shared.removeSource(record.sourceID)
        }
        await LocalScheduleService.syncNotifications(for: record)
    }
    /// Removing a task or goal is not a request to forget the conversation that created it.
    static func deleteRecord(_ record: AssistantRecord, in context: ModelContext) throws {
        if record.kind == "memory" {
            try forget(record, in: context)
            return
        }
        let id = record.id
        let kind = record.kind
        let title = record.title
        let sourceID = record.sourceID
        if kind == "goal" {
            for step in try records(in: context) where step.parentID == id {
                step.parentID = nil
            }
        }
        context.delete(record)
        try context.save()
        if kind != "excluded" && kind != "activity" {
            ActionAuditStore.record(
                operation: .deleted,
                targetKind: kind,
                targetID: id,
                title: title,
                detail: "Deleted \(kind)",
                sourceLabel: "Fibo"
            )
        }
        LocalScheduleService.cancelNotifications(for: id)
        RAGService.shared.removeSource(sourceID)
        WidgetSnapshotStore.refresh(in: context)
    }

    static func forget(_ record: AssistantRecord, in context: ModelContext) throws {
        let recordID = record.id
        let ids = Set([record.sourceID] + record.references.map(\.documentId))
        for id in ids {
            let tombstone = AssistantRecord(kind: .activity, title: "Excluded source", content: id)
            tombstone.kind = "excluded"
            context.insert(tombstone)
        }
        // Derived answers may contain forgotten information even when their citation is absent.
        // Conservatively clear chat history and generated outputs: user turns may repeat the forgotten fact too.
        for message in try context.fetch(FetchDescriptor<ChatMessage>()) {
            context.delete(message)
        }
        for conversation in try context.fetch(FetchDescriptor<Conversation>()) { context.delete(conversation) }
        for item in try records(in: context)
        where item.kind == "output" || item.kind == "activity"
            || item.references.contains(where: { ids.contains($0.documentId) })
        {
            context.delete(item)
        }
        context.delete(record)
        try context.save()
        LocalScheduleService.cancelNotifications(for: recordID)
        for id in ids { RAGService.shared.removeSource(id) }
        invalidateRecall()
        WidgetSnapshotStore.refresh(in: context)
    }
    static func references(for message: ChatMessage) -> [ChatContext] {
        if let data = message.contextData, let refs = try? JSONDecoder().decode([ChatContext].self, from: data) {
            return refs
        }
        let ids = message.contextIds ?? []
        return ids.enumerated().map { i, id in
            ChatContext(
                documentId: id,
                documentType: message.contextTypes?.safe(i) ?? "document",
                title: message.contextTitles?.safe(i) ?? "Source",
                snippet: message.contextSnippets?.safe(i) ?? "",
                relevanceScore: message.contextScores?.safe(i) ?? 0,
                date: message.contextDates?.safe(i) ?? nil)
        }
    }
    static func sourceText(_ ref: ChatContext, in context: ModelContext) throws -> String {
        let text: String?
        switch ref.documentType {
        case "journal":
            text = try context.fetch(FetchDescriptor<JournalEntry>()).first { $0.id.uuidString == ref.documentId }?
                .fullText
        case "profile":
            text = try context.fetch(FetchDescriptor<ProfileItem>()).first { $0.id.uuidString == ref.documentId }?
                .fullText
        case "email":
            text = try context.fetch(FetchDescriptor<EmailMessage>()).first { $0.id.uuidString == ref.documentId }?
                .indexText
        case "document":
            text = try context.fetch(FetchDescriptor<DriveDocument>()).first { $0.fileId == ref.documentId }?
                .extractedText
        default:
            text = try records(in: context).first { $0.sourceID == ref.documentId }?.recallText
        }
        guard let text else { throw AssistantError.sourceMissing }
        return text
    }
    static func log(_ title: String, detail: String = "", in context: ModelContext) {
        context.insert(AssistantRecord(kind: .activity, title: title, content: detail))
    }

    @discardableResult
    static func toggleHelpfulFeedback(for message: ChatMessage, in context: ModelContext) throws -> Bool? {
        let next: Bool? = message.isHelpful == true ? nil : true
        message.isHelpful = next
        message.feedback = next == true ? "helpful" : nil
        try context.save()
        return next
    }

    static func clearFeedback(for message: ChatMessage, in context: ModelContext) throws {
        message.isHelpful = nil
        message.feedback = nil
        try context.save()
    }

    static func applyNegativeFeedback(
        _ option: ResponseFeedbackOption,
        to message: ChatMessage,
        in context: ModelContext
    ) async throws {
        message.isHelpful = false
        message.feedback = option.rawValue
        try context.save()
        guard let title = option.memoryTitle, let content = option.preferenceContent else { return }
        let existing = try records(in: context)
        if let match = existing.first(where: {
            $0.kind == "memory"
                && AssistantRules.normalized($0.title) == AssistantRules.normalized(title)
                && AssistantRules.normalized($0.content) == AssistantRules.normalized(content)
        }) {
            if match.isConfirmed {
                match.updatedAt = Date()
                try context.save()
            } else {
                match.isConfirmed = true
                try await save(match, in: context)
            }
            return
        }
        let preference = AssistantRecord(kind: .memory, title: title, content: content)
        preference.isConfirmed = true
        context.insert(preference)
        try await save(preference, in: context)
    }

    static func responseStylePreferences(in context: ModelContext) -> [String] {
        let excluded = excludedIDs(in: context)
        let records = (try? records(in: context)) ?? []
        return records.compactMap { record in
            guard record.kind == "memory", record.isConfirmed, !excluded.contains(record.sourceID) else {
                return nil
            }
            guard ResponseFeedbackOption.styleMemoryTitles.contains(record.title) else { return nil }
            return record.content
        }
    }
}

extension Array {
    func safe(_ i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

enum AssistantError: LocalizedError {
    case emptyTitle, duplicate, unsupported, emptyDocument, noImageText, tooLarge, invalidArchive, badPassword,
        invalidDate, permissionDenied, destinationMissing, sourceMissing
    var errorDescription: String? {
        switch self {
        case .emptyTitle: return "Add a title before saving."
        case .duplicate: return "This item is already saved."
        case .unsupported:
            return "Use a readable PDF, Word (.docx or Word 97–2003 .doc), RTF, text, Markdown, CSV, or image file. Encrypted, malformed, and older unsupported formats cannot be imported."
        case .emptyDocument: return "No readable text was found. Your existing copy was kept."
        case .noImageText: return "No text was found in this image. This chat currently reads image text; it cannot describe photos or objects."
        case .tooLarge:
            return "This file is too large. Import files up to 25 MB and PDFs up to 100 pages."
        case .invalidArchive: return "This is not a supported Fibo backup. Nothing was imported."
        case .badPassword:
            return "The recovery key is incorrect or the backup is damaged. Nothing was imported."
        case .invalidDate: return "Confirm a valid date and an end time after the start time."
        case .permissionDenied:
            return
                "Access was denied. Your local task is still available. You can change access in iOS Settings."
        case .sourceMissing: return "This original is no longer available. Choose another source."
        case .destinationMissing: return "Choose an available writable calendar or reminder list."
        }
    }
}

extension Notification.Name {
    static let fiboRecallInvalidated = Notification.Name("fiboRecallInvalidated")
}
