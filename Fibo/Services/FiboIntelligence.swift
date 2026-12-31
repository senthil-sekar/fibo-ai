import Foundation
import SwiftData
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - #6 Action Audit & One-Tap Undo Timeline

struct ActionAuditEntry: Codable, Identifiable, Equatable {
    enum Operation: String, Codable {
        case created
        case completed
        case snoozed
        case updated
        case deleted
    }

    struct Snapshot: Codable, Equatable {
        var title: String
        var content: String
        var isCompleted: Bool
        var isConfirmed: Bool
        var dueDate: Date?
    }

    let id: UUID
    let timestamp: Date
    let operation: Operation
    let targetKind: String
    let targetID: UUID
    let title: String
    let detail: String
    let sourceLabel: String
    let previousState: Snapshot?
    var wasUndone: Bool

    var canUndo: Bool {
        !wasUndone && (
            (operation == .created && targetKind != "sideChat")
                || (operation == .completed && previousState != nil)
                || (operation == .snoozed && previousState != nil)
                || (operation == .updated && previousState != nil)
        )
    }

    var icon: String {
        switch operation {
        case .created: return "plus.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .snoozed: return "clock.arrow.circlepath"
        case .updated: return "pencil.circle.fill"
        case .deleted: return "trash.circle.fill"
        }
    }
}

@MainActor
enum ActionAuditStore {
    private static let maxEntries = 100
    private static let fileName = "action-audit.json"
    static var customStorageURL: URL?

    private static var storageURL: URL {
        if let customStorageURL { return customStorageURL }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Fibo", isDirectory: true).appendingPathComponent(fileName)
    }

    static func entries() -> [ActionAuditEntry] {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder.fiboAudit.decode([ActionAuditEntry].self, from: data)
        else { return [] }
        return decoded.sorted { $0.timestamp > $1.timestamp }
    }

    static func record(
        operation: ActionAuditEntry.Operation,
        targetKind: String,
        targetID: UUID,
        title: String,
        detail: String,
        sourceLabel: String = "Fibo",
        previousState: ActionAuditEntry.Snapshot? = nil,
        now: Date = Date()
    ) {
        var list = entries()
        let entry = ActionAuditEntry(
            id: UUID(),
            timestamp: now,
            operation: operation,
            targetKind: targetKind,
            targetID: targetID,
            title: title,
            detail: detail,
            sourceLabel: sourceLabel,
            previousState: previousState,
            wasUndone: false
        )
        list.insert(entry, at: 0)
        if list.count > maxEntries {
            list = Array(list.prefix(maxEntries))
        }
        save(list)
    }

    static func snapshot(of record: AssistantRecord) -> ActionAuditEntry.Snapshot {
        .init(
            title: record.title,
            content: record.content,
            isCompleted: record.isCompleted,
            isConfirmed: record.isConfirmed,
            dueDate: record.dueDate
        )
    }

    @discardableResult
    static func undo(entryID: UUID, in context: ModelContext) async throws -> Bool {
        var list = entries()
        guard let index = list.firstIndex(where: { $0.id == entryID }), list[index].canUndo else {
            return false
        }
        let entry = list[index]
        let targetID = entry.targetID
        let records = try context.fetch(FetchDescriptor<AssistantRecord>(
            predicate: #Predicate<AssistantRecord> { $0.id == targetID }
        ))

        switch entry.operation {
        case .created:
            if let existing = records.first {
                let sourceID = existing.sourceID
                context.delete(existing)
                try context.save()
                LocalScheduleService.cancelNotifications(for: targetID)
                RAGService.shared.removeSource(sourceID)
            }
        case .completed, .snoozed, .updated:
            guard let existing = records.first, let previous = entry.previousState else { return false }
            existing.title = previous.title
            existing.content = previous.content
            existing.isCompleted = previous.isCompleted
            existing.isConfirmed = previous.isConfirmed
            existing.dueDate = previous.dueDate
            existing.updatedAt = Date()
            try context.save()
            await LocalScheduleService.syncNotifications(for: existing)
        case .deleted:
            return false
        }

        list[index].wasUndone = true
        save(list)
        WidgetSnapshotStore.refresh(in: context)
        return true
    }

    static func clear() {
        try? FileManager.default.removeItem(at: storageURL)
    }

    private static func save(_ entries: [ActionAuditEntry]) {
        let url = storageURL
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder.fiboAudit.encode(entries) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

private extension JSONEncoder {
    static var fiboAudit: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return enc
    }
}

private extension JSONDecoder {
    static var fiboAudit: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return dec
    }
}

