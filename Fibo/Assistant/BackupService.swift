import CryptoKit
import Foundation
import SwiftData

/// A portable authenticated archive. A random 256-bit recovery key is kept by the user,
/// not the device Keychain, so a replacement phone can decrypt it. Credentials are excluded.
enum BackupCrypto {
    private static let magic = Data("FIBO-BACKUP-1\n".utf8)
    static func makeKey() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }
    static func seal(_ payload: Data, recoveryKey: String) throws -> Data {
        let key = try key(recoveryKey)
        guard let combined = try AES.GCM.seal(payload, using: key, authenticating: magic).combined
        else { throw AssistantError.invalidArchive }
        return magic + combined
    }
    static func open(_ archive: Data, recoveryKey: String) throws -> Data {
        guard archive.starts(with: magic), archive.count <= 150 * 1024 * 1024 else {
            throw AssistantError.invalidArchive
        }
        do {
            return try AES.GCM.open(
                AES.GCM.SealedBox(combined: archive.dropFirst(magic.count)),
                using: key(recoveryKey), authenticating: magic)
        } catch { throw AssistantError.badPassword }
    }
    private static func key(_ text: String) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            bytes.count == 32
        else { throw AssistantError.badPassword }
        return SymmetricKey(data: bytes)
    }
}

@MainActor
enum BackupService {
    struct Row: Codable {
        let kind: String
        let data: Data
        init(_ kind: String, _ fields: [String: Any]) throws {
            self.kind = kind
            self.data = try JSONSerialization.data(withJSONObject: fields)
        }
        func fields() throws -> [String: Any] {
            guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let id = value["id"] as? String, UUID(uuidString: id) != nil
            else { throw AssistantError.invalidArchive }
            return value
        }
    }
    struct Payload: Codable {
        var version = 1
        var createdAt = Date()
        var rows: [Row]
        var originals: [String: Data]
    }
    static func export(from context: ModelContext, key: String) throws -> Data {
        var rows: [Row] = []
        for e in try context.fetch(FetchDescriptor<JournalEntry>()) {
            rows.append(
                try Row(
                    "journal",
                    [
                        "id": e.id.uuidString, "title": e.title, "content": e.content,
                        "category": e.category, "tags": e.tags, "created": e.createdAt.timeIntervalSince1970,
                        "updated": e.updatedAt.timeIntervalSince1970, "favorite": e.isFavorite,
                        "mood": e.mood ?? NSNull() as Any, "moodScore": e.moodScore ?? NSNull() as Any,
                        "location": e.locationName ?? NSNull() as Any,
                    ]))
        }
        for p in try context.fetch(FetchDescriptor<ProfileItem>()) {
            rows.append(
                try Row(
                    "profile",
                    [
                        "id": p.id.uuidString, "type": p.type, "title": p.title,
                        "subtitle": p.subtitle ?? NSNull() as Any, "content": p.content,
                        "start": p.startDate?.timeIntervalSince1970 ?? NSNull() as Any,
                        "end": p.endDate?.timeIntervalSince1970 ?? NSNull() as Any, "current": p.isCurrent,
                        "tags": p.tags, "level": p.proficiencyLevel ?? NSNull() as Any,
                        "created": p.createdAt.timeIntervalSince1970,
                        "updated": p.updatedAt.timeIntervalSince1970,
                        "metadata": p.metadataJSON ?? NSNull() as Any,
                    ]))
        }
        for a in try context.fetch(FetchDescriptor<EmailAccount>()) {
            rows.append(
                try Row(
                    "account",
                    [
                        "id": a.id.uuidString, "email": a.email, "provider": a.provider.rawValue,
                        "name": a.displayName, "created": a.createdAt.timeIntervalSince1970,
                        "updated": a.updatedAt.timeIntervalSince1970,
                        "sync": a.lastSyncDate?.timeIntervalSince1970 ?? NSNull() as Any,
                    ]))
        }
        for e in try context.fetch(FetchDescriptor<EmailMessage>()) {
            rows.append(
                try Row(
                    "email",
                    [
                        "id": e.id.uuidString, "providerID": e.messageId,
                        "thread": e.threadId ?? NSNull() as Any,
                        "subject": e.subject, "from": e.from, "fromName": e.fromName ?? NSNull() as Any,
                        "to": e.to,
                        "cc": e.cc ?? [], "bcc": e.bcc ?? [], "body": e.body,
                        "snippet": e.bodySnippet ?? NSNull() as Any,
                        "html": e.isHTML, "date": e.date.timeIntervalSince1970, "read": e.isRead,
                        "starred": e.isStarred,
                        "labels": e.labels ?? [], "attachments": e.hasAttachments,
                        "attachmentCount": e.attachmentCount,
                        "created": e.createdAt.timeIntervalSince1970, "converted": e.convertedToJournal,
                        "journalID": e.journalEntryId?.uuidString ?? NSNull() as Any,
                        "account": e.account?.id.uuidString ?? NSNull() as Any,
                    ]))
        }
        var originals: [String: Data] = [:]
        for d in try context.fetch(FetchDescriptor<DriveDocument>()) {
            rows.append(
                try Row(
                    "document",
                    [
                        "id": d.id.uuidString, "fileID": d.fileId, "name": d.name, "mime": d.mimeType,
                        "size": d.size, "modified": d.modifiedTime.timeIntervalSince1970,
                        "folder": d.folderPath ?? NSNull() as Any,
                        "link": d.webViewLink ?? NSNull() as Any, "text": d.extractedText ?? NSNull() as Any,
                        "parentID": d.parentFolderId ?? NSNull() as Any,
                        "parentName": d.parentFolderName ?? NSNull() as Any,
                        "origin": d.origin ?? NSNull() as Any,
                        "original": d.localOriginalName ?? NSNull() as Any,
                    ]))
            if let name = d.localOriginalName, AssistantRules.safeRelativePath(name) {
                originals[name] = try Data(
                    contentsOf: DataProtection.sourceDirectory.appendingPathComponent(name))
            }
        }
        for c in try context.fetch(FetchDescriptor<Conversation>()) {
            rows.append(
                try Row(
                    "conversation",
                    [
                        "id": c.id.uuidString, "title": c.title,
                        "created": c.createdAt.timeIntervalSince1970,
                        "updated": c.updatedAt.timeIntervalSince1970,
                        "pinned": c.isPinned, "summary": c.summary ?? NSNull() as Any,
                        "summaryThroughMessage": c.summaryThroughMessageID?.uuidString ?? NSNull() as Any,
                        "activeAttachments": c.activeAttachmentIDs ?? NSNull() as Any,
                        "isSideChat": c.isSideChat ?? false,
                    ]))
        }
        for m in try context.fetch(FetchDescriptor<ChatMessage>()) {
            rows.append(
                try Row(
                    "message",
                    [
                        "id": m.id.uuidString, "content": m.content, "role": m.role,
                        "date": m.timestamp.timeIntervalSince1970, "conversation": m.conversationId.uuidString,
                        "ids": m.contextIds ?? [], "snippets": m.contextSnippets ?? [],
                        "titles": m.contextTitles ?? [],
                        "types": m.contextTypes ?? [], "scores": m.contextScores ?? [],
                        "contextData": m.contextData?.base64EncodedString() ?? NSNull() as Any,
                        "dates": (m.contextDates ?? []).map { $0?.timeIntervalSince1970 ?? NSNull() as Any },
                        "helpful": m.isHelpful ?? NSNull() as Any, "feedback": m.feedback ?? NSNull() as Any,
                        "reminderReply": m.isReminderReply ?? NSNull() as Any,
                        "suggestedFollowUps": m.suggestedFollowUps ?? NSNull() as Any,
                    ]))
        }
        for r in try AssistantStore.records(in: context) {
            rows.append(
                try Row(
                    "assistant",
                    [
                        "id": r.id.uuidString, "kind": r.kind, "title": r.title, "content": r.content,
                        "created": r.createdAt.timeIntervalSince1970,
                        "updated": r.updatedAt.timeIntervalSince1970,
                        "due": r.dueDate?.timeIntervalSince1970 ?? NSNull() as Any,
                        "parent": r.parentID?.uuidString ?? NSNull() as Any,
                        "completed": r.isCompleted, "confirmed": r.isConfirmed,
                        "references": r.referenceData?.base64EncodedString() ?? NSNull() as Any,
                        "externalID": r.externalID ?? NSNull() as Any,
                        "externalKind": r.externalKind ?? NSNull() as Any,
                        "schedule": r.scheduleData?.base64EncodedString() ?? NSNull() as Any,
                    ]))
        }
        let payload = try JSONEncoder().encode(Payload(rows: rows, originals: originals))
        guard payload.count <= 100 * 1024 * 1024 else { throw AssistantError.tooLarge }
        return try BackupCrypto.seal(payload, recoveryKey: key)
    }

