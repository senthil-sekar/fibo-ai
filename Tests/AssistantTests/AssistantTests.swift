import SwiftData
import UIKit
import XCTest

@testable import Fibo

@MainActor
final class AssistantTests: XCTestCase {
    private var priorPrivacy: Any?
    override func setUp() async throws {
        priorPrivacy = UserDefaults.standard.object(forKey: "strictLocalMode")
        UserDefaults.standard.set(true, forKey: "strictLocalMode")
        LocalVectorStore.shared.deleteAll()
    }
    override func tearDown() async throws {
        if let priorPrivacy {
            UserDefaults.standard.set(priorPrivacy, forKey: "strictLocalMode")
        } else {
            UserDefaults.standard.removeObject(forKey: "strictLocalMode")
        }
        LocalVectorStore.shared.deleteAll()
        await LocalVectorStore.shared.flush()
    }
    private func container() throws -> ModelContainer {
        let schema = Schema([
            JournalEntry.self, ProfileItem.self, ChatMessage.self, Conversation.self,
            EmailAccount.self, EmailMessage.self, DriveDocument.self, AssistantRecord.self,
        ])
        return try ModelContainer(
            for: schema,
            configurations: [
                ModelConfiguration(
                    schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            ])
    }
    func testStrictLocalBlocksDirectCloudProviderAndConnector() async throws {
        XCTAssertEqual(Configuration.llmMode, .localLLM)
        do {
            _ = try await NetworkAccess.shared.data(
                from: URL(string: "https://example.invalid/private")!)
            XCTFail("Network request should be rejected before sending")
        } catch { XCTAssertTrue(error is PrivacyPolicy.PolicyError) }
        do {
            _ = try await OpenAIDirectProvider(apiKey: "not-a-real-key", model: "unused").complete(
                systemPrompt: "test", userMessage: "private", history: [])
            XCTFail("A direct provider call must also be blocked")
        } catch { XCTAssertTrue(error is PrivacyPolicy.PolicyError) }
    }
    func testBackupAuthenticationAndWrongKey() throws {
        let key = BackupCrypto.makeKey()
        let plain = Data("private memory".utf8)
        var encrypted = try BackupCrypto.seal(plain, recoveryKey: key)
        XCTAssertFalse(encrypted.range(of: plain) != nil)
        XCTAssertEqual(try BackupCrypto.open(encrypted, recoveryKey: key), plain)
        XCTAssertThrowsError(try BackupCrypto.open(encrypted, recoveryKey: BackupCrypto.makeKey()))
        encrypted[encrypted.count - 1] ^= 1
        XCTAssertThrowsError(try BackupCrypto.open(encrypted, recoveryKey: key))
    }
    func testBackupRoundTripAndIdempotentRestore() throws {
        let source = try container()
        let c = source.mainContext
        let journal = JournalEntry(
            title: "Trip", content: "Lisbon", tags: ["travel"], isFavorite: true, mood: "Happy",
            moodScore: 4)
        let profile = ProfileItem(title: "Swift", content: "iOS", proficiencyLevel: 4)
        let account = EmailAccount(
            email: "test@example.invalid", provider: .gmail, displayName: "Test", isConnected: true)
        let email = EmailMessage(
            messageId: "m1", subject: "Meeting", from: "source@example.invalid",
            to: [account.email],
            body: "Friday", date: Date(), isStarred: true)
        email.account = account
        let doc = DriveDocument(fileId: "drive-test", name: "Notes", mimeType: "text/plain")
        doc.extractedText = "Original source"
        let conversation = Conversation(title: "Recall", isPinned: true)
        let message = ChatMessage(
            content: "Lisbon [1]", role: "assistant", conversationId: conversation.id,
            contextIds: [journal.id.uuidString], contextSnippets: ["Lisbon"],
            contextTitles: ["Trip"],
            contextTypes: ["journal"], contextScores: [0.5], isHelpful: true)
        message.contextDates = [journal.createdAt]
        let memory = AssistantRecord(
            kind: .memory, title: "Preference", content: "Morning meetings")
        let goal = AssistantRecord(kind: .goal, title: "Learn")
        let task = AssistantRecord(kind: .task, title: "Practice")
        task.parentID = goal.id
        task.dueDate = Date()
        task.externalID = "already-created"
        task.externalKind = "reminder"
        c.insert(journal)
        c.insert(profile)
        c.insert(account)
        c.insert(email)
        c.insert(doc)
        c.insert(conversation)
        c.insert(message)
        c.insert(memory)
        c.insert(goal)
        c.insert(task)
        try c.save()
        let key = BackupCrypto.makeKey()
        let archive = try BackupService.export(from: c, key: key)
        let destination = try container()
        XCTAssertEqual(try BackupService.restore(archive, key: key, container: destination), 9)
        let dc = ModelContext(destination)
        XCTAssertEqual(try dc.fetch(FetchDescriptor<JournalEntry>()).first?.tags, ["travel"])
        XCTAssertEqual(try dc.fetch(FetchDescriptor<ProfileItem>()).first?.proficiencyLevel, 4)
        XCTAssertEqual(try dc.fetch(FetchDescriptor<EmailAccount>()).first?.isConnected, false)
        XCTAssertEqual(
            try dc.fetch(FetchDescriptor<EmailMessage>()).first?.account?.email, account.email)
        XCTAssertEqual(
            try dc.fetch(FetchDescriptor<DriveDocument>()).first?.extractedText, "Original source")
        XCTAssertEqual(try dc.fetch(FetchDescriptor<ChatMessage>()).first?.isHelpful, true)
        XCTAssertEqual(try dc.fetch(FetchDescriptor<ChatMessage>()).first?.contextDates?.count, 1)
        let restoredTask = try AssistantStore.records(in: dc).first { $0.kind == "task" }
        XCTAssertEqual(restoredTask?.parentID, goal.id)
        XCTAssertEqual(restoredTask?.externalID, "already-created")
        XCTAssertEqual(try BackupService.restore(archive, key: key, container: destination), 0)
        XCTAssertEqual(try dc.fetch(FetchDescriptor<EmailMessage>()).count, 1)
    }
    func testInvalidBackupDoesNotPartiallyImport() throws {
        let target = try container()
        let valid = try BackupService.Row(
            "journal", ["id": UUID().uuidString, "content": "private"])
        let invalid = try BackupService.Row("unknown", ["id": UUID().uuidString])
        let payload = BackupService.Payload(rows: [valid, invalid], originals: [:])
        let key = BackupCrypto.makeKey()
        let archive = try BackupCrypto.seal(JSONEncoder().encode(payload), recoveryKey: key)
        XCTAssertThrowsError(try BackupService.restore(archive, key: key, container: target))
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<JournalEntry>()).count, 0)
    }
    func testBackupRejectsTraversal() throws {
        let payload = BackupService.Payload(rows: [], originals: ["../escape": Data([1])])
        let key = BackupCrypto.makeKey()
        let archive = try BackupCrypto.seal(JSONEncoder().encode(payload), recoveryKey: key)
        XCTAssertThrowsError(try BackupService.restore(archive, key: key, container: container()))
    }
    func testForgetPreventsRebuildAndOldBackupResurrection() async throws {
        let db = try container()
        let c = db.mainContext
        RAGService.shared.configure(modelContext: c)
        let journal = JournalEntry(title: "Preference", content: "Morning meetings")
        c.insert(journal)
        let ref = ChatContext(
            documentId: journal.id.uuidString, documentType: "journal", title: journal.title,
            snippet: journal.content, relevanceScore: 1, date: journal.createdAt)
        let memory = AssistantRecord(
            kind: .memory, title: "Preference", content: "Morning meetings", references: [ref])
        c.insert(memory)
        try await AssistantStore.save(memory, in: c)
        let conversation = Conversation(title: "Morning meetings")
        c.insert(conversation)
        c.insert(
            ChatMessage(
                content: "Morning meetings", role: "assistant", conversationId: conversation.id))
        c.insert(AssistantRecord(kind: .output, title: "Summary", content: "Morning meetings"))
        try c.save()
        let key = BackupCrypto.makeKey()
        let oldBackup = try BackupService.export(from: c, key: key)
        try AssistantStore.forget(memory, in: c)
        XCTAssertEqual(try c.fetch(FetchDescriptor<JournalEntry>()).count, 1)
        XCTAssertTrue(AssistantStore.excludedIDs(in: c).contains(journal.id.uuidString))
        XCTAssertEqual(try c.fetch(FetchDescriptor<ChatMessage>()).count, 0)
        _ = await RAGService.shared.rebuildIndex(
            entries: [journal], items: [], emails: [], documents: [])
        XCTAssertEqual(LocalVectorStore.shared.documentCount, 0)
        _ = try BackupService.restore(oldBackup, key: key, container: db)
        let fresh = ModelContext(db)
        XCTAssertFalse(
            try AssistantStore.records(in: fresh).contains {
                $0.kind == "memory" || $0.kind == "output"
            })
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<ChatMessage>()).count, 0)
        XCTAssertEqual(
            try fresh.fetch(FetchDescriptor<Conversation>()).count, 0,
            "Restoring an old backup must not resurrect forgotten conversation titles")
    }
    func testHybridRetrievalFiltersAndExclusions() async throws {
        let old = Date(timeIntervalSince1970: 1000)
        let recent = Date()
        let index = LocalVectorStore.shared
        func doc(_ id: String, _ type: String, _ date: Date) -> LocalVectorStore.VectorDocument {
            .init(
                id: id + "#0", type: type, title: "Lisbon trip", content: "Lisbon itinerary",
                vector: [],
                indexedAt: date, metadata: ["sourceDate": date.ISO8601Format()])
        }
        index.replaceAll(with: [doc("old", "journal", old), doc("new", "document", recent)])
        let result = try await VectorDBService.shared.search(
            query: "Lisbon", type: "document", since: recent.addingTimeInterval(-60))
        XCTAssertEqual(result.map(\.sourceId), ["new"])
        let excluded = try await VectorDBService.shared.search(
            query: "Lisbon", excludedIDs: ["old", "new"])
        XCTAssertTrue(excluded.isEmpty)
    }
    func testCaptureDeduplicatesAndEmptyImportDoesNotCreateRecords() async throws {
        let db = try container()
        let c = db.mainContext
        RAGService.shared.configure(modelContext: c)
        let data = Data("A unique capture fixture".utf8)
        let one = try await DocumentCapture.store(
            data: data, name: "First", mimeType: "text/plain", in: c)
        let two = try await DocumentCapture.store(
            data: data, name: "Second", mimeType: "text/plain", in: c)
        XCTAssertEqual(one.id, two.id)
        do {
            _ = try await DocumentCapture.store(
                data: Data("   ".utf8), name: "Empty", mimeType: "text/plain", in: c)
            XCTFail("Empty capture")
        } catch {}
        XCTAssertEqual(try c.fetch(FetchDescriptor<DriveDocument>()).count, 1)
        if let name = one.localOriginalName {
            try? FileManager.default.removeItem(
                at: DataProtection.sourceDirectory.appendingPathComponent(name))
        }
    }
    func testDocumentOCRAndPDFText() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 240)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 240))
            ("Fibo private notes" as NSString).draw(
                at: CGPoint(x: 30, y: 70),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 60), .foregroundColor: UIColor.black,
                ])
        }
        let text = try await DocumentCapture.extract(data: image.pngData()!, mimeType: "image/png")
        XCTAssertTrue(text.lowercased().contains("fibo"))
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 600, height: 800))
        let pdf = renderer.pdfData { ctx in
            ctx.beginPage()
            ("Lisbon travel notes" as NSString).draw(
                at: CGPoint(x: 30, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
        }
        let extracted = try await DocumentCapture.extract(data: pdf, mimeType: "application/pdf")
        XCTAssertTrue(extracted.contains("[Page 1]"))
        XCTAssertTrue(extracted.contains("Lisbon"))
    }
    func testDuplicateNativeActionIsRefusedBeforePermissionOrWrite() throws {
        let db = try container()
        let task = AssistantRecord(kind: .task, title: "Already exported")
        task.externalKind = "pending reminder"
        db.mainContext.insert(task)
        XCTAssertThrowsError(
            try NativeActionService.shared.create(
                task: task, reminder: true, title: task.title, notes: "", date: nil, end: Date(),
                calendarID: "unused", context: db.mainContext)
        ) { error in
            XCTAssertTrue(error is NativeActionService.ActionError)
        }
    }

    func testConfirmedGoalsAndTaskCompletionAreSearchable() async throws {
        let db = try container()
        let context = db.mainContext
        RAGService.shared.configure(modelContext: context)
        let goal = AssistantRecord(
            kind: .goal, title: "Learn Lisbon history", content: "Read three books")
        let task = AssistantRecord(
            kind: .task, title: "Lisbon reading", content: "Read chapter one")
        task.parentID = goal.id
        context.insert(goal)
        context.insert(task)
        try await AssistantStore.save(goal, in: context)
        try await AssistantStore.save(task, in: context)
        let goals = try await VectorDBService.shared.search(query: "Lisbon", type: "goal")
        XCTAssertEqual(goals.first?.sourceId, goal.sourceID)
        task.isCompleted = true
        try await AssistantStore.save(task, in: context)
        let result = try await VectorDBService.shared.search(query: "Lisbon", type: "task")
        XCTAssertTrue(result.first?.text.contains("Status: completed") == true)
        XCTAssertNotNil(result.first?.sourceVersion)
    }
    func testNewPreferenceRetiresPriorConfirmedMemory() async throws {
        let db = try container()
        let context = db.mainContext
        RAGService.shared.configure(modelContext: context)
        let prior = AssistantRecord(kind: .memory, title: "Meeting preference", content: "Morning")
        context.insert(prior)
        try await AssistantStore.save(prior, in: context)
        let replacement = AssistantRecord(
            kind: .memory, title: "Meeting preference", content: "Afternoon")
        context.insert(replacement)
        try await AssistantStore.save(replacement, in: context)
        XCTAssertFalse(prior.isConfirmed)
        XCTAssertTrue(AssistantStore.excludedIDs(in: context).contains(prior.sourceID))
        XCTAssertFalse(
            LocalVectorStore.shared.allDocuments.contains {
                VectorDBService.sourceId(ofChunk: $0.id) == prior.sourceID
            }
        )
    }
    func testBackupPreservesPendingMemoriesAndUnrelatedHistory() throws {
        let source = try container()
        let pending = AssistantRecord(
            kind: .memory, title: "Unconfirmed preference", content: "Evenings")
        pending.isConfirmed = false
        source.mainContext.insert(pending)
        source.mainContext.insert(ChatMessage(content: "Unrelated conversation", role: "user"))
        source.mainContext.insert(
            AssistantRecord(kind: .output, title: "Unrelated draft", content: "Draft"))
        try source.mainContext.save()
        let key = BackupCrypto.makeKey()
        let archive = try BackupService.export(from: source.mainContext, key: key)
        let destination = try container()
        _ = try BackupService.restore(archive, key: key, container: destination)
        let context = ModelContext(destination)
        let memories = try AssistantStore.records(in: context).filter { $0.kind == "memory" }
        XCTAssertEqual(memories.count, 1, "Pending memories must survive backup for user review")
        XCTAssertEqual(memories.first?.isConfirmed, false)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ChatMessage>()).count, 1)
        XCTAssertEqual(
            try AssistantStore.records(in: context).filter { $0.kind == "output" }.count, 1)
        XCTAssertTrue(AssistantStore.excludedIDs(in: context).contains(pending.sourceID))
    }

    func testBackupRejectsUnsupportedVersionAndMissingRequiredFieldsAtomically() throws {
        let key = BackupCrypto.makeKey()
        var future = BackupService.Payload(rows: [], originals: [:])
        future.version = 2
        let target = try container()
        let futureArchive = try BackupCrypto.seal(JSONEncoder().encode(future), recoveryKey: key)
        XCTAssertThrowsError(try BackupService.restore(futureArchive, key: key, container: target))
        let payload = BackupService.Payload(
            rows: [
                try BackupService.Row(
                    "journal", ["id": UUID().uuidString, "content": "Valid first row"]),
                try BackupService.Row(
                    "journal", ["id": UUID().uuidString, "title": "Missing content"]),
            ], originals: [:])
        let malformed = try BackupCrypto.seal(JSONEncoder().encode(payload), recoveryKey: key)
        XCTAssertThrowsError(try BackupService.restore(malformed, key: key, container: target))
        XCTAssertEqual(try ModelContext(target).fetch(FetchDescriptor<JournalEntry>()).count, 0)
    }

    func testBackupRejectsBadHeadersTruncationAndInvalidRecoveryKeys() throws {
        let key = BackupCrypto.makeKey()
        let archive = try BackupCrypto.seal(Data("fixture".utf8), recoveryKey: key)
        XCTAssertThrowsError(try BackupCrypto.open(Data("not a backup".utf8), recoveryKey: key))
        XCTAssertThrowsError(try BackupCrypto.open(Data(archive.prefix(20)), recoveryKey: key))
        XCTAssertThrowsError(try BackupCrypto.open(archive, recoveryKey: "invalid"))
        XCTAssertThrowsError(
            try BackupCrypto.seal(
                Data(), recoveryKey: Data(repeating: 0, count: 16).base64EncodedString()))
        XCTAssertEqual(
            try BackupCrypto.open(archive, recoveryKey: " \n" + key + "\n"), Data("fixture".utf8))
    }

    func testUnconfirmedMemoryIsNotIndexedUntilConfirmed() async throws {
        let db = try container()
        RAGService.shared.configure(modelContext: db.mainContext)
        let memory = AssistantRecord(
            kind: .memory, title: "Quokka preference", content: "Quokka mornings")
        memory.isConfirmed = false
        db.mainContext.insert(memory)
        try await AssistantStore.save(memory, in: db.mainContext)
        XCTAssertTrue(AssistantStore.excludedIDs(in: db.mainContext).contains(memory.sourceID))
        XCTAssertFalse(
            LocalVectorStore.shared.allDocuments.contains {
                VectorDBService.sourceId(ofChunk: $0.id) == memory.sourceID
            })
        memory.isConfirmed = true
        try await AssistantStore.save(memory, in: db.mainContext)
        let results = try await VectorDBService.shared.search(query: "Quokka", type: "memory")
        XCTAssertEqual(results.first?.sourceId, memory.sourceID)
        XCTAssertFalse(AssistantStore.excludedIDs(in: db.mainContext).contains(memory.sourceID))
    }

    func testDuplicateMemoryAndBlankTitleAreRejected() async throws {
        let db = try container()
        RAGService.shared.configure(modelContext: db.mainContext)
        let existing = AssistantRecord(
            kind: .memory, title: "Meeting Preference", content: "Morning")
        db.mainContext.insert(existing)
        try await AssistantStore.save(existing, in: db.mainContext)
        let duplicate = AssistantRecord(
            kind: .memory, title: " meeting preference ", content: " morning ")
        db.mainContext.insert(duplicate)
        do {
            try await AssistantStore.save(duplicate, in: db.mainContext)
            XCTFail("Normalized duplicate must be rejected")
        } catch { XCTAssertTrue(error is AssistantError) }
        db.mainContext.delete(duplicate)
        let blank = AssistantRecord(kind: .task, title: " \n ")
        db.mainContext.insert(blank)
        do {
            try await AssistantStore.save(blank, in: db.mainContext)
            XCTFail("Blank title must be rejected")
        } catch { XCTAssertTrue(error is AssistantError) }
        XCTAssertTrue(existing.isConfirmed)
    }

    func testCitationsResolveCurrentOriginalAndHandleLegacyMissingFields() throws {
        let db = try container()
        let entry = JournalEntry(title: "Original", content: "Updated original text")
        db.mainContext.insert(entry)
        let message = ChatMessage(
            content: "Answer", role: "assistant", contextIds: [entry.id.uuidString, "missing"],
            contextSnippets: ["Stale snippet"], contextTitles: ["Original"],
            contextTypes: ["journal"], contextScores: [])
        let refs = AssistantStore.references(for: message)
        XCTAssertEqual(refs.count, 2)
        XCTAssertEqual(refs[1].title, "Source")
        XCTAssertEqual(refs[1].relevanceScore, 0)
        XCTAssertTrue(
            try AssistantStore.sourceText(refs[0], in: db.mainContext).contains(
                "Updated original text"))
        XCTAssertThrowsError(try AssistantStore.sourceText(refs[1], in: db.mainContext))
    }

    func testMalformedUnsupportedAndOversizeDocumentsAreRejected() async throws {
        for (data, mime) in [
            (Data("not a pdf".utf8), "application/pdf"),
            (Data("not an image".utf8), "image/png"),
            (Data([0xff, 0xfe, 0xff]), "text/plain"),
            (
                Data("word".utf8),
                "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            ),
            (Data(repeating: 65, count: 25 * 1024 * 1024 + 1), "text/plain"),
        ] {
            do {
                _ = try await DocumentCapture.extract(data: data, mimeType: mime)
                XCTFail("Invalid input should be rejected: \(mime)")
            } catch { XCTAssertTrue(error is AssistantError) }
        }
    }

    func testWorkflowRejectsMissingOrExcludedSourcesWithoutSavingDraft() async throws {
        let db = try container()
        let memory = AssistantRecord(kind: .memory, title: "Private", content: "Do not use")
        memory.isConfirmed = false
        db.mainContext.insert(memory)
        let ref = ChatContext(
            documentId: memory.sourceID, documentType: "memory", title: memory.title,
            snippet: memory.content, relevanceScore: 1, date: nil)
        for refs in [[], [ref]] {
            do {
                _ = try await WorkflowService.shared.run(
                    title: "Draft", instruction: "Summarize", references: refs, in: db.mainContext)
                XCTFail("No usable sources must fail before generation")
            } catch { XCTAssertTrue(error is WorkflowService.WorkflowError) }
        }
        XCTAssertFalse(WorkflowService.shared.isRunning)
        XCTAssertFalse(
            try AssistantStore.records(in: db.mainContext).contains { $0.kind == "output" })
    }

    func testModelInventoryRejectsIncompleteAndUnsafeShards() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertFalse(ModelFiles.validate(at: directory))
        try Data("{}".utf8).write(to: directory.appendingPathComponent("config.json"))
        try Data("tokenizer".utf8).write(to: directory.appendingPathComponent("tokenizer.json"))
        try Data(repeating: 0, count: 16).write(
            to: directory.appendingPathComponent("model.safetensors"))
        XCTAssertTrue(ModelFiles.validate(at: directory))
        for shard in ["missing.safetensors", "../escape.safetensors"] {
            try JSONSerialization.data(withJSONObject: ["weight_map": ["weight": shard]])
                .write(to: directory.appendingPathComponent("model.safetensors.index.json"))
            XCTAssertFalse(ModelFiles.validate(at: directory))
        }
        try FileManager.default.removeItem(
            at: directory.appendingPathComponent("model.safetensors.index.json"))
        let manifest = InstalledModelManifest(
            revision: "fixture", sizes: ["model.safetensors": 16], hashes: [:], complete: false)
        try JSONEncoder().encode(manifest).write(
            to: directory.appendingPathComponent(".fibo-manifest.json"))
        XCTAssertFalse(ModelFiles.validate(at: directory))
        XCTAssertEqual(
            try ModelFiles.sha256(of: directory.appendingPathComponent("config.json")),
            "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a")
    }

    func testTextChunkingPreservesUnicodeAndBounds() {
        XCTAssertEqual(TextChunker.chunk(" \n "), [])
        XCTAssertEqual(TextChunker.chunk("  Short note  "), ["Short note"])
        let text = String(repeating: "🧠 café 東京. ", count: 100)
        let chunks = TextChunker.chunk(text, size: 50, overlap: 10)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { !$0.isEmpty && $0.count <= 50 })
        XCTAssertTrue(chunks.allSatisfy { $0.contains("🧠") || $0.contains("東京") })
        XCTAssertTrue(chunks.last?.hasSuffix("東京.") == true)
    }

    func testStrictLocalDefaultOverridesPreviouslySelectedCloudMode() {
        let previousMode = UserDefaults.standard.object(forKey: "llmMode")
        defer {
            if let previousMode {
                UserDefaults.standard.set(previousMode, forKey: "llmMode")
            } else {
                UserDefaults.standard.removeObject(forKey: "llmMode")
            }
        }
        UserDefaults.standard.removeObject(forKey: "strictLocalMode")
        UserDefaults.standard.set(LLMProviderMode.openAI.rawValue, forKey: "llmMode")
        XCTAssertTrue(PrivacyPolicy.isStrict)
        XCTAssertEqual(Configuration.llmMode, .localLLM)
        XCTAssertThrowsError(try PrivacyPolicy.requireConnection())
    }

    func testSharedCaptureQueueRoundTripAndDiscard() throws {
        guard SharedCaptureQueue.directory != nil else {
            throw XCTSkip("The simulator has no App Group container")
        }
        let item = SharedCaptureItem(
            name: "Sandbox shared note", mimeType: "text/plain", data: Data(UUID().uuidString.utf8))
        defer { try? SharedCaptureQueue.remove(item.id) }
        try SharedCaptureQueue.save(item)
        let pending = try SharedCaptureQueue.pending().first { $0.id == item.id }
        XCTAssertEqual(pending?.data, item.data)
        XCTAssertEqual(pending?.name, item.name)
        try SharedCaptureQueue.remove(item.id)
        XCTAssertFalse(try SharedCaptureQueue.pending().contains { $0.id == item.id })
        let oversize = SharedCaptureItem(
            name: "Too large", mimeType: "text/plain",
            data: Data(repeating: 0, count: 25 * 1024 * 1024 + 1))
        XCTAssertThrowsError(try SharedCaptureQueue.save(oversize))
    }

    func testWorkflowRejectsWhitespaceTitleBeforeGeneration() async throws {
        let db = try container()
        do {
            _ = try await WorkflowService.shared.run(
                title: " \n ", instruction: "Summarize", references: [], in: db.mainContext)
            XCTFail("Blank workflow titles must fail before generation")
        } catch AssistantError.emptyTitle {
            XCTAssertFalse(WorkflowService.shared.isRunning)
        } catch { XCTFail("Expected title validation, got \(error)") }
        XCTAssertTrue(try AssistantStore.records(in: db.mainContext).isEmpty)
    }

    func testEncryptedLocalDataRejectsTampering() throws {
        let plain = Data("Private local cache fixture".utf8)
        var encrypted = try DataProtection.seal(plain)
        XCTAssertNil(encrypted.range(of: plain))
        XCTAssertEqual(try DataProtection.open(encrypted), plain)
        encrypted[encrypted.count - 1] ^= 1
        XCTAssertThrowsError(try DataProtection.open(encrypted))
    }

    func testBackupExcludesAccountCredentialsAndRestoresDisconnected() throws {
        let source = try container()
        let account = EmailAccount(
            email: "sandbox-\(UUID().uuidString)@example.invalid", provider: .gmail,
            displayName: "Fixture", isConnected: true)
        let access = "fake-access-" + UUID().uuidString
        let refresh = "fake-refresh-" + UUID().uuidString
        try account.saveTokens(accessToken: access, refreshToken: refresh, idToken: nil)
        defer { try? account.deleteTokens() }
        source.mainContext.insert(account)
        try source.mainContext.save()
        let key = BackupCrypto.makeKey()
        let archive = try BackupService.export(from: source.mainContext, key: key)
        let plain = try BackupCrypto.open(archive, recoveryKey: key)
        XCTAssertNil(plain.range(of: Data(access.utf8)))
        XCTAssertNil(plain.range(of: Data(refresh.utf8)))
        let destination = try container()
        _ = try BackupService.restore(archive, key: key, container: destination)
        let restored = try ModelContext(destination).fetch(FetchDescriptor<EmailAccount>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.isConnected, false)
        XCTAssertTrue(PrivacyPolicy.isStrict)
    }

    func testNativeActionsRejectInvalidDestinationWithoutMutatingTask() throws {
        let db = try container()
        let task = AssistantRecord(kind: .task, title: "Sandbox action")
        db.mainContext.insert(task)
        for title in [" \n ", "Valid title"] {
            XCTAssertThrowsError(
                try NativeActionService.shared.create(
                    task: task, reminder: true, title: title, notes: "", date: nil, end: Date(),
                    calendarID: "nonexistent-sandbox-calendar", context: db.mainContext))
            XCTAssertNil(task.externalID)
            XCTAssertNil(task.externalKind)
        }
        XCTAssertFalse(NativeActionService.shared.isWriting)
    }

    func testLocalGenerationGateRejectsConcurrentWorkAndReleases() async throws {
        let gate = LocalGenerationGate()
        try await gate.begin()
        do {
            try await gate.begin()
            XCTFail("Concurrent inference must be rejected")
        } catch { XCTAssertTrue(error is LLMError) }
        await gate.end()
        try await gate.begin()
        await gate.end()
    }

}