// MARK: - #1 Proactive Conflict & Open-Loop Radar

struct RadarFinding: Identifiable, Equatable {
    enum Kind: String, Equatable {
        case scheduleConflict
        case budgetConflict
        case openLoop
    }

    let id: String
    let kind: Kind
    let title: String
    let detail: String
    let sourceLabel: String
    let suggestedPrompt: String
    let relatedRecordID: UUID?

    var icon: String {
        switch kind {
        case .scheduleConflict: return "calendar.badge.exclamationmark"
        case .budgetConflict: return "exclamationmark.triangle.fill"
        case .openLoop: return "arrow.uturn.right.circle.fill"
        }
    }
}

@MainActor
enum ConflictRadarService {
    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "have", "what", "when", "where",
        "about", "your", "mine", "just", "like", "into", "want", "need", "help", "will",
        "please", "also", "more", "some", "budget", "limit", "total", "cost", "spent", "price",
        "trip", "plan", "today", "tomorrow", "reminder", "remind", "schedule", "task", "chat",
    ]
    private static let openLoopPatterns = [
        #"\bneed to (reply|respond|follow up|book|call|pay|send|confirm|cancel|renew)\b"#,
        #"\b(?:i(?:'|’)ll|i will) (reply|respond|follow up|book|call|pay|send|confirm|email)\b"#,
        #"\bdon(?:'|’)t forget to\b"#,
        #"\bfollow up (?:with|on)\b"#,
        #"\bpending reply\b"#,
    ]

    static func scan(in context: ModelContext, now: Date = Date()) -> [RadarFinding] {
        var findings: [RadarFinding] = []
        let records = (try? context.fetch(FetchDescriptor<AssistantRecord>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        let tasks = records.filter { $0.kind == "task" && !$0.isCompleted }

        findings.append(contentsOf: detectScheduleConflicts(tasks: tasks))

        let conversations = (try? context.fetch(FetchDescriptor<Conversation>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        let messages = (try? context.fetch(FetchDescriptor<ChatMessage>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))) ?? []
        let emails = (try? context.fetch(FetchDescriptor<EmailMessage>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []

        findings.append(contentsOf: detectBudgetConflicts(
            conversations: conversations,
            messages: messages,
            emails: emails
        ))
        findings.append(contentsOf: detectOpenLoops(
            conversations: conversations,
            messages: messages,
            completedOrActiveTasks: records.filter { $0.kind == "task" },
            now: now
        ))

        return Array(findings.prefix(12))
    }

    /// Lightweight inline check while the user drafts a message in Chat.
    static func checkDraft(_ draft: String, activeConversationID: UUID?, in context: ModelContext) -> RadarFinding? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else { return nil }

        let draftAmounts = extractAmounts(in: trimmed)
        let draftTopics = topicTokens(in: trimmed)
        guard !draftAmounts.isEmpty, !draftTopics.isEmpty else { return nil }
        guard let highestDraft = draftAmounts.max() else { return nil }

        let conversations = (try? context.fetch(FetchDescriptor<Conversation>())) ?? []
        let messages = (try? context.fetch(FetchDescriptor<ChatMessage>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))) ?? []
        let byID = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0) })

        for conversation in conversations where conversation.id != activeConversationID && !conversation.isDeleted {
            let label = conversation.isMainChat ? "Main chat" : "Side chat: \(conversation.title)"
            let corpus = ([conversation.summary ?? ""] + messages
                .filter { $0.conversationId == conversation.id && $0.isUser }
                .prefix(12)
                .map(\.content))
            for text in corpus {
                guard let cap = extractBudgetCap(in: text) else { continue }
                let shared = draftTopics.intersection(topicTokens(in: text))
                if !shared.isEmpty && highestDraft > cap {
                    let topic = shared.sorted().first?.capitalized ?? "this topic"
                    return RadarFinding(
                        id: "draft-budget-\(conversation.id.uuidString)",
                        kind: .budgetConflict,
                        title: "Over earlier \(topic) budget",
                        detail: "\(label) noted a \(formatCurrency(cap)) cap vs. \(formatCurrency(highestDraft)) here.",
                        sourceLabel: label,
                        suggestedPrompt: "Compare \(formatCurrency(highestDraft)) against my \(topic) budget in \(label).",
                        relatedRecordID: nil
                    )
                }
            }
        }
        _ = byID
        return nil
    }

    private static func detectScheduleConflicts(tasks: [AssistantRecord]) -> [RadarFinding] {
        let scheduled = tasks
            .compactMap { task -> (AssistantRecord, Date)? in
                guard let due = task.dueDate else { return nil }
                return (task, due)
            }
            .sorted { $0.1 < $1.1 }

        var results: [RadarFinding] = []
        guard scheduled.count >= 2 else { return results }
        for i in 0..<(scheduled.count - 1) {
            let (first, firstDate) = scheduled[i]
            let (second, secondDate) = scheduled[i + 1]
            let delta = abs(secondDate.timeIntervalSince(firstDate))
            if delta <= 45 * 60 {
                results.append(RadarFinding(
                    id: "sched-\(first.id.uuidString)-\(second.id.uuidString)",
                    kind: .scheduleConflict,
                    title: "Schedule overlap",
                    detail: "\"\(first.title)\" and \"\(second.title)\" are both around \(firstDate.formatted(date: .abbreviated, time: .shortened)).",
                    sourceLabel: "Tasks & Reminders",
                    suggestedPrompt: "Help me reschedule either \"\(first.title)\" or \"\(second.title)\" so they don't overlap.",
                    relatedRecordID: second.id
                ))
            }
        }
        return results
    }

    private static func detectBudgetConflicts(
        conversations: [Conversation],
        messages: [ChatMessage],
        emails: [EmailMessage]
    ) -> [RadarFinding] {
        struct CapEntry {
            let conversationID: UUID
            let label: String
            let topics: Set<String>
            let amount: Double
        }

        var caps: [CapEntry] = []
        for conv in conversations where !conv.isDeleted {
            let label = conv.isMainChat ? "Main chat" : "Side chat: \(conv.title)"
            let texts = ([conv.summary ?? ""] + messages
                .filter { $0.conversationId == conv.id && $0.isUser }
                .prefix(20)
                .map(\.content))
            for text in texts {
                if let cap = extractBudgetCap(in: text) {
                    let topics = topicTokens(in: text)
                    if !topics.isEmpty {
                        caps.append(CapEntry(conversationID: conv.id, label: label, topics: topics, amount: cap))
                    }
                }
            }
        }

        var results: [RadarFinding] = []
        var seen: Set<String> = []
        for cap in caps {
            // Check other conversations mentioning higher spend on the same topic
            for other in conversations where other.id != cap.conversationID && !other.isDeleted {
                let otherLabel = other.isMainChat ? "Main chat" : "Side chat: \(other.title)"
                let otherTexts = messages
                    .filter { $0.conversationId == other.id && $0.isUser }
                    .prefix(12)
                    .map(\.content)
                for text in otherTexts {
                    let shared = cap.topics.intersection(topicTokens(in: text))
                    guard !shared.isEmpty, let spend = extractAmounts(in: text).max(), spend > cap.amount else { continue }
                    let key = "\(cap.conversationID)-\(other.id)-\(shared.sorted().first ?? "")"
                    guard seen.insert(key).inserted else { continue }
                    results.append(RadarFinding(
                        id: "budget-\(key)",
                        kind: .budgetConflict,
                        title: "Cross-chat budget conflict",
                        detail: "\(cap.label) set a \(formatCurrency(cap.amount)) cap, while \(otherLabel) mentions \(formatCurrency(spend)).",
                        sourceLabel: "\(cap.label) ↔ \(otherLabel)",
                        suggestedPrompt: "Reconcile the budget conflict between \(cap.label) (\(formatCurrency(cap.amount))) and \(otherLabel) (\(formatCurrency(spend))).",
                        relatedRecordID: nil
                    ))
                }
            }

            // Check emails with receipts exceeding the cap on the same topic
            for email in emails.prefix(30) {
                let combined = email.subject + " " + email.body
                let shared = cap.topics.intersection(topicTokens(in: combined))
                guard !shared.isEmpty,
                      combined.range(of: #"\b(receipt|invoice|charged|paid|total|confirmation|order)\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
                      let amount = extractAmounts(in: combined).max(),
                      amount > cap.amount else { continue }
                let key = "\(cap.conversationID)-email-\(email.id)"
                guard seen.insert(key).inserted else { continue }
                results.append(RadarFinding(
                    id: "budget-\(key)",
                    kind: .budgetConflict,
                    title: "Receipt exceeds chat budget",
                    detail: "\"\(email.subject)\" shows \(formatCurrency(amount)), above the \(formatCurrency(cap.amount)) cap in \(cap.label).",
                    sourceLabel: "Gmail · \(cap.label)",
                    suggestedPrompt: "Review the email \"\(email.subject)\" against my \(formatCurrency(cap.amount)) budget from \(cap.label).",
                    relatedRecordID: nil
                ))
            }
        }
        return results
    }

    private static func detectOpenLoops(
        conversations: [Conversation],
        messages: [ChatMessage],
        completedOrActiveTasks: [AssistantRecord],
        now: Date
    ) -> [RadarFinding] {
        let taskWords = completedOrActiveTasks.map { topicTokens(in: $0.title) }
        let byID = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0) })
        var results: [RadarFinding] = []
        var seen: Set<String> = []

        for message in messages.prefix(80) where message.isUser && !message.isDetachedFromStore {
            guard let conv = byID[message.conversationId], !conv.isDeleted else { continue }
            let lower = message.content.lowercased()
            let matchesCommitment = openLoopPatterns.contains {
                lower.range(of: $0, options: .regularExpression) != nil
            }
            guard matchesCommitment else { continue }
            let tokens = topicTokens(in: message.content)
            guard tokens.count >= 2 else { continue }
            // Skip if a task already covers this topic.
            if taskWords.contains(where: { !$0.isEmpty && $0.intersection(tokens).count >= 2 }) { continue }
            let normalized = tokens.sorted().prefix(3).joined(separator: "-")
            guard seen.insert(normalized).inserted else { continue }
            // Include loops older than 6 hours (so active in-progress turns aren't nagged).
            guard now.timeIntervalSince(message.timestamp) >= 6 * 3600 else { continue }

            let label = conv.isMainChat ? "Main chat" : "Side chat: \(conv.title)"
            let excerpt = String(message.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))
            results.append(RadarFinding(
                id: "loop-\(message.id.uuidString)",
                kind: .openLoop,
                title: "Open follow-up in \(label)",
                detail: "\"\(excerpt)\"",
                sourceLabel: label,
                suggestedPrompt: "Turn this open follow-up from \(label) into a task or draft reply: \(excerpt)",
                relatedRecordID: nil
            ))
            if results.count >= 4 { break }
        }
        return results
    }

    static func extractBudgetCap(in text: String) -> Double? {
        let lower = text.lowercased()
        guard lower.range(of: #"\b(budget|cap|limit|max|under|no more than|at most)\b"#, options: .regularExpression) != nil else {
            return nil
        }
        return extractAmounts(in: text).first
    }

    static func extractAmounts(in text: String) -> [Double] {
        guard let regex = try? NSRegularExpression(pattern: #"\$\s?([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)"#) else {
            return []
        }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges >= 2 else { return nil }
            let raw = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
            return Double(raw)
        }
    }

    private static func topicTokens(in text: String) -> Set<String> {
        Set(ConversationRouter.normalizedTokens(text))
            .filter { $0.count >= 4 && !stopWords.contains($0) && Double($0) == nil }
    }

    static func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = value.rounded() == value ? 0 : 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }
}