    /// Additive restore in a separate context: failed validation/save never mutates the UI context.
    /// Existing IDs are preserved. API keys, OAuth tokens and network settings are never restored.
    static func restore(_ archive: Data, key: String, container: ModelContainer) throws -> Int {
        let payload = try JSONDecoder().decode(
            Payload.self, from: BackupCrypto.open(archive, recoveryKey: key))
        guard payload.version == 1, payload.rows.count <= 50_000,
            payload.originals.keys.allSatisfy({ AssistantRules.safeRelativePath($0) && !$0.contains("/") }
            )
        else { throw AssistantError.invalidArchive }
        let parsed = try payload.rows.map { ($0.kind, try $0.fields()) }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var known = Set<String>()
        for m in try context.fetch(FetchDescriptor<JournalEntry>()) {
            known.insert("journal:" + m.id.uuidString)
        }
        for m in try context.fetch(FetchDescriptor<ProfileItem>()) {
            known.insert("profile:" + m.id.uuidString)
        }
        for m in try context.fetch(FetchDescriptor<EmailMessage>()) {
            known.insert("email:" + m.id.uuidString)
        }
        for m in try context.fetch(FetchDescriptor<DriveDocument>()) {
            known.insert("document:" + m.id.uuidString)
        }
        let existingConversations = try context.fetch(FetchDescriptor<Conversation>())
        for m in existingConversations {
            known.insert("conversation:" + m.id.uuidString)
        }
        var checkpointDates: [UUID: Date] = [:]
        let checkpoints = Set(existingConversations.compactMap(\.summaryThroughMessageID))
        for m in try context.fetch(FetchDescriptor<ChatMessage>()) {
            known.insert("message:" + m.id.uuidString)
            if checkpoints.contains(m.id) { checkpointDates[m.id] = m.timestamp }
        }
        for m in try AssistantStore.records(in: context) {
            known.insert("assistant:" + m.id.uuidString)
        }
        var accounts = Dictionary(
            (try context.fetch(FetchDescriptor<EmailAccount>())).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        for (kind, f) in parsed where kind == "account" {
            let id = try f.uuid("id")
            if accounts[id] == nil {
                let a = EmailAccount(
                    id: id, email: try f.required("email"),
                    provider: EmailProvider(rawValue: f.string("provider")) ?? .gmail,
                    displayName: f.string("name"), createdAt: f.date("created") ?? Date(),
                    updatedAt: f.date("updated") ?? Date())
                a.lastSyncDate = f.date("sync")
                context.insert(a)
                accounts[id] = a
            }
        }
        var added = 0
        var oldestImportedMessage: [UUID: Date] = [:]
        for (kind, f) in parsed where kind != "account" {
            let id = try f.uuid("id")
            guard known.insert(kind + ":" + id.uuidString).inserted else { continue }
            switch kind {
            case "journal":
                context.insert(
                    JournalEntry(
                        id: id, title: f.string("title"), content: try f.required("content"),
                        category: f.string("category"), tags: f.strings("tags"),
                        createdAt: f.date("created") ?? Date(), updatedAt: f.date("updated") ?? Date(),
                        isFavorite: f.bool("favorite"),
                        mood: f["mood"] as? String, moodScore: f["moodScore"] as? Int,
                        locationName: f["location"] as? String))
            case "profile":
                context.insert(
                    ProfileItem(
                        id: id, type: f.string("type"), title: f.string("title"),
                        subtitle: f["subtitle"] as? String,
                        content: try f.required("content"), startDate: f.date("start"), endDate: f.date("end"),
                        isCurrent: f.bool("current"), tags: f.strings("tags"),
                        proficiencyLevel: f["level"] as? Int, createdAt: f.date("created") ?? Date(),
                        updatedAt: f.date("updated") ?? Date(), metadataJSON: f["metadata"] as? String))
            case "email":
                let e = EmailMessage(
                    id: id, messageId: try f.required("providerID"), threadId: f["thread"] as? String,
                    subject: f.string("subject"),
                    from: f.string("from"), fromName: f["fromName"] as? String, to: f.strings("to"),
                    cc: f.strings("cc"), bcc: f.strings("bcc"),
                    body: try f.required("body"), bodySnippet: f["snippet"] as? String,
                    isHTML: f.bool("html"), date: f.date("date") ?? Date(),
                    isRead: f.bool("read"), isStarred: f.bool("starred"), labels: f.strings("labels"),
                    hasAttachments: f.bool("attachments"),
                    attachmentCount: f["attachmentCount"] as? Int ?? 0,
                    createdAt: f.date("created") ?? Date(), convertedToJournal: f.bool("converted"),
                    journalEntryId: (f["journalID"] as? String).flatMap(UUID.init(uuidString:)))
                e.account = (f["account"] as? String).flatMap(UUID.init(uuidString:)).flatMap {
                    accounts[$0]
                }
                context.insert(e)
            case "document":
                let d = DriveDocument(
                    id: id, fileId: try f.required("fileID"), name: f.string("name"),
                    mimeType: f.string("mime"), size: f["size"] as? Int64 ?? 0,
                    modifiedTime: f.date("modified") ?? Date(), folderPath: f["folder"] as? String,
                    webViewLink: f["link"] as? String,
                    parentFolderId: f["parentID"] as? String, parentFolderName: f["parentName"] as? String)
                d.extractedText = f["text"] as? String
                d.origin = f["origin"] as? String
                if let original = f["original"] as? String {
                    guard payload.originals[original] != nil else { throw AssistantError.invalidArchive }
                    d.localOriginalName = original
                }
                context.insert(d)
            case "conversation":
                context.insert(
                    Conversation(
                        id: id, title: f.string("title"), createdAt: f.date("created") ?? Date(),
                        updatedAt: f.date("updated") ?? Date(),
                        isPinned: f.bool("pinned"), summary: f["summary"] as? String,
                        summaryThroughMessageID: (f["summaryThroughMessage"] as? String).flatMap(UUID.init(uuidString:)),
                        activeAttachmentIDs: f["activeAttachments"] as? [String],
                        isSideChat: f["isSideChat"] as? Bool))
            case "message":
                let m = ChatMessage(
                    id: id, content: try f.required("content"), role: f.string("role"),
                    timestamp: f.date("date") ?? Date(),
                    conversationId: try f.uuid("conversation"), contextIds: f.strings("ids"),
                    contextSnippets: f.strings("snippets"),
                    contextTitles: f.strings("titles"), contextTypes: f.strings("types"),
                    contextScores: f["scores"] as? [Float],
                    isHelpful: f["helpful"] as? Bool, feedback: f["feedback"] as? String)
                m.contextData = (f["contextData"] as? String).flatMap { Data(base64Encoded: $0) }
                m.isReminderReply = f["reminderReply"] as? Bool
                m.suggestedFollowUps = (f["suggestedFollowUps"] as? [String]).map {
                    var prompts: [String] = []
                    for value in $0 {
                        if let retry = ChatFollowUp.predictedRetry(from: value) {
                            prompts.append(retry.storedValue)
                        } else if let action = ChatFollowUp.predictedAction(from: value) {
                            prompts.append(action.storedValue)
                        } else if let question = ChatFollowUp.generated(from: value).first {
                            prompts.append(ChatFollowUp.isPrediction(value) ? question.storedValue : question.prompt)
                        }
                    }
                    return Array(prompts.prefix(3))
                }
                m.contextDates = (f["dates"] as? [Any])?.map {
                    ($0 as? Double).map(Date.init(timeIntervalSince1970:))
                }
                context.insert(m)
                oldestImportedMessage[m.conversationId] = min(oldestImportedMessage[m.conversationId] ?? m.timestamp, m.timestamp)
            case "assistant":
                let r = AssistantRecord(
                    kind: RecordKind(rawValue: f.string("kind")) ?? .activity, title: f.string("title"),
                    content: f.string("content"))
                r.kind = f.string("kind")
                r.id = id
                r.createdAt = f.date("created") ?? Date()
                r.updatedAt = f.date("updated") ?? Date()
                r.dueDate = f.date("due")
                r.parentID = (f["parent"] as? String).flatMap(UUID.init(uuidString:))
                r.isCompleted = f.bool("completed")
                r.isConfirmed = f.bool("confirmed")
                r.referenceData = (f["references"] as? String).flatMap { Data(base64Encoded: $0) }
                r.externalID = f["externalID"] as? String
                r.externalKind = f["externalKind"] as? String
                r.scheduleData = (f["schedule"] as? String).flatMap { Data(base64Encoded: $0) }
                context.insert(r)
            default: throw AssistantError.invalidArchive
            }
            added += 1
        }
        // Stage originals before committing records. Only new files are written; failed restore
        // cleans these up. Existing source files are never overwritten by an archive.
        var staged: [URL] = []
        for conversation in existingConversations {
            guard let imported = oldestImportedMessage[conversation.id],
                  let checkpoint = conversation.summaryThroughMessageID,
                  checkpointDates[checkpoint].map({ imported <= $0 }) ?? true else { continue }
            // An older imported turn changes the prefix covered by the notes.
            conversation.summary = nil
            conversation.summaryThroughMessageID = nil
        }
        do {
            try FileManager.default.createDirectory(
                at: DataProtection.sourceDirectory, withIntermediateDirectories: true)
            for (name, bytes) in payload.originals {
                let url = DataProtection.sourceDirectory.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try DataProtection.write(bytes, to: url)
                    staged.append(url)
                }
            }
            // Restore must honor forgotten-source exclusions even if the archive contains older answers.
            let excluded = AssistantStore.excludedIDs(in: context)
            // Pending memories are excluded from recall until confirmed, but they are
            // still user data. Only explicit forgetting tombstones justify purging
            // restored memories and derived content.
            let forgotten = Set(
                try AssistantStore.records(in: context).filter { $0.kind == "excluded" }.map(\.content))
            if !forgotten.isEmpty {
                for m in try context.fetch(FetchDescriptor<ChatMessage>()) {
                    context.delete(m)
                }
                for conversation in try context.fetch(FetchDescriptor<Conversation>()) {
                    context.delete(conversation)
                }
                for r in try AssistantStore.records(in: context)
                where r.kind == "output" || (r.kind == "memory" && forgotten.contains(r.sourceID)) {
                    context.delete(r)
                }
            }
            try context.save()
            AssistantStore.invalidateRecall()
            for id in excluded { RAGService.shared.removeSource(id) }
        } catch {
            context.rollback()
            for url in staged { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        return added
    }
}

extension Dictionary where Key == String, Value == Any {
    fileprivate func required(_ key: String) throws -> String {
        guard let value = self[key] as? String else { throw AssistantError.invalidArchive }
        return value
    }
    fileprivate func uuid(_ key: String) throws -> UUID {
        guard let value = UUID(uuidString: try required(key)) else {
            throw AssistantError.invalidArchive
        }
        return value
    }
    fileprivate func string(_ key: String) -> String { self[key] as? String ?? "" }
    fileprivate func strings(_ key: String) -> [String] { self[key] as? [String] ?? [] }
    fileprivate func bool(_ key: String) -> Bool { self[key] as? Bool ?? false }
    fileprivate func date(_ key: String) -> Date? {
        (self[key] as? Double).map(Date.init(timeIntervalSince1970:))
    }
}