// MARK: - #3 Auto-Extracted Life Trackers

struct LifeTrackerItem: Identifiable, Equatable {
    enum Category: String, CaseIterable, Identifiable {
        case bills = "Bills"
        case trips = "Trips"
        case deliveries = "Deliveries"
        case expirations = "Expirations"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .bills: return "dollarsign.circle.fill"
            case .trips: return "airplane.circle.fill"
            case .deliveries: return "shippingbox.fill"
            case .expirations: return "calendar.badge.clock"
            }
        }
    }

    let id: String
    let category: Category
    let title: String
    let detail: String
    let amount: Double?
    let date: Date
    let sourceLabel: String
    let suggestedPrompt: String
}

@MainActor
enum LifeTrackerService {
    static func extract(in context: ModelContext) -> [LifeTrackerItem] {
        let excluded = AssistantStore.excludedIDs(in: context)
        let emails = (try? context.fetch(FetchDescriptor<EmailMessage>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
        let docs = (try? context.fetch(FetchDescriptor<DriveDocument>(
            sortBy: [SortDescriptor(\.modifiedTime, order: .reverse)]))) ?? []
        let records = (try? context.fetch(FetchDescriptor<AssistantRecord>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        let conversations = (try? context.fetch(FetchDescriptor<Conversation>())) ?? []
        let messages = (try? context.fetch(FetchDescriptor<ChatMessage>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))) ?? []
        let convByID = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0) })

        var items: [LifeTrackerItem] = []
        var seen: Set<String> = []

        func appendIfUnique(_ item: LifeTrackerItem) {
            let key = "\(item.category.rawValue)|\(item.title.lowercased())|\(item.amount ?? -1)"
            if seen.insert(key).inserted {
                items.append(item)
            }
        }

        // 1. Emails
        for email in emails.prefix(80) {
            if excluded.contains("email:\(email.messageId)") || excluded.contains(email.id.uuidString) { continue }
            let combined = "\(email.subject)\n\(email.body)"
            if let item = classify(
                id: "email-\(email.id.uuidString)",
                title: email.subject,
                text: combined,
                date: email.date,
                sourceLabel: "Gmail · \(email.fromName ?? email.from)"
            ) {
                appendIfUnique(item)
            }
        }

        // 2. Imported / Drive documents
        for doc in docs.prefix(60) where !excluded.contains(doc.fileId) {
            let combined = "\(doc.name)\n\(String((doc.extractedText ?? "").prefix(1800)))"
            if let item = classify(
                id: "doc-\(doc.id.uuidString)",
                title: doc.name,
                text: combined,
                date: doc.modifiedTime,
                sourceLabel: "File · \(doc.name)"
            ) {
                appendIfUnique(item)
            }
        }

        // 3. Saved memories & tasks
        for rec in records where rec.kind == "memory" || rec.kind == "task" {
            if excluded.contains(rec.sourceID) { continue }
            let combined = "\(rec.title)\n\(rec.content)"
            if let item = classify(
                id: "rec-\(rec.id.uuidString)",
                title: rec.title,
                text: combined,
                date: rec.dueDate ?? rec.updatedAt,
                sourceLabel: rec.kind == "memory" ? "Memory" : "Task"
            ) {
                appendIfUnique(item)
            }
        }

        // 4. Side chats & Main chat recent user notes
        for msg in messages.prefix(60) where msg.isUser && !msg.isDetachedFromStore {
            guard let conv = convByID[msg.conversationId], !conv.isDeleted else { continue }
            let label = conv.isMainChat ? "Main chat" : "Side chat: \(conv.title)"
            let shortTitle = String(msg.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(56))
            if let item = classify(
                id: "msg-\(msg.id.uuidString)",
                title: shortTitle,
                text: msg.content,
                date: msg.timestamp,
                sourceLabel: label
            ) {
                appendIfUnique(item)
            }
        }

        return items.sorted { $0.date > $1.date }
    }

    static func classify(
        id: String,
        title: String,
        text: String,
        date: Date,
        sourceLabel: String
    ) -> LifeTrackerItem? {
        let lower = text.lowercased()
        let amount = ConflictRadarService.extractAmounts(in: text).max()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }

        if lower.range(of: #"\b(passport|warranty|expires?|expiring|expiration|renewal|renew by|license|policy expires|insurance)\b"#, options: .regularExpression) != nil {
            return LifeTrackerItem(
                id: id, category: .expirations, title: cleanTitle,
                detail: snippet(from: text, fallback: "Renewal or expiration tracked"),
                amount: amount, date: date, sourceLabel: sourceLabel,
                suggestedPrompt: "Check the expiration or renewal date for \"\(cleanTitle)\" and suggest a reminder."
            )
        }
        if lower.range(of: #"\b(tracking|shipped|shipment|out for delivery|delivered|ups|fedex|usps|dhl|package|order confirmation)\b"#, options: .regularExpression) != nil {
            return LifeTrackerItem(
                id: id, category: .deliveries, title: cleanTitle,
                detail: snippet(from: text, fallback: "Delivery update detected"),
                amount: amount, date: date, sourceLabel: sourceLabel,
                suggestedPrompt: "Summarize the delivery status for \"\(cleanTitle)\"."
            )
        }
        if lower.range(of: #"\b(flight|hotel|check-?in|itinerary|boarding pass|airbnb|reservation|resort|trip to)\b"#, options: .regularExpression) != nil {
            return LifeTrackerItem(
                id: id, category: .trips, title: cleanTitle,
                detail: snippet(from: text, fallback: "Travel detail detected"),
                amount: amount, date: date, sourceLabel: sourceLabel,
                suggestedPrompt: "Summarize my trip details for \"\(cleanTitle)\"."
            )
        }
        if lower.range(of: #"\b(bill|invoice|payment due|subscription|statement|auto-?pay|electricity|utility|rent|amount due|receipt|charged)\b"#, options: .regularExpression) != nil {
            guard amount != nil || lower.contains("due") else { return nil }
            let detail = amount.map { "Amount: \(ConflictRadarService.formatCurrency($0))" }
                ?? snippet(from: text, fallback: "Billing item detected")
            return LifeTrackerItem(
                id: id, category: .bills, title: cleanTitle,
                detail: detail,
                amount: amount, date: date, sourceLabel: sourceLabel,
                suggestedPrompt: "Review the bill or payment details for \"\(cleanTitle)\"."
            )
        }
        return nil
    }

    private static func snippet(from text: String, fallback: String) -> String {
        let single = text
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !single.isEmpty else { return fallback }
        return String(single.prefix(96))
    }
}

// MARK: - #4 One-Tap Daily Brief

struct DailyBriefTopic: Identifiable, Equatable {
    let label: String
    let count: Int
    var customPrompt: String? = nil
    var id: String { label.lowercased() }
    var prompt: String { customPrompt ?? "What's new about \(label)?" }
}

struct DailyBriefSnapshot {
    let generatedAt: Date
    let dueTasks: [AssistantRecord]
    let conflicts: [RadarFinding]
    let openLoops: [RadarFinding]
    let trackerHighlights: [LifeTrackerItem]
    var learnedTopics: [DailyBriefTopic] = []

    var isAllClear: Bool {
        dueTasks.isEmpty && conflicts.isEmpty && openLoops.isEmpty && trackerHighlights.isEmpty
    }

    var headline: String {
        if isAllClear { return "You're all clear today" }
        var parts: [String] = []
        if !dueTasks.isEmpty { parts.append("\(dueTasks.count) due") }
        if !conflicts.isEmpty { parts.append("\(conflicts.count) conflict\(conflicts.count == 1 ? "" : "s")") }
        if !openLoops.isEmpty { parts.append("\(openLoops.count) open loop\(openLoops.count == 1 ? "" : "s")") }
        if parts.isEmpty && !trackerHighlights.isEmpty {
            parts.append("\(trackerHighlights.count) tracked update\(trackerHighlights.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    var spokenSummary: String {
        if isAllClear {
            return "You're all clear today. No overdue tasks, conflicts, or open loops in Fibo."
        }
        var lines = ["Here is your Fibo brief: \(headline)."]
        for task in dueTasks.prefix(3) {
            lines.append("Due: \(task.title).")
        }
        for conflict in conflicts.prefix(2) {
            lines.append("Heads up: \(conflict.title) — \(conflict.detail)")
        }
        for loop in openLoops.prefix(2) {
            lines.append("\(loop.title): \(loop.detail)")
        }
        return lines.joined(separator: " ")
    }
}

@MainActor
enum DailyBriefService {
    static func build(in context: ModelContext, now: Date = Date()) -> DailyBriefSnapshot {
        let records = (try? context.fetch(FetchDescriptor<AssistantRecord>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        let due = records.filter { $0.kind == "task" && !$0.isCompleted && AssistantRules.isDue($0.dueDate, now: now) }
        let radar = ConflictRadarService.scan(in: context, now: now)
        let conflicts = radar.filter { $0.kind != .openLoop }
        let loops = radar.filter { $0.kind == .openLoop }
        let highlights = Array(LifeTrackerService.extract(in: context).prefix(3))
        let recentMessages = (try? context.fetch(FetchDescriptor<ChatMessage>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))) ?? []
        let topics = Self.extractTopics(records: records, messages: Array(recentMessages.prefix(80)))
        let snapshot = DailyBriefSnapshot(
            generatedAt: now,
            dueTasks: due,
            conflicts: conflicts,
            openLoops: loops,
            trackerHighlights: highlights,
            learnedTopics: topics
        )
        WidgetSnapshotStore.update(from: snapshot)
        return snapshot
    }

    /// Learns recurring habits and actionable topics strictly on-device using active Goals and
    /// semantic life categories—never raw single words scraped from chats or OCR/document titles.
    static func extractTopics(records: [AssistantRecord], messages: [ChatMessage], limit: Int = 5) -> [DailyBriefTopic] {
        struct TopicBucket {
            let label: String
            let prompt: String
            let keywords: Set<String>
        }

        let buckets: [TopicBucket] = [
            TopicBucket(
                label: "Travel & Flights",
                prompt: "Check my upcoming trips, flights, or passport notes.",
                keywords: ["flight", "flights", "airport", "hotel", "passport", "visa", "trip", "trips", "vacation", "itinerary", "boarding", "airline", "travel"]
            ),
            TopicBucket(
                label: "Finances & Bills",
                prompt: "Show my upcoming bills, budgets, or invoices.",
                keywords: ["budget", "bill", "bills", "invoice", "invoices", "payment", "payments", "tax", "taxes", "bank", "mortgage", "rent", "credit", "refund", "subscription", "expense", "expenses", "payroll"]
            ),
            TopicBucket(
                label: "Shopping & Deals",
                prompt: "What's on my shopping list or recent orders?",
                keywords: ["bestbuy", "target", "walmart", "costco", "amazon", "grocery", "groceries", "shopping", "order", "orders", "delivery", "shipment", "tracking", "laptop", "phone", "price", "deal", "deals"]
            ),
            TopicBucket(
                label: "Health & Fitness",
                prompt: "Summarize my health, appointments, or workout notes.",
                keywords: ["gym", "workout", "running", "doctor", "dentist", "pharmacy", "medicine", "prescription", "sleep", "skincare", "nutrition", "clinic", "hospital", "appointment", "health", "fitness"]
            ),
            TopicBucket(
                label: "Career & Jobs",
                prompt: "Summarize my job applications or interview notes.",
                keywords: ["resume", "interview", "interviews", "job", "jobs", "career", "recruiter", "linkedin", "application", "applications", "offer", "salary", "promotion"]
            ),
            TopicBucket(
                label: "Family & Home",
                prompt: "Catch me up on family notes, birthdays, or home tasks.",
                keywords: ["mom", "dad", "spouse", "kids", "school", "family", "birthday", "birthdays", "anniversary", "home", "repair", "plumber", "hvac", "dog", "cat", "pet", "vet"]
            ),
            TopicBucket(
                label: "Work & Projects",
                prompt: "What are my open project tasks and deadlines?",
                keywords: ["meeting", "meetings", "deadline", "deadlines", "roadmap", "sprint", "project", "projects", "architecture", "release", "deploy", "client", "review", "launch"]
            ),
            TopicBucket(
                label: "Sports & Hobbies",
                prompt: "Any updates on my sports, games, or hobbies?",
                keywords: ["basketball", "soccer", "tennis", "cricket", "football", "baseball", "music", "guitar", "cooking", "recipe", "recipes", "garden", "movie", "movies", "book", "books", "reading", "practice", "game", "games"]
            ),
            TopicBucket(
                label: "Vehicle & Auto",
                prompt: "Check my car service, insurance, or DMV reminders.",
                keywords: ["car", "auto", "oil", "tire", "tires", "mechanic", "registration", "dmv", "tesla", "toyota", "honda", "ford", "mileage", "service", "insurance"]
            ),
            TopicBucket(
                label: "Learning & AI",
                prompt: "Summarize my study notes or learning goals.",
                keywords: ["swift", "xcode", "python", "course", "courses", "study", "studying", "research", "model", "models", "llm", "lora", "training", "exam", "homework"]
            ),
        ]

        var results: [DailyBriefTopic] = []
        var seenLabels: Set<String> = []

        // 1. Surface up to 2 short active Goals directly with concrete "next step" prompts.
        for record in records where record.kind == "goal" && !record.isCompleted {
            let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count >= 4, title.count <= 26,
                  !title.contains(where: { $0 == "\n" }),
                  seenLabels.insert(title.lowercased()).inserted else { continue }
            results.append(DailyBriefTopic(
                label: title,
                count: 5,
                customPrompt: "What's the next step for \(title)?"
            ))
            if results.count >= 2 { break }
        }

        func tokenize(_ text: String) -> Set<String> {
            let parts = text.lowercased().split { !$0.isLetter && !$0.isNumber }
            return Set(parts.map(String.init).filter { $0.count >= 3 && !$0.contains(where: \.isNumber) })
        }

        var bucketScores: [String: Int] = [:]
        var bucketMeta: [String: TopicBucket] = [:]

        for bucket in buckets {
            bucketMeta[bucket.label] = bucket
        }

        for record in records.prefix(60) {
            let tokens = tokenize(record.title)
            let weight = ["goal", "memory", "task"].contains(record.kind) ? 2 : 1
            for bucket in buckets where !tokens.isDisjoint(with: bucket.keywords) {
                bucketScores[bucket.label, default: 0] += weight
            }
        }

        for message in messages where message.isUser && !message.isDetachedFromStore {
            guard !ConversationRouter.isGreeting(message.content) else { continue }
            let tokens = tokenize(String(message.content.prefix(240)))
            for bucket in buckets where !tokens.isDisjoint(with: bucket.keywords) {
                bucketScores[bucket.label, default: 0] += 1
            }
        }

        let rankedBuckets = bucketScores
            .filter { $0.value >= 2 && !seenLabels.contains($0.key.lowercased()) }
            .sorted { lhs, rhs in
                lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
            }

        for (label, score) in rankedBuckets {
            guard results.count < limit, let meta = bucketMeta[label] else { break }
            results.append(DailyBriefTopic(label: meta.label, count: score, customPrompt: meta.prompt))
        }

        return results
    }

    static func snooze(_ record: AssistantRecord, days: Int = 1, in context: ModelContext) async throws {
        let previous = ActionAuditStore.snapshot(of: record)
        let base = max(record.dueDate ?? Date(), Date())
        let next = Calendar.current.date(byAdding: .day, value: days, to: base) ?? base.addingTimeInterval(86_400)
        record.dueDate = next
        record.updatedAt = Date()
        try context.save()
        await LocalScheduleService.syncNotifications(for: record)
        ActionAuditStore.record(
            operation: .snoozed,
            targetKind: record.kind,
            targetID: record.id,
            title: record.title,
            detail: "Snoozed to \(next.formatted(date: .abbreviated, time: .shortened))",
            sourceLabel: "Daily Brief",
            previousState: previous
        )
        WidgetSnapshotStore.refresh(in: context)
    }

    static func complete(_ record: AssistantRecord, in context: ModelContext) async throws {
        let previous = ActionAuditStore.snapshot(of: record)
        record.isCompleted = true
        record.updatedAt = Date()
        try context.save()
        await LocalScheduleService.syncNotifications(for: record)
        ActionAuditStore.record(
            operation: .completed,
            targetKind: record.kind,
            targetID: record.id,
            title: record.title,
            detail: "Marked complete",
            sourceLabel: "Daily Brief",
            previousState: previous
        )
        WidgetSnapshotStore.refresh(in: context)
    }
}

// MARK: - #5 Widget Snapshot Store & Deep Links

struct FiboWidgetSnapshot: Codable, Equatable {
    let headline: String
    let dueCount: Int
    let conflictCount: Int
    let openLoopCount: Int
    let topItems: [String]
    let avatarName: String
    let updatedAt: Date

    static let appGroup = "group.com.fibo.personalai"
    static let storageKey = "fibo.widget.snapshot.v1"

    static let placeholder = FiboWidgetSnapshot(
        headline: "All clear today",
        dueCount: 0,
        conflictCount: 0,
        openLoopCount: 0,
        topItems: ["Tap to ask Fibo anything"],
        avatarName: "Drift",
        updatedAt: Date()
    )
}

@MainActor
enum WidgetSnapshotStore {
    private static func storage(override: UserDefaults?) -> UserDefaults {
        if let override { return override }
        if Bundle.main.bundleIdentifier == "com.fibo.personalai.eval" { return .standard }
        return UserDefaults(suiteName: FiboWidgetSnapshot.appGroup) ?? .standard
    }
    static func update(from brief: DailyBriefSnapshot, defaults: UserDefaults? = nil) {
        let avatar = UserDefaults.standard.string(forKey: FiboAvatarStyle.storageKey)
            .flatMap(FiboAvatarStyle.init(rawValue:))?.title ?? FiboAvatarStyle.defaultStyle.title
        var top: [String] = []
        top.append(contentsOf: brief.dueTasks.prefix(2).map(\.title))
        top.append(contentsOf: brief.conflicts.prefix(1).map(\.title))
        if top.count < 3 {
            top.append(contentsOf: brief.openLoops.prefix(3 - top.count).map(\.title))
        }
        let payload = FiboWidgetSnapshot(
            headline: brief.headline,
            dueCount: brief.dueTasks.count,
            conflictCount: brief.conflicts.count,
            openLoopCount: brief.openLoops.count,
            topItems: Array(top.prefix(3)),
            avatarName: avatar,
            updatedAt: brief.generatedAt
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        let store = storage(override: defaults)
        store.set(data, forKey: FiboWidgetSnapshot.storageKey)
        #if canImport(WidgetKit)
        if defaults == nil && Bundle.main.bundleIdentifier != "com.fibo.personalai.eval" {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }

    static func refresh(in context: ModelContext) {
        _ = DailyBriefService.build(in: context)
    }

    static func load(defaults: UserDefaults? = nil) -> FiboWidgetSnapshot {
        let store = storage(override: defaults)
        guard let data = store.data(forKey: FiboWidgetSnapshot.storageKey),
              let decoded = try? JSONDecoder().decode(FiboWidgetSnapshot.self, from: data)
        else { return .placeholder }
        return decoded
    }
}

enum FiboDeepLink: Equatable {
    case chat
    case today
    case library
    case trackers
    case history
    case ask(String)

    init?(url: URL) {
        guard url.scheme?.lowercased() == "fibo" else { return nil }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "chat": self = .chat
        case "today": self = .today
        case "library": self = .library
        case "trackers": self = .trackers
        case "history": self = .history
        case "ask":
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let prompt = comps?.queryItems?.first(where: { $0.name == "prompt" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self = prompt.isEmpty ? .chat : .ask(prompt)
        default:
            return nil
        }
    }
}
