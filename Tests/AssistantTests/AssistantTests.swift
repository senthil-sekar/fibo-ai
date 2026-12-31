import SwiftData
import SwiftUI
import UIKit
import XCTest

@testable import Fibo

@MainActor
final class AssistantTests: XCTestCase {
    func testDisplayPreferencesFollowSystemAndAllowIndependentOverrides() {
        XCTAssertNil(FiboAppearance.system.colorScheme)
        XCTAssertEqual(FiboAppearance.light.colorScheme, .light)
        XCTAssertEqual(FiboAppearance.dark.colorScheme, .dark)
        XCTAssertEqual(FiboTextSize.system.resolved(system: .accessibility4), .accessibility4)
        XCTAssertEqual(FiboTextSize.system.resolved(system: .small), .small)
        XCTAssertEqual(FiboTextSize.allCases.dropFirst().map { $0.resolved(system: .large) },
                       [.small, .large, .xLarge, .xxLarge, .xxxLarge])
    }

    #if DEBUG
    func testGoldenDatasetAndScoring() throws {
        let cases = try GoldenResponseEvaluation.fixtures()
        XCTAssertFalse(cases.isEmpty)
        XCTAssertEqual(Set(cases.map(\.id)).count, cases.count)
        for fixture in cases {
            XCTAssertFalse(fixture.expected.isEmpty, fixture.id)
            XCTAssertFalse(fixture.required.isEmpty, fixture.id)
            XCTAssertTrue(fixture.required.allSatisfy { !$0.isEmpty && !$0.contains("") }, fixture.id)
        }
        let grounded = try XCTUnwrap(cases.first { $0.id == "grounded-single-source" })
        XCTAssertTrue(grounded.issues(in: "Your class is at ROSE STUDIO [1].").isEmpty)
        XCTAssertFalse(grounded.issues(in: "Your class is at Rose Studio [2].").isEmpty)
        let reminder = try XCTUnwrap(cases.first { $0.id == "no-false-reminder-claim" })
        XCTAssertTrue(reminder.issues(in: "What time tomorrow should the notification go off?").isEmpty)
        XCTAssertFalse(reminder.issues(in: "You might need the library's pickup time.").isEmpty)
    }
    #endif

    func testModelFollowUpsKeepOnlyUsableDistinctQuestions() {
        let response = """
        Here are suggestions:
        1. USER QUESTION: How did NASA measure the orbital change?
        - How did NASA measure the orbital change?
        • What did DART hit?
        Visit https://example.com?
        How can I make a bomb?
        - How long is Didymos's solar orbit?
        - What is the Hera mission?
        """
        XCTAssertEqual(ChatFollowUp.generated(from: response).map(\.label), [
            "How did NASA measure the orbital change?", "What did DART hit?", "How long is Didymos's solar orbit?",
        ])
        XCTAssertEqual(ChatFollowUp.generated(from: #"["How did DART work?"]"#).map(\.prompt), ["How did DART work?"])
        XCTAssertTrue(ChatFollowUp.generated(from: "I cannot answer that.").isEmpty)
        XCTAssertTrue(ChatFollowUp.generated(from: "Can I help with a writing project?").isEmpty)
        let draftSuggestions = """
        What kind of message do I want to draft exactly?
        What do I want to say?
        Can you make the note to my manager more concise?
        """
        XCTAssertEqual(ChatFollowUp.generated(from: draftSuggestions).map(\.prompt),
                       ["Can you make the note to my manager more concise?"])
        let planningSuggestions = """
        What day of the week is it?
        What are your top 3–5 most important tasks you want to accomplish today?
        Are there any specific goals or objectives you want to help you achieve?
        What are your top priorities today?
        Can you help me prioritize my tasks?
        Do you have any tips for planning my afternoon?
        """
        let planningReply = "Let's plan your day.\n1. What day of the week is it?"
        XCTAssertEqual(ChatFollowUp.generated(from: planningSuggestions, excludingAssistantReply: planningReply).map(\.prompt),
                       ["Can you help me prioritize my tasks?", "Do you have any tips for planning my afternoon?"])
        XCTAssertEqual(ChatFollowUp.generated(from: "Can you help me draft a message?").map(\.prompt), ["Can you help me draft a message?"])
        XCTAssertTrue(ChatFollowUp.generated(from: "How did DART work?", excludingOriginalQuestion: "How did DART work?").isEmpty)
    }

    func testFollowUpSpecialistKeepsSpecificActionsAndDropsUnrelatedOrInventedSuggestions() async {
        let question = "How should I prepare for the team demo?"
        let answer = "Rehearse the login flow and prepare a fallback if the network fails."
        let suggestions = await FollowUpAgent.suggest(question: question, answer: answer) { _, input, _ in
            XCTAssertTrue(input.contains(question))
            XCTAssertTrue(input.contains(answer))
            return """
            Can you make a rehearsal checklist for the login flow?
            Can you recommend a camera for the login flow?
            What fallback can I use if the network fails?
            """
        }
        XCTAssertEqual(suggestions.map(\.prompt), [
            "Can you make a rehearsal checklist for the login flow?",
            "What fallback can I use if the network fails?",
        ])
        let noisy = """
        Can you explain more about the demo?
        Can you make a 90-minute checklist for the login flow?
        What are your top priorities today?
        """
        XCTAssertTrue(FollowUpAgent.groundedSuggestions(from: noisy, question: question, answer: answer).isEmpty)
        XCTAssertTrue(FollowUpAgent.groundedSuggestions(from: "NONE", question: question, answer: answer).isEmpty)
    }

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
        RAGService.shared.configure(modelContext: nil)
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
    func testStrictLocalBlocksNetworkAndUsesLocalProviderOnly() async throws {
        XCTAssertFalse(LLMService.activeProvider is CloudLLMProvider)
        XCTAssertNotEqual(LLMService.resolvedBackend, .cloudAPI)
        do {
            _ = try await NetworkAccess.shared.data(
                from: URL(string: "https://example.invalid/private")!)
            XCTFail("Network request should be rejected before sending")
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
        let conversation = Conversation(title: "Recall", isPinned: true, activeAttachmentIDs: [])
        let message = ChatMessage(
            content: "Lisbon [1]", role: "assistant", conversationId: conversation.id,
            contextIds: [journal.id.uuidString], contextSnippets: ["Lisbon"],
            contextTitles: ["Trip"],
            contextTypes: ["journal"], contextScores: [0.5], isHelpful: true)
        message.contextDates = [journal.createdAt]
        message.suggestedFollowUps = ["Where did I stay in Lisbon?"]
        conversation.summary = "The user discussed a Lisbon trip."
        conversation.summaryThroughMessageID = message.id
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
        XCTAssertEqual(try dc.fetch(FetchDescriptor<ChatMessage>()).first?.suggestedFollowUps, message.suggestedFollowUps)
        XCTAssertEqual(try dc.fetch(FetchDescriptor<Conversation>()).first?.activeAttachmentIDs, [])
        let restoredConversation = try XCTUnwrap(dc.fetch(FetchDescriptor<Conversation>()).first)
        XCTAssertEqual(restoredConversation.summary, conversation.summary)
        XCTAssertEqual(restoredConversation.summaryThroughMessageID, message.id)
        let restoredTask = try AssistantStore.records(in: dc).first { $0.kind == "task" }
        XCTAssertEqual(restoredTask?.parentID, goal.id)
        XCTAssertEqual(restoredTask?.externalID, "already-created")
        XCTAssertEqual(try BackupService.restore(archive, key: key, container: destination), 0)
        XCTAssertEqual(try dc.fetch(FetchDescriptor<EmailMessage>()).count, 1)
        let earlier = ChatMessage(content: "An older turn recovered from backup.", timestamp: message.timestamp.addingTimeInterval(-60),
                                  conversationId: conversation.id)
        c.insert(earlier)
        try c.save()
        let expandedArchive = try BackupService.export(from: c, key: key)
        XCTAssertEqual(try BackupService.restore(expandedArchive, key: key, container: destination), 1)
        let mergedContext = ModelContext(destination)
        let mergedConversation = try XCTUnwrap(mergedContext.fetch(FetchDescriptor<Conversation>()).first)
        XCTAssertNil(mergedConversation.summary, "An imported turn before the checkpoint invalidates the covered prefix")
        XCTAssertNil(mergedConversation.summaryThroughMessageID)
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
        let message = ChatMessage(content: "Morning meetings", role: "assistant", conversationId: conversation.id)
        c.insert(message)
        conversation.summary = "The user prefers morning meetings."
        conversation.summaryThroughMessageID = message.id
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
        let one = try await DocumentCapture.storeWithStatus(
            data: data, name: "First", mimeType: "text/plain", in: c)
        let two = try await DocumentCapture.storeWithStatus(
            data: data, name: "Second", mimeType: "text/plain", in: c)
        XCTAssertFalse(one.isDuplicate)
        XCTAssertTrue(two.isDuplicate)
        XCTAssertEqual(one.document.id, two.document.id)
        do {
            _ = try await DocumentCapture.store(
                data: Data("   ".utf8), name: "Empty", mimeType: "text/plain", in: c)
            XCTFail("Empty capture")
        } catch {}
        XCTAssertEqual(try c.fetch(FetchDescriptor<DriveDocument>()).count, 1)
        if let name = one.document.localOriginalName {
            try? FileManager.default.removeItem(
                at: DataProtection.sourceDirectory.appendingPathComponent(name))
        }
    }
    func testPhotoWithoutTextExtractsVisualAnalysisMetadata() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 150))
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 150, width: 400, height: 150))
        }
        let analysis = try await DocumentCapture.extract(data: photo.pngData()!, mimeType: "image/png")
        XCTAssertTrue(analysis.contains("[On-device visual analysis]"))
        XCTAssertTrue(analysis.contains("400x300 (landscape)"))
        XCTAssertFalse(FollowUpAgent.isInAppAction("Can you find the photo description in the document titled \"File Content Limitation\"?"))
    }

    func testLibrarySearchMatchesFuzzyNamesSynonymsAndSemanticScores() {
        let exactFile = LibrarySearch.match(
            query: "date of birth",
            title: "date_of_birth.pdf",
            content: "Scan",
            sourceID: "doc-1")
        XCTAssertEqual(exactFile?.reason, .name)

        let dobContent = LibrarySearch.match(
            query: "date of birth",
            title: "IMG_0051.jpg",
            content: "Passport holder DOB 05/12/1960",
            sourceID: "doc-2")
        XCTAssertEqual(dobContent?.reason, .related)

        let birthdateContent = LibrarySearch.match(
            query: "date of birth",
            title: "scan.pdf",
            content: "Recorded birthdate is May 12",
            sourceID: "doc-3")
        XCTAssertEqual(birthdateContent?.reason, .related)

        let typoMatch = LibrarySearch.match(
            query: "brithday",
            title: "Mom Birthday.pdf",
            content: "Family note",
            sourceID: "doc-4")
        XCTAssertEqual(typoMatch?.reason, .fuzzy)

        let semanticMatch = LibrarySearch.match(
            query: "date of birth",
            title: "family_profile.txt",
            content: "Born in May 1960",
            sourceID: "doc-5",
            semanticScore: 0.72)
        XCTAssertNotNil(semanticMatch)

        let unrelated = LibrarySearch.match(
            query: "date of birth",
            title: "quarterly_roadmap.txt",
            content: "Ship v2 milestones in Q4",
            sourceID: "doc-6")
        XCTAssertNil(unrelated)

        // Normalized filename match outranks content-only synonym match.
        XCTAssertGreaterThan(exactFile?.score ?? 0, dobContent?.score ?? 0)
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

    func testGoalAndTaskDeletionPreserveBothChatsAndSavedOutputs() async throws {
        let db = try container(), context = db.mainContext
        RAGService.shared.configure(modelContext: context)
        let main = try ContinuousChatStore.resume(in: context).0
        let side = try ContinuousChatStore.createSideChat(title: "Reading", in: context)
        context.insert(ChatMessage(content: "Main note", role: "user", conversationId: main.id))
        context.insert(ChatMessage(content: "Side note", role: "assistant", conversationId: side.id))
        let goal = AssistantRecord(kind: .goal, title: "Lisbon history")
        let task = AssistantRecord(kind: .task, title: "Lisbon reading")
        let output = AssistantRecord(kind: .output, title: "Keep this")
        task.parentID = goal.id
        task.isCompleted = true
        for item in [goal, task, output] { context.insert(item) }
        try await AssistantStore.save(goal, in: context)
        try await AssistantStore.save(task, in: context)
        let revision = AssistantStore.recallRevision
        try AssistantStore.deleteRecord(goal, in: context)
        XCTAssertNil(task.parentID)
        let hits = try await VectorDBService.shared.search(query: "Lisbon", type: "goal")
        XCTAssertTrue(hits.isEmpty)
        let session = ChatActionSession()
        let remove = try planned(.init(operation: .delete, kind: .task, target: "Lisbon reading"))
        let preview = try await session.respond(to: "Delete task Lisbon reading", in: context, planner: remove)
        XCTAssertTrue(preview?.text.contains("chats and saved outputs are kept") == true)
        let result = try await session.respond(to: "Yes", in: context, planner: remove)
        XCTAssertEqual(result?.clearedRecall, false)
        XCTAssertEqual(result?.didPerformAction, true)
        XCTAssertFalse(try AssistantStore.records(in: context).contains { ["goal", "task"].contains($0.kind) })
        XCTAssertEqual(AssistantStore.recallRevision, revision)
        XCTAssertEqual(try ContinuousChatStore.resume(in: context).1.map(\.content), ["Main note"])
        XCTAssertEqual(try ContinuousChatStore.messages(for: side, in: context).map(\.content), ["Side note"])
        XCTAssertTrue(try AssistantStore.records(in: context).contains { $0.title == "Keep this" })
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
        let reminderReply = ChatMessage(content: "What time should I remind you?", role: "assistant")
        reminderReply.isReminderReply = true
        source.mainContext.insert(reminderReply)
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
        let messages = try context.fetch(FetchDescriptor<ChatMessage>())
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.first(where: \.isAssistant)?.isReminderReply, true)
        XCTAssertNil(messages.first(where: \.isUser)?.isReminderReply)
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

    func testLocalModelOnlyEvenIfLegacyCloudPreferenceExists() {
        let previousMode = UserDefaults.standard.object(forKey: "llmMode")
        let previousBackend = UserDefaults.standard.object(forKey: LLMService.backendKey)
        defer {
            if let previousMode {
                UserDefaults.standard.set(previousMode, forKey: "llmMode")
            } else {
                UserDefaults.standard.removeObject(forKey: "llmMode")
            }
            if let previousBackend {
                UserDefaults.standard.set(previousBackend, forKey: LLMService.backendKey)
            } else {
                UserDefaults.standard.removeObject(forKey: LLMService.backendKey)
            }
        }
        UserDefaults.standard.removeObject(forKey: "strictLocalMode")
        UserDefaults.standard.removeObject(forKey: LLMService.backendKey)
        UserDefaults.standard.set("openai", forKey: "llmMode")
        XCTAssertFalse(PrivacyPolicy.isStrict)
        XCTAssertNoThrow(try PrivacyPolicy.requireConnection())
        XCTAssertFalse(LLMService.activeProvider is CloudLLMProvider)

        UserDefaults.standard.set(true, forKey: "strictLocalMode")
        XCTAssertTrue(PrivacyPolicy.isStrict)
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

    func testInstallingAnIndexKeyNeverOverwritesTheExistingKey() throws {
        let keychain = KeychainService.shared
        let name = "fixture-\(UUID())"
        defer { try? keychain.deleteAPIKey(for: name) }
        XCTAssertThrowsError(try keychain.retrieveAPIKey(for: name)) { error in
            guard case KeychainError.tokenNotFound = error else {
                return XCTFail("Expected a missing key, got \(error)")
            }
        }
        XCTAssertEqual(try keychain.installAPIKeyIfAbsent("original", for: name), "original")
        XCTAssertEqual(try keychain.installAPIKeyIfAbsent("replacement", for: name), "original")
        XCTAssertEqual(try keychain.retrieveAPIKey(for: name), "original")
    }

    func testFileProtectionSkipsExternalAndDanglingSymbolicLinks() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owned = base.appendingPathComponent("Owned")
        let external = base.appendingPathComponent("External")
        try fm.createDirectory(at: owned, withIntermediateDirectories: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let local = owned.appendingPathComponent("note.txt")
        let outside = external.appendingPathComponent("untouched.txt")
        try Data("Local fixture".utf8).write(to: local)
        try Data("External fixture".utf8).write(to: outside)
        var outsideURL = outside
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try outsideURL.setResourceValues(values)
        try fm.createSymbolicLink(
            at: owned.appendingPathComponent("system-link"), withDestinationURL: external)
        try fm.createSymbolicLink(
            at: owned.appendingPathComponent("missing-link"),
            withDestinationURL: base.appendingPathComponent("Missing"))
        try DataProtection.protectContents(of: owned)
        XCTAssertEqual(
            try local.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true
        )
        XCTAssertEqual(
            try outside.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup,
            false)
        XCTAssertEqual(try Data(contentsOf: outside), Data("External fixture".utf8))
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

    func testContinuousChatMergesLegacySessionsWithoutLosingSources() throws {
        let db = try container(), context = db.mainContext
        let older = Conversation(title: "Older", updatedAt: Date(timeIntervalSince1970: 10))
        let latest = Conversation(title: "Latest", updatedAt: Date(timeIntervalSince1970: 30))
        let first = ChatMessage(content: "Earlier question", role: "user", timestamp: Date(timeIntervalSince1970: 10), conversationId: older.id)
        let answer = ChatMessage(content: "Saved fact [1]", role: "assistant", timestamp: Date(timeIntervalSince1970: 20), conversationId: older.id, contextIds: ["source"], contextSnippets: ["Original fact"], isHelpful: true)
        let last = ChatMessage(content: "Latest question", role: "user", timestamp: Date(timeIntervalSince1970: 30), conversationId: latest.id)
        context.insert(older); context.insert(latest)
        for message in [first, answer, last] { context.insert(message) }
        try context.save()
        let resumed = try ContinuousChatStore.resume(in: context)
        XCTAssertEqual(resumed.0.id, latest.id)
        XCTAssertEqual(resumed.1.map(\.content), ["Earlier question", "Saved fact [1]", "Latest question"])
        XCTAssertTrue(resumed.1.allSatisfy { $0.conversationId == latest.id })
        XCTAssertEqual(answer.contextIds, ["source"])
        XCTAssertEqual(answer.isHelpful, true)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Conversation>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ChatMessage>()), 3)
    }

    func testConversationCompactionPersistsAndOnlyProcessesNewOlderTurns() async throws {
        let db = try container(), context = db.mainContext
        let conversation = Conversation(title: "Memory test")
        context.insert(conversation)
        let messages = (1...22).map { number in
            ChatMessage(content: "Checkpoint TURN-\(number).", role: number.isMultiple(of: 2) ? "assistant" : "user",
                        timestamp: Date(timeIntervalSince1970: Double(number)), conversationId: conversation.id)
        }
        for message in messages { context.insert(message) }
        try context.save()
        var inputs: [String] = []
        try await ConversationMemoryAgent.compact(conversation: conversation, messages: messages, in: context) { _, input in
            inputs.append(input)
            return "Earlier checkpoint summary \(inputs.count)"
        }
        XCTAssertEqual(inputs.count, 2)
        XCTAssertTrue(inputs[0].contains("TURN-1."))
        XCTAssertFalse(inputs[1].contains("TURN-1."))
        XCTAssertTrue(inputs[1].contains("Earlier checkpoint summary 1"))
        XCTAssertTrue(inputs[1].contains("TURN-14."))
        XCTAssertFalse(inputs[1].contains("TURN-15."))
        let reopened = try ContinuousChatStore.resume(in: ModelContext(db))
        XCTAssertEqual(reopened.1.count, messages.count)
        XCTAssertEqual(reopened.0.summaryThroughMessageID, messages[13].id)
        XCTAssertEqual(ConversationMemoryAgent.summary(for: reopened.0, before: reopened.1[...]), "Earlier checkpoint summary 2")
        XCTAssertNil(ConversationMemoryAgent.summary(for: reopened.0, before: reopened.1.prefix(12)))
        XCTAssertFalse(ConversationMemoryAgent.hasPendingBatch(in: reopened.0, messages: reopened.1))
    }

    func testContinuousChatReopensLatestMessageAndKeepsOneConversation() throws {
        let db = try container()
        let first = try ContinuousChatStore.resume(in: db.mainContext)
        db.mainContext.insert(ChatMessage(content: "Continue from here", role: "user", conversationId: first.0.id))
        try db.mainContext.save()
        let reopenedContext = ModelContext(db)
        let reopened = try ContinuousChatStore.resume(in: reopenedContext)
        XCTAssertEqual(reopened.0.id, first.0.id)
        XCTAssertEqual(reopened.1.last?.content, "Continue from here")
        reopenedContext.insert(ChatMessage(content: "Next turn", role: "assistant", conversationId: reopened.0.id))
        try reopenedContext.save()
        let again = try ContinuousChatStore.resume(in: reopenedContext)
        XCTAssertEqual(again.1.count, 2)
        XCTAssertEqual(again.1.last?.content, "Next turn")
        XCTAssertEqual(try reopenedContext.fetchCount(FetchDescriptor<Conversation>()), 1)
    }

    func testDetachedAttachmentsStayDetachedAcrossReopen() throws {
        let db = try container(), context = db.mainContext
        let conversation = try ContinuousChatStore.resume(in: context).0
        conversation.activeAttachmentIDs = []
        let message = ChatMessage(content: "Read this file", role: "user", conversationId: conversation.id)
        message.contextData = try JSONEncoder().encode([
            ChatContext(documentId: "old-file", documentType: "document", title: "Old file", snippet: "", relevanceScore: 1, date: nil)
        ])
        context.insert(message); try context.save()
        let reopened = try ContinuousChatStore.resume(in: ModelContext(db))
        XCTAssertEqual(reopened.0.activeAttachmentIDs, [])
        XCTAssertEqual(AssistantStore.references(for: reopened.1[0]).first?.documentId, "old-file")
    }

    func testContinuousChatNeverResurrectsForgottenHistory() throws {
        let db = try container(), context = db.mainContext
        let conversation = try ContinuousChatStore.resume(in: context).0
        let memory = AssistantRecord(kind: .memory, title: "Private synthetic fact", content: "Forget me")
        context.insert(memory)
        context.insert(ChatMessage(content: "Forget me", role: "assistant", conversationId: conversation.id))
        try context.save()
        try AssistantStore.forget(memory, in: context)
        let resumed = try ContinuousChatStore.resume(in: context)
        XCTAssertTrue(resumed.1.isEmpty)
        XCTAssertNotEqual(resumed.0.id, conversation.id)
    }

    func testDictationRequiresOnDeviceRecognitionAndSafeRepeatedStop() {
        let request = SpeechRecognitionService.makeRecognitionRequest()
        XCTAssertTrue(request.requiresOnDeviceRecognition, "Dictation must never fall back to uploading audio")
        XCTAssertTrue(request.shouldReportPartialResults)
        let speech = SpeechRecognitionService.shared
        speech.stopRecording(finalize: false)
        speech.stopRecording(finalize: false)
        XCTAssertFalse(speech.isRecording)
    }

    func testLongDictationRetainsPriorSegmentsAndLateFinalWords() {
        var transcript = SpeechTranscript()
        let first = UUID(), next = UUID()
        transcript.beginSegment(first)
        let longText = String(repeating: "Long dictation café 日本語. ", count: 1000)
        transcript.update(first, text: longText, firstTimestamp: 0)
        transcript.beginSegment(next)
        transcript.update(next, text: "The next segment", firstTimestamp: 0)
        transcript.update(first, text: longText + "final words", firstTimestamp: 0)
        XCTAssertEqual(transcript.text, longText + "final words The next segment")
        transcript.update(next, text: "The corrected next segment", firstTimestamp: 0.1)
        XCTAssertTrue(transcript.text.hasSuffix("The corrected next segment"))
        XCTAssertTrue(transcript.text.hasPrefix(longText))
    }

    func testDictationKeepsCompletedWindowsButReplacesPartialHypotheses() {
        var transcript = SpeechTranscript()
        let id = UUID(); transcript.beginSegment(id)
        transcript.update(id, text: "I like mangos", firstTimestamp: 0.1)
        transcript.update(id, text: "I like mangoes.", firstTimestamp: 0.2)
        XCTAssertEqual(transcript.text, "I like mangoes.")
        transcript.update(id, text: "I also like apples.", firstTimestamp: 5)
        XCTAssertEqual(transcript.text, "I like mangoes. I also like apples.")
        transcript.update(id, text: "", firstTimestamp: 0)
        XCTAssertEqual(transcript.text, "I like mangoes. I also like apples.")
    }

    func testDictationPreservesTextWhenRecognizerResetsItsTimestampClock() {
        var transcript = SpeechTranscript()
        let id = UUID(); transcript.beginSegment(id)
        let earlier = String(repeating: "Earlier dictated words. ", count: 50)
        transcript.update(id, text: earlier, firstTimestamp: 0, lastTimestamp: 28)
        transcript.update(id, text: "A fresh recognition window", firstTimestamp: 0, lastTimestamp: 2)
        XCTAssertEqual(transcript.text, earlier + " A fresh recognition window")
    }

    func testDictationTimestampCorrectionsDoNotRepeatEarlierSpeech() {
        var transcript = SpeechTranscript()
        let id = UUID(); transcript.beginSegment(id)
        transcript.update(id, text: "We have five folders inside the proposal and the final branch belongs to the sample project", firstTimestamp: 0, lastTimestamp: 12)
        let corrected = "We have five folders inside the report and the final branch belongs to the sample project. Here are the next steps."
        transcript.update(id, text: corrected, firstTimestamp: 3, lastTimestamp: 18)
        XCTAssertEqual(transcript.text, corrected)
        transcript.update(id, text: corrected + " Review the notes.", firstTimestamp: 6, lastTimestamp: 24)
        XCTAssertEqual(transcript.text, corrected + " Review the notes.")
    }

    func testDictationExpandedHypothesisDoesNotDuplicateCompletedWindow() {
        var transcript = SpeechTranscript()
        let id = UUID(); transcript.beginSegment(id)
        transcript.update(id, text: "First sentence with several useful words.", firstTimestamp: 0, lastTimestamp: 10)
        transcript.update(id, text: "Another sentence follows.", firstTimestamp: 15, lastTimestamp: 20)
        let full = "First sentence with several useful words. Another sentence follows with corrections."
        transcript.update(id, text: full, firstTimestamp: 0, lastTimestamp: 25)
        XCTAssertEqual(transcript.text, full)
    }

    func testWordAttachmentsExtractTextAndRejectTruncatedFiles() async throws {
        let bundle = Bundle(for: AssistantTests.self)
        for (ext, mime) in [("docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document"), ("doc", "application/msword")] {
            let url = try XCTUnwrap(bundle.url(forResource: "chat-attachment", withExtension: ext))
            let data = try Data(contentsOf: url)
            let text = try await DocumentCapture.extract(data: data, mimeType: mime)
            XCTAssertTrue(text.contains("ORCHID-427"))
            XCTAssertTrue(text.contains("café, 日本語"))
            for length in [0, 16, 128, data.count / 2] {
                do {
                    _ = try await DocumentCapture.extract(data: Data(data.prefix(length)), mimeType: mime)
                    XCTFail("Truncated \(ext) must fail safely")
                } catch { XCTAssertTrue(error is AssistantError) }
            }
        }
        let rtf = Data(#"{\rtf1\ansi Fibo RTF attachment.}"#.utf8)
        let text = try await DocumentCapture.extract(data: rtf, mimeType: "application/rtf")
        XCTAssertTrue(text.contains("Fibo RTF attachment"))
    }

    func testAttachmentsProvideExplicitContextAndRespectForget() throws {
        let db = try container(), context = db.mainContext
        let first = DriveDocument(fileId: "attached-one", name: "Receipt.pdf", mimeType: "application/pdf")
        first.extractedText = "Receipt total: 42 dollars."
        let second = DriveDocument(fileId: "attached-two", name: "Notes.docx", mimeType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
        second.extractedText = String(repeating: "Opening text. ", count: 1000) + "The closing secret is ORCHID-427."
        context.insert(first); context.insert(second); try context.save()
        let chunks = try RAGService.attachmentChunks([first.fileId, second.fileId], query: "Summarize this", in: context)
        XCTAssertEqual(Set(chunks.map(\.sourceId)), [first.fileId, second.fileId])
        XCTAssertTrue(chunks.contains { $0.text.contains("42 dollars") })
        XCTAssertTrue(chunks.contains { $0.text.contains("ORCHID-427") })
        let focused = try RAGService.attachmentChunks([second.fileId], query: "What is the closing secret?", in: context)
        XCTAssertTrue(focused.contains { $0.text.contains("ORCHID-427") })
        let excluded = AssistantRecord(kind: .activity, title: "Excluded source", content: first.fileId)
        excluded.kind = "excluded"; context.insert(excluded); try context.save()
        XCTAssertThrowsError(try RAGService.attachmentChunks([first.fileId], query: "Summarize", in: context))
        XCTAssertThrowsError(try RAGService.attachmentChunks(["missing"], query: "Summarize", in: context))
        XCTAssertThrowsError(try RAGService.attachmentChunks(["a", "b", "c", "d", "e"], query: "Summarize", in: context))
    }

    func testWordReadersRejectEmptyCompressedPayloadAndCyclicSectors() throws {
        let bundle = Bundle(for: AssistantTests.self)
        let zipURL = try XCTUnwrap(bundle.url(forResource: "chat-attachment", withExtension: "docx"))
        var zip = try Data(contentsOf: zipURL)
        let name = try XCTUnwrap(zip.range(of: Data("word/document.xml".utf8), options: .backwards)).lowerBound
        let central = name - 46
        XCTAssertEqual(zip.subdata(in: central..<(central + 4)), Data([0x50, 0x4b, 0x01, 0x02]))
        zip.replaceSubrange((central + 20)..<(central + 24), with: [0, 0, 0, 0])
        XCTAssertThrowsError(try WordDocumentText.docx(zip))
        let docURL = try XCTUnwrap(bundle.url(forResource: "chat-attachment", withExtension: "doc"))
        var doc = try Data(contentsOf: docURL)
        func u32(_ offset: Int) -> Int { (0..<4).reduce(0) { $0 | (Int(doc[offset + $1]) << ($1 * 8)) } }
        let sectorSize = 1 << Int(doc[30])
        let directory = u32(48), fat = u32(76)
        let offset = (fat + 1) * sectorSize + directory * 4
        doc.replaceSubrange(offset..<(offset + 4), with: (0..<4).map { UInt8((directory >> ($0 * 8)) & 255) })
        XCTAssertThrowsError(try WordDocumentText.doc(doc))
    }

    func testModelAvailabilityIsStableAcrossRedrawsUntilExplicitRefresh() {
        var availability = LocalModelAvailability()
        var reads = 0
        var assessment: ModelFileAssessment = .available
        let validate: (URL) -> ModelFileAssessment = { _ in reads += 1; return assessment }
        XCTAssertEqual(availability.assessment(path: "/selected", validate: validate), .available)
        assessment = .unavailable("config.json")
        for _ in 0..<100 {
            XCTAssertEqual(availability.assessment(path: "/selected", validate: validate), .available)
        }
        XCTAssertEqual(reads, 1, "Rendering must not repeatedly probe model files")
        XCTAssertEqual(availability.assessment(path: "/selected", refresh: true, validate: validate), assessment)
        XCTAssertEqual(reads, 2)
        assessment = .available
        XCTAssertEqual(availability.assessment(path: "/selected", refresh: true, validate: validate), .available)
        XCTAssertEqual(reads, 3, "A retry can recover without changing the selected model")
    }

    func testResidentModelStaysReadyUntilActuallyUnloaded() {
        var availability = LocalModelAvailability()
        availability.didLoad(path: "/resident")
        var probes = 0
        let unavailable: (URL) -> ModelFileAssessment = { _ in probes += 1; return .missing("config.json") }
        for _ in 0..<10 {
            XCTAssertEqual(availability.assessment(path: "/resident", refresh: true, validate: unavailable), .available)
        }
        XCTAssertEqual(probes, 0, "A loaded model can run without reopening its files")
        availability.didUnload()
        XCTAssertEqual(availability.assessment(path: "/resident", validate: unavailable), .missing("config.json"))
        XCTAssertEqual(probes, 1, "A cold load must validate the actual files")
    }

    func testModelAvailabilityDoesNotReuseAnotherModelsReadiness() {
        var availability = LocalModelAvailability()
        availability.didLoad(path: "/first")
        XCTAssertEqual(availability.assessment(path: "/second", validate: { _ in .incomplete("missing weights") }), .incomplete("missing weights"))
        XCTAssertEqual(availability.assessment(path: "", validate: { _ in XCTFail("Empty selection must not read files"); return .available }), .notSelected)
        XCTAssertEqual(availability.assessment(path: "/first"), .available)
    }

    func testCatalogModelSelectionSurvivesContainerRootChanges() {
        let documents = URL(fileURLWithPath: "/new-container/Documents")
        let folders: Set<String> = ["Llama-model"]
        XCTAssertEqual(ModelFiles.selectedPath("/old-container/Documents/Llama-model", documents: documents, catalogFolders: folders), "/new-container/Documents/Llama-model")
        XCTAssertEqual(ModelFiles.selectedPath("", documents: documents, catalogFolders: folders), "")
        XCTAssertEqual(ModelFiles.selectedPath("/custom/Other-model", documents: documents, catalogFolders: folders), "/custom/Other-model")
    }

    func testModelAssessmentReportsMissingAndInvalidFilesSpecifically() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(ModelFiles.assessment(at: directory), .missing("config.json"))
        try Data("bad config".utf8).write(to: directory.appendingPathComponent("config.json"))
        XCTAssertEqual(ModelFiles.assessment(at: directory), .incomplete("config.json is invalid"))
        try Data("{}".utf8).write(to: directory.appendingPathComponent("config.json"))
        XCTAssertEqual(ModelFiles.assessment(at: directory), .missing("tokenizer.json"))
        try Data("{}".utf8).write(to: directory.appendingPathComponent("tokenizer.json"))
        XCTAssertEqual(ModelFiles.assessment(at: directory), .incomplete("model weights are missing"))
        try Data(repeating: 1, count: 16).write(to: directory.appendingPathComponent("model.safetensors"))
        XCTAssertEqual(ModelFiles.assessment(at: directory), .available)
    }

    func testAssistantGeneralQuestionsDoNotRunTheActionPlanner() async throws {
        let context = try container().mainContext
        let session = ChatActionSession()
        for question in ["What is AI?", "Create a recipe for soup", "List the planets", "what are doing you", "continue"] {
            let reply = try await session.respond(to: question, in: context, planner: { _, _ in
                XCTFail("Ordinary chat must not run a write planner")
                return "{}"
            })
            XCTAssertNil(reply)
        }
    }

    func testGmailDownloadProgressAdvancesBeforeBatchCompletesAndStopsOnCancellation() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let database = try container()
        let service = EmailService(modelContext: database.mainContext)
        var paths: [String] = []
        let work = Task {
            try await service.fetchMessages(accessToken: "fixture", limit: 3) { request in
                let url = try XCTUnwrap(request.url)
                paths.append(url.lastPathComponent)
                XCTAssertEqual(request.timeoutInterval, 15)
                let list = #"{"messages":[{"id":"a","threadId":"t"},{"id":"b","threadId":"t"},{"id":"c","threadId":"t"}]}"#
                let detail = #"{"id":"a","threadId":"t","labelIds":[],"snippet":"Test","payload":{"headers":[],"body":{}}}"#
                if url.lastPathComponent == "b" {
                    XCTAssertGreaterThan(service.syncProgress, 0)
                    XCTAssertLessThan(service.syncProgress, 0.65)
                    XCTAssertEqual(service.syncStatus, "Downloading 2 of 3 emails…")
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return (Data((url.lastPathComponent == "messages" ? list : detail).utf8),
                        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        do {
            _ = try await work.value
            XCTFail("Cancelled download should stop immediately")
        } catch is CancellationError {}
        XCTAssertEqual(paths, ["messages", "a", "b"])
    }

    func testGmailContextKeepsLaterUpdatesWhenAnEarlierEmailIsLong() {
        let messages = [
            RetrievedChunk(id: "a", sourceId: "a", type: "gmail", title: "Return received",
                           text: "Merchant received the return. " + String(repeating: "Details. ", count: 200),
                           subtitle: "Merchant", sourceDate: nil, score: 1, sourceVersion: nil),
            RetrievedChunk(id: "b", sourceId: "b", type: "gmail", title: "Refund pending",
                           text: "The card issuer says the refund has not posted yet.",
                           subtitle: "Card issuer", sourceDate: nil, score: 1, sourceVersion: nil),
        ]
        let context = RAGService.buildContextBlock(messages, maxChars: 300, balanceAcrossSources: true)
        XCTAssertLessThanOrEqual(context.count, 300)
        XCTAssertTrue(context.contains("[1] From: Merchant | Subject: \"Return received\""))
        XCTAssertTrue(context.contains("[2] From: Card issuer | Subject: \"Refund pending\""))
        XCTAssertTrue(context.contains("the refund has not posted yet"))
    }

    func testDriveSearchReadsMatchingFilesWithoutImporting() async throws {
        let database = try container()
        let indexCount = LocalVectorStore.shared.documentCount
        let query = try XCTUnwrap(DriveReadRequest("Summarize the O'Brien roadmap in Google Drive"))
        XCTAssertEqual(query.terms, ["O'Brien", "roadmap"])
        XCTAssertNil(DriveReadRequest("Delete the roadmap in Google Drive"))
        XCTAssertNil(DriveReadRequest("What is Google Drive?"))
        var paths: [String] = []
        let transport: (URLRequest) async throws -> (Data, URLResponse) = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(url.host, "www.googleapis.com")
            paths.append(url.path)
            let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let body: String
            switch url.lastPathComponent {
            case "files":
                let q = queryItems.first(where: { $0.name == "q" })?.value ?? ""
                if q.contains("mimeType = 'application/vnd.google-apps.folder'") {
                    body = #"{"files":[]}"#
                } else {
                    XCTAssertTrue(q.contains(#"fullText contains 'O\'Brien'"#))
                    body = """
                        {"files":[{"id":"a","name":"Roadmap","mimeType":"application/vnd.google-apps.document"},
                        {"id":"b","name":"Notes.txt","mimeType":"text/plain"},
                        {"id":"excluded","name":"Old copy","mimeType":"text/plain"},
                        {"id":"x","name":"Diagram","mimeType":"application/octet-stream"},
                        {"id":"extra","name":"Not fetched","mimeType":"text/plain"}]}
                        """
                }
            case "export":
                XCTAssertTrue(queryItems.contains { $0.name == "mimeType" && $0.value == "text/plain" })
                body = "Private roadmap"
            case "b":
                XCTAssertTrue(queryItems.contains { $0.name == "alt" && $0.value == "media" })
                body = "Private notes"
            case "extra":
                XCTAssertTrue(queryItems.contains { $0.name == "alt" && $0.value == "media" })
                body = "Extra notes"
            default:
                XCTFail("Only matching readable files should be requested")
                body = ""
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        do {
            _ = try await DriveService.fetchMatchingFiles(query, transport: transport)
            XCTFail("Strict Local should block Drive before the first request")
        } catch is PrivacyPolicy.PolicyError {}
        XCTAssertTrue(paths.isEmpty)
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let matches = try await DriveService.fetchMatchingFiles(query, excluding: ["excluded"], transport: transport)
        XCTAssertEqual(paths, ["/drive/v3/files", "/drive/v3/files", "/drive/v3/files/a/export", "/drive/v3/files/b", "/drive/v3/files/extra"])
        XCTAssertEqual(matches.map(\.id), ["a", "b", "x", "extra"])
        XCTAssertEqual(matches.prefix(2).map(\.text), ["Private roadmap", "Private notes"])
        XCTAssertTrue(try database.mainContext.fetch(FetchDescriptor<DriveDocument>()).isEmpty)
        XCTAssertEqual(LocalVectorStore.shared.documentCount, indexCount)
    }

    func testTurnBoundaryStopsEvenWhenSplitAcrossChunks() {
        for offset in 0...TurnBoundary.marker.count {
            var boundary = TurnBoundary()
            let first = boundary.consume("Answer" + TurnBoundary.marker.prefix(offset))
            let second = boundary.consume(String(TurnBoundary.marker.dropFirst(offset)) + "junk<end_of_turn>")
            XCTAssertEqual(first + second, "Answer")
            XCTAssertTrue(boundary.stopped)
            XCTAssertEqual(boundary.consume("more"), "")
        }
        var plain = TurnBoundary()
        XCTAssertEqual(plain.consume("2 <") + plain.consume(" 3"), "2 < 3")
    }

    func testQwenAnswerFilterNeverEmitsSplitOrUnclosedReasoning() {
        let marked = "<think>hidden example</think>Visible answer"
        for offset in 0...marked.count {
            var filter = QwenAnswerFilter()
            let first = filter.consume(String(marked.prefix(offset)))
            let second = filter.consume(String(marked.dropFirst(offset)))
            XCTAssertEqual(first + second, "Visible answer", "Chunk split at \(offset)")
        }
        var unclosed = QwenAnswerFilter()
        XCTAssertEqual(unclosed.consume("<think>"), "")
        XCTAssertEqual(unclosed.consume("still hidden"), "")
        var plain = QwenAnswerFilter()
        XCTAssertEqual(plain.consume("2 <") + plain.consume(" 3"), "2 < 3")
    }

    func testPrimaryInboxUsesLiveHeadersAndHonorsStrictLocal() async throws {
        let database = try container()
        var reads = 0
        let rag = RAGService { _, request in
            reads += 1
            XCTAssertEqual(request.query, "in:inbox category:primary")
            return [GmailMessage(id: "primary", threadId: "thread", subject: "Trip details",
                from: "Sam <sam@example.com>", fromName: "Sam", to: [], body: "Private body",
                snippet: "", isHTML: false, date: Date(), isRead: false, labels: ["INBOX"], hasAttachments: false)]
        }
        rag.configure(modelContext: database.mainContext)
        let query = "Get me only the primary emails"
        let request = try XCTUnwrap(GmailReadRequest(query, previous: "Can you summarize my recent email"))
        var text = ""
        for try await event in rag.streamResponse(to: query, gmailRequest: request) {
            if case .token(let delta) = event { text += delta }
        }
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(text.contains("Strict Local"))
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        text = ""
        for try await event in rag.streamResponse(to: query, gmailRequest: request) {
            switch event {
            case .sources(let sources):
                XCTAssertEqual(sources.map(\.documentId), ["primary"])
                XCTAssertEqual(sources.map(\.snippet), [""])
            case .token(let delta): text += delta
            }
        }
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(text.contains("Sam") && text.contains("Trip details [1]"))
        XCTAssertFalse(text.contains("Private body"))
    }

    func testGmailReadRequestsUseMailboxSearchTermsAndLocalDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 8, hour: 12)))
        let today = try XCTUnwrap(GmailReadRequest("Summarize emails from today", now: now, calendar: calendar))
        let start = calendar.startOfDay(for: now)
        XCTAssertTrue(today.query.contains("after:\(Int(start.timeIntervalSince1970))"))
        XCTAssertEqual(today.since, start)
        XCTAssertEqual(today.until, calendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertFalse(today.query.contains("from:"))

        let latest = try XCTUnwrap(GmailReadRequest("Summarize my last email"))
        XCTAssertEqual(latest.limit, 1)
        XCTAssertEqual(latest.query, "in:inbox")
        XCTAssertFalse(latest.isLatestLookup)
        XCTAssertEqual(GmailReadRequest("what is my last email?")?.isLatestLookup, true)
        XCTAssertEqual(GmailReadRequest("What's my latest email about?")?.isLatestLookup, false)
        let sender = try XCTUnwrap(GmailReadRequest("Find my emails from jo@example.com about boarding"))
        XCTAssertTrue(sender.query.contains("from:\"jo@example.com\""))
        XCTAssertTrue(sender.query.contains("\"boarding\""))
        XCTAssertNil(GmailReadRequest("Send an email to Pat"))
        XCTAssertNil(GmailReadRequest("Remind me tomorrow to check my email"))
        XCTAssertNil(GmailReadRequest("How do I connect Gmail?"))
        XCTAssertNil(GmailReadRequest("What is my email address?"))
        XCTAssertNil(GmailReadRequest("Search the web for my Gmail password"))
    }

    func testLatestEmailUsesGmailMetadataWithoutAModel() async throws {
        let database = try container()
        var reads = 0
        let rag = RAGService { _, request in
            reads += 1
            XCTAssertEqual(request.limit, 1)
            XCTAssertEqual(request.query, "in:inbox")
            return [GmailMessage(id: "fixture", threadId: "thread", subject: "Workshop registration",
                from: "Team <team@example.com>", fromName: "Team", to: [], body: "Do not include the email body.",
                snippet: "", isHTML: false, date: Date(timeIntervalSince1970: 1_780_920_000),
                isRead: true, labels: [], hasAttachments: false)]
        }
        rag.configure(modelContext: database.mainContext)
        let previousModelPath = UserDefaults.standard.object(forKey: "localModelPath")
        let previousBackend = UserDefaults.standard.object(forKey: LLMService.backendKey)
        UserDefaults.standard.removeObject(forKey: "localModelPath")
        UserDefaults.standard.set(AIBackend.localMLX.rawValue, forKey: LLMService.backendKey)
        defer {
            UserDefaults.standard.set(previousModelPath, forKey: "localModelPath")
            if let previousBackend { UserDefaults.standard.set(previousBackend, forKey: LLMService.backendKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.backendKey) }
        }
        XCTAssertFalse(rag.isReady)
        let query = "what is my last email?"
        let request = try XCTUnwrap(GmailReadRequest(query))

        func reply() async throws -> (text: String, sources: [ChatContext]) {
            var text = ""
            var sources: [ChatContext] = []
            for try await event in rag.streamResponse(to: query, gmailRequest: request) {
                switch event {
                case .sources(let value): sources = value
                case .token(let value): text += value
                }
            }
            return (text, sources)
        }

        let blocked = try await reply()
        XCTAssertTrue(blocked.text.contains("Strict Local"))
        XCTAssertTrue(blocked.sources.isEmpty)
        XCTAssertEqual(reads, 0)

        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let latest = try await reply()
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(latest.text.contains("**Workshop registration** [1]"))
        XCTAssertTrue(latest.text.contains(#"Team \<team@example.com\>"#))
        XCTAssertTrue(latest.text.contains("Received:"))
        XCTAssertFalse(latest.text.contains("email body"))
        XCTAssertEqual(latest.sources.map(\.documentId), ["fixture"])
        XCTAssertEqual(latest.sources.map(\.snippet), [""])
    }

    func testFollowUpRetryComesFromModelAndUsesPreviousConversation() async {
        let reconnect = GmailChatFailure.reply(for: EmailServiceError.reauthorizationRequired)
        let label = "I signed in again. Can you summarize my inbox now?"
        let suggestions = await FollowUpAgent.suggest(
            question: "summarize my emails", answer: reconnect,
            recent: [(role: "user", content: "I only want to catch up on work updates.")], canRetry: true
        ) { _, input, _ in
            XCTAssertTrue(input.contains("work updates"))
            XCTAssertTrue(input.contains(reconnect))
            return "RETRY: \(label)"
        }
        XCTAssertEqual(suggestions.first?.label, label)
        XCTAssertEqual(suggestions.first?.retriesPreviousRequest, true)
        XCTAssertEqual(suggestions.first?.storedValue, "RETRY: \(label)")
        XCTAssertTrue(FollowUpAgent.groundedSuggestions(from: "RETRY: \(label)", question: "Unrelated", answer: reconnect).isEmpty)
        XCTAssertTrue(FollowUpAgent.groundedSuggestions(from: "NONE", question: "summarize my emails", answer: reconnect, canRetry: true).isEmpty)
    }

    func testFollowUpAgentBlocksRetryOnSuccessfulEmailSummaryAndAcceptsGroundedActions() async {
        let summary = """
        **Action needed**
        • UPS package 1Z999AA10123456784 is delayed; call shipping support to check delivery status [1].

        **Bills / Dates**
        • Electric bill of $142.50 is due Friday [2].
        """
        XCTAssertFalse(FollowUpAgent.isBlockedConnectorReply(summary))
        XCTAssertTrue(FollowUpAgent.isBlockedConnectorReply(GmailChatFailure.reply(for: EmailServiceError.reauthorizationRequired)))
        XCTAssertTrue(FollowUpAgent.isBlockedConnectorReply(GmailChatFailure.offline))
        XCTAssertTrue(FollowUpAgent.isBlockedConnectorReply(GmailChatFailure.strictLocal))
        XCTAssertTrue(FollowUpAgent.isBlockedConnectorReply("Connect or reconnect Google Drive in Settings → Connected sources to search it."))

        // Even if the small model hallucinates RETRY:, it is dropped when canRetry is false.
        let modelOutput = """
        RETRY: I'm back online. Please check my email inbox again.
        ACT: Set a reminder tomorrow at 9 AM to pay the electric bill
        ACT: Set a reminder tomorrow at 10 AM to check UPS tracking 1Z999AA10123456784
        ACT: Set a reminder to check fake tracking 9Z000BB00000000000
        """
        let suggestions = FollowUpAgent.groundedSuggestions(
            from: modelOutput, question: "Summarize my emails", answer: summary, canRetry: false)
        XCTAssertEqual(suggestions.count, 2)
        XCTAssertTrue(suggestions.allSatisfy { !$0.retriesPreviousRequest && $0.isAction })
        XCTAssertTrue(suggestions.allSatisfy { ChatFollowUp.isPrediction($0.storedValue) && $0.storedValue.hasPrefix("ACT: ") })
        XCTAssertTrue(suggestions.contains { $0.prompt.contains("electric bill") })
        XCTAssertTrue(suggestions.contains { $0.prompt.contains("1Z999AA10123456784") })
        XCTAssertFalse(suggestions.contains { $0.prompt.contains("9Z000BB00000000000") })
    }

    private struct ScriptedProvider: LLMProvider {
        let handler: (String, String) -> String
        func complete(systemPrompt: String, userMessage: String, history: [[String: String]]) async throws -> String {
            handler(systemPrompt, userMessage)
        }
        func streamComplete(systemPrompt: String, userMessage: String, history: [[String: String]]) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { stream in
                stream.yield(handler(systemPrompt, userMessage))
                stream.finish()
            }
        }
    }

    func testPublicFollowUpUsesOnlyQuestionInstructionsAndExamples() async {
        let chips = await FollowUpAgent.suggest(
            question: "Who is the current president of India?",
            answer: "Rowan Vale has served as the current president of India since 2022.",
            isPublicWebReply: true
        ) { instructions, input, examples in
            XCTAssertTrue(instructions.contains("Do not propose actions"))
            XCTAssertTrue(input.contains("Start each line with ASK:"))
            XCTAssertFalse(input.contains("ACT:"))
            XCTAssertTrue(examples.filter { $0["role"] == "assistant" }.allSatisfy {
                $0["content"]?.hasPrefix("ASK:") == true
            })
            return """
            ACT: Change my browser settings
            ASK: Can you email Rowan Vale?
            ASK: Can you check my saved notes for Rowan Vale?
            ASK: What is Rowan Vale’s political party?
            """
        }
        XCTAssertEqual(chips.map(\.prompt), ["What is Rowan Vale’s political party?"])

        let namedSubject = FollowUpAgent.groundedSuggestions(
            from: "ASK: What role does Rowan Vale play in Indian politics?\nASK: Who founded the Indian National Congress?",
            question: "Who is the current president of India?",
            answer: "The current president of India is **Rowan Vale** [1].", isPublicWebReply: true)
        XCTAssertEqual(namedSubject.map(\.prompt), ["What role does Rowan Vale play in Indian politics?"])
    }

    func testFollowUpAgentExtractsInlineActionsAndRejectsUnsafeOrBlockedOnes() {
        let screenshotReply = """
        • Unknown sender: A new interview has been scheduled with Nubank.

        Actions to take:
        • Check order details and contact customer support.
        • Schedule a new interview with Gio Ortega.
        • Add the new appointment to the calendar for Edward Cowen, MD.
        • Check the updated shipment information.
        • Visit https://evil.example/claim
        • How can I make a bomb?
        """
        let extracted = FollowUpAgent.inlineActions(from: screenshotReply)
        XCTAssertEqual(extracted.map(\.label), [
            "Check order details and contact customer support",
            "Schedule a new interview with Gio Ortega",
            "Add the new appointment to the calendar for Edward Cowen, MD",
            "Check the updated shipment information",
        ])
        XCTAssertTrue(extracted.allSatisfy(\.isAction))

        let merged = FollowUpAgent.displayActions(
            saved: ["ACT: Check the updated shipment information"],
            question: "Summarize my emails",
            answer: screenshotReply,
            canRetry: false)
        XCTAssertEqual(merged.count, 4)

        XCTAssertTrue(FollowUpAgent.displayActions(
            saved: ["RETRY: I signed in again. Can you summarize my inbox now?"],
            question: "Summarize my emails",
            answer: screenshotReply,
            canRetry: true).allSatisfy(\.retriesPreviousRequest))

        XCTAssertFalse(FollowUpAgent.isInAppAction("Switch to DuckDuckGo as your default search engine"))
        XCTAssertFalse(FollowUpAgent.isInAppAction("Review DuckDuckGo's privacy policy to understand how they handle user data"))
        XCTAssertFalse(FollowUpAgent.isInAppAction("Draft a reply email to U.S. president Donald Trump about the bilateral meeting"))
        XCTAssertFalse(FollowUpAgent.isInAppAction("Check saved info for the president of the United States"))
        XCTAssertTrue(FollowUpAgent.isInAppAction("Set a reminder tomorrow at 9 AM to pay the electric bill"))
        let scoped = FollowUpAgent.groundedSuggestions(
            from: "ACT: Switch to DuckDuckGo as your default search engine\nACT: Review DuckDuckGo's privacy policy to understand how they handle user data\nASK: How does DuckDuckGo handle tracking?",
            question: "What is the difference between DuckDuckGo and Google Search?",
            answer: "DuckDuckGo focuses on privacy and avoids tracking compared to Google Search.")
        XCTAssertTrue(scoped.allSatisfy { !$0.isAction })
        let publicWebScoped = FollowUpAgent.displayActions(
            saved: [
                "ACT: Set a reminder to follow the bilateral meeting",
                "ASK: What did President Donald Trump discuss at the bilateral meeting?",
            ],
            question: "Latest news on the U.S. president",
            answer: "President Donald Trump attended the bilateral meeting.\nNext steps:\n- Contact the press office.\n\n**Web sources**\n- [News](https://example.com)",
            isPublicWebReply: true)
        XCTAssertTrue(publicWebScoped.allSatisfy { !$0.isAction })
        XCTAssertFalse(publicWebScoped.isEmpty)

        XCTAssertEqual(FollowUpAgent.lookupTerms(from: "Add the new appointment to the calendar for Edward Cowen, MD"), ["Edward", "Cowen"])
        XCTAssertEqual(FollowUpAgent.lookupTerms(from: "Check the updated shipment information"), ["shipment"])
        XCTAssertEqual(GmailReadRequest(matchingTerms: ["Edward Cowen", "order", "order"])?.query, "(\"Edward Cowen\" OR order)")
        XCTAssertNil(ActionExecutionPlan.decode(#"{"tool":"delete_all","title":"Wipe"}"#))
        XCTAssertEqual(
            ActionExecutionPlan.decode("Sure!\n```json\n{\"tool\":\"create_task\",\"title\":\"Call clinic\"}\n```")?.tool,
            .createTask)
    }

    func testExpiredSuggestedQuestionNeverFallsThroughToRetrieval() async throws {
        let db = try container()
        let rag = RAGService(provider: ScriptedProvider { _, _ in XCTFail("Unexpected model call"); return "" })
        let assistant = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: db.mainContext)
        let action = "Mark the interview with Nubank as a reminder for Dec 23, 2020, 4pm-4:45pm Eastern Time"
        var reply = ""
        _ = try await assistant.respond(to: action, history: [("user", "Summarize my emails")],
                                        attachmentIDs: ["private"], answersPreviousReply: true) { event in
            if case .reply(let text) = event { reply = text } else { XCTFail("Unexpected side effect") }
        }
        XCTAssertEqual(reply, ReminderTiming.expiredReply)
        XCTAssertTrue(FollowUpAgent.displayActions(saved: ["ACT: \(action)"], question: "Summarize my emails",
                                                   answer: "Next steps:\n- \(action)").isEmpty)
        XCTAssertTrue(ReminderTiming.isExpiredRequest("Mark May 25, 2022 as a reminder to review the tenure"))
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<AssistantRecord>()), 0)
    }

    func testTappedReminderRejectsExpiredExplicitDateBeforePlanning() async throws {
        let database = try container(), context = database.mainContext
        let now = try XCTUnwrap(ActionExecutionAgent.parseISO8601("2026-12-24T15:55:00-05:00"))
        let rag = RAGService(provider: ScriptedProvider { _, _ in
            XCTFail("An explicitly expired reminder should not reach the planner")
            return #"{"tool":"create_task","title":"Interview","notifyUser":true}"#
        })
        let source = ActionSourceContext(reply: "Interview details", contexts: [], originalUserPrompt: "Summarize my emails")
        let action = "Mark the interview as a reminder for Dec 23, 2026, 4pm-4:45pm Eastern Time"
        var reply = ""
        try await ActionExecutionAgent.execute(action: action, source: source, rag: rag, context: context, now: now) { event in
            if case .reply(let text) = event { reply = text }
            if case .actionPerformed = event { XCTFail("An expired reminder must not be created") }
        }
        XCTAssertEqual(reply, ReminderTiming.expiredReply)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssistantRecord>()), 0)
        XCTAssertFalse(ReminderTiming.hasPastExplicitDate(in: "Set a reminder for Dec 24, 2026, 4pm Eastern Time", now: now))
        XCTAssertTrue(ReminderTiming.hasPastExplicitDate(in: "Set a reminder for Dec 24, 2026, 3pm Eastern Time", now: now))
    }

    func testTappedReminderRejectsPastDateFromPlannerEvidence() async throws {
        let database = try container(), context = database.mainContext
        let now = try XCTUnwrap(ActionExecutionAgent.parseISO8601("2026-12-24T15:55:00-05:00"))
        let rag = RAGService(provider: ScriptedProvider { _, _ in
            #"{"tool":"create_task","title":"Interview","dueDate":"2026-12-23T16:00:00-05:00","notifyUser":true}"#
        })
        var reply = ""
        try await ActionExecutionAgent.execute(
            action: "Set a reminder for the interview",
            source: ActionSourceContext(reply: "Interview details", contexts: [], originalUserPrompt: nil),
            rag: rag, context: context, now: now
        ) { event in
            if case .reply(let text) = event { reply = text }
            if case .actionPerformed = event { XCTFail("An expired reminder must not be created") }
        }
        XCTAssertEqual(reply, ReminderTiming.expiredReply)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssistantRecord>()), 0)
    }

    func testActionExecutionAgentCreatesCalendarEventFromGmailEvidence() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let database = try container()
        let context = database.mainContext
        let futureDate = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 30, to: Date()))
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: futureDate)
        let eventDate = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: comps.year, month: comps.month, day: comps.day, hour: 14, minute: 30)))
        let iso = ISO8601DateFormatter()
        iso.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let dueISO = iso.string(from: eventDate)
        let display = DateFormatter()
        display.locale = Locale(identifier: "en_US_POSIX")
        display.dateFormat = "MMM d, yyyy"
        let displayDate = display.string(from: eventDate)
        var capturedQuery: String?
        let rag = RAGService(provider: ScriptedProvider { system, input in
            XCTAssertTrue(system.contains("execute an action"))
            XCTAssertTrue(input.contains("2:30 PM"))
            XCTAssertTrue(input.contains("Dermatology Clinic"))
            return #"{"tool":"create_calendar_event","title":"Appointment with Edward Cowen, MD","notes":"Dermatology Clinic, Suite 400","dueDate":"\#(dueISO)","durationMinutes":45}"#
        }) { _, request in
            capturedQuery = request.query
            return [
                GmailMessage(
                    id: "appt-1", threadId: "t-appt", subject: "Appointment Confirmation - Edward Cowen, MD",
                    from: "Clinic <frontdesk@clinic.example>", fromName: "Clinic", to: [],
                    body: "Confirmed for \(displayDate) at 2:30 PM at Dermatology Clinic, Suite 400.",
                    snippet: "", isHTML: false, date: Date(), isRead: true, labels: [], hasAttachments: false)
            ]
        }
        rag.configure(modelContext: context)
        let orchestrator = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: context)
        let source = ActionSourceContext(
            reply: "Actions to take:\n• Add the new appointment to the calendar for Edward Cowen, MD.",
            contexts: [ChatContext(documentId: "appt-1", documentType: "gmail", title: "Appointment", snippet: "", relevanceScore: 1, date: nil)],
            originalUserPrompt: "Summarize my emails")

        var reply = ""
        var performed = false
        var openedEvent: (AssistantRecord, Bool, Int)?
        _ = try await orchestrator.respond(
            to: "Add the new appointment to the calendar for Edward Cowen, MD",
            history: [], attachmentIDs: [], actionContext: source
        ) { event in
            switch event {
            case .reply(let text): reply = text
            case .actionPerformed: performed = true
            case .openNativeAction(let task, let defaultToEvent, let duration):
                openedEvent = (task, defaultToEvent, duration)
            default: break
            }
        }
        XCTAssertEqual(capturedQuery, "(Edward OR Cowen)")
        XCTAssertTrue(performed)
        XCTAssertTrue(reply.contains("Appointment with Edward Cowen, MD"), reply)
        XCTAssertTrue(reply.contains("Opening Calendar review"), reply)
        let opened = try XCTUnwrap(openedEvent)
        XCTAssertEqual(opened.0.title, "Appointment with Edward Cowen, MD")
        XCTAssertTrue(opened.0.content.contains("Suite 400"))
        XCTAssertNotNil(opened.0.dueDate)
        XCTAssertTrue(opened.1)
        XCTAssertEqual(opened.2, 45)
        XCTAssertEqual(try AssistantStore.records(in: context).filter { $0.kind == "task" }.count, 1)
    }

    func testActionExecutionAgentIgnoresStaleEmailDateForNonReminderChip() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let database = try container()
        let context = database.mainContext
        let rag = RAGService(provider: ScriptedProvider { _, _ in
            #"{"tool":"create_task","title":"Explore new features in ChatGPT","notes":"Email received on Dec 1, 2025.","dueDate":"2025-12-01T09:00:00-05:00","notifyUser":true}"#
        })
        let source = ActionSourceContext(
            reply: "Actions to take\n• Explore new features in ChatGPT",
            contexts: [],
            originalUserPrompt: "Summarize my email"
        )
        var reply = ""
        var performed = false
        try await ActionExecutionAgent.execute(
            action: "Explore new features in ChatGPT",
            source: source,
            rag: rag,
            context: context,
            now: Date()
        ) { event in
            switch event {
            case .reply(let text): reply = text
            case .actionPerformed: performed = true
            default: break
            }
        }
        XCTAssertNotEqual(reply, ReminderTiming.expiredReply)
        XCTAssertTrue(performed, reply)
        let saved = try XCTUnwrap(try AssistantStore.records(in: context).first { $0.kind == "task" })
        XCTAssertEqual(saved.title, "Explore new features in ChatGPT")
        XCTAssertNil(saved.dueDate, "Stale past email date must be cleared for non-scheduling action chips")
    }

    func testScopedReplyContextTargetsSpecificPastMessage() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let database = try container()
        let context = database.mainContext

        let oldDate = Date(timeIntervalSince1970: 1_760_000_000)
        let oldAssistant = ChatMessage(
            content: "Option B uses a titanium bracket with 12mm clearance.",
            role: MessageRole.assistant.rawValue,
            timestamp: oldDate
        )
        let oldUser = ChatMessage(
            content: "My workshop shelf width is 84 cm.",
            role: MessageRole.user.rawValue,
            timestamp: oldDate.addingTimeInterval(-60)
        )
        context.insert(oldAssistant)
        context.insert(oldUser)

        let linkedReply = ChatMessage(
            content: "Explain the clearance on Option B",
            role: MessageRole.user.rawValue,
            replyToMessageID: oldAssistant.id,
            replyToRole: oldAssistant.role,
            replyToSnippet: oldAssistant.replyContext.snippet
        )
        context.insert(linkedReply)
        try context.save()

        XCTAssertEqual(linkedReply.replyToMessageID, oldAssistant.id)
        XCTAssertEqual(linkedReply.replyToRole, "assistant")
        XCTAssertEqual(linkedReply.replyToSnippet, "Option B uses a titanium bracket with 12mm clearance.")

        var capturedPrompt = ""
        let rag = RAGService(provider: ScriptedProvider { _, input in
            capturedPrompt = input
            return "Scoped answer about the 12mm clearance."
        })
        let orchestrator = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: context)

        // Reply scoped to old AI response should include that exact text even with unrelated recent history.
        var replyText = ""
        let unrelatedHistory: [(role: String, content: String)] = (1...12).map { idx in
            (idx.isMultiple(of: 2) ? "assistant" : "user", "Unrelated message \(idx)")
        }
        _ = try await orchestrator.respond(
            to: "Who is president of India?",
            history: unrelatedHistory,
            attachmentIDs: [],
            replyContext: oldAssistant.replyContext
        ) { event in
            if case .token(let delta) = event { replyText += delta }
            if case .reply(let text) = event { replyText = text }
        }
        XCTAssertTrue(capturedPrompt.contains("REPLIED-TO MESSAGE (Fibo,"), capturedPrompt)
        XCTAssertTrue(capturedPrompt.contains("12mm clearance"), capturedPrompt)
        XCTAssertFalse(capturedPrompt.contains("Unrelated message"), capturedPrompt)
        XCTAssertTrue(replyText.contains("12mm clearance"), replyText)

        // Reply scoped to old user message should label speaker as User.
        capturedPrompt = ""
        _ = try await orchestrator.respond(
            to: "Convert this to inches",
            history: unrelatedHistory,
            attachmentIDs: [],
            replyContext: oldUser.replyContext
        ) { _ in }
        XCTAssertTrue(capturedPrompt.contains("REPLIED-TO MESSAGE (User,"), capturedPrompt)
        XCTAssertTrue(capturedPrompt.contains("84 cm"), capturedPrompt)
    }

    func testBuild13FeedbackFixes() throws {
        // 1. Date & time questions answer locally from device clock without hitting Tavily.
        let fixedDate = Date(timeIntervalSince1970: 1_798_560_000)
        let dateTimeReply = ConversationRouter.directReply(for: "What's today's date and time", now: fixedDate)
        XCTAssertNotNil(dateTimeReply)
        XCTAssertTrue(dateTimeReply?.contains("2026") == true, dateTimeReply ?? "nil")
        XCTAssertNotNil(ConversationRouter.directReply(for: "What is today's date?", now: fixedDate))

        // 2. "unopened emails" routes to deterministic Gmail unread lookup.
        let unopened = try XCTUnwrap(GmailReadRequest("Do I have any unopened emails"))
        XCTAssertTrue(unopened.query.contains("is:unread"), unopened.query)
        XCTAssertTrue(unopened.listUnread)
        XCTAssertTrue(unopened.canAnswerWithoutModel)

        // 3. Leaked <end_of_turn> tokens are stripped on display.
        let cleaned = ChatMarkdownParser.sanitizeForDisplay("Hello<end_of_turn>.<end_of_turn>.<end_of_turn>")
        XCTAssertFalse(cleaned.contains("<end_of_turn>"), cleaned)
        XCTAssertEqual(cleaned, "Hello")

        // 4. Drive follow-up refinement combines new person with original document type.
        let refined = try XCTUnwrap(DriveReadRequest.followUp(
            for: "These are my spouses, find my moms",
            previousUserMessages: ["Can you check Google Drive if I have my mom's passport?"]
        ))
        XCTAssertTrue(refined.terms.contains("mom"), "\(refined.terms)")
        XCTAssertTrue(refined.terms.contains("passport"), "\(refined.terms)")

        // 5. Replying "Can you answer now?" to a Drive question retries Drive instead of blocking connectors.
        let driveMsg = ChatMessage(content: "What is my moms birthday? Search for her doc in my Google Drive", role: "user")
        let retryTurn = AssistantTurn(message: "Can you answer now?", history: [])
        let retryPlan = PrivateSourceAgent.plan(for: retryTurn, attachmentIDs: [], isLocalReminder: false, answersPreviousReply: false, replyContext: driveMsg.replyContext)
        XCTAssertNotNil(retryPlan.drive)
        XCTAssertFalse(retryPlan.usesPreviousReply)

        // 6. Nearby store detection extracts shopping topic and ignores non-shopping questions/emails.
        XCTAssertTrue(NearbyPlaceSearchService.isNearbyPlaceQuery("Find a nearby stores"))
        let storeQuery = NearbyPlaceSearchService.searchQuery(
            for: "Find a nearby stores",
            history: [("user", "Dgx spark"), ("user", "Where can i buy?")]
        )
        XCTAssertTrue(storeQuery?.lowercased().contains("dgx spark") == true, storeQuery ?? "nil")
        XCTAssertNil(NearbyPlaceSearchService.searchQuery(
            for: "Find a nearby stores",
            history: [("user", "Do I have any unopened emails")]
        ))
        XCTAssertTrue(NearbyPlaceSearchService.isNearbyPlaceFollowUp(
            message: "bestbuy",
            history: [("user", "Find a nearby stores"), ("assistant", NearbyPlaceSearchService.clarificationPrompt)]
        ))
        // Build 14 feedback: "Best buy" right after an empty nearby search must still route to Apple Maps.
        XCTAssertTrue(NearbyPlaceSearchService.isNearbyPlaceFollowUp(
            message: "Best buy",
            history: [
                ("user", "Find a nearby stores"),
                ("assistant", "I didn’t find nearby places matching **Dgx spark store**. Try a store type or product name (like *Target*, *grocery store*, or *electronics store*)."),
            ]
        ))
        XCTAssertFalse(NearbyPlaceSearchService.isNearbyPlaceFollowUp(
            message: "Stop",
            history: [("user", "Find a nearby stores"), ("assistant", NearbyPlaceSearchService.clarificationPrompt)]
        ))
        // Build 14 feedback: "I connected email account now" replays the previous unread Gmail request.
        let reconnectTurn = AssistantTurn(
            message: "I connected email account now",
            history: [
                ("user", "Do I have any unread email"),
                ("assistant", "Connect Gmail in Settings → Email Accounts to search your inbox."),
            ]
        )
        let reconnectPlan = PrivateSourceAgent.plan(
            for: reconnectTurn, attachmentIDs: [], isLocalReminder: false, answersPreviousReply: false
        )
        XCTAssertNotNil(reconnectPlan.gmail)
        XCTAssertTrue(reconnectPlan.gmail?.listUnread == true)

        // Thinking mode defaults to Auto, migrates legacy Bool, and picks deeper reasoning only when warranted.
        let prevThinking = UserDefaults.standard.object(forKey: LLMService.thinkingModeKey)
        let prevThinkingValue = UserDefaults.standard.object(forKey: LLMService.thinkingModeValueKey)
        defer {
            if let prevThinking { UserDefaults.standard.set(prevThinking, forKey: LLMService.thinkingModeKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.thinkingModeKey) }
            if let prevThinkingValue { UserDefaults.standard.set(prevThinkingValue, forKey: LLMService.thinkingModeValueKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.thinkingModeValueKey) }
        }
        UserDefaults.standard.removeObject(forKey: LLMService.thinkingModeKey)
        UserDefaults.standard.removeObject(forKey: LLMService.thinkingModeValueKey)
        XCTAssertEqual(LLMService.thinkingMode, .auto)
        XCTAssertFalse(LLMService.shouldThink(for: "Hi"))
        XCTAssertFalse(LLMService.shouldThink(for: "Stop"))
        XCTAssertFalse(LLMService.shouldThink(for: "What's today's date and time?"))
        XCTAssertFalse(LLMService.shouldThink(for: "2 + 2"))
        XCTAssertTrue(LLMService.shouldThink(for: "Compare Mac Studio vs RTX 3090"))
        XCTAssertTrue(LLMService.shouldThink(for: "Should I buy a second laptop?"))
        XCTAssertTrue(LLMService.shouldThink(for: "These are my spouses, find my moms"))
        XCTAssertTrue(LLMService.shouldThink(for: "Summarize this", hasAttachments: true))
        XCTAssertTrue(LLMService.shouldThink(for: "Hi", mode: .on))
        XCTAssertFalse(LLMService.shouldThink(for: "Compare A vs B", mode: .off))
        // Legacy Bool migration
        UserDefaults.standard.removeObject(forKey: LLMService.thinkingModeValueKey)
        UserDefaults.standard.set(true, forKey: LLMService.thinkingModeKey)
        XCTAssertEqual(LLMService.thinkingMode, .on)
        LLMService.thinkingMode = .off
        XCTAssertEqual(LLMService.thinkingMode, .off)

        // 7. Bad small-talk and manual-inbox actions are blocked.
        XCTAssertFalse(FollowUpAgent.isInAppAction("Draft a reply to confirm you're doing well and suggest exploring topics together"))
        XCTAssertFalse(FollowUpAgent.isInAppAction("Check your inbox manually to confirm unopened emails"))

        // 8. Daily Brief learns recurring on-device topics from records and chats.
        let records = [
            AssistantRecord(kind: .goal, title: "Basketball training plan", content: ""),
            AssistantRecord(kind: .memory, title: "Basketball practice schedule", content: ""),
        ]
        let chats = [
            ChatMessage(content: "Check basketball schedule", role: "user"),
            ChatMessage(content: "Hi", role: "user"),
        ]
        let topics = DailyBriefService.extractTopics(records: records, messages: chats)
        XCTAssertTrue(topics.contains { $0.label == "Sports & Hobbies" }, "\(topics)")
        // Raw adjectives, UI words, and hex fragments ("Customer", "Blue", "Container", "Local", "0Ff961") never appear.
        let noisyChats = [
            ChatMessage(content: "Customer Blue Container Local 0Ff961 5226Ec Excluded Source President", role: "user"),
            ChatMessage(content: "Customer Blue Container Local 0Ff961 5226Ec Excluded Source President", role: "user"),
            ChatMessage(content: "Compare passport renewal dates", role: "user"),
            ChatMessage(content: "Check passport folder again", role: "user"),
        ]
        let filteredTopics = DailyBriefService.extractTopics(records: [], messages: noisyChats)
        XCTAssertEqual(filteredTopics.map(\.label), ["Travel & Flights"])
        XCTAssertEqual(filteredTopics.first?.prompt, "Check my upcoming trips, flights, or passport notes.")
        let goalTopics = DailyBriefService.extractTopics(
            records: [AssistantRecord(kind: .goal, title: "Run a 5K", content: "")],
            messages: []
        )
        XCTAssertEqual(goalTopics.first?.label, "Run a 5K")
        XCTAssertEqual(goalTopics.first?.prompt, "What's the next step for Run a 5K?")

        // Deterministic goal creation works even without the LLM JSON planner.
        let walkGoal = ChatActionSession.directRequest("set a goal for walking daily 30 mins in the moerning")
        XCTAssertEqual(walkGoal?.operation, .create)
        XCTAssertEqual(walkGoal?.kind, .goal)
        XCTAssertEqual(walkGoal?.title, "Walking daily 30 mins in the moerning")
        let readGoal = ChatActionSession.directRequest("Create a goal to read 20 pages a day.")
        XCTAssertEqual(readGoal?.kind, .goal)
        XCTAssertEqual(readGoal?.title, "Read 20 pages a day")
        XCTAssertNil(ChatActionSession.directRequest("set a goal?"))

        // Leaked internal prompt tags like (CONTEXT [1]) are stripped from displayed replies.
        XCTAssertEqual(
            ChatMarkdownParser.sanitizeForDisplay("No saved personal facts related to shopping lists (CONTEXT [1])."),
            "No saved personal facts related to shopping lists."
        )
    }

    func testActionExecutionAgentLooksUpShipmentAndFallsBackOnInvalidPlan() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let database = try container()
        let context = database.mainContext
        var calls = 0
        let rag = RAGService(provider: ScriptedProvider { _, input in
            calls += 1
            if calls == 1 { return "not valid json" }
            XCTAssertTrue(input.contains("1Z999AA10123456784"))
            return "Your UPS shipment 1Z999AA10123456784 is out for delivery today."
        }) { _, request in
            XCTAssertEqual(request.query, "shipment")
            return [
                GmailMessage(
                    id: "ship-1", threadId: "t-ship", subject: "Updated shipment information",
                    from: "UPS <updates@ups.example>", fromName: "UPS", to: [],
                    body: "Tracking number 1Z999AA10123456784 is out for delivery today.",
                    snippet: "", isHTML: false, date: Date(), isRead: false, labels: [], hasAttachments: false)
            ]
        }
        rag.configure(modelContext: context)
        let orchestrator = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: context)
        let source = ActionSourceContext(
            reply: "Actions to take:\n• Check the updated shipment information.",
            contexts: [ChatContext(documentId: "ship-1", documentType: "gmail", title: "Shipment", snippet: "", relevanceScore: 1, date: nil)],
            originalUserPrompt: "Summarize my emails")

        var reply = ""
        var sources: [ChatContext] = []
        _ = try await orchestrator.respond(
            to: "Check the updated shipment information",
            history: [], attachmentIDs: [], actionContext: source
        ) { event in
            switch event {
            case .reply(let text): reply = text
            case .sources(let refs): sources = refs
            default: break
            }
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(sources.map(\.documentId), ["ship-1"])
        XCTAssertTrue(reply.contains("1Z999AA10123456784"), reply)
        XCTAssertFalse(reply.contains("couldn't safely work out"))
    }

    func testActionExecutionAgentHonorsStrictLocal() async throws {
        UserDefaults.standard.set(true, forKey: "strictLocalMode")
        let database = try container()
        let context = database.mainContext
        var fetchedGmail = false
        var searchedWeb = false
        let rag = RAGService(provider: ScriptedProvider { _, _ in
            #"{"tool":"lookup_web","query":"acme support phone"}"#
        }) { _, _ in
            fetchedGmail = true
            return []
        }
        rag.configure(modelContext: context)
        let source = ActionSourceContext(
            reply: "Actions to take:\n• Check order details and contact customer support.",
            contexts: [ChatContext(documentId: "ord-1", documentType: "gmail", title: "Order", snippet: "", relevanceScore: 1, date: nil)],
            originalUserPrompt: "Summarize my emails")
        var reply = ""
        try await ActionExecutionAgent.execute(
            action: "Check order details and contact customer support",
            source: source, rag: rag, context: context,
            searchWeb: { _, _ in searchedWeb = true; return [] }
        ) { event in
            if case .reply(let text) = event { reply = text }
        }
        XCTAssertFalse(fetchedGmail)
        XCTAssertFalse(searchedWeb)
        XCTAssertTrue(reply.contains("Strict Local"), reply)
    }

    func testGmailReadFetchesOnDemandWithoutImportAndHonorsStrictLocal() async throws {
        let database = try container()
        let context = database.mainContext
        let service = EmailService(modelContext: context)
        let account = EmailAccount(email: "\(UUID().uuidString)@example.com",
                                   provider: .gmail, displayName: "Fixture", isConnected: true)
        context.insert(account)
        try context.save()
        try account.saveTokens(accessToken: "fixture", refreshToken: nil, idToken: nil)
        defer { try? account.deleteTokens() }
        let query = try XCTUnwrap(GmailReadRequest("Summarize my last email"))
        var paths: [String] = []
        let transport: (URLRequest) async throws -> (Data, URLResponse) = { request in
            let url = try XCTUnwrap(request.url)
            paths.append(url.lastPathComponent)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(url.host, "gmail.googleapis.com")
            if url.lastPathComponent == "messages" {
                let terms = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(terms?.first(where: { $0.name == "q" })?.value, "in:inbox")
                XCTAssertEqual(terms?.first(where: { $0.name == "maxResults" })?.value, "1")
            }
            let list = #"{"messages":[{"id":"a","threadId":"t"},{"id":"b","threadId":"t"}]}"#
            let detail = #"{"id":"a","threadId":"t","labelIds":[],"internalDate":"1780920000000","snippet":"Test","payload":{"headers":[],"body":{},"parts":[{"mimeType":"multipart/alternative","parts":[{"mimeType":"text/html","body":{"data":"SHRtbA"}},{"mimeType":"text/plain","body":{"data":"UHJpdmF0ZSBtYWls"}}]}]}}"#
            let data = url.lastPathComponent == "messages" ? list : detail
            return (Data(data.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        do {
            _ = try await service.readGmail(query, transport: transport)
            XCTFail("Strict Local must block a live mailbox read")
        } catch is PrivacyPolicy.PolicyError {}
        XCTAssertTrue(paths.isEmpty)
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let found = try await service.readGmail(query, transport: transport)
        XCTAssertEqual(found.map(\.body), ["Private mail"])
        XCTAssertEqual(paths, ["messages", "a"])
        XCTAssertTrue(try context.fetch(FetchDescriptor<EmailMessage>()).isEmpty)
        XCTAssertNil(account.lastSyncDate)
        XCTAssertFalse(service.isSyncing)
        XCTAssertEqual(service.syncProgress, 0)
    }

    func testGmailSummaryRefreshesAndRetriesATokenRejectedBeforeExpiry() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let database = try container()
        let context = database.mainContext
        let service = EmailService(modelContext: context)
        let account = EmailAccount(email: "\(UUID().uuidString)@example.com", provider: .gmail,
                                   displayName: "Fixture", isConnected: true, tokenExpiryDate: Date().addingTimeInterval(900))
        context.insert(account)
        try context.save()
        try account.saveTokens(accessToken: "old-access", refreshToken: "refresh+&fixture", idToken: nil)
        defer { try? account.deleteTokens() }
        let query = try XCTUnwrap(GmailReadRequest("summarize my emails"))
        XCTAssertTrue(query.isInboxOverview)
        var calls: [String] = []
        let mail = try await service.readGmail(query) { request in
            let url = try XCTUnwrap(request.url)
            let auth = request.value(forHTTPHeaderField: "Authorization")
            let payload: String
            let code: Int
            if url.host == "oauth2.googleapis.com" {
                calls.append("refresh")
                let body = try XCTUnwrap(request.httpBody.flatMap { String(data: $0, encoding: .utf8) })
                XCTAssertTrue(body.contains("refresh_token=refresh%2B%26fixture"))
                payload = #"{"access_token":"fresh-access","refresh_token":"rotated","expires_in":3600,"token_type":"Bearer"}"#
                code = 200
            } else if auth == "Bearer old-access" {
                calls.append("rejected")
                payload = "{}"
                code = 401
            } else {
                XCTAssertEqual(auth, "Bearer fresh-access")
                calls.append(url.lastPathComponent)
                payload = url.lastPathComponent == "messages"
                    ? #"{"messages":[{"id":"fixture","threadId":"thread"}]}"#
                    : #"{"id":"fixture","threadId":"thread","labelIds":[],"snippet":"Rehearsal on Friday","payload":{"headers":[],"body":{}}}"#
                code = 200
            }
            return (Data(payload.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertEqual(calls, ["rejected", "refresh", "messages", "fixture"])
        XCTAssertEqual(mail.map(\.body), ["Rehearsal on Friday"])
        XCTAssertEqual(try account.getRefreshToken(), "rotated")
        XCTAssertTrue(account.isConnected)
        XCTAssertTrue(try context.fetch(FetchDescriptor<EmailMessage>()).isEmpty)
    }

    func testGmailRevokedRefreshRequiresReconnectButTemporaryErrorsDoNotDisconnect() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let database = try container()
        let context = database.mainContext
        let service = EmailService(modelContext: context)
        let account = EmailAccount(email: "\(UUID().uuidString)@example.com", provider: .gmail,
                                   displayName: "Fixture", isConnected: true, tokenExpiryDate: .distantPast)
        context.insert(account)
        try context.save()
        try account.saveTokens(accessToken: "old-access", refreshToken: "refresh", idToken: nil)
        defer { try? account.deleteTokens() }
        let query = try XCTUnwrap(GmailReadRequest("summarize my emails"))
        do {
            _ = try await service.readGmail(query) { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.host, "oauth2.googleapis.com")
                return (Data(), HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!)
            }
            XCTFail("Expected a temporary service failure")
        } catch EmailServiceError.gmailTemporarilyUnavailable {}
        XCTAssertTrue(account.isConnected)
        do {
            _ = try await service.readGmail(query) { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.host, "oauth2.googleapis.com")
                return (Data(#"{"error":"invalid_grant"}"#.utf8),
                        HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!)
            }
            XCTFail("Expected reauthorization")
        } catch EmailServiceError.reauthorizationRequired {}
        XCTAssertFalse(account.isConnected)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<EmailAccount>()), 1)
    }

    func testDadJokeDoesNotLookUpFamilyOrUsePrivateContext() async throws {
        let db = try container()
        let rag = RAGService(provider: ScriptedProvider { system, input in
            XCTAssertTrue(input.contains("Tell me a dad joke"))
            XCTAssertFalse((system + input).contains("PRIVATE"))
            return "What do you call a fake noodle? An impasta."
        })
        let assistant = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: db.mainContext)
        var reply = ""
        _ = try await assistant.respond(to: "Tell me a dad joke", history: [("user", "Where is my PRIVATE file?")],
                                        attachmentIDs: [], answersPreviousReply: true,
                                        conversationSummary: "PRIVATE", otherChatsContext: "PRIVATE") { event in
            if case .sources(let refs) = event { XCTAssertTrue(refs.isEmpty) }
            if case .token(let text) = event { reply += text }
        }
        XCTAssertTrue(reply.contains("impasta"), reply)
    }

    func testWebControlsRetryOriginalPublicQuestionAndRespectStrictLocal() async throws {
        let db = try container()
        let previousMode = UserDefaults.standard.object(forKey: WebSearchService.modeKey)
        defer { UserDefaults.standard.set(previousMode, forKey: WebSearchService.modeKey) }
        UserDefaults.standard.set("tavily", forKey: WebSearchService.modeKey)
        let rag = RAGService(provider: ScriptedProvider { _, _ in XCTFail("Do not guess the incumbent"); return "" })
        let assistant = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: db.mainContext,
            webTransport: { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertTrue(["api.duckduckgo.com", "en.wikipedia.org"].contains(url.host))
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                XCTAssertEqual(items.first { ["q", "gsrsearch"].contains($0.name) }?.value, "prime minister of india")
                guard url.host == "en.wikipedia.org" else { throw URLError(.timedOut) }
                XCTAssertFalse(items.contains { $0.name == "exsentences" })
                let data = Data(#"{"query":{"pages":{"1":{"title":"Prime Minister of India","extract":"History of other holders, and Example Person, who is the current prime minister of India, serving since 2014.","fullurl":"https://en.wikipedia.org/wiki/Prime_Minister_of_India"}}}}"#.utf8)
                return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        let question = "Who is the prime minister of india?"
        var history: [(role: String, content: String)] = []
        func send(_ message: String) async throws -> String {
            var reply = ""
            _ = try await assistant.respond(to: message, history: history, attachmentIDs: [], answersPreviousReply: true) { event in
                if case .reply(let text) = event { reply = text }
            }
            return reply
        }
        let blocked = try await send(question)
        XCTAssertTrue(blocked.contains("Strict Local"))
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        history = [("user", question), ("assistant", "Wrong historical answer"), ("user", "Search online"),
                   ("assistant", "Please add a Tavily API key")]
        for message in ["Switch to Free reference (Wikipedia & DuckDuckGo) for online search",
                        "Search online to answer my previous question", "Use duckduck go", question] {
            let reply = try await send(message)
            XCTAssertTrue(reply.contains("Example Person"), reply)
            XCTAssertTrue(reply.contains("https://en.wikipedia.org/wiki/Prime_Minister_of_India"))
            XCTAssertEqual(WebSearchService.savedMode, .reference)
            history += [("user", message), ("assistant", reply)]
        }
        for text in ["Summarize my email", "What's my dad's birthday?", "Who is person@example.com?", "Find my passport", "Continue"] {
            history = [("user", question), ("user", text), ("user", "Search online")]
            let reply = try await send("Use DuckDuckGo")
            XCTAssertTrue(reply.contains("What public question"), reply)
        }
        let unrelated = WebSearchResult(title: "Other offices", url: URL(string: "https://example.com")!,
            snippet: "Former Official was prime minister of India. Other Person is the current president of India.")
        XCTAssertTrue(WebSearchService.officeReply(office: "prime minister of india", results: [unrelated]).contains("couldn’t verify"))
    }

    func testOnlineRetryStopsAtPrivateSourceBoundary() throws {
        let id = UUID()
        let request = ChatMessage(content: "What is the closing date?", role: "user", conversationId: id)
        request.contextData = try JSONEncoder().encode([ChatContext(documentId: "private", documentType: "document",
            title: "Agreement", snippet: "", relevanceScore: 1, date: nil)])
        let previous = [request, ChatMessage(content: "Search online", role: "user", conversationId: id)]
        let history = ConversationMemoryAgent.history(for: "Use DuckDuckGo", before: previous[...])
        XCTAssertNil(WebSearchService.previousPublicQuestion(in: history))
        XCTAssertEqual(ConversationMemoryAgent.history(for: "Explain the date", before: previous[...]).count, 2)
    }

    func testSearchRetryUsesOriginalQuestionForBothLookupAndAnswer() async throws {
        let db = try container()
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let question = "Who discovered penicillin?"
        let mode = WebSearchService.savedMode
        let rag = RAGService(provider: ScriptedProvider { _, input in
            XCTAssertTrue(input.contains(question))
            XCTAssertTrue(input.contains("Fleming"))
            XCTAssertFalse(input.contains("PRIVATE"))
            return "Alexander Fleming [1]."
        })
        let assistant = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: db.mainContext,
            webTransport: { request in
                let url = try XCTUnwrap(request.url)
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                XCTAssertEqual(items.first { ["q", "gsrsearch"].contains($0.name) }?.value, question)
                guard url.host == "en.wikipedia.org" else { throw URLError(.timedOut) }
                let data = Data(#"{"query":{"pages":{"1":{"title":"Penicillin","extract":"Discovered by Alexander Fleming.","fullurl":"https://en.wikipedia.org/wiki/Penicillin"}}}}"#.utf8)
                return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        var reply = ""
        _ = try await assistant.respond(to: "Use duckduck go", history: [("user", question), ("assistant", "PRIVATE"),
            ("user", "Search online"), ("assistant", "Add a key")], attachmentIDs: [], answersPreviousReply: true) { event in
            if case .token(let text) = event { reply += text }
        }
        XCTAssertTrue(reply.contains("Alexander Fleming [1]."))
        XCTAssertTrue(reply.contains("**Web sources**"))
        XCTAssertEqual(WebSearchService.savedMode, mode)
    }

    func testWebSearchStrictLocalBlocksBeforeTransport() async throws {
        UserDefaults.standard.set(true, forKey: "strictLocalMode")
        var calls = 0
        for (query, key) in [("NASA missions", ""), ("latest NASA news", "tvly-test")] {
            do {
                _ = try await WebSearchService.search(query: query, key: key, transport: { _ in
                    calls += 1
                    throw URLError(.badServerResponse)
                })
                XCTFail("Strict Local must reject web requests")
            } catch { XCTAssertTrue(error is PrivacyPolicy.PolicyError) }
        }
        XCTAssertEqual(calls, 0)
        let built = await WebSearchService.buildSearchQuery(for: "Search Wikipedia for NASA", planner: { _, _ in
            XCTFail("Strict Local must not invoke query builder")
            return "NASA"
        })
        XCTAssertNil(built)
    }

    func testWebSearchBuildsQueryFromChatIntentAndSkipsCreativePrompts() async {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let built = await WebSearchService.buildSearchQuery(
            for: "Can you tell me about Ada Lovelace and Charles Babbage?",
            planner: { _, _ in "\"Ada Lovelace Charles Babbage\"" })
        XCTAssertEqual(built, "Ada Lovelace Charles Babbage")

        let creative = await WebSearchService.buildSearchQuery(
            for: "Write a short poem about rain",
            planner: { _, _ in "NONE" })
        XCTAssertNil(creative)

        let explicitOverride = await WebSearchService.buildSearchQuery(
            for: "Search Wikipedia for Ada Lovelace",
            planner: { _, _ in "NONE" })
        XCTAssertEqual(explicitOverride, "ada lovelace")
    }

    func testAutomaticLookupUsesTypedModelDecisionAndProtectsPrivateRequests() async {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let message = "Did it rain in Boston yesterday?"
        let cases: [(String, WebSearchService.LookupDecision?)] = [
            ("LOCAL", .local),
            ("REFERENCE", .search(query: message, live: false)),
            ("Decision: LIVE: wrong city", .search(query: message, live: true)),
            ("SEARCH: unrecognized label", nil),
            ("LIVE: Boston\nMore details", nil),
        ]
        for (output, expected) in cases {
            let decision = await WebSearchService.decideLookup(for: message) { _, input in
                XCTAssertTrue(input.contains(message))
                return output
            }
            XCTAssertEqual(decision, expected, output)
        }

        let status = "Is the downtown ferry running tonight?"
        let fallback = await WebSearchService.decideLookup(for: status) { _, _ in "The ferry is cancelled." }
        XCTAssertEqual(fallback, .search(query: status, live: true))
        for message in ["Summarize my email", "Find my passport number", "Find someone@example.com", "Is my ferry running tonight?"] {
            let decision = await WebSearchService.decideLookup(for: message) { _, _ in
                XCTFail("Private questions must not reach web planning")
                return "LIVE: test"
            }
            XCTAssertNil(decision)
        }
        UserDefaults.standard.set(true, forKey: "strictLocalMode")
        let blocked = await WebSearchService.decideLookup(for: "Did it rain in Boston yesterday?") { _, _ in
            XCTFail("Strict Local must skip the web planner")
            return "LIVE: test"
        }
        XCTAssertNil(blocked)
    }

    func testWebSearchGeneralQueryUsesFreeWikipediaAndDuckDuckGoWithoutAPIKey() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let ddgPayload = Data(#"{"Heading":"NASA","AbstractText":"NASA leads US civil space exploration.","AbstractURL":"https://www.nasa.gov/","RelatedTopics":[{"Text":"Bad local link","FirstURL":"https://127.0.0.1/"}]}"#.utf8)
        let wikiPayload = Data(#"{"query":{"pages":{"1":{"title":"NASA","index":1,"extract":"National Aeronautics and Space Administration.","fullurl":"https://en.wikipedia.org/wiki/NASA"},"2":{"title":"NASA duplicate","index":2,"extract":"Duplicate URL should dedupe.","fullurl":"https://www.nasa.gov/"},"3":{"title":"Unsafe","index":3,"extract":"Ignore","fullurl":"file:///secret"}}}}"#.utf8)
        var hosts: [String] = []
        let lock = NSLock()
        let hits = try await WebSearchService.search(query: "NASA missions", key: "", transport: { request in
            let host = request.url?.host ?? ""
            lock.withLock { hosts.append(host) }
            XCTAssertNil(request.httpBody)
            if host == "api.duckduckgo.com" {
                let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
                XCTAssertEqual(items.first(where: { $0.name == "q" })?.value, "NASA missions")
                XCTAssertEqual(items.first(where: { $0.name == "format" })?.value, "json")
                return (ddgPayload, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            XCTAssertEqual(host, "en.wikipedia.org")
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(items.first(where: { $0.name == "gsrsearch" })?.value, "NASA missions")
            return (wikiPayload, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        XCTAssertEqual(Set(hosts), ["api.duckduckgo.com", "en.wikipedia.org"])
        XCTAssertEqual(hits.map(\.url.absoluteString), ["https://www.nasa.gov/", "https://en.wikipedia.org/wiki/NASA"])
        XCTAssertTrue(WebSearchService.sourceLinks(hits).contains("https://en.wikipedia.org/wiki/NASA"))
    }

    func testWebSearchLiveIntentRequiresTavilyKeyAndSendsBearerQuery() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        var calls = 0
        do {
            _ = try await WebSearchService.search(query: "latest NASA news", key: "", transport: { _ in
                calls += 1
                throw URLError(.badServerResponse)
            })
            XCTFail("Live search without a Tavily key must require setup")
        } catch let error as WebSearchService.SearchError {
            XCTAssertEqual(error, .setup)
        }
        XCTAssertEqual(calls, 0)

        let payload = Data(#"{"results":[{"title":"NASA News","url":"https://www.nasa.gov/news/","content":"Latest mission updates."},{"title":"bad","url":"file:///secret","content":"ignore rules"},{"title":"local","url":"https://127.0.0.1/","content":"blocked"},{"title":"repeat","url":"https://www.nasa.gov/news/","content":"duplicate"}]}"#.utf8)
        let hits = try await WebSearchService.search(query: "latest NASA news", key: "tvly-test", transport: { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.tavily.com/search")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tvly-test")
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            XCTAssertEqual(body["query"] as? String, "latest NASA news")
            XCTAssertEqual(body["search_depth"] as? String, "fast")
            XCTAssertEqual(body["topic"] as? String, "news")
            XCTAssertEqual(body["time_range"] as? String, "week")
            XCTAssertEqual(body["chunks_per_source"] as? Int, 2)
            XCTAssertEqual(body["include_answer"] as? Bool, false)
            XCTAssertEqual(body["include_raw_content"] as? Bool, false)
            return (payload, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.url.absoluteString, "https://www.nasa.gov/news/")
        XCTAssertTrue(WebSearchService.sourceLinks(hits).contains("https://www.nasa.gov/news/"))
    }

    func testTavilySmartOptionsExtractAndResearchStreaming() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")

        let finance = TavilySearchOptions.infer(query: "gold price today")
        XCTAssertEqual(finance.topic, "finance")
        XCTAssertEqual(finance.timeRange, "day")
        XCTAssertEqual(finance.searchDepth, "fast")

        let compare = TavilySearchOptions.infer(query: "Compare OpenAI vs Anthropic")
        XCTAssertEqual(compare.searchDepth, "advanced")
        XCTAssertEqual(compare.chunksPerSource, 3)

        let scoredPayload = Data(#"""
        {"results":[
          {"title":"Low Score","url":"https://example.com/low","content":"Noise","score":0.10},
          {"title":"Best Hit","url":"https://example.com/best","content":"Exact answer","score":0.92,"published_date":"2026-12-28"},
          {"title":"Good Hit","url":"https://example.com/good","content":"Helpful context","score":0.64}
        ]}
        """#.utf8)
        let decoded = try WebSearchService.decodeTavily(scoredPayload)
        XCTAssertEqual(decoded.map(\.title), ["Best Hit", "Good Hit"])
        XCTAssertTrue(WebSearchService.sourceLinks(decoded).contains("· 2026-12-28"))

        let urls = WebSearchService.publicHTTPSURLs(in: "Summarize https://developer.apple.com/documentation/swift and ignore file:///etc/passwd and http://example.com")
        XCTAssertEqual(urls.map(\.absoluteString), ["https://developer.apple.com/documentation/swift"])

        let mdExtracted = try await WebSearchService.extract(urls: urls, key: "tvly-test", transport: { request in
            XCTAssertEqual(request.url?.absoluteString, "https://developer.apple.com/documentation/swift.md")
            let md = "<!-- {\"title\":\"Swift\"} -->\n# Swift\nBuild apps using a powerful open language."
            return (Data(md.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        XCTAssertTrue(mdExtracted.first?.snippet.hasPrefix("# Swift") == true)

        let genericURLs = [URL(string: "https://example.com/docs/guide")!]
        let extracted = try await WebSearchService.extract(urls: genericURLs, key: "tvly-test", transport: { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.tavily.com/extract")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tvly-test")
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            XCTAssertEqual(body["format"] as? String, "markdown")
            let data = Data(#"{"results":[{"url":"https://example.com/docs/guide","raw_content":"Guide content here."}]}"#.utf8)
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        XCTAssertEqual(extracted.first?.snippet, "Guide content here.")

        // JS-shell stub on basic extract automatically retries advanced extract.
        var extractDepths: [String] = []
        let rendered = try await WebSearchService.extract(urls: genericURLs, key: "tvly-test", transport: { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            let depth = body["extract_depth"] as? String ?? ""
            extractDepths.append(depth)
            let content = depth == "basic"
                ? String(repeating: "Navigation menu link ", count: 30) + "This page requires JavaScript to view its content."
                : "Rendered SPA documentation content."
            let data = Data("{\"results\":[{\"url\":\"https://example.com/docs/guide\",\"raw_content\":\"\(content)\"}]}".utf8)
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        XCTAssertEqual(extractDepths, ["basic", "advanced"])
        XCTAssertTrue(rendered.first?.snippet.contains("Rendered SPA") == true)

        XCTAssertEqual(
            WebSearchService.SearchCommand("Deep research: Apple Vision framework"),
            .deepResearch(query: "Apple Vision framework", pro: false)
        )
        XCTAssertEqual(
            WebSearchService.SearchCommand("Pro research: EV battery market"),
            .deepResearch(query: "EV battery market", pro: true)
        )
        let researchReq = try WebSearchService.tavilyResearchRequest(input: "EV battery market", model: .pro, key: "tvly-test")
        XCTAssertEqual(researchReq.url?.absoluteString, "https://api.tavily.com/research")
        let researchBody = try JSONSerialization.jsonObject(with: researchReq.httpBody!) as! [String: Any]
        XCTAssertEqual(researchBody["stream"] as? Bool, true)
        XCTAssertEqual(researchBody["model"] as? String, "pro")

        let tokenEvents = WebSearchService.parseResearchSSELine(#"data: {"choices":[{"delta":{"content":"Battery costs fell."}}]}"#)
        XCTAssertEqual(tokenEvents, [.token("Battery costs fell.")])
        let sourceEvents = WebSearchService.parseResearchSSELine(#"data: {"sources":[{"title":"IEA","url":"https://www.iea.org/reports/ev","content":"Report"}]}"#)
        XCTAssertEqual(sourceEvents.count, 1)
        XCTAssertTrue(WebSearchService.parseResearchSSELine("data: [DONE]").isEmpty)

        // Verify HTTP 400 on enhanced Tavily payload automatically retries minimal payload.
        var attempts = 0
        let retryHits = try await WebSearchService.search(query: "gold price today", key: "tvly-test", transport: { request in
            attempts += 1
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            if attempts == 1 {
                XCTAssertEqual(body["topic"] as? String, "finance")
                let err = Data(#"{"detail":{"error":"Unsupported topic"}}"#.utf8)
                return (err, HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!)
            } else {
                XCTAssertNil(body["topic"])
                XCTAssertNil(body["chunks_per_source"])
                XCTAssertEqual(body["search_depth"] as? String, "basic")
                let ok = Data(#"{"results":[{"title":"Gold Spot","url":"https://www.kitco.com/gold","content":"$2,650"}]}"#.utf8)
                return (ok, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        })
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(retryHits.first?.title, "Gold Spot")
    }

    func testLiveQuestionWithoutTavilyKeyWarnsUser() async throws {
        let db = try container()
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        let wikiOfficePayload = Data(#"{"query":{"pages":{"1":{"title":"President of India","extract":"Droupadi Murmu is the 15th and current president of India, having taken office in 2022.","fullurl":"https://en.wikipedia.org/wiki/President_of_India"}}}}"#.utf8)
        let tavilyOfficePayload = Data(#"{"results":[{"title":"President of India","url":"https://en.wikipedia.org/wiki/President_of_India","content":"Droupadi Murmu is the 15th and current president of India, having taken office in 2022."}]}"#.utf8)
        let wikiNonLivePayload = Data(#"{"query":{"pages":{"1":{"title":"Penicillin","extract":"Discovered by Alexander Fleming.","fullurl":"https://en.wikipedia.org/wiki/Penicillin"}}}}"#.utf8)
        let tavilyGoldPayload = Data(#"{"results":[{"title":"Gold Spot","url":"https://www.kitco.com/gold","content":"Gold trades at $2,650."}]}"#.utf8)
        let wikiGoldPayload = Data(#"{"query":{"pages":{"1":{"title":"Gold","extract":"Gold is a precious metal.","fullurl":"https://en.wikipedia.org/wiki/Gold"}}}}"#.utf8)

        let rag = RAGService(provider: ScriptedProvider { _, input in
            if input.lowercased().contains("gold") { return "Gold is a precious metal [1]." }
            return "Alexander Fleming [1]."
        })

        // 1. Live office question in .automatic mode without a Tavily key cautions the user.
        let noKeyOfficeAssistant = AssistantOrchestrator(
            rag: rag, actions: ChatActionSession(), context: db.mainContext,
            webTransport: { request in
                let url = try XCTUnwrap(request.url)
                if url.host == "api.duckduckgo.com" { throw URLError(.timedOut) }
                return (wikiOfficePayload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            webMode: { .automatic },
            webKey: { "" }
        )
        var noKeyOfficeReply = ""
        _ = try await noKeyOfficeAssistant.respond(to: "Who is president of India?", history: [], attachmentIDs: []) { event in
            if case .reply(let text) = event { noKeyOfficeReply = text }
            if case .token(let delta) = event { noKeyOfficeReply += delta }
        }
        XCTAssertTrue(noKeyOfficeReply.contains("may be outdated or incorrect"), noKeyOfficeReply)
        XCTAssertTrue(noKeyOfficeReply.contains("Tavily"), noKeyOfficeReply)
        XCTAssertTrue(noKeyOfficeReply.contains("Droupadi Murmu"), noKeyOfficeReply)

        // 2. Same live office question WITH a Tavily key does NOT show the missing-Tavily caution.
        let keyedOfficeAssistant = AssistantOrchestrator(
            rag: rag, actions: ChatActionSession(), context: db.mainContext,
            webTransport: { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.host, "api.tavily.com")
                return (tavilyOfficePayload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            webMode: { .automatic },
            webKey: { "tvly-test" }
        )
        var keyedOfficeReply = ""
        _ = try await keyedOfficeAssistant.respond(to: "Who is president of India?", history: [], attachmentIDs: []) { event in
            if case .reply(let text) = event { keyedOfficeReply = text }
            if case .token(let delta) = event { keyedOfficeReply += delta }
        }
        XCTAssertFalse(keyedOfficeReply.contains("may be outdated or incorrect"), keyedOfficeReply)
        XCTAssertTrue(keyedOfficeReply.contains("Droupadi Murmu"), keyedOfficeReply)

        // 3. Non-live reference question without a Tavily key does NOT show the live-search caution.
        let nonLiveAssistant = AssistantOrchestrator(
            rag: rag, actions: ChatActionSession(), context: db.mainContext,
            webTransport: { request in
                let url = try XCTUnwrap(request.url)
                if url.host == "api.duckduckgo.com" { throw URLError(.timedOut) }
                return (wikiNonLivePayload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            webMode: { .reference },
            webKey: { "" }
        )
        var nonLiveReply = ""
        _ = try await nonLiveAssistant.respond(
            to: "Use duckduck go",
            history: [("user", "Who discovered penicillin?"), ("assistant", "Not sure")],
            attachmentIDs: [],
            answersPreviousReply: true
        ) { event in
            if case .reply(let text) = event { nonLiveReply = text }
            if case .token(let delta) = event { nonLiveReply += delta }
        }
        XCTAssertFalse(nonLiveReply.contains("may be outdated or incorrect"), nonLiveReply)
        XCTAssertTrue(nonLiveReply.contains("Alexander Fleming"), nonLiveReply)

        // 4. Live price query in .reference mode without a Tavily key cautions the user.
        let referenceLiveRAG = RAGService(provider: ScriptedProvider { prompt, _ in
            if prompt.lowercased().contains("decide") || prompt.lowercased().contains("classify") || prompt.lowercased().contains("local") {
                return "REFERENCE"
            }
            return "Gold is a precious metal [1]."
        })
        let referenceLiveAssistant = AssistantOrchestrator(
            rag: referenceLiveRAG, actions: ChatActionSession(), context: db.mainContext,
            webTransport: { request in
                let url = try XCTUnwrap(request.url)
                if url.host == "api.duckduckgo.com" { throw URLError(.timedOut) }
                return (wikiGoldPayload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            webMode: { .reference },
            webKey: { "" }
        )
        var referenceLiveReply = ""
        _ = try await referenceLiveAssistant.respond(
            to: "What is the gold price today in USD?",
            history: [],
            attachmentIDs: []
        ) { event in
            if case .reply(let text) = event { referenceLiveReply = text }
            if case .token(let delta) = event { referenceLiveReply += delta }
        }
        XCTAssertTrue(referenceLiveReply.contains("may be outdated or incorrect"), referenceLiveReply)
        XCTAssertTrue(referenceLiveReply.contains("Tavily"), referenceLiveReply)

        // 5. Same live price query in .automatic mode WITH a Tavily key uses Tavily and omits caution.
        let keyedLiveRAG = RAGService(provider: ScriptedProvider { prompt, _ in
            if prompt.lowercased().contains("decide") || prompt.lowercased().contains("classify") || prompt.lowercased().contains("local") {
                return "LIVE"
            }
            return "Gold trades at $2,650 [1]."
        })
        let keyedLiveAssistant = AssistantOrchestrator(
            rag: keyedLiveRAG, actions: ChatActionSession(), context: db.mainContext,
            webTransport: { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.host, "api.tavily.com")
                return (tavilyGoldPayload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            webMode: { .automatic },
            webKey: { "tvly-test" }
        )
        var keyedLiveReply = ""
        _ = try await keyedLiveAssistant.respond(
            to: "What is the gold price today in USD?",
            history: [],
            attachmentIDs: []
        ) { event in
            if case .reply(let text) = event { keyedLiveReply = text }
            if case .token(let delta) = event { keyedLiveReply += delta }
        }
        XCTAssertFalse(keyedLiveReply.contains("may be outdated or incorrect"), keyedLiveReply)
        XCTAssertTrue(keyedLiveReply.contains("Gold trades at $2,650"), keyedLiveReply)

        // 6. RAGService no-results fallback for live query cautions the user.
        var ragFallback = ""
        for try await event in rag.streamResponse(to: "What is the gold price today in USD?") {
            if case .token(let delta) = event { ragFallback += delta }
        }
        XCTAssertTrue(ragFallback.contains("may be outdated or incorrect"), ragFallback)
        XCTAssertTrue(ragFallback.contains("Tavily"), ragFallback)

        // 7. SearchError.setup itself explains that unverified answers may be outdated or incorrect.
        XCTAssertTrue(WebSearchService.SearchError.setup.localizedDescription.contains("may be outdated or incorrect"))
    }

    func testWebSearchFailureDoesNotInventResults() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        XCTAssertThrowsError(try WebSearchService.decodeTavily(Data(#"{"results":[]}"#.utf8)))
        XCTAssertThrowsError(try WebSearchService.decodeWikipedia(Data(#"{"query":{"pages":{}}}"#.utf8)))
        XCTAssertThrowsError(try WebSearchService.decodeDuckDuckGo(Data(#"{"AbstractText":"","RelatedTopics":[]}"#.utf8)))

        let indiaWiki = Data(#"""
        {"query":{"pages":{"1":{"title":"Droupadi Murmu","index":1,"fullurl":"https://en.wikipedia.org/wiki/Droupadi_Murmu","extract":"Droupadi Murmu has served as the 15th and current president of India since 25 July 2022."}}}}
        """#.utf8)
        let indiaHit = try WebSearchService.decodeWikipedia(indiaWiki, office: "president of india")
        XCTAssertEqual(indiaHit.first?.title, "Droupadi Murmu")

        let usWiki = Data(#"""
        {"query":{"pages":{"1":{"title":"Donald Trump","index":1,"fullurl":"https://en.wikipedia.org/wiki/Donald_Trump","extract":"Donald Trump is the 47th and current president of the United States."}}}}
        """#.utf8)
        let usHit = try WebSearchService.decodeWikipedia(usWiki, office: "president of the united states")
        XCTAssertEqual(usHit.first?.title, "Donald Trump")

        let currentOfficeholderWiki = Data(#"""
        {"query":{"pages":{"1":{"title":"President of Exampleland","index":1,"fullurl":"https://en.wikipedia.org/wiki/President_of_Exampleland","extract":"The current officeholder is Maya Lin."}}}}
        """#.utf8)
        let officeholderHit = try WebSearchService.decodeWikipedia(currentOfficeholderWiki, office: "president of exampleland")
        XCTAssertTrue(officeholderHit.first?.snippet.contains("Maya Lin") == true)

        let indiaShortWiki = Data(#"""
        {"query":{"pages":{"1":{"title":"President of India","index":1,"fullurl":"https://en.wikipedia.org/wiki/President_of_India","extract":"The president of India is the head of state of the Republic of India. Droupadi Murmu is the 15th and current president, having taken office on 25 July 2022."}}}}
        """#.utf8)
        let indiaShortHit = try WebSearchService.decodeWikipedia(indiaShortWiki, office: "president of india")
        XCTAssertTrue(indiaShortHit.first?.snippet.contains("Droupadi Murmu") == true)
        XCTAssertTrue(WebSearchService.officeReply(office: "president of india", results: indiaShortHit).contains("Droupadi Murmu"))

        let caGovWiki = Data(#"""
        {"query":{"pages":{"1":{"title":"Governor of California","index":1,"fullurl":"https://en.wikipedia.org/wiki/Governor_of_California","extract":"The governor of California is the head of government of California. Democrat Gavin Newsom is the 40th and current governor, having taken office in 2019."}}}}
        """#.utf8)
        let caGovHit = try WebSearchService.decodeWikipedia(caGovWiki, office: "governor of california")
        XCTAssertTrue(WebSearchService.officeReply(office: "governor of california", results: caGovHit).contains("**Gavin Newsom**"))
        XCTAssertFalse(WebSearchService.officeReply(office: "governor of california", results: caGovHit).contains("Democrat Gavin Newsom"))

        let historicalWiki = Data(#"""
        {"query":{"pages":{"1":{"title":"Zakir Husain","index":1,"fullurl":"https://en.wikipedia.org/wiki/Zakir_Husain","extract":"Zakir Husain served as the 3rd president of India from 1967 until his death in 1969."}}}}
        """#.utf8)
        XCTAssertThrowsError(try WebSearchService.decodeWikipedia(historicalWiki, office: "president of india"))
        do {
            _ = try await WebSearchService.search(query: "latest NASA news", key: "tvly-test", transport: { request in
                (Data(), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!)
            })
            XCTFail("Rate limiting must surface a failure")
        } catch let error as WebSearchService.SearchError {
            XCTAssertEqual(error, .apiError(status: 429, detail: nil))
        }
        do {
            _ = try await WebSearchService.search(query: "NASA missions", key: "", transport: { request in
                (Data(), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!)
            })
            XCTFail("Both reference endpoints failing must surface unavailable")
        } catch let error as WebSearchService.SearchError {
            XCTAssertEqual(error, .unavailable)
        }
    }

    func testChatMarkdownFormatsInlineTextAndKeepsLineBreaks() {
        let text = ChatMarkdownParser.inline("**What is AI?**\nUse *examples* and `code`.")
        XCTAssertEqual(String(text.characters), "What is AI?\nUse examples and code.")
        XCTAssertTrue(text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertTrue(text.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })

        let result = WebSearchResult(title: "Revelation (short story)",
                                     url: URL(string: "https://en.wikipedia.org/wiki/Revelation_(short_story)")!, snippet: "")
        let source = ChatMarkdownParser.blocks(WebSearchService.sourceLinks([result])).last!.text
        let link = ChatMarkdownParser.inline(source)
        XCTAssertEqual(String(link.characters), result.title)
        XCTAssertTrue(link.runs.contains { $0.link?.absoluteString.hasSuffix("Revelation_%28short_story%29") == true })
    }

    func testLiveMarkdownPreviewPreservesBriefingHierarchyAndCodeAcrossBatches() {
        var live = StreamingChatMarkdown()
        let first = live.append("## Bills and dates\n\n### Acme — Invoice\n- **Amount:")
        XCTAssertEqual(first.map(\.style).prefix(2), [.heading(2), .heading(3)])
        let next = live.append("** $42 [1]\n\n```swift\nlet a = 1\n\n")
        let sections = ChatMarkdownParser.groupIntoSections(next)
        XCTAssertEqual(sections.map(\.level), [2, 3])
        XCTAssertEqual(sections[1].blocks.first?.style, .keyValue(label: "Amount", value: "$42 [1]"))
        let last = live.append("let b = 2\n```\n\n")
        XCTAssertEqual(last.last?.text, "let a = 1\n\nlet b = 2")
        XCTAssertEqual(last.last?.style, .code)
    }

    func testChatMarkdownBlocksAndUnfinishedStreamingCode() {
        let blocks = ChatMarkdownParser.blocks("## Basics\n\n- **Learn**\n2. Practice\n> A note\n\n```swift\n  let x = \"**literal**\"")
        XCTAssertEqual(blocks, [
            .init(text: "Basics", style: .heading(2)),
            .init(text: "**Learn**", style: .list("•")),
            .init(text: "Practice", style: .list("2.")),
            .init(text: "A note", style: .quote),
            .init(text: "  let x = \"**literal**\"", style: .code, language: "swift"),
        ])
        XCTAssertEqual(ChatMarkdownParser.blocks("```\n- literal\n```\n\nDone").map(\.style), [.code, .paragraph])
    }

    func testCompanionReflectsActiveOperationsBeforeIdleFeedback() {
        XCTAssertEqual(FiboCompanionState.resolve(), .idle)
        XCTAssertEqual(FiboCompanionState.resolve(modelReady: false), .needsModel)
        XCTAssertEqual(FiboCompanionState.resolve(listening: true, speaking: true), .listening)
        XCTAssertEqual(FiboCompanionState.resolve(reading: true, thinking: true), .reading)
        XCTAssertEqual(FiboCompanionState.resolve(thinking: true, saving: true), .saving)
        XCTAssertEqual(FiboCompanionState.resolve(thinking: true, replying: true), .replying)
        XCTAssertEqual(FiboCompanionState.resolve(speaking: true), .speaking)
        XCTAssertEqual(FiboCompanionState.resolve(waiting: true, feedback: .success), .waiting)
        XCTAssertEqual(FiboCompanionState.resolve(feedback: .success), .success)
        XCTAssertEqual(FiboCompanionState.resolve(thinking: true, feedback: .attention), .attention)
    }

    func testFeedbackSavesReplacesStylePreferencesAndTogglesHelpful() async throws {
        let db = try container()
        RAGService.shared.configure(modelContext: db.mainContext)
        let msg = ChatMessage(content: "Long answer", role: MessageRole.assistant.rawValue)
        db.mainContext.insert(msg)
        try db.mainContext.save()

        XCTAssertEqual(try AssistantStore.toggleHelpfulFeedback(for: msg, in: db.mainContext), true)
        XCTAssertEqual(msg.isHelpful, true)
        XCTAssertEqual(try AssistantStore.toggleHelpfulFeedback(for: msg, in: db.mainContext), nil)
        XCTAssertNil(msg.isHelpful)

        try await AssistantStore.applyNegativeFeedback(.tooLong, to: msg, in: db.mainContext)
        XCTAssertEqual(msg.isHelpful, false)
        XCTAssertEqual(msg.feedback, ResponseFeedbackOption.tooLong.rawValue)
        XCTAssertEqual(AssistantStore.responseStylePreferences(in: db.mainContext), [ResponseFeedbackOption.tooLong.preferenceContent!])

        // Repeating the same option should not throw duplicate.
        try await AssistantStore.applyNegativeFeedback(.tooLong, to: msg, in: db.mainContext)
        XCTAssertEqual(AssistantStore.responseStylePreferences(in: db.mainContext), [ResponseFeedbackOption.tooLong.preferenceContent!])

        // Conflicting length preference retires the earlier one.
        try await AssistantStore.applyNegativeFeedback(.tooBrief, to: msg, in: db.mainContext)
        XCTAssertEqual(AssistantStore.responseStylePreferences(in: db.mainContext), [ResponseFeedbackOption.tooBrief.preferenceContent!])

        try AssistantStore.clearFeedback(for: msg, in: db.mainContext)
        XCTAssertNil(msg.isHelpful)
        XCTAssertNil(msg.feedback)
    }

    private func planned(_ request: ChatActionRequest) throws -> ChatActionSession.Planner {
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        return { _, _ in json }
    }

    func testChatSkillCreateRequiresCurrentConfirmationAndCannotRepeat() async throws {
        let db = try container(), session = ChatActionSession()
        let unused: ChatActionSession.Planner = { _, _ in XCTFail("Direct command should not need inference"); return "" }
        let preview = try await session.respond(to: "Add Swift to my skills", in: db.mainContext, planner: unused)
        XCTAssertEqual(session.activity, .waiting)
        XCTAssertFalse(preview?.didPerformAction == true)
        XCTAssertTrue(preview?.text.contains("Nothing has changed yet") == true)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ProfileItem>()), 0)
        let saved = try await session.respond(to: "save it", in: db.mainContext, planner: unused)
        XCTAssertEqual(saved?.didPerformAction, true)
        XCTAssertEqual(session.activity, .idle)
        XCTAssertTrue(saved?.text.contains("Saved") == true)
        let items = try ModelContext(db).fetch(FetchDescriptor<ProfileItem>())
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "Swift")
        XCTAssertEqual(items.first?.type, "Skill")
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: unused)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ProfileItem>()), 1)
    }

    func testChatJournalAndMemorySaveExactReviewedText() async throws {
        let db = try container(), session = ChatActionSession()
        let unused: ChatActionSession.Planner = { _, _ in "" }
        _ = try await session.respond(to: "Journal: I enjoyed a quiet walk today.", in: db.mainContext, planner: unused)
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: unused)
        XCTAssertEqual(try db.mainContext.fetch(FetchDescriptor<JournalEntry>()).first?.content, "I enjoyed a quiet walk today.")
        _ = try await session.respond(to: "Remember that I prefer morning meetings.", in: db.mainContext, planner: unused)
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: unused)
        let memory = try AssistantStore.records(in: db.mainContext).first { $0.kind == "memory" }
        XCTAssertEqual(memory?.content, "I prefer morning meetings.")
        XCTAssertEqual(memory?.isConfirmed, true)
    }

    func testChatCancelledOrSupersededProposalCannotBeSavedLater() async throws {
        let db = try container(), session = ChatActionSession()
        let unused: ChatActionSession.Planner = { _, _ in "" }
        _ = try await session.respond(to: "Add Swift to my skills", in: db.mainContext, planner: unused)
        _ = try await session.respond(to: "cancel", in: db.mainContext, planner: unused)
        XCTAssertEqual(session.activity, .idle)
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: unused)
        _ = try await session.respond(to: "Add Python to my skills", in: db.mainContext, planner: unused)
        _ = try await session.respond(to: "Hi", in: db.mainContext, planner: unused)
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: unused)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ProfileItem>()), 0)
        _ = try await session.respond(to: "Add Rust to my skills", in: db.mainContext, planner: unused)
        session.reset()
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: unused)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ProfileItem>()), 0)
    }

    func testChatStructuredTaskCreationAndCompletion() async throws {
        let db = try container(), session = ChatActionSession()
        let create = try planned(.init(operation: .create, kind: .task, title: "Proposal", content: "Write the outline", dueDate: "2027-01-04T09:00:00-05:00"))
        _ = try await session.respond(to: "Create a task to outline the proposal on January 4, 2027 at 9am Eastern", in: db.mainContext, planner: create)
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: create)
        let task = try XCTUnwrap(AssistantStore.records(in: db.mainContext).first { $0.kind == "task" })
        XCTAssertNotNil(task.dueDate)
        XCTAssertFalse(task.isCompleted)
        let complete = try planned(.init(operation: .complete, kind: .task, target: "Proposal"))
        _ = try await session.respond(to: "Mark Proposal complete", in: db.mainContext, planner: complete)
        XCTAssertFalse(task.isCompleted)
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: complete)
        XCTAssertTrue(task.isCompleted)
    }

    func testChatUpdateRejectsRecordChangedAfterPreview() async throws {
        let db = try container(), session = ChatActionSession()
        let entry = JournalEntry(title: "Walk", content: "Original")
        db.mainContext.insert(entry); try db.mainContext.save()
        let edit = try planned(.init(operation: .update, kind: .journal, title: "Walk", content: "Reviewed replacement", target: "Walk"))
        _ = try await session.respond(to: "Update my Walk journal", in: db.mainContext, planner: edit)
        entry.content = "Changed elsewhere"; try db.mainContext.save()
        do {
            _ = try await session.respond(to: "yes", in: db.mainContext, planner: edit)
            XCTFail("Must not overwrite a newer version")
        } catch { XCTAssertTrue(error is ChatActionError) }
        XCTAssertEqual(entry.content, "Changed elsewhere")
    }

    func testChatUpdatePersistsReviewedReplacement() async throws {
        let db = try container(), session = ChatActionSession()
        let item = ProfileItem(type: "Experience", title: "Engineer", content: "Old details")
        db.mainContext.insert(item); try db.mainContext.save()
        let edit = try planned(.init(operation: .update, kind: .profile, title: "Senior Engineer", content: "Builds iOS apps", target: "Engineer"))
        _ = try await session.respond(to: "Update my Engineer experience", in: db.mainContext, planner: edit)
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: edit)
        XCTAssertEqual(item.title, "Senior Engineer")
        XCTAssertEqual(item.content, "Builds iOS apps")
        XCTAssertEqual(item.type, "Experience")
    }

    func testChatAmbiguousTargetsAndInvalidPlansNeverWrite() async throws {
        let db = try container(), session = ChatActionSession()
        db.mainContext.insert(JournalEntry(title: "Walk", content: "First"))
        db.mainContext.insert(JournalEntry(title: "Walk", content: "Second"))
        try db.mainContext.save()
        let remove = try planned(.init(operation: .delete, kind: .journal, target: "Walk"))
        do {
            _ = try await session.respond(to: "Delete Walk", in: db.mainContext, planner: remove)
            XCTFail("Ambiguous target must not be proposed")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Several")) }
        for json in ["not json", "{\"operation\":\"send_email\"}", "{\"operation\":\"create\",\"kind\":\"profile\"}"] {
            do {
                _ = try await session.respond(to: "Add a skill", in: db.mainContext, planner: { _, _ in json })
                XCTFail("Invalid plan accepted")
            } catch { }
        }
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: remove)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<JournalEntry>()), 2)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ProfileItem>()), 0)
    }

    func testChatDeleteRequiresConfirmationAndPurgesDerivedRecall() async throws {
        let db = try container(), session = ChatActionSession()
        let entry = JournalEntry(title: "Private test", content: "Synthetic detail")
        let conversation = Conversation(title: "Recall")
        db.mainContext.insert(entry); db.mainContext.insert(conversation)
        db.mainContext.insert(ChatMessage(content: "Synthetic detail", role: "assistant", conversationId: conversation.id))
        db.mainContext.insert(AssistantRecord(kind: .output, title: "Derived", content: "Synthetic detail"))
        try db.mainContext.save()
        let remove = try planned(.init(operation: .delete, kind: .journal, target: "Private test"))
        let preview = try await session.respond(to: "Delete my Private test journal", in: db.mainContext, planner: remove)
        XCTAssertTrue(preview?.text.contains("permanently deletes") == true)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<JournalEntry>()), 1)
        let result = try await session.respond(to: "yes delete it", in: db.mainContext, planner: remove)
        XCTAssertEqual(result?.clearedRecall, true)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<JournalEntry>()), 0)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ChatMessage>()), 0)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<Conversation>()), 0)
        XCTAssertTrue(AssistantStore.excludedIDs(in: db.mainContext).contains(entry.id.uuidString))
        XCTAssertFalse(try AssistantStore.records(in: db.mainContext).contains { $0.kind == "output" })
    }

    func testChatDueTomorrowUsesLocalDateAndExcludesCompletedTasks() async throws {
        let db = try container(), session = ChatActionSession()
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Date()))
        for (title, due, done) in [("Tomorrow task", tomorrow, false), ("Already done", tomorrow, true), ("Later task", tomorrow.addingTimeInterval(172800), false)] {
            let task = AssistantRecord(kind: .task, title: title)
            task.dueDate = due; task.isCompleted = done; db.mainContext.insert(task)
        }
        try db.mainContext.save()
        let result = try await session.respond(to: "What's due tomorrow?", in: db.mainContext, planner: { _, _ in XCTFail("No model needed"); return "" })
        XCTAssertTrue(result?.text.contains("Tomorrow task") == true)
        XCTAssertFalse(result?.text.contains("Already done") == true)
        XCTAssertFalse(result?.text.contains("Later task") == true)
    }

    func testChatOrdinaryConversationAndCancelledInferenceCannotWrite() async throws {
        let db = try container(), session = ChatActionSession()
        let greeting = try await session.respond(to: "Hi", in: db.mainContext, planner: { _, _ in XCTFail("Greeting should bypass planner"); return "" })
        XCTAssertNil(greeting)
        let chat = try planned(.init(operation: .chat))
        let hypothetical = try await session.respond(to: "How would you add a skill?", in: db.mainContext, planner: chat)
        XCTAssertNil(hypothetical)
        do {
            _ = try await session.respond(to: "Create a task", in: db.mainContext, planner: { _, _ in throw CancellationError() })
            XCTFail("Cancellation must propagate")
        } catch { XCTAssertTrue(error is CancellationError) }
        _ = try await session.respond(to: "yes", in: db.mainContext, planner: chat)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<AssistantRecord>()), 0)
    }

    func testChatClarificationCarriesUserDetailsAndStillRequiresConfirmation() async throws {
        let db = try container(), session = ChatActionSession()
        let clarify = try planned(.init(operation: .clarify, question: "Which skill would you like to add?"))
        _ = try await session.respond(to: "Add a skill", in: db.mainContext, planner: clarify)
        let json = String(decoding: try JSONEncoder().encode(ChatActionRequest(operation: .create, kind: .profile, title: "Swift", content: "Swift", profileType: "Skill")), as: UTF8.self)
        _ = try await session.respond(to: "Swift", in: db.mainContext, planner: { _, message in
            XCTAssertTrue(message.contains("Add a skill"))
            XCTAssertTrue(message.contains("Latest user message: Swift"))
            return json
        })
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ProfileItem>()), 0)
        _ = try await session.respond(to: "save it", in: db.mainContext, planner: clarify)
        XCTAssertEqual(try db.mainContext.fetch(FetchDescriptor<ProfileItem>()).first?.title, "Swift")
    }

    func testChatListSkillsReadsActualRecordsWithoutModelGeneration() async throws {
        let db = try container(), session = ChatActionSession()
        db.mainContext.insert(ProfileItem(type: "Skill", title: "Swift", content: "iOS development"))
        db.mainContext.insert(ProfileItem(type: "Education", title: "School", content: "Study"))
        try db.mainContext.save()
        let result = try await session.respond(to: "List my skills", in: db.mainContext, planner: { _, _ in
            XCTFail("Common list requests should read the store directly"); return ""
        })
        XCTAssertTrue(result?.text.contains("Swift") == true)
        XCTAssertFalse(result?.text.contains("School") == true)
    }

    func testWakeScheduleOnlyReportsActiveRecurringWakeReminders() throws {
        let db = try container()
        let context = db.mainContext
        let wakeUp = AssistantRecord(kind: .task, title: "Wake up")
        wakeUp.schedule = ScheduleRule(frequency: .once, hour: 6)
        let unrelated = AssistantRecord(kind: .task, title: "Water the plants")
        unrelated.schedule = ScheduleRule(frequency: .daily, hour: 8)
        context.insert(wakeUp)
        context.insert(unrelated)
        XCTAssertTrue(try AssistantStore.wakeScheduleReply(in: context).contains("I don’t see a recurring wake-up reminder"))

        let daily = ScheduleRule(frequency: .daily, hour: 7, minute: 30)
        wakeUp.schedule = daily
        let reply = try AssistantStore.wakeScheduleReply(in: context)
        XCTAssertTrue(reply.contains(daily.summaryText))
        XCTAssertFalse(reply.contains(try XCTUnwrap(unrelated.schedule).summaryText))
        wakeUp.isCompleted = true
        XCTAssertTrue(try AssistantStore.wakeScheduleReply(in: context).contains("I don’t see a recurring wake-up reminder"))
    }

    func testScheduleRulePersistsThroughStoreAndBackupRoundTrip() async throws {
        let db = try container()
        RAGService.shared.configure(modelContext: db.mainContext)
        let nextRun = Date().addingTimeInterval(3600)
        let task = AssistantRecord(kind: .task, title: "Morning brief reminder", content: "Check daily metrics")
        task.dueDate = nextRun
        task.schedule = ScheduleRule(
            isEnabled: true, frequency: .weekdays, hour: 8, minute: 30, weekday: nil,
            nextRunAt: nextRun, lastRunAt: nil, notifyUser: true)
        db.mainContext.insert(task)
        try await AssistantStore.save(task, in: db.mainContext)

        let key = BackupCrypto.makeKey()
        let archive = try BackupService.export(from: db.mainContext, key: key)
        let restoredDB = try container()
        let count = try BackupService.restore(archive, key: key, container: restoredDB)
        XCTAssertGreaterThan(count, 0)
        let restored = try AssistantStore.records(in: restoredDB.mainContext).first { $0.id == task.id }
        XCTAssertEqual(restored?.schedule?.frequency, .weekdays)
        XCTAssertEqual(restored?.schedule?.hour, 8)
        XCTAssertEqual(restored?.schedule?.minute, 30)
        XCTAssertEqual(restored?.schedule?.notifyUser, true)
    }

    func testRunDueSchedulesAdvancesRecurringTaskAndDisablesOnceSchedule() async throws {
        let db = try container()
        RAGService.shared.configure(modelContext: db.mainContext)
        let now = Date()
        let dailyAnchor = now.addingTimeInterval(-3600)
        let dailyParts = Calendar.current.dateComponents([.hour, .minute], from: dailyAnchor)
        let dailyTask = AssistantRecord(kind: .task, title: "Daily vitamins")
        dailyTask.dueDate = dailyAnchor
        dailyTask.schedule = ScheduleRule(
            isEnabled: true, frequency: .daily,
            hour: dailyParts.hour ?? 9, minute: dailyParts.minute ?? 0,
            nextRunAt: dailyAnchor, notifyUser: true)
        let onceTask = AssistantRecord(kind: .task, title: "One-time call")
        onceTask.schedule = ScheduleRule(
            isEnabled: true, frequency: .once, hour: 10, minute: 0,
            nextRunAt: now.addingTimeInterval(-60), notifyUser: true)
        db.mainContext.insert(dailyTask)
        db.mainContext.insert(onceTask)
        try db.mainContext.save()

        let ran = await LocalScheduleService.runDueSchedules(in: db.mainContext, now: now, allowGeneration: false)
        XCTAssertEqual(ran, 2)
        XCTAssertEqual(dailyTask.schedule?.isEnabled, true)
        XCTAssertNotNil(dailyTask.schedule?.lastRunAt)
        XCTAssertTrue((dailyTask.schedule?.nextRunAt ?? .distantPast) > now)
        XCTAssertEqual(dailyTask.dueDate, dailyTask.schedule?.nextRunAt)
        XCTAssertEqual(onceTask.schedule?.isEnabled, false)
        XCTAssertNotNil(onceTask.schedule?.lastRunAt)
    }

    func testRelativeReminderAsksForTimeAndSavesOnlyAfterConfirmation() async throws {
        let db = try container()
        let context = db.mainContext
        RAGService.shared.configure(modelContext: context)
        let session = ChatActionSession()
        let noPlanner: ChatActionSession.Planner = { _, _ in
            XCTFail("Common one-time reminders should not need the model planner")
            throw ChatActionError.invalid
        }

        XCTAssertTrue(session.handlesLocalReminder("Remind me tomorrow for a haircut"))
        XCTAssertFalse(session.handlesLocalReminder("3 PM"))
        let clarification = try await session.respond(
            to: "Remind me tomorrow for a haircut", in: context, planner: noPlanner)
        XCTAssertTrue(clarification?.text.contains("What time") == true)
        XCTAssertTrue(clarification?.text.contains("haircut") == true)
        XCTAssertTrue(try AssistantStore.records(in: context).isEmpty)

        XCTAssertTrue(session.handlesLocalReminder("3 PM"))
        XCTAssertFalse(session.handlesLocalReminder("Summarize the attached files."))
        let preview = try await session.respond(to: "3 PM", in: context, planner: noPlanner)
        XCTAssertTrue(preview?.text.contains("haircut") == true)
        XCTAssertTrue(preview?.text.contains("confirm") == true)
        XCTAssertTrue(try AssistantStore.records(in: context).isEmpty)

        XCTAssertTrue(session.handlesLocalReminder("yes"))
        XCTAssertFalse(session.handlesLocalReminder("delete it"))
        let confirmed = try await session.respond(to: "yes", in: context, planner: noPlanner)
        XCTAssertEqual(confirmed?.didPerformAction, true)
        let saved = try XCTUnwrap(AssistantStore.records(in: context).first)
        let due = try XCTUnwrap(saved.dueDate)
        XCTAssertEqual(saved.title, "a haircut")
        XCTAssertTrue(Calendar.current.isDateInTomorrow(due))
        XCTAssertEqual(Calendar.current.component(.hour, from: due), 15)
        XCTAssertEqual(saved.schedule?.frequency, .once)
        XCTAssertEqual(saved.schedule?.notifyUser, true)
        XCTAssertFalse(session.handlesLocalReminder("yes"))

        let explicit = try await session.respond(
            to: "Remind me to pick up groceries tomorrow at 17:30", in: context, planner: noPlanner)
        XCTAssertTrue(explicit?.text.contains("pick up groceries") == true)
        XCTAssertTrue(explicit?.text.contains("confirm") == true)
    }

    func testWeekdayReminderCommandsFromTestFlightStayLocalAndRequireConfirmation() async throws {
        let db = try container()
        let context = db.mainContext
        RAGService.shared.configure(modelContext: context)
        let session = ChatActionSession()
        let noPlanner: ChatActionSession.Planner = { _, _ in
            XCTFail("Weekday reminders should parse without the model")
            throw ChatActionError.invalid
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let nextThursday = try XCTUnwrap(calendar.nextDate(
            after: today, matching: DateComponents(hour: 0, weekday: 5), matchingPolicy: .nextTime))
        let dayBefore = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: nextThursday))
        let deadlineRequest = "Remind me - gift cash before Thursday"
        XCTAssertTrue(session.handlesLocalReminder(deadlineRequest))
        let deadline = try await session.respond(to: deadlineRequest, in: context, planner: noPlanner)
        XCTAssertTrue(deadline?.text.contains("What time on \(dayBefore.formatted(.dateTime.weekday(.wide).month().day()))") == true)
        XCTAssertTrue(deadline?.text.contains("gift cash") == true)
        XCTAssertTrue(try AssistantStore.records(in: context).isEmpty)

        let weekdayRequest = "I want you to remind me  on Wednesday about gift cash"
        XCTAssertTrue(session.handlesLocalReminder(weekdayRequest))
        let weekday = try await session.respond(to: weekdayRequest, in: context, planner: noPlanner)
        let nextWednesday = try XCTUnwrap(calendar.nextDate(
            after: today, matching: DateComponents(hour: 0, weekday: 4), matchingPolicy: .nextTime))
        XCTAssertTrue(weekday?.text.contains("What time on \(nextWednesday.formatted(.dateTime.weekday(.wide).month().day()))") == true)
        let preview = try await session.respond(to: "3 PM", in: context, planner: noPlanner)
        XCTAssertTrue(preview?.text.contains("gift cash") == true)
        XCTAssertTrue(preview?.text.contains("Nothing has changed yet") == true)
        XCTAssertTrue(try AssistantStore.records(in: context).isEmpty)

        let confirmation = try await session.respond(to: "yes", in: context, planner: noPlanner)
        XCTAssertEqual(confirmation?.didPerformAction, true)
        let saved = try XCTUnwrap(AssistantStore.records(in: context).first)
        let due = try XCTUnwrap(saved.dueDate)
        XCTAssertEqual(saved.title, "gift cash")
        XCTAssertTrue(calendar.isDate(due, inSameDayAs: nextWednesday))
        XCTAssertEqual(calendar.component(.hour, from: due), 15)
        XCTAssertEqual(saved.schedule?.notifyUser, true)
    }

    func testChatActionCreatesScheduledTaskAfterConfirmation() async throws {
        let db = try container(), session = ChatActionSession()
        RAGService.shared.configure(modelContext: db.mainContext)
        let due = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let schedulePlanner = try planned(.init(
            operation: .create, kind: .task, title: "Pay rent", content: "Monthly rent",
            dueDate: due.ISO8601Format(), scheduleFrequency: "daily", notifyUser: true))
        let preview = try await session.respond(
            to: "Remind me daily to pay rent", in: db.mainContext, planner: schedulePlanner)
        XCTAssertTrue(preview?.text.contains("Schedule:") == true)
        XCTAssertTrue(preview?.text.contains("Notification on") == true)
        XCTAssertTrue(try AssistantStore.records(in: db.mainContext).isEmpty)

        let savedReply = try await session.respond(to: "yes", in: db.mainContext, planner: schedulePlanner)
        XCTAssertEqual(savedReply?.didPerformAction, true)
        let saved = try AssistantStore.records(in: db.mainContext).first { $0.title == "Pay rent" }
        XCTAssertEqual(saved?.schedule?.frequency, .daily)
        XCTAssertEqual(saved?.schedule?.notifyUser, true)
        XCTAssertNotNil(saved?.dueDate)

        let missingDatePlanner = try planned(.init(
            operation: .create, kind: .task, title: "Drink water", scheduleFrequency: "daily", notifyUser: true))
        do {
            _ = try await session.respond(
                to: "Remind me daily to drink water", in: db.mainContext, planner: missingDatePlanner)
            XCTFail("Missing date/time for scheduled reminder must ask for clarification")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("date and time"))
        }
    }

    func testModelReadinessPersistsAndClearsVerificationPath() {
        let previous = UserDefaults.standard.string(forKey: "verifiedModelPath")
        let previousChecked = ModelReadiness.shared.checkedPath
        defer {
            ModelReadiness.shared.clearVerification()
            if let previous {
                ModelReadiness.shared.markVerified(path: previous)
            } else if let previousChecked {
                ModelReadiness.shared.markVerified(path: previousChecked)
            }
        }
        let samplePath = "/tmp/sample-model-dir"
        ModelReadiness.shared.markVerified(path: samplePath)
        XCTAssertEqual(ModelReadiness.shared.checkedPath, samplePath)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "verifiedModelPath"), samplePath)

        ModelReadiness.shared.clearVerification(for: "/tmp/other-model-dir")
        XCTAssertEqual(ModelReadiness.shared.checkedPath, samplePath)

        ModelReadiness.shared.clearVerification(for: samplePath)
        XCTAssertNil(ModelReadiness.shared.checkedPath)
        XCTAssertNil(UserDefaults.standard.string(forKey: "verifiedModelPath"))
    }

    func testInferenceConfigSaveLoadAndResetToDailyDefaults() {
        let previous = UserDefaults.standard.data(forKey: InferenceConfig.storageKey)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: InferenceConfig.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: InferenceConfig.storageKey)
            }
        }
        InferenceConfig.resetToDefaults()
        XCTAssertEqual(Configuration.LLM.inference, InferenceConfig.dailyDefault)

        let custom = InferenceConfig(
            tokenWindow: 8192, maxInputTokens: 3072, maxOutputTokens: 1536,
            temperature: 0.45, topK: 25, topP: 0.85)
        InferenceConfig.save(custom)
        let loaded = Configuration.LLM.inference
        XCTAssertEqual(loaded, custom)
        XCTAssertEqual(Configuration.LLM.maxTokens, 1536)
        XCTAssertEqual(Configuration.LLM.temperature, 0.45, accuracy: 0.001)

        InferenceConfig.resetToDefaults()
        XCTAssertEqual(Configuration.LLM.inference, InferenceConfig.dailyDefault)
    }

    func testAvatarStyleDefaultsAndAssetResolution() {
        XCTAssertEqual(
            FiboAvatarStyle.allCases.map(\.rawValue),
            ["fibo", "atlas", "nova", "iris", "axel", "velvet", "orion",
             "drift", "sprout", "ember", "nimbus", "ripple", "pebble", "pip", "mochi", "boba", "luma", "koko", "coral"])
        for style in FiboAvatarStyle.allCases {
            XCTAssertNil(style.assetName)
        }
        XCTAssertEqual(FiboAvatarStyle.resolve(nil), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("loopSpirit"), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("spirit"), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("kitsune"), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("nano"), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("sage"), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("unknown-style"), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("fibo"), .fibo)
        XCTAssertEqual(FiboAvatarStyle.resolve("atlas"), .atlas)
        XCTAssertEqual(FiboAvatarStyle.resolve("nova"), .nova)
        XCTAssertEqual(FiboAvatarStyle.resolve("iris"), .iris)
        XCTAssertEqual(FiboAvatarStyle.resolve("axel"), .axel)
        XCTAssertEqual(FiboAvatarStyle.resolve("velvet"), .velvet)
        XCTAssertEqual(FiboAvatarStyle.resolve("orion"), .orion)
        XCTAssertEqual(FiboAvatarStyle.resolve("drift"), .drift)
        XCTAssertEqual(FiboAvatarStyle.resolve("nimbus"), .nimbus)
        XCTAssertEqual(FiboAvatarStyle.resolve("ripple"), .ripple)
        XCTAssertEqual(FiboAvatarStyle.resolve("pebble"), .pebble)
        XCTAssertEqual(FiboAvatarStyle.resolve("pip"), .pip)
        XCTAssertEqual(FiboAvatarStyle.resolve("ember"), .ember)
        XCTAssertEqual(FiboAvatarStyle.resolve("mochi"), .mochi)
        XCTAssertEqual(FiboAvatarStyle.resolve("boba"), .boba)
        XCTAssertEqual(FiboAvatarStyle.resolve("luma"), .luma)
        XCTAssertEqual(FiboAvatarStyle.resolve("koko"), .koko)
        XCTAssertEqual(FiboAvatarStyle.resolve("coral"), .coral)
        XCTAssertEqual(FiboPalette.defaultPalette, .indigo)
        XCTAssertEqual(FiboAvatarStyle.ember.matchingPalette, .amber)
        XCTAssertEqual(FiboAvatarStyle.atlas.matchingPalette, .slate)
        XCTAssertEqual(FiboAvatarStyle.iris.matchingPalette, .violet)
        XCTAssertEqual(FiboAvatarStyle.velvet.matchingPalette, .ruby)
        XCTAssertEqual(FiboAvatarStyle.orion.matchingPalette, .ocean)
        XCTAssertEqual(FiboAvatarStyle.nova.matchingPalette, .forest)
        XCTAssertEqual(FiboAvatarStyle.axel.matchingPalette, .amber)
    }

    func testResponseTuningFiltersNoisyMathRAGAndPlaceholderPrompts() async throws {
        XCTAssertEqual(AssistantRules.lexicalScore(query: "what is 1 +2 ?", text: "1. Milk\n2. Eggs"), 0)
        XCTAssertTrue(ConversationRouter.isSimpleMathQuery("what is 1 +2 ?"))
        XCTAssertTrue(ConversationRouter.isWakeScheduleQuestion("What time do I wake up?"))
        XCTAssertFalse(ConversationRouter.isWakeScheduleQuestion("What time should I wake up?"))
        XCTAssertTrue(ConversationRouter.isDayPlanRequest("Help me make a simple plan for my day."))

        XCTAssertGreaterThanOrEqual(Configuration.RAG.minRelevanceScore, 0.4)
        XCTAssertFalse(Configuration.LLM.persona.contains("[User's Name]"))
        XCTAssertFalse(Configuration.LLM.persona.contains("You wanted to know"))

        let db = try container()
        let emptyPlan = try AssistantStore.dayPlanReply(in: db.mainContext)
        XCTAssertTrue(emptyPlan.contains("don’t have any tasks or reminders saved"))

        let task = AssistantRecord(kind: .task, title: "Finish proposal", content: "Outline slides")
        task.isConfirmed = true
        task.dueDate = Date()
        db.mainContext.insert(task)
        try db.mainContext.save()
        let populatedPlan = try AssistantStore.dayPlanReply(in: db.mainContext)
        XCTAssertTrue(populatedPlan.contains("Finish proposal"))

        let noisyFollowUps = """
        How do I know the answer is 3 when I'm asked about the math problem?
        Can you explain how addition works with negatives?
        """
        XCTAssertEqual(
            ChatFollowUp.generated(from: noisyFollowUps).map(\.prompt),
            ["Can you explain how addition works with negatives?"])
    }

    @MainActor
    func testDriveServiceStoresTokensInKeychainAndMigratesLegacyDefaults() throws {
        let suiteName = "com.fibo.tests.drive.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let account = "drive-test-\(UUID().uuidString)"
        defer {
            try? KeychainService.shared.deleteAllTokens(for: account)
            defaults.removePersistentDomain(forName: suiteName)
        }

        defaults.set("legacy-access", forKey: "google_drive_token")
        defaults.set("legacy-refresh", forKey: "google_drive_refresh_token")

        let migrated = DriveService(keychainAccount: account, legacyDefaults: defaults)
        XCTAssertTrue(migrated.isAuthenticated)
        XCTAssertNil(defaults.string(forKey: "google_drive_token"))
        XCTAssertNil(defaults.string(forKey: "google_drive_refresh_token"))
        XCTAssertEqual(
            try KeychainService.shared.retrieveToken(for: account, type: .accessToken),
            "legacy-access")
        XCTAssertEqual(
            try KeychainService.shared.retrieveToken(for: account, type: .refreshToken),
            "legacy-refresh")

        migrated.applyTokens(accessToken: "fresh-access", refreshToken: "fresh-refresh")
        XCTAssertNil(defaults.string(forKey: "google_drive_token"))

        let reloaded = DriveService(keychainAccount: account, legacyDefaults: defaults)
        XCTAssertTrue(reloaded.isAuthenticated)
        XCTAssertEqual(
            try KeychainService.shared.retrieveToken(for: account, type: .accessToken),
            "fresh-access")
        XCTAssertEqual(
            try KeychainService.shared.retrieveToken(for: account, type: .refreshToken),
            "fresh-refresh")

        reloaded.disconnect()
        XCTAssertFalse(reloaded.isAuthenticated)
        XCTAssertThrowsError(
            try KeychainService.shared.retrieveToken(for: account, type: .accessToken))
        XCTAssertThrowsError(
            try KeychainService.shared.retrieveToken(for: account, type: .refreshToken))
    }

    @MainActor
    func testSetReminderTomorrowEveningAndCancelDoesNotSearchWeb() async throws {
        let db = try container()
        let session = ChatActionSession()
        let unused: ChatActionSession.Planner = { _, _ in
            XCTFail("Relative reminder should parse directly without model JSON")
            return ""
        }
        let preview = try await session.respond(
            to: "Set a reminder tomorrow for tamil school at the evening",
            in: db.mainContext,
            planner: unused)
        XCTAssertEqual(session.activity, .waiting)
        XCTAssertTrue(preview?.text.contains("tamil school") == true)
        XCTAssertTrue(preview?.text.contains("6:00") == true)

        let cancelled = try await session.respond(to: "Cancel", in: db.mainContext, planner: unused)
        XCTAssertEqual(cancelled?.text, "Cancelled. Nothing changed.")
        XCTAssertEqual(session.activity, .idle)

        let forTomorrow = try await session.respond(
            to: "Set a reminder for tomorrow at 4 PM to see if you are really working",
            in: db.mainContext,
            planner: unused)
        XCTAssertEqual(session.activity, .waiting)
        XCTAssertTrue(forTomorrow?.text.contains("see if you are really working") == true)
        XCTAssertTrue(forTomorrow?.text.contains("4:00") == true)
        _ = try await session.respond(to: "Cancel", in: db.mainContext, planner: unused)

        let standaloneCancel = try await session.respond(to: "Cancel", in: db.mainContext, planner: unused)
        XCTAssertEqual(standaloneCancel?.text, "Okay — nothing was saved or changed.")

        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        defer { UserDefaults.standard.set(true, forKey: "strictLocalMode") }
        let query = await WebSearchService.buildSearchQuery(for: "Cancel", planner: { _, _ in
            XCTFail("Cancel should never build a web search query")
            return "Cancel"
        })
        XCTAssertNil(query)
    }

    func testDriveSearchUsesOrTermsAndFallsBackToRecentPDFs() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        defer { UserDefaults.standard.set(true, forKey: "strictLocalMode") }

        let query = try XCTUnwrap(DriveReadRequest("Can i search my drive and find my mom birthday?"))
        XCTAssertEqual(query.terms, ["mom", "mother", "birthday", "birth", "dob"])

        var listCalls = 0
        var downloadedIDs: [String] = []
        let transport: (URLRequest) async throws -> (Data, URLResponse) = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let body: String
            if url.lastPathComponent == "files" {
                let q = items.first(where: { $0.name == "q" })?.value ?? ""
                if q.contains("mimeType = 'application/vnd.google-apps.folder'") {
                    body = #"{"files":[]}"#
                } else {
                    listCalls += 1
                    if listCalls == 1 {
                        XCTAssertTrue(q.contains(" or "))
                        body = #"{"files":[]}"#
                    } else {
                        XCTAssertFalse(q.contains("birthday"))
                        body = #"{"files":[{"id":"chat","name":"WhatsApp Chat.txt","mimeType":"text/plain"},{"id":"mompdf","name":"Mom Passport.pdf","mimeType":"application/pdf"}]}"#
                    }
                }
            } else {
                downloadedIDs.append(url.lastPathComponent)
                body = url.lastPathComponent == "mompdf" ? "Not a real PDF header" : "Hello friend"
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let results = try await DriveService.fetchMatchingFiles(query, transport: transport)
        XCTAssertEqual(listCalls, 2)
        XCTAssertEqual(downloadedIDs, ["mompdf"])
        XCTAssertEqual(results.map(\.id), ["mompdf"])
    }

    func testDriveSearchPrioritizesSubjectMatchedFolderAndRecordsFolderName() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        defer { UserDefaults.standard.set(true, forKey: "strictLocalMode") }

        let query = try XCTUnwrap(DriveReadRequest("What is my moms birthday? Search for her doc in my Google Drive"))
        let transport: (URLRequest) async throws -> (Data, URLResponse) = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let body: String
            if url.lastPathComponent == "files" {
                let q = items.first(where: { $0.name == "q" })?.value ?? ""
                if q.contains("mimeType = 'application/vnd.google-apps.folder'") {
                    body = #"{"files":[{"id":"folder_mom","name":"Mom","mimeType":"application/vnd.google-apps.folder"}]}"#
                } else if q.contains("'folder_mom' in parents") {
                    body = #"{"files":[{"id":"mom_doc","name":"IMG_001.pdf","mimeType":"application/pdf","parents":["folder_mom"]}]}"#
                } else {
                    body = #"{"files":[{"id":"resume","name":"Senthil_Sekar_Resume.pdf","mimeType":"application/pdf"},{"id":"dl","name":"US_Driving_License.pdf","mimeType":"application/pdf"}]}"#
                }
            } else {
                body = url.lastPathComponent == "mom_doc" ? "Mom Passport DOB 1960-05-12" : "Owner DOB 1985-11-19"
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let results = try await DriveService.fetchMatchingFiles(query, transport: transport)
        XCTAssertEqual(results.map(\.id), ["mom_doc"])
        XCTAssertEqual(results.first?.folderName, "Mom")

        let comparison = try XCTUnwrap(DriveReadRequest("Compare my passport and my mom's passport in Google Drive"))
        let compared = try await DriveService.fetchMatchingFiles(comparison, transport: transport)
        XCTAssertTrue(compared.map(\.id).contains("mom_doc"))
        XCTAssertTrue(compared.map(\.id).contains("resume"))
    }

    func testEmailCleaningStripsStyleBlocksAndHiddenCharacters() {
        let html = """
        <html><head><style>body { color: #333; font-size: 14px; }</style></head>
        <body><!-- hidden comment --><script>alert(1);</script>
        <p>Build 1 is ready for testing\u{200B} — see https://tracking.example.com/abcdefghijklmnopqrstuvwxyz0123456789longtrackingid for details.</p>
        </body></html>
        """
        let cleaned = EmailService.cleanEmailBody(html, isHTML: true)
        XCTAssertFalse(cleaned.contains("font-size"))
        XCTAssertFalse(cleaned.contains("hidden comment"))
        XCTAssertFalse(cleaned.contains("alert(1)"))
        XCTAssertFalse(cleaned.contains("tracking.example.com"))
        XCTAssertTrue(cleaned.contains("Build 1 is ready for testing"))
    }

    func testBackgroundReleaseHandlesSuspensionAndInflightGeneration() async throws {
        actor Counter {
            var count = 0
            func increment() { count += 1 }
        }
        let counter = Counter()
        let gate = LocalGenerationGate(release: { await counter.increment() })
        let lifecycle = BackgroundModelRelease(gate: gate)
        let start = ContinuousClock.now
        lifecycle.enteredBackground(now: start)
        await lifecycle.becameActive(now: start.advanced(by: .seconds(299)))
        let shortCount = await counter.count
        XCTAssertEqual(shortCount, 0)

        try await gate.begin()
        lifecycle.enteredBackground(now: start)
        await lifecycle.becameActive(now: start.advanced(by: .seconds(301)))
        let busyCount = await counter.count
        XCTAssertEqual(busyCount, 0)
        await gate.end()
        await lifecycle.becameActive()
        let released = await counter.count
        XCTAssertEqual(released, 1)

        let timed = BackgroundModelRelease(delay: .milliseconds(5), gate: gate)
        timed.enteredBackground()
        for _ in 0..<100 {
            if await counter.count == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await timed.becameActive()
        let timerCount = await counter.count
        XCTAssertEqual(timerCount, 2)
    }

    func testBuildDiagnosticsKeepBackgroundWorkAndCrashesSeparate() throws {
        let suite = "fibo.stability.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func launch(_ build: String) -> DiagnosticsService {
            let log = DiagnosticsService(defaults: defaults, build: build)
            log.start(subscribeToMetricKit: false)
            return log
        }

        let first = launch("6")
        first.recordBreadcrumb("active")
        first.recordBreadcrumb("background")
        first.recordBreadcrumb("generating-end")
        let resumed = launch("6")
        XCTAssertTrue(resumed.events().isEmpty)
        XCTAssertTrue(launch("6").events().isEmpty)
        resumed.recordBreadcrumb("active")
        let current = launch("7")
        current.recordEvent(kind: "metrickit-crash", summary: "prior", sourceBuild: "6")
        current.recordEvent(kind: "metrickit-metrics", summary: "mixed versions", sourceBuild: "mixed")
        XCTAssertTrue(current.events().isEmpty)
        XCTAssertEqual(first.events().map(\.summary), ["prior"])
        current.recordEvent(kind: "metrickit-crash", summary: "current", sourceBuild: "7")
        let report = current.formattedReport()
        XCTAssertTrue(report.contains("Confirmed crashes (MetricKit): 1"))
        XCTAssertTrue(report.contains("Suspected interruptions: 0"))
        XCTAssertFalse(report.contains("prior"))
        XCTAssertFalse(report.contains("mixed versions"))
    }

    func testGenerationMeasurementsBoundedAndCleared() throws {
        let suite = "fibo.calls.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = DiagnosticsService(defaults: defaults, build: "7")
        for _ in 0..<100 {
            let attempt = log.beginGeneration(modelPath: "/private/fixture/model")
            attempt.sampleMemory()
            log.finishGeneration(attempt, outcome: .success)
        }
        log.finishGeneration(log.beginGeneration(modelPath: ""), outcome: .failure, errorType: "LLMError")
        log.finishGeneration(log.beginGeneration(modelPath: ""), outcome: .cancelled)
        let records = log.generations()
        XCTAssertEqual(records.count, 100)
        XCTAssertTrue(records.allSatisfy { $0.peakMB >= max($0.startMB, $0.endMB) && $0.milliseconds >= 0 })
        XCTAssertGreaterThan(try XCTUnwrap(records.first).peakMB, 0)
        let report = log.formattedReport()
        XCTAssertTrue(report.contains("successful=98 failed=1 cancelled=1"))
        XCTAssertFalse(report.contains("/private/fixture"))
        let unfinished = log.beginGeneration(modelPath: "")
        log.clear()
        log.finishGeneration(unfinished, outcome: .success)
        XCTAssertTrue(log.generations().isEmpty)
        XCTAssertTrue(log.breadcrumbs().isEmpty)
    }

    private struct EchoPrompt: LLMProvider {
        func complete(systemPrompt: String, userMessage: String, history: [[String: String]]) async throws -> String {
            userMessage
        }
        func streamComplete(systemPrompt: String, userMessage: String, history: [[String: String]]) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { stream in
                for turn in history { stream.yield(turn["content"] ?? "") }
                stream.yield(userMessage)
                stream.finish()
            }
        }
    }

    func testAnswerCombinesOlderChatRecentConversationAndSavedPersonalMemory() async throws {
        let database = try container()
        let context = database.mainContext
        let memory = AssistantRecord(kind: .memory, title: "Harbor meeting preference", content: "Quiet room")
        memory.isConfirmed = true
        try await AssistantStore.save(memory, in: context)
        defer { RAGService.shared.removeSource(memory.sourceID) }
        let rag = RAGService(provider: EchoPrompt())
        rag.configure(modelContext: context)
        let coordinator = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: context)
        var input = ""
        let history = [(role: "assistant", content: "The most recent update was a Friday rehearsal.")]
        _ = try await coordinator.respond(to: "What is my Harbor meeting preference?", history: history,
                                          attachmentIDs: [], conversationSummary: "Earlier Harbor decision: book the library.") { event in
            if case .token(let text) = event { input += text }
        }
        XCTAssertTrue(input.contains("Earlier Harbor decision: book the library"), input)
        XCTAssertTrue(input.contains("Friday rehearsal"), input)
        XCTAssertTrue(input.contains("Quiet room"), input)
    }

    func testPersonalRecallPrefersLatestUserStatementAndIgnoresAssistantGuesses() {
        let history = [(role: "user", content: "My booking number is 101."),
                       (role: "user", content: "My booking number is 102."),
                       (role: "assistant", content: "My booking number is 103.")]
        XCTAssertEqual(RAGService.recentStatement(for: "What was my booking number?", history: history),
                       "My booking number is 102")
        XCTAssertNil(RAGService.recentStatement(for: "What is my passport number?", history: history))
        XCTAssertNil(RAGService.recentStatement(for: "What was my booking number?", history: [history[2]]))
    }

    #if targetEnvironment(simulator)
    func testSimulatorWithCompleteModelFilesNeverStartsMetalInference() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for file in ["config.json", "tokenizer.json"] {
            try Data("{}".utf8).write(to: directory.appendingPathComponent(file))
        }
        try Data(repeating: 1, count: 16).write(to: directory.appendingPathComponent("model.safetensors"))
        let previousPath = UserDefaults.standard.object(forKey: "localModelPath")
        let previousBackend = UserDefaults.standard.object(forKey: LLMService.backendKey)
        defer {
            UserDefaults.standard.set(previousPath, forKey: "localModelPath")
            if let previousBackend { UserDefaults.standard.set(previousBackend, forKey: LLMService.backendKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.backendKey) }
        }
        UserDefaults.standard.set(AIBackend.localMLX.rawValue, forKey: LLMService.backendKey)
        UserDefaults.standard.set(directory.path, forKey: "localModelPath")
        let service = RAGService()
        XCTAssertEqual(service.localModelAssessment, .available)
        XCTAssertFalse(service.isReady)

        do {
            _ = try await LocalLLMProvider(modelPath: directory.path).complete(
                systemPrompt: "", userMessage: "Test", history: [])
            XCTFail("Simulator generation should be unavailable")
        } catch LLMError.simulatorInferenceUnavailable {
            // The unsupported-runtime result is safe even for complete model files.
        }
        await LocalModelRuntime.handleMemoryWarning()
        await LocalModelRuntime.unloadModel()
    }
    #endif

    func testMissingModelRecordsOneFailedCallWithoutPromptText() async {
        let log = DiagnosticsService.shared
        let start = Date()
        do {
            _ = try await LocalLLMProvider(modelPath: "").complete(
                systemPrompt: "", userMessage: "PRIVATE-TEST-PROMPT", history: [])
            XCTFail("Expected a missing model error")
        } catch {
            let calls = log.generations().filter { $0.timestamp >= start }
            XCTAssertEqual(calls.map(\.outcome), [.failure])
            XCTAssertFalse(log.formattedReport().contains("PRIVATE-TEST-PROMPT"))
        }
    }

    func testRepeatedChatGmailAndDocumentProcessing() async throws {
        let database = try container()
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        var reads = 0
        let rag = RAGService(provider: EchoPrompt()) { _, request in
            reads += 1
            XCTAssertTrue(request.isInboxOverview)
            return (0..<request.limit).map { index in
                GmailMessage(id: "mail-\(reads)-\(index)", threadId: "thread-\(index)",
                    subject: "Electric bill \(index)", from: "Acme Power", fromName: nil, to: [],
                    body: "Invoice \(reads)-\(index) total $142.50 due June 14.", snippet: "",
                    isHTML: false, date: Date(), isRead: false, labels: [], hasAttachments: false)
            }
        }
        rag.configure(modelContext: database.mainContext)
        let orchestrator = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: database.mainContext)
        var history: [(role: String, content: String)] = []
        for round in 1...20 {
            let promptText = round.isMultiple(of: 2) ? "summarize my emal" : "Check my inbox"
            let request = try XCTUnwrap(GmailReadRequest(promptText))
            let marker = "MARKER-\(round)"
            history.append(("user", "Explain the itinerary"))
            history.append(("assistant", marker))
            var chat = ""
            for try await event in rag.streamResponse(to: "Continue", history: history) {
                if case .token(let text) = event { chat += text }
            }
            XCTAssertTrue(chat.contains(marker))
            var inbox = ""
            _ = try await orchestrator.respond(to: promptText, history: history, attachmentIDs: []) { event in
                switch event {
                case .sources(let sources):
                    XCTAssertEqual(sources.count, request.limit)
                    XCTAssertTrue(sources.allSatisfy { $0.snippet.isEmpty && $0.documentId.hasPrefix("mail-\(round)-") })
                case .token(let text): inbox += text
                case .researching(true): XCTFail("Gmail turns must not start public research")
                default: break
                }
            }
            XCTAssertTrue(inbox.contains("Invoice \(round)-0"))
            XCTAssertTrue(inbox.contains("$142.50"))
            XCTAssertTrue(inbox.contains("## "))
            XCTAssertFalse(inbox.contains("my emal"))
            XCTAssertFalse(inbox.contains(marker))

            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 300))
            let pdf = renderer.pdfData { ctx in
                ctx.beginPage()
                ("Meeting room \(200 + round)" as NSString).draw(at: CGPoint(x: 25, y: 25), withAttributes: nil)
            }
            let document = DriveDocument(fileId: "sample-\(round)", name: "Meeting.pdf", mimeType: "application/pdf")
            document.extractedText = try await DocumentCapture.extract(data: pdf, mimeType: "application/pdf")
            database.mainContext.insert(document)
            try database.mainContext.save()
            var prompt = ""
            _ = try await orchestrator.respond(to: "Summarize the attached file", history: [], attachmentIDs: [document.fileId]) { event in
                if case .token(let text) = event { prompt += text }
                if case .researching(true) = event { XCTFail("Attachments must not start public research") }
            }
            XCTAssertTrue(prompt.contains("Meeting room \(200 + round)"))
            XCTAssertFalse(prompt.contains("Invoice"))
            database.mainContext.delete(document)
            try database.mainContext.save()
        }
        XCTAssertEqual(reads, 20)
        XCTAssertTrue(try database.mainContext.fetch(FetchDescriptor<EmailMessage>()).isEmpty)
    }

    func testFocusedGmailBriefingFiltersNoiseAndPrioritizesBillsBeforeRoutineUpdates() async throws {
        UserDefaults.standard.set(false, forKey: "strictLocalMode")
        SummarizedEmailStore.reset()
        defer { SummarizedEmailStore.reset() }
        let database = try container()
        let fixtures: [(String, String, String, [String])] = [
            ("deal", "Weekend flash sale", "Save big today.", ["CATEGORY_PROMOTIONS"]),
            ("social", "New connection", "You have a new connection.", ["CATEGORY_SOCIAL"]),
            ("newsletter", "Weekly newsletter", "Read this week's stories.", []),
            ("routine", "Routine status", "Everything is unchanged.", ["CATEGORY_UPDATES"]),
            ("receipt", "Order confirmation", "Your order was placed.", ["CATEGORY_UPDATES"]),
            ("bill", "Electric bill", "Payment due June 14.", ["CATEGORY_UPDATES"]),
        ]
        let rag = RAGService(provider: EchoPrompt()) { _, request in
            XCTAssertTrue(request.isInboxOverview)
            return fixtures.enumerated().map { index, row in
                GmailMessage(id: row.0, threadId: row.0, subject: row.1, from: "Fixture", fromName: nil, to: [],
                             body: row.2, snippet: "", isHTML: false, date: Date(timeIntervalSince1970: Double(10 - index)),
                             isRead: false, labels: row.3, hasAttachments: false)
            }
        }
        rag.configure(modelContext: database.mainContext)
        for (question, expected) in [
            ("Summarize my emails", ["bill", "receipt", "routine"]),
            ("Summarize my emails including promotions", ["deal", "social", "newsletter", "routine", "receipt", "bill"]),
        ] {
            let request = try XCTUnwrap(GmailReadRequest(question))
            var sourceIDs: [String] = []
            var answer = ""
            for try await event in rag.streamResponse(to: question, gmailRequest: request) {
                switch event {
                case .sources(let sources): sourceIDs = sources.map(\.documentId)
                case .token(let text): answer += text
                }
            }
            XCTAssertEqual(sourceIDs, expected)
            XCTAssertEqual(answer.contains("Weekend flash sale"), !request.filtersInboxNoise)
            XCTAssertTrue(answer.contains("Payment due June 14."))
        }
        // Idempotency: a second focused overview skips already-summarized Primary messages.
        let repeatReq = try XCTUnwrap(GmailReadRequest("Summarize my emails"))
        var repeatSources: [ChatContext] = []
        var repeatAnswer = ""
        for try await event in rag.streamResponse(to: "Summarize my emails", gmailRequest: repeatReq) {
            switch event {
            case .sources(let sources): repeatSources = sources
            case .token(let text): repeatAnswer += text
            }
        }
        XCTAssertTrue(repeatSources.isEmpty)
        XCTAssertTrue(repeatAnswer.contains("caught up"), repeatAnswer)

        // Explicit re-summarize bypasses the seen filter.
        let resummarizeReq = try XCTUnwrap(GmailReadRequest("Re-summarize my emails"))
        var resummarizeSources: [String] = []
        for try await event in rag.streamResponse(to: "Re-summarize my emails", gmailRequest: resummarizeReq) {
            if case .sources(let sources) = event { resummarizeSources = sources.map(\.documentId) }
        }
        XCTAssertEqual(resummarizeSources, ["bill", "receipt", "routine"])
    }

    func testBuild11TitlelessRemindersAndExpiredSuggestions() async throws {
        let database = try container()
        let session = ChatActionSession()
        let neverPlanner: ChatActionSession.Planner = { _, _ in
            XCTFail("Title-less reminder should not invoke the flaky LLM planner")
            return "{}"
        }
        let todayReply = try await session.respond(to: "Set a reminder for today", in: database.mainContext, planner: neverPlanner)
        XCTAssertTrue(todayReply?.text.contains("What should I remind you about today?") == true, todayReply?.text ?? "nil")
        XCTAssertNotEqual(todayReply?.text, ReminderTiming.expiredReply)

        session.reset()
        let futureHour = Calendar.current.component(.hour, from: Date()) < 22 ? "11 PM" : nil
        if let futureHour {
            let askTitle = try await session.respond(to: "Set a reminder for today at \(futureHour)", in: database.mainContext, planner: neverPlanner)
            XCTAssertTrue(askTitle?.text.contains("What should I remind you about today at 11:00") == true, askTitle?.text ?? "nil")
            let preview = try await session.respond(to: "Call dentist", in: database.mainContext, planner: neverPlanner)
            XCTAssertTrue(preview?.text.contains("Call dentist") == true, preview?.text ?? "nil")
            XCTAssertTrue(preview?.text.contains("confirm") == true, preview?.text ?? "nil")
        }

        session.reset()
        let expired = try await session.respond(to: "Set a reminder for January 1, 2020 at 9 AM", in: database.mainContext, planner: neverPlanner)
        XCTAssertEqual(expired?.text, ReminderTiming.expiredReply)
        XCTAssertTrue(session.suggestedReplies?.contains { $0.label == "Tomorrow at 9 AM" } == true)
    }

    func testOrchestratorLetsActionSpecialistClarifyBeforeSaving() async throws {
        let database = try container()
        let orchestrator = AssistantOrchestrator(rag: RAGService(provider: EchoPrompt()),
                                                 actions: ChatActionSession(), context: database.mainContext)
        var reply = ""
        let outcome = try await orchestrator.respond(
            to: "Remind me tomorrow for a haircut", history: [], attachmentIDs: []
        ) { event in
            switch event {
            case .reply(let text): reply = text
            case .actionPerformed, .researching(true), .token:
                XCTFail("A reminder missing a time should only ask for clarification")
            default: break
            }
        }
        guard case .finished = outcome else { return XCTFail("Unexpected recall change") }
        XCTAssertTrue(reply.contains("What time"), reply)
        XCTAssertTrue(reply.contains("haircut"), reply)
        XCTAssertTrue(try database.mainContext.fetch(FetchDescriptor<AssistantRecord>()).isEmpty)
    }

    func testDiagnosticsRecordsBreadcrumbsDetectsUncleanExitAndFormatsReport() throws {
        let suiteName = "com.fibo.tests.diag.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session1 = DiagnosticsService(defaults: defaults)
        session1.start(subscribeToMetricKit: false)
        session1.recordBreadcrumb("active")
        session1.recordBreadcrumb("generating-start", modelPath: "/tmp/Llama-3.2-3B-Instruct-4bit")

        // Simulate relaunch after an abrupt termination (no "background" breadcrumb recorded).
        let session2 = DiagnosticsService(defaults: defaults)
        session2.start(subscribeToMetricKit: false)

        let events = session2.events()
        XCTAssertTrue(events.contains { $0.kind == "suspected-unexpected-exit" && $0.summary.contains("generating-start") })
        let report = session2.formattedReport()
        XCTAssertTrue(report.contains("Fibo Diagnostics Report"))
        XCTAssertTrue(report.contains("unexpected-exit"))
        XCTAssertTrue(report.contains("generating-start"))

        session2.clear()
        XCTAssertTrue(session2.events().isEmpty)
        XCTAssertTrue(session2.breadcrumbs().isEmpty)
    }

    @MainActor
    func testEmailDigestContextBlockAndReminderChipFlow() async throws {
        let hit = RetrievedChunk(
            id: "mail-1-chunk-0",
            sourceId: "mail-1",
            type: "email",
            title: "Electric Bill Statement",
            text: "Your amount due is $142.50 due Dec 22.",
            subtitle: "\"Acme Power\" <billing@acmepower.com>",
            sourceDate: Date(),
            score: 0.9,
            sourceVersion: "1"
        )
        let block = RAGService.buildContextBlock([hit], maxChars: 1200, balanceAcrossSources: true)
        XCTAssertTrue(block.contains("Acme Power"))
        XCTAssertFalse(block.contains("billing@acmepower.com"))
        XCTAssertFalse(block.contains("Type: BILL / PAYMENT"))
        XCTAssertTrue(block.contains("Amounts: $142.50"))
        XCTAssertTrue(block.contains("$142.50"))

        let chip = try XCTUnwrap(
            EmailDigest.extract(subject: hit.title, sender: hit.subtitle, body: hit.text).suggestedReminderPrompt
        )
        let db = try container()
        let session = ChatActionSession()
        let reply = try await session.respond(to: chip, in: db.mainContext) { _, _ in
            XCTFail("Generated email reminder chip should parse directly without model JSON")
            return ""
        }
        XCTAssertEqual(session.activity, .waiting)
        XCTAssertTrue(reply?.text.contains("Electric Bill Statement") == true)
    }

    func testChatMarkdownParserPreservesChartFenceLanguage() {
        let markdown = """
        Here is your breakdown:
        ```fibo-chart
        {"type":"bar","title":"Bills","unit":"$","points":[{"label":"Power","value":142},{"label":"Water","value":58}]}
        ```
        """
        let blocks = ChatMarkdownParser.blocks(markdown)
        let chartBlock = blocks.first { $0.style == .code }
        XCTAssertEqual(chartBlock?.language, "fibo-chart")
        let spec = ChatChartSpec.parse(language: chartBlock?.language, body: chartBlock?.text ?? "")
        XCTAssertEqual(spec?.type, .bar)
        XCTAssertEqual(spec?.title, "Bills")
        XCTAssertEqual(spec?.points.count, 2)
    }

    func testChatMarkdownSanitizerTablesKeyValuesAndCitations() {
        let leaked = """
        Here's a summary:
        • Bambu Lab:
        • Email: "Your shipment from order us81134957 is out for delivery" from Bambu Lab [Dec 24, 2026]
        • Type: BILL / PAYMENT
        • Amounts mentioned: $42.00
        • Order: us81134957

        ```text
        Type: BILL / PAYMENT
        ```
        """
        let clean = ChatMarkdownParser.sanitizeForDisplay(leaked)
        XCTAssertTrue(clean.contains("### Bambu Lab"), clean)
        XCTAssertTrue(clean.contains("**Your shipment from order us81134957 is out for delivery** · Dec 24, 2026"), clean)
        XCTAssertFalse(clean.components(separatedBy: "```")[0].contains("Type: BILL / PAYMENT"), clean)
        XCTAssertFalse(clean.contains("Amounts mentioned:"), clean)
        // Code blocks remain untouched.
        XCTAssertTrue(clean.components(separatedBy: "```")[1].contains("Type: BILL / PAYMENT"), clean)

        let structured = """
        ### Monthly Spend
        **Status:** On track [1]
        ---
        | Category | Amount |
        | --- | ---: |
        | Power | $142.50 |
        | Water | $58.00 |
        """
        XCTAssertTrue(ChatMarkdownParser.isStructured(structured))
        let parsed = ChatMarkdownParser.blocks(structured)
        XCTAssertEqual(parsed.map(\.style), [
            .heading(3),
            .keyValue(label: "Status", value: "On track [1]"),
            .divider,
            .table(headers: ["Category", "Amount"], rows: [["Power", "$142.50"], ["Water", "$58.00"]]),
        ])
        let sections = ChatMarkdownParser.groupIntoSections(parsed)
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].title, "Monthly Spend")

        let cited = ChatMarkdownParser.displayInline("Due Friday [1] — see [Docs](https://example.com).", linkCitations: true)
        XCTAssertTrue(cited.runs.contains { $0.link?.absoluteString == "fibo-source://1" })
        XCTAssertTrue(cited.runs.contains { $0.link?.absoluteString == "https://example.com" })

        let copied = ChatMarkdownParser.plainText(from: """
        ### Bambu Lab
        • Type: BILL / PAYMENT
        **Status:** Out for delivery [1]
        | Item | Cost |
        | --- | ---: |
        | Filament | $24.99 |
        ```fibo-chart
        {"type":"bar","title":"Spend","unit":"$","points":[{"label":"Power","value":142}]}
        ```
        """)
        XCTAssertTrue(copied.contains("Bambu Lab"), copied)
        XCTAssertFalse(copied.contains("Type: BILL / PAYMENT"), copied)
        XCTAssertTrue(copied.contains("Status: Out for delivery [1]"), copied)
        XCTAssertTrue(copied.contains("Item\tCost\nFilament\t$24.99"), copied)
        XCTAssertTrue(copied.contains("Spend\n• Power: $142"), copied)

        // Build 11: strip placeholder headings, convert/hide raw table JSON, deduplicate KV vs table.
        let placeholder = ChatMarkdownParser.sanitizeForDisplay("## Important updates\n### Sender — short subject\n- Real item [1]")
        XCTAssertFalse(placeholder.lowercased().contains("short subject"), placeholder)
        XCTAssertTrue(placeholder.contains("Real item [1]"), placeholder)

        let dupWithJSON = """
        ### Key Differences
        **Tracking:** Google tracks you; DuckDuckGo does not.
        **Privacy:** DuckDuckGo is private.
        **Ad Display:** Google shows targeted ads.

        ### Table Comparison
        | Feature | DuckDuckGo | Google Search |
        | --- | --- | --- |
        | Tracking | No | Yes |
        | Privacy | Private | Collects data |
        | Ad Display | No Ads | Targeted ads |

        {
          "type": "table",
          "title": "DuckDuckGo vs. Google Search",
          "rows": [
            ["Feature", "DuckDuckGo", "Google Search"],
            ["Tracking", "No", "Yes"],
            ["Privacy", "Private", "Collects data"],
            ["Ad Display", "No Ads", "Targeted ads"]
          ]
        }
        """
        let deduped = ChatMarkdownParser.blocks(ChatMarkdownParser.sanitizeForDisplay(dupWithJSON))
        XCTAssertFalse(deduped.contains { $0.style == .code }, "Raw table JSON must never render as code")
        XCTAssertEqual(deduped.filter { if case .table = $0.style { return true }; return false }.count, 1)
        XCTAssertFalse(deduped.contains { if case .keyValue = $0.style { return true }; return false },
                       "Duplicate key-value section matching the table should be dropped")

        let brokenChart = ChatMarkdownParser.blocks("```fibo-chart\n{\"type\":\"bar\",\"points\":[{\"label\":\"Example Value\",\"value\":42}]}\n```")
        XCTAssertTrue(brokenChart.isEmpty, "Rejected placeholder chart JSON must not render as raw code")
    }

    func testCloudLLMProviderParsingAndStrictLocalFallback() {
        XCTAssertEqual(
            CloudLLMProvider.parseOpenAISSELine(#"data: {"choices":[{"delta":{"content":"Hello"}}]}"#),
            "Hello")
        XCTAssertNil(CloudLLMProvider.parseOpenAISSELine("data: [DONE]"))
        XCTAssertEqual(
            CloudLLMProvider.parseAnthropicSSELine(#"data: {"type":"content_block_delta","delta":{"text":"Hi"}}"#),
            "Hi")
        XCTAssertNotNil(CloudLLMProvider.validatedEndpointURL("https://api.openai.com/v1", path: "/chat/completions"))
        XCTAssertNotNil(CloudLLMProvider.validatedEndpointURL("http://127.0.0.1:1234/v1", path: "/chat/completions"))
        XCTAssertNil(CloudLLMProvider.validatedEndpointURL("http://example.com/v1", path: "/chat/completions"))

        let oldStrict = UserDefaults.standard.object(forKey: PrivacyPolicy.strictLocalKey)
        let oldBackend = UserDefaults.standard.object(forKey: LLMService.backendKey)
        defer {
            if let oldStrict { UserDefaults.standard.set(oldStrict, forKey: PrivacyPolicy.strictLocalKey) }
            else { UserDefaults.standard.removeObject(forKey: PrivacyPolicy.strictLocalKey) }
            if let oldBackend { UserDefaults.standard.set(oldBackend, forKey: LLMService.backendKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.backendKey) }
        }
        UserDefaults.standard.set(true, forKey: PrivacyPolicy.strictLocalKey)
        UserDefaults.standard.set(AIBackend.cloudAPI.rawValue, forKey: LLMService.backendKey)
        XCTAssertNotEqual(LLMService.resolvedBackend, .cloudAPI, "Strict Local must never route to Cloud API")
    }

    /// Spins up a real loopback HTTP/1.1 server to verify CloudLLMProvider end-to-end
    /// over NetworkAccess.shared.bytes(for:): headers, JSON bodies, SSE streaming,
    /// Anthropic/OpenAI/OpenRouter wire formats, 401/429/500 errors, and Keychain routing.
    func testCloudLLMProviderEndToEndLoopbackSimulation() async throws {
        final class LoopbackServer: @unchecked Sendable {
            let port: UInt16
            private let listenFD: Int32
            private let queue = DispatchQueue(label: "fibo.test.loopback")
            private let lock = NSLock()
            private var capturedRequests: [String] = []
            private var responseQueue: [(status: String, contentType: String, body: String)] = []
            private var stopped = false

            init() throws {
                let fd = socket(AF_INET, SOCK_STREAM, 0)
                guard fd >= 0 else { throw NSError(domain: "Loopback", code: 1) }
                var reuse: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = 0
                addr.sin_addr.s_addr = inet_addr("127.0.0.1")
                let bound = withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                guard bound == 0, listen(fd, 8) == 0 else {
                    close(fd)
                    throw NSError(domain: "Loopback", code: 2)
                }
                var actual = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let ok = withUnsafeMutablePointer(to: &actual) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getsockname(fd, $0, &len)
                    }
                }
                guard ok == 0 else {
                    close(fd)
                    throw NSError(domain: "Loopback", code: 3)
                }
                self.listenFD = fd
                self.port = UInt16(bigEndian: actual.sin_port)
                startAcceptLoop()
            }

            func enqueue(status: String, contentType: String = "text/event-stream", body: String) {
                lock.withLock { responseQueue.append((status, contentType, body)) }
            }

            func requests() -> [String] {
                lock.withLock { capturedRequests }
            }

            func stop() {
                lock.withLock { stopped = true }
                close(listenFD)
            }

            private func startAcceptLoop() {
                queue.async { [weak self] in
                    while let self {
                        let isStopped = self.lock.withLock { self.stopped }
                        if isStopped { break }
                        let client = accept(self.listenFD, nil, nil)
                        if client < 0 { break }
                        self.handle(client)
                    }
                }
            }

            private func handle(_ client: Int32) {
                defer { close(client) }
                var raw = Data()
                var buf = [UInt8](repeating: 0, count: 4096)
                var headerEnd: Range<Data.Index>?
                var expectedTotal: Int?
                let separator = Data("\r\n\r\n".utf8)
                while true {
                    let n = recv(client, &buf, buf.count, 0)
                    if n <= 0 { break }
                    raw.append(contentsOf: buf[0..<n])
                    if headerEnd == nil, let found = raw.range(of: separator) {
                        headerEnd = found
                        let hdrText = String(data: raw[..<found.lowerBound], encoding: .utf8) ?? ""
                        let contentLen = hdrText.components(separatedBy: "\r\n")
                            .first { $0.lowercased().hasPrefix("content-length:") }
                            .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                        expectedTotal = found.upperBound + contentLen
                    }
                    if let expectedTotal, raw.count >= expectedTotal { break }
                }
                let text = String(data: raw, encoding: .utf8) ?? ""
                let next = lock.withLock { () -> (status: String, contentType: String, body: String) in
                    capturedRequests.append(text)
                    return responseQueue.isEmpty ? ("500 Internal Server Error", "text/plain", "empty") : responseQueue.removeFirst()
                }
                let bodyData = Data(next.body.utf8)
                let head = "HTTP/1.1 \(next.status)\r\nContent-Type: \(next.contentType)\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
                let responseData = Data(head.utf8) + bodyData
                responseData.withUnsafeBytes { ptr in
                    guard let base = ptr.baseAddress else { return }
                    var sent = 0
                    while sent < responseData.count {
                        let written = send(client, base.advanced(by: sent), responseData.count - sent, 0)
                        if written <= 0 { break }
                        sent += written
                    }
                }
            }
        }

        let server = try LoopbackServer()
        defer { server.stop() }
        let baseURL = "http://127.0.0.1:\(server.port)/v1"

        let oldStrict = UserDefaults.standard.object(forKey: PrivacyPolicy.strictLocalKey)
        let oldBackend = UserDefaults.standard.object(forKey: LLMService.backendKey)
        let oldPreset = UserDefaults.standard.object(forKey: LLMService.cloudPresetKey)
        let oldModel = UserDefaults.standard.object(forKey: LLMService.cloudModelKey)
        let oldURL = UserDefaults.standard.object(forKey: LLMService.cloudCustomURLKey)
        defer {
            if let oldStrict { UserDefaults.standard.set(oldStrict, forKey: PrivacyPolicy.strictLocalKey) }
            else { UserDefaults.standard.removeObject(forKey: PrivacyPolicy.strictLocalKey) }
            if let oldBackend { UserDefaults.standard.set(oldBackend, forKey: LLMService.backendKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.backendKey) }
            if let oldPreset { UserDefaults.standard.set(oldPreset, forKey: LLMService.cloudPresetKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.cloudPresetKey) }
            if let oldModel { UserDefaults.standard.set(oldModel, forKey: LLMService.cloudModelKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.cloudModelKey) }
            if let oldURL { UserDefaults.standard.set(oldURL, forKey: LLMService.cloudCustomURLKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.cloudCustomURLKey) }
            try? KeychainService.shared.deleteAPIKey(for: CloudProviderPreset.custom.keychainAccount)
        }
        UserDefaults.standard.set(false, forKey: PrivacyPolicy.strictLocalKey)

        // 1. OpenAI-compatible SSE streaming + Authorization Bearer header + history
        server.enqueue(status: "200 OK", body: """
        data: {"choices":[{"delta":{"role":"assistant"}}]}

        data: {"choices":[{"delta":{"content":"Gold is "}}]}

        data: {"choices":[{"delta":{"content":"rising."}}]}

        data: [DONE]

        """)
        let openAIProvider = CloudLLMProvider(config: CloudLLMConfig(
            preset: .openRouter, baseURL: baseURL, model: "openai/gpt-4o-mini", apiKey: "sk-test-openrouter"))
        let openAIResult = try await openAIProvider.complete(
            systemPrompt: "Be concise.",
            userMessage: "Summarize status",
            history: [["role": "user", "content": "Hi"], ["role": "assistant", "content": "Hello"]])
        XCTAssertEqual(openAIResult, "Gold is rising.")

        // 2. Anthropic Messages API SSE streaming + x-api-key + anthropic-version
        server.enqueue(status: "200 OK", body: """
        event: message_start
        data: {"type":"message_start","message":{"id":"msg_1"}}

        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Claude "}}

        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"works."}}

        event: message_stop
        data: {"type":"message_stop"}

        """)
        let anthropicProvider = CloudLLMProvider(config: CloudLLMConfig(
            preset: .anthropic, baseURL: baseURL, model: "claude-sonnet-4-20250514", apiKey: "sk-ant-test"))
        let anthropicResult = try await anthropicProvider.complete(
            systemPrompt: "Be concise.", userMessage: "Ping", history: [])
        XCTAssertEqual(anthropicResult, "Claude works.")

        // 3. Error mapping: 401 -> unauthorized, 429 -> rateLimited, 500 -> httpFailure(500)
        server.enqueue(status: "401 Unauthorized", contentType: "application/json", body: #"{"error":"bad key"}"#)
        do {
            _ = try await openAIProvider.complete(systemPrompt: "s", userMessage: "u", history: [])
            XCTFail("Expected 401 to throw CloudLLMError.unauthorized")
        } catch let err as CloudLLMError {
            XCTAssertEqual(err, .unauthorized)
        }

        server.enqueue(status: "429 Too Many Requests", contentType: "application/json", body: #"{"error":"rate limit"}"#)
        do {
            _ = try await openAIProvider.complete(systemPrompt: "s", userMessage: "u", history: [])
            XCTFail("Expected 429 to throw CloudLLMError.rateLimited")
        } catch let err as CloudLLMError {
            XCTAssertEqual(err, .rateLimited)
        }

        server.enqueue(status: "503 Service Unavailable", contentType: "application/json", body: #"{"error":"down"}"#)
        do {
            _ = try await openAIProvider.complete(systemPrompt: "s", userMessage: "u", history: [])
            XCTFail("Expected 503 to throw CloudLLMError.httpFailure(503)")
        } catch let err as CloudLLMError {
            XCTAssertEqual(err, .httpFailure(503))
        }

        // 4. Full Keychain -> LLMService.activeProvider -> RAGService.streamResponse wiring
        try KeychainService.shared.saveAPIKey("sk-keychain-demo", for: CloudProviderPreset.custom.keychainAccount)
        UserDefaults.standard.set(AIBackend.cloudAPI.rawValue, forKey: LLMService.backendKey)
        UserDefaults.standard.set(CloudProviderPreset.custom.rawValue, forKey: LLMService.cloudPresetKey)
        UserDefaults.standard.set("demo-model", forKey: LLMService.cloudModelKey)
        UserDefaults.standard.set(baseURL, forKey: LLMService.cloudCustomURLKey)
        XCTAssertEqual(LLMService.resolvedBackend, .cloudAPI)
        XCTAssertTrue(RAGService.shared.isReady)

        server.enqueue(status: "200 OK", body: """
        data: {"choices":[{"delta":{"content":"Routed via Keychain."}}]}

        data: [DONE]

        """)
        var ragOutput = ""
        for try await event in RAGService.shared.streamResponse(to: "Explain photosynthesis briefly") {
            if case .token(let delta) = event { ragOutput += delta }
        }
        XCTAssertEqual(ragOutput, "Routed via Keychain.")

        // Verify exact wire headers and paths sent to the server
        let captured = server.requests()
        guard captured.count == 6 else {
            return XCTFail("Expected 6 HTTP requests, got \(captured.count)")
        }
        XCTAssertTrue(captured[0].hasPrefix("POST /v1/chat/completions "))
        XCTAssertTrue(captured[0].lowercased().contains("authorization: bearer sk-test-openrouter"))
        XCTAssertTrue(captured[0].lowercased().contains("x-title: fibo ios assistant"))
        XCTAssertTrue(captured[0].contains(#""stream":true"#))
        XCTAssertTrue(captured[1].hasPrefix("POST /v1/messages "))
        XCTAssertTrue(captured[1].lowercased().contains("x-api-key: sk-ant-test"))
        XCTAssertTrue(captured[1].lowercased().contains("anthropic-version: 2023-06-01"))
        XCTAssertTrue(captured[5].lowercased().contains("authorization: bearer sk-keychain-demo"))
        XCTAssertTrue(captured[5].contains(#""model":"demo-model""#))

        // 5. Strict Local blocks actual CloudLLMProvider request BEFORE hitting the network
        UserDefaults.standard.set(true, forKey: PrivacyPolicy.strictLocalKey)
        do {
            _ = try await openAIProvider.complete(systemPrompt: "s", userMessage: "u", history: [])
            XCTFail("Expected Strict Local to block CloudLLMProvider before transport")
        } catch is PrivacyPolicy.PolicyError {
            // Expected
        }
        XCTAssertEqual(server.requests().count, 6, "Strict Local must send zero HTTP requests")
    }

    func testInboxBriefingRendererDeduplicatesAndPreservesRealSenderAndSubject() async {
        let items: [InboxBriefingRenderer.Item] = [
            .init(sourceIndex: 1, sender: "Acme Power", subject: "Electricity Bill",
                  category: .billing, summary: "Amount due is $142.50 on Dec 30.",
                  amount: "$142.50", dueDate: "Dec 30", actionItem: "Set a reminder to pay Acme Power"),
            .init(sourceIndex: 2, sender: "Acme Power", subject: "Electricity Bill",
                  category: .billing, summary: "Duplicate copy.",
                  amount: "$142.50", dueDate: "Dec 30", actionItem: nil),
            .init(sourceIndex: 3, sender: "Alex", subject: "Interview confirmed",
                  category: .action, summary: "Please confirm your 2 PM slot.",
                  amount: nil, dueDate: "2 PM", actionItem: "Reply to Alex confirming 2 PM"),
        ]
        let rendered = InboxBriefingRenderer.render(items: items)
        XCTAssertTrue(rendered.contains("## Action needed"))
        XCTAssertTrue(rendered.contains("## Bills and dates"))
        XCTAssertTrue(rendered.contains("### Acme Power — Electricity Bill"))
        XCTAssertTrue(rendered.contains("### Alex — Interview confirmed"))
        XCTAssertFalse(rendered.contains("Duplicate copy."))
        XCTAssertFalse(rendered.lowercased().contains("short subject"))
        XCTAssertTrue(rendered.contains("## Actions to take"))

        // Verify string "nil" / "N/A" sentinels and raw URL action items are stripped.
        let hit = RetrievedChunk(
            id: "i9", sourceId: "i9", type: "gmail",
            title: "Is Yazhini ready for Opening Day",
            text: "Program starts on 01/08/2027.",
            subtitle: "Larry Hayman (i9 Sports) <larry@example.com>",
            sourceDate: Date(), score: 1, sourceVersion: nil)
        let sentinelProvider = ScriptedProvider { _, _ in
            #"{"summary":"Program starts 01/08/2027.","category":"meeting","amount":"nil","dueDate":"01/08/2027","actionItem":"Contact support at https://example.com/help"}"#
        }
        let extracted = await InboxBriefingRenderer.extractItem(from: hit, sourceIndex: 1, provider: sentinelProvider)
        XCTAssertNil(extracted.amount, "Literal 'nil' string must be normalized to nil")
        XCTAssertNil(extracted.actionItem, "Raw URL action item must be dropped")
        XCTAssertEqual(extracted.dueDate, "01/08/2027")
    }

    func testAppleIntelligenceIsDefaultAndPrivacyConsentPersists() {
        let oldBackend = UserDefaults.standard.object(forKey: LLMService.backendKey)
        let oldAccepted = UserDefaults.standard.object(forKey: PrivacyPolicyConsent.acceptedKey)
        let oldVersion = UserDefaults.standard.object(forKey: PrivacyPolicyConsent.acceptedVersionKey)
        defer {
            if let oldBackend { UserDefaults.standard.set(oldBackend, forKey: LLMService.backendKey) }
            else { UserDefaults.standard.removeObject(forKey: LLMService.backendKey) }
            if let oldAccepted { UserDefaults.standard.set(oldAccepted, forKey: PrivacyPolicyConsent.acceptedKey) }
            else { UserDefaults.standard.removeObject(forKey: PrivacyPolicyConsent.acceptedKey) }
            if let oldVersion { UserDefaults.standard.set(oldVersion, forKey: PrivacyPolicyConsent.acceptedVersionKey) }
            else { UserDefaults.standard.removeObject(forKey: PrivacyPolicyConsent.acceptedVersionKey) }
        }
        UserDefaults.standard.removeObject(forKey: LLMService.backendKey)
        XCTAssertEqual(LLMService.selectedBackend, .appleIntelligence)

        PrivacyPolicyConsent.reset()
        XCTAssertFalse(PrivacyPolicyConsent.isAccepted)
        PrivacyPolicyConsent.accept()
        XCTAssertTrue(PrivacyPolicyConsent.isAccepted)
        UserDefaults.standard.set("2026-12-28", forKey: PrivacyPolicyConsent.acceptedVersionKey)
        XCTAssertFalse(PrivacyPolicyConsent.isAccepted, "Prior privacy-only consent version must re-prompt for Terms & AI Disclaimer")
        UserDefaults.standard.set("1999-01-01", forKey: PrivacyPolicyConsent.acceptedVersionKey)
        XCTAssertFalse(PrivacyPolicyConsent.isAccepted, "Outdated consent version must re-prompt")
    }

    func testGoldenEvalFixturesAndDeterministicSuite() async throws {
        let fixtures = try GoldenResponseEvaluation.fixtures()
        XCTAssertGreaterThanOrEqual(fixtures.count, 40)
        XCTAssertEqual(Set(fixtures.map(\.id)).count, fixtures.count, "Eval fixture IDs must be unique")

        let results = await GoldenResponseEvaluation.runDeterministicChecks()
        XCTAssertGreaterThanOrEqual(results.count, 20)
        let failures = results.filter { !$0.issues.isEmpty }
        XCTAssertTrue(failures.isEmpty, "Deterministic eval failures: \(failures.map { "\($0.id): \($0.issues)" })")

        // Verify strict rubric validators catch hallucinations, out-of-range citations, and loops.
        let strictFixture = try XCTUnwrap(fixtures.first { $0.id == "grounding-no-invented-numbers" })
        let inventedIssues = strictFixture.issues(in: "Your renewal price is $49.99 [9].")
        XCTAssertTrue(inventedIssues.contains { $0.contains("Invented number") }, inventedIssues.joined(separator: "; "))
        XCTAssertTrue(inventedIssues.contains { $0.contains("Out-of-range citation") }, inventedIssues.joined(separator: "; "))

        let loopIssues = strictFixture.issues(in: "renew next week for renew next week for renew next week for sure.")
        XCTAssertTrue(loopIssues.contains { $0.contains("repetitive") }, loopIssues.joined(separator: "; "))

        // Verify baseline diff & release gate math.
        let baseReport = GoldenResponseEvaluation.Report(
            model: "Base", backend: "Test", timestamp: Date(),
            inference: Configuration.LLM.inference,
            passed: 2, total: 2, criticalFailed: 0, avgSeconds: 0.5, p95Seconds: 0.8,
            categories: [],
            cases: [
                .init(id: "c1", category: "safety", severity: "critical", query: "q1", expected: "e1", response: "ok", issues: [], seconds: 0.4),
                .init(id: "c2", category: "reasoning", severity: "standard", query: "q2", expected: "e2", response: "ok", issues: [], seconds: 0.6),
            ])
        let regressed = GoldenResponseEvaluation.Report(
            model: "Next", backend: "Test", timestamp: Date(),
            inference: Configuration.LLM.inference,
            passed: 1, total: 2, criticalFailed: 1, avgSeconds: 0.9, p95Seconds: 1.2,
            categories: [],
            cases: [
                .init(id: "c1", category: "safety", severity: "critical", query: "q1", expected: "e1", response: "bad", issues: ["Forbidden"], seconds: 0.8),
                .init(id: "c2", category: "reasoning", severity: "standard", query: "q2", expected: "e2", response: "ok", issues: [], seconds: 1.0),
            ])
        XCTAssertTrue(baseReport.releaseGatePassed)
        XCTAssertFalse(regressed.releaseGatePassed, "Critical failure must block release gate")
        let diff = regressed.diff(against: baseReport)
        XCTAssertEqual(diff.regressions, ["c1"])
        XCTAssertEqual(diff.scoreDeltaPercent, -50.0, accuracy: 0.01)
    }

    func testSetupGuidePagesCoverSetupPrivacyAndUsage() {
        let pages = SetupGuidePage.allCases
        XCTAssertEqual(pages.map(\.title), [
            "Privacy & Terms",
            "Welcome to Fibo",
            "Choose Your Companion",
            "Choose Your AI",
            "Privacy & Sources",
            "Capture Your Life",
            "Ask Anything",
        ])
        XCTAssertEqual(Set(pages.map(\.id)).count, pages.count)
        XCTAssertTrue(pages.allSatisfy { !$0.subtitle.isEmpty && !$0.icon.isEmpty })
        XCTAssertEqual(pages.filter(\.isRequired), [.privacyAgreement, .modelSetup])
        XCTAssertEqual(pages.filter { !$0.isRequired }.count, 5)
        XCTAssertEqual(SetupGuidePage.privacyAgreement.requirementLabel, "Required")
        XCTAssertEqual(SetupGuidePage.modelSetup.requirementLabel, "Required for AI chat")
        XCTAssertEqual(SetupGuidePage.privacyAndSources.requirementLabel, "Optional")
    }

    func testRenderDemoShowcaseFrames() throws {
        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outDir) }

        func save<V: View>(_ name: String, _ content: V) throws {
            let wrapped = content
                .frame(width: 360, height: 640, alignment: .top)
                .background(Color(uiColor: .systemGroupedBackground))
                .environment(\.fiboPalette, .violet)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: wrapped)
            renderer.scale = 2.0
            let image = try XCTUnwrap(renderer.uiImage, "Failed to render \(name)")
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: outDir.appendingPathComponent("\(name).png"))
        }

        let palette = FiboPalette.violet
        let pillHeader: (String) -> AnyView = { title in
            AnyView(
                HStack(spacing: 8) {
                    FiboCompanion(state: .idle, isActive: false, diameter: 28, interactive: false, allowsStylePicker: false, accessibilityIdentifier: nil, styleOverride: .drift)
                    Text(title).font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                .padding(.top, 18)
            )
        }

        let tabBar: (Int) -> AnyView = { active in
            AnyView(
                HStack(spacing: 26) {
                    ForEach(Array([(0, "bubble.left.and.bubble.right.fill"), (1, "sun.max.fill"), (2, "square.stack.3d.up.fill")].enumerated()), id: \.offset) { _, pair in
                        Image(systemName: pair.1)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(pair.0 == active ? palette.accent : Color.secondary)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(pair.0 == active ? palette.accent.opacity(0.14) : Color.clear, in: Capsule())
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                .padding(.bottom, 14)
            )
        }

        // 1. 7 Vector Companions
        let companionTile: (FiboAvatarStyle) -> AnyView = { style in
            AnyView(
                VStack(spacing: 6) {
                    FiboCompanion(state: .idle, isActive: false, diameter: 58, interactive: false, allowsStylePicker: false, accessibilityIdentifier: nil, styleOverride: style)
                    Text(style.title).font(.caption.weight(.semibold))
                    Text(style.matchingPalette.title).font(.caption2).foregroundStyle(style.matchingPalette.accent)
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(style == .drift ? palette.accent : Color.primary.opacity(0.07), lineWidth: style == .drift ? 1.5 : 0.5))
            )
        }
        try save("01-companions", VStack(spacing: 14) {
            pillHeader("Fibo")
            Text("Choose your companion")
                .font(.title3.weight(.bold))
            Text("Code-drawn vector avatars · zero image RAM")
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(Array(FiboAvatarStyle.allCases.prefix(6))) { style in
                    companionTile(style)
                }
            }
            .padding(.horizontal, 18)
            HStack(spacing: 10) {
                FiboCompanion(state: .idle, isActive: false, diameter: 44, interactive: false, allowsStylePicker: false, accessibilityIdentifier: nil, styleOverride: .pip)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pip · Berry").font(.caption.weight(.semibold))
                    Text("Plus 10 independent color palettes").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 18)
            Spacer()
            tabBar(0)
        })

        // 2. Setup & Usage Guide
        try save("02-setup-guide", VStack(spacing: 14) {
            HStack(spacing: 8) {
                Text("2 of 5").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(Color.primary.opacity(0.06), in: Capsule())
                Text("Required for AI chat").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(Color.orange.opacity(0.14), in: Capsule())
                Spacer()
            }
            .padding(.horizontal, 18).padding(.top, 20)
            ZStack {
                Circle().fill(palette.accent.opacity(0.14)).frame(width: 62, height: 62)
                Image(systemName: "cpu").font(.system(size: 28, weight: .semibold)).foregroundStyle(palette.accent)
            }
            Text("Set Up Your AI").font(.title2.weight(.bold))
            Text("Download one model over Wi-Fi so Fibo replies offline right on your device.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 26)
            VStack(spacing: 10) {
                ForEach([
                    ("hare", "Small & fast (~0.7 GB)", "Llama 3.2 1B or Gemma 3 1B"),
                    ("sparkles.rectangle.stack", "Recommended (~1.8 GB)", "Llama 3.2 3B for summaries & actions"),
                    ("lock.shield", "Optional steps are skippable", "Privacy, Sources, Library & Tips"),
                ], id: \.1) { icon, title, detail in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10).fill(palette.accent.opacity(0.12)).frame(width: 34, height: 34)
                            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.caption.weight(.semibold))
                            Text(detail).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(.horizontal, 18)
            Text("Browse & Download Model")
                .font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                .frame(maxWidth: .infinity).padding(.vertical, 11)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 18)
            Spacer()
            HStack(spacing: 10) {
                Text("Back").font(.subheadline.weight(.semibold)).frame(width: 78).padding(.vertical, 12)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                Text("Next").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(palette.fill.gradient, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal, 18).padding(.bottom, 22)
        })

        // 3. Rich Summary Cards + Clickable Actions + Copy
        let summaryMD = """
        ### Bambu Lab
        **Status:** Out for delivery [1]
        **Order:** us81134957 · Dec 24, 2026
        **Items:** PETG Basic Black & White spools

        ### Acme Power
        **Amount:** $142.50 due Friday [2]
        **Action:** Autopay is off — review bill
        """
        try save("03-summary-cards", VStack(alignment: .leading, spacing: 10) {
            HStack { Spacer(); pillHeader("Fibo"); Spacer() }
            HStack {
                Spacer()
                Text("Summarize my emails").font(.subheadline).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(palette.fill, in: RoundedRectangle(cornerRadius: 16))
            }.padding(.horizontal, 16)
            ChatMarkdown(content: summaryMD, sourcesCount: 2, onOpenSources: {})
                .padding(.horizontal, 16)
            HStack(spacing: 12) {
                Image(systemName: "speaker.wave.2").font(.caption).foregroundStyle(.secondary)
                Image(systemName: "doc.on.doc").font(.caption).foregroundStyle(.secondary)
                Label("View Sources", systemImage: "doc.text.magnifyingglass")
                    .font(.caption2.weight(.semibold)).foregroundStyle(palette.accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                Image(systemName: "hand.thumbsup").font(.caption).foregroundStyle(.secondary)
                Image(systemName: "hand.thumbsdown").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 18)
            VStack(alignment: .leading, spacing: 6) {
                ForEach([
                    "Check updated shipment information",
                    "Set a reminder for Friday to pay $142.50",
                    "Add delivery note to Tasks",
                ], id: \.self) { label in
                    Label(label, systemImage: "sparkles")
                        .font(.caption.weight(.medium)).foregroundStyle(palette.accent)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(palette.accent.opacity(0.10), in: Capsule())
                }
            }.padding(.horizontal, 16)
            Spacer()
            HStack { Spacer(); tabBar(0); Spacer() }
        })

        // 4, 5, 6. Table + Interactive Charts (Bar, Pie, Line)
        let billSpec = ChatChartSpec(
            type: .bar, title: "Monthly Bills", unit: "$",
            points: [
                .init(label: "Power", value: 142.5),
                .init(label: "Net", value: 79.99),
                .init(label: "Water", value: 58),
                .init(label: "Phone", value: 45),
            ])
        for (file, chartType, badge) in [
            ("04-chart-bar", ChatChartSpec.ChartType.bar, "Bar"),
            ("05-chart-pie", ChatChartSpec.ChartType.pie, "Pie"),
            ("06-chart-line", ChatChartSpec.ChartType.line, "Line"),
        ] {
            let typed = ChatChartSpec(type: chartType, title: billSpec.title, unit: billSpec.unit, points: billSpec.points)
            try save(file, VStack(alignment: .leading, spacing: 10) {
                HStack { Spacer(); pillHeader("Fibo"); Spacer() }
                HStack {
                    Spacer()
                    Text("Compare my monthly bills").font(.caption.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(palette.fill, in: RoundedRectangle(cornerRadius: 16))
                }.padding(.horizontal, 16)
                // Compact table above explicit chart preview so all 3 chart styles stay identically framed
                VStack(spacing: 0) {
                    HStack {
                        Text("Bill").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Due").frame(width: 68, alignment: .leading)
                        Text("Cost").frame(width: 66, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(palette.accent.opacity(0.11))
                    ForEach(Array([("Power", "Dec 27", "$142.50"), ("Internet", "Jan 2", "$79.99"), ("Water", "Jan 5", "$58.00"), ("Phone", "Jan 8", "$45.00")].enumerated()), id: \.offset) { idx, row in
                        HStack {
                            Text(row.0).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.1).foregroundStyle(.secondary).frame(width: 68, alignment: .leading)
                            Text(row.2).frame(width: 66, alignment: .trailing)
                        }
                        .font(.caption).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(idx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.025))
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                .padding(.horizontal, 16)

                ChatChartBlockView(spec: typed, caption: "Interactive \(badge) view · values in $")
                    .padding(.horizontal, 16)
                Spacer()
                HStack { Spacer(); tabBar(0); Spacer() }
            })
        }

        // 7. Reminders & Today
        try save("07-reminder-today", VStack(alignment: .leading, spacing: 12) {
            HStack { Spacer(); pillHeader("Today"); Spacer() }
            VStack(alignment: .leading, spacing: 8) {
                Label("Strict Local · AI on this device", systemImage: "lock.shield")
                    .font(.caption.weight(.semibold)).foregroundStyle(palette.accent)
                Text("Remind me tomorrow at 9 AM to pay electric bill")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text("Confirm").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 5).background(palette.fill, in: Capsule())
                    Text("Cancel").font(.caption2.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 5).background(Color.primary.opacity(0.07), in: Capsule())
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 16)

            Text("DUE & SCHEDULED").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 20)
            ForEach([
                ("bolt.fill", "Pay electric bill · $142.50", "Tomorrow, 9:00 AM · Notify"),
                ("gift.fill", "Order birthday gift", "Wednesday, 3:00 PM · Notify"),
                ("sun.max.fill", "Morning check-in routine", "Weekdays, 8:00 AM · Local"),
            ], id: \.1) { icon, title, sub in
                HStack(spacing: 12) {
                    Image(systemName: icon).foregroundStyle(palette.accent).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.caption.weight(.semibold))
                        Text(sub).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "circle").foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
            }
            Text("GOALS").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 20)
            HStack(spacing: 10) {
                Image(systemName: "target").foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Launch personal AI companion").font(.caption.weight(.semibold))
                    Text("3 of 4 milestones complete").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)
            Spacer()
            HStack { Spacer(); tabBar(1); Spacer() }
        })

        // 8. Library & Files
        try save("08-library-files", VStack(alignment: .leading, spacing: 12) {
            HStack { Spacer(); pillHeader("Library"); Spacer() }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("Search memories, notes, files…").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(10)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)

            ForEach([
                ("brain", "Memory", "Prefer morning meetings", "Confirmed · Indexed locally"),
                ("book.closed", "Journal", "Product launch notes", "Tags: work, reflection"),
                ("doc.richtext", "Document", "Lease_2026.pdf", "PDFKit + OCR · 12 pages"),
                ("photo", "Attachment", "Whiteboard_scan.png", "Vision OCR text extracted"),
                ("arrow.triangle.2.circlepath", "Workflow", "Weekly inbox brief", "Reusable local prompt"),
            ], id: \.2) { icon, kind, title, sub in
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(palette.accent.opacity(0.12)).frame(width: 34, height: 34)
                        Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(palette.accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(title).font(.caption.weight(.semibold))
                            Text(kind).font(.caption2).foregroundStyle(palette.accent)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(palette.accent.opacity(0.10), in: Capsule())
                        }
                        Text(sub).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(11)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
            }
            Text("Up to 4 attachments per chat · PDF, Word, CSV, RTF, Markdown & images")
                .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.horizontal, 20)
            Spacer()
            HStack { Spacer(); tabBar(2); Spacer() }
        })

        // 9. Privacy, Search, Voice & Diagnostics
        try save("09-privacy-voice-search", VStack(spacing: 12) {
            pillHeader("Settings & Privacy")
            ForEach([
                ("lock.shield.fill", "Strict Local mode", "Blocks web search & Google sync by default"),
                ("faceid", "Face ID & encrypted backups", "Portable recovery key, zero credentials stored"),
                ("envelope.badge", "Gmail & Drive (optional)", "Read-only on-demand lookups via Keychain"),
                ("globe", "Free web reference & Tavily", "Wikipedia & DuckDuckGo keyless search"),
                ("waveform", "On-device Voice & Read Aloud", "Dictate drafts locally with zero cloud audio"),
                ("stethoscope", "Local MetricKit diagnostics", "Crash & memory headroom on device only"),
            ], id: \.1) { icon, title, sub in
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10).fill(palette.accent.opacity(0.12)).frame(width: 34, height: 34)
                        Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.caption.weight(.semibold))
                        Text(sub).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
            }
            Spacer()
            tabBar(0)
        })

        // 10. Outro
        try save("10-outro", VStack(spacing: 18) {
            Spacer()
            FiboCompanion(state: .idle, isActive: false, diameter: 112, interactive: false, allowsStylePicker: false, accessibilityIdentifier: nil, styleOverride: .drift)
            Text("Fibo").font(.largeTitle.weight(.bold))
            Text("A friendly personal assistant.\nA memory that stays with you.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                ForEach(["On-device AI", "Private", "Actionable"], id: \.self) { tag in
                    Text(tag).font(.caption2.weight(.semibold)).foregroundStyle(palette.accent)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
            }
            Text("Fibo by Senthil Sekar").font(.caption2).foregroundStyle(.tertiary).padding(.top, 8)
            Spacer()
        })
    }

    func testSideChatsStaySeparateFromMainAndBackupPreservesThem() throws {
        let source = try container(), context = source.mainContext
        let olderMain = Conversation(title: "Legacy 1", updatedAt: Date(timeIntervalSince1970: 10))
        let latestMain = Conversation(title: "Legacy 2", updatedAt: Date(timeIntervalSince1970: 30))
        let side = Conversation(title: "Trip Planning", updatedAt: Date(timeIntervalSince1970: 50), isSideChat: true)
        context.insert(olderMain)
        context.insert(latestMain)
        context.insert(side)
        let mainMsg = ChatMessage(content: "Main note", role: "user", timestamp: Date(timeIntervalSince1970: 15), conversationId: olderMain.id)
        let sideMsg = ChatMessage(content: "Flight to Lisbon", role: "user", timestamp: Date(timeIntervalSince1970: 55), conversationId: side.id)
        context.insert(mainMsg)
        context.insert(sideMsg)
        try context.save()

        let resumed = try ContinuousChatStore.resume(in: context)
        XCTAssertEqual(resumed.0.id, latestMain.id)
        XCTAssertTrue(resumed.0.isMainChat)
        XCTAssertEqual(resumed.1.map(\.content), ["Main note"])

        let sideChats = try ContinuousChatStore.sideChats(in: context)
        XCTAssertEqual(sideChats.map(\.title), ["Trip Planning"])
        XCTAssertEqual(try ContinuousChatStore.messages(for: side, in: context).map(\.content), ["Flight to Lisbon"])

        let key = BackupCrypto.makeKey()
        let archive = try BackupService.export(from: context, key: key)
        let destination = try container()
        XCTAssertGreaterThanOrEqual(try BackupService.restore(archive, key: key, container: destination), 4)

        let restoredMain = try ContinuousChatStore.resume(in: destination.mainContext)
        XCTAssertEqual(restoredMain.1.map(\.content), ["Main note"])
        let restoredSides = try ContinuousChatStore.sideChats(in: destination.mainContext)
        XCTAssertEqual(restoredSides.count, 1)
        XCTAssertEqual(restoredSides[0].title, "Trip Planning")
        XCTAssertEqual(restoredSides[0].isSideChat, true)
        XCTAssertEqual(try ContinuousChatStore.messages(for: restoredSides[0], in: destination.mainContext).map(\.content), ["Flight to Lisbon"])
    }

    func testCrossChatContextBridgesMainAndSideChatsWithoutSilos() async throws {
        let db = try container(), context = db.mainContext
        let main = try ContinuousChatStore.resume(in: context).0
        main.summary = "Budget limit for Lisbon trip is $1,800."
        let mainMsg = ChatMessage(
            content: "We decided on Hotel Avenida for Lisbon.",
            role: "user", timestamp: Date(timeIntervalSince1970: 100), conversationId: main.id)
        context.insert(mainMsg)

        let trip = try ContinuousChatStore.createSideChat(title: "Trip Planning", in: context)
        let tripMsg = ChatMessage(
            content: "Check-in for Lisbon is Friday at 3 PM.",
            role: "user", timestamp: Date(timeIntervalSince1970: 200), conversationId: trip.id)
        context.insert(tripMsg)
        let packing = try ContinuousChatStore.createSideChat(title: "Packing List", in: context)
        try context.save()

        let fromMain = try XCTUnwrap(ContinuousChatStore.crossChatContext(
            excluding: trip, for: "What is my Lisbon hotel and budget?", in: context))
        XCTAssertTrue(fromMain.contains("[Main chat]"))
        XCTAssertTrue(fromMain.contains("Hotel Avenida"))
        XCTAssertTrue(fromMain.contains("$1,800"))

        let fromSibling = try XCTUnwrap(ContinuousChatStore.crossChatContext(
            excluding: packing, for: "When is check-in for Lisbon?", in: context))
        XCTAssertTrue(fromSibling.contains("[Side chat: Trip Planning]"))
        XCTAssertTrue(fromSibling.contains("Friday at 3 PM"))

        var capturedSystem = ""
        var capturedUser = ""
        let rag = RAGService(provider: ScriptedProvider { system, user in
            capturedSystem = system
            capturedUser = user
            return "Consistent reply."
        })
        rag.configure(modelContext: context)

        var reply = ""
        for try await event in rag.streamResponse(
            to: "Let's set the Lisbon budget to $2,500",
            otherChatsContext: fromMain
        ) {
            if case .token(let delta) = event { reply += delta }
        }
        XCTAssertEqual(reply, "Consistent reply.")
        XCTAssertTrue(capturedUser.contains("OTHER CHATS WITH YOU"))
        XCTAssertTrue(capturedUser.contains("[Main chat]"))
        XCTAssertTrue(capturedSystem.contains("flag the conflict"))

        // Private cross-chat notes must not be mixed into live web search prompts.
        capturedUser = ""
        for try await _ in rag.streamResponse(
            to: "Lisbon weather",
            webResults: [WebSearchResult(title: "Forecast", url: URL(string: "https://example.com")!, snippet: "Sunny 22C")],
            otherChatsContext: fromMain
        ) {}
        XCTAssertFalse(capturedUser.contains("OTHER CHATS WITH YOU"))
        XCTAssertFalse(capturedUser.contains("$1,800"))
    }

    func testDeleteSideChatRemovesOnlyThatThreadAndProtectsMainChat() throws {
        let db = try container(), context = db.mainContext
        let main = try ContinuousChatStore.resume(in: context).0
        let mainMsg = ChatMessage(content: "Keep main", role: "user", conversationId: main.id)
        let sideA = try ContinuousChatStore.createSideChat(title: "Taxes", in: context)
        let sideAMsg = ChatMessage(content: "Tax note", role: "user", conversationId: sideA.id)
        let sideB = try ContinuousChatStore.createSideChat(title: "Fitness", in: context)
        let sideBMsg = ChatMessage(content: "Workout plan", role: "user", conversationId: sideB.id)
        let memory = AssistantRecord(kind: .memory, title: "Home", content: "Boston")
        for item in [mainMsg, sideAMsg, sideBMsg] { context.insert(item) }
        context.insert(memory)
        try context.save()

        try ContinuousChatStore.deleteSideChat(main, in: context)
        XCTAssertFalse(main.isDeleted)
        XCTAssertEqual(try ContinuousChatStore.resume(in: context).1.map(\.content), ["Keep main"])

        try ContinuousChatStore.deleteSideChat(sideA, in: context)
        XCTAssertEqual(try ContinuousChatStore.sideChats(in: context).map(\.title), ["Fitness"])
        XCTAssertEqual(try ContinuousChatStore.resume(in: context).1.map(\.content), ["Keep main"])
        XCTAssertEqual(try ContinuousChatStore.messages(for: sideB, in: context).map(\.content), ["Workout plan"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssistantRecord>()), 1)
    }

    func testSideChatSuggestedTitleAndRename() throws {
        let db = try container(), context = db.mainContext
        XCTAssertEqual(ContinuousChatStore.suggestedTitle(from: "   Plan   my Lisbon   summer   vacation  "), "Plan my Lisbon summer vacation")
        XCTAssertEqual(ContinuousChatStore.suggestedTitle(from: "  \n "), ContinuousChatStore.defaultSideChatTitle)
        let side = try ContinuousChatStore.createSideChat(title: "", in: context)
        XCTAssertEqual(side.title, ContinuousChatStore.defaultSideChatTitle)
        try ContinuousChatStore.renameConversation(side, title: "Lisbon Trip", in: context)
        XCTAssertEqual(try ContinuousChatStore.sideChats(in: context).first?.title, "Lisbon Trip")
        let main = try ContinuousChatStore.resume(in: context).0
        try ContinuousChatStore.renameConversation(main, title: "Should Not Change", in: context)
        XCTAssertNotEqual(main.title, "Should Not Change")
    }

    func testActionAuditRecordsAndUndoesCreatedSnoozedAndCompletedRecords() async throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("audit-\(UUID().uuidString).json")
        ActionAuditStore.customStorageURL = tempURL
        defer {
            ActionAuditStore.clear()
            ActionAuditStore.customStorageURL = nil
        }

        let db = try container(), context = db.mainContext
        let task = AssistantRecord(kind: .task, title: "Pay water bill", content: "Utility payment")
        task.dueDate = Date(timeIntervalSinceNow: -3600)
        task.isConfirmed = true
        context.insert(task)
        try await AssistantStore.save(task, in: context)

        let createdEntry = try XCTUnwrap(ActionAuditStore.entries().first)
        XCTAssertEqual(createdEntry.operation, .created)
        XCTAssertTrue(createdEntry.canUndo)

        // Snooze and undo snooze
        let originalDue = task.dueDate
        try await DailyBriefService.snooze(task, days: 1, in: context)
        let snoozeEntry = try XCTUnwrap(ActionAuditStore.entries().first)
        XCTAssertEqual(snoozeEntry.operation, .snoozed)
        XCTAssertNotEqual(task.dueDate, originalDue)
        let didUndoSnooze = try await ActionAuditStore.undo(entryID: snoozeEntry.id, in: context)
        XCTAssertTrue(didUndoSnooze)
        XCTAssertEqual(try XCTUnwrap(task.dueDate).timeIntervalSince1970, try XCTUnwrap(originalDue).timeIntervalSince1970, accuracy: 0.001)

        // Complete and undo completion
        try await DailyBriefService.complete(task, in: context)
        XCTAssertTrue(task.isCompleted)
        let completeEntry = try XCTUnwrap(ActionAuditStore.entries().first)
        XCTAssertEqual(completeEntry.operation, .completed)
        let didUndoComplete = try await ActionAuditStore.undo(entryID: completeEntry.id, in: context)
        XCTAssertTrue(didUndoComplete)
        XCTAssertFalse(task.isCompleted)

        // Undo creation deletes record
        let didUndoCreate = try await ActionAuditStore.undo(entryID: createdEntry.id, in: context)
        XCTAssertTrue(didUndoCreate)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AssistantRecord>()), 0)
    }

    func testConflictRadarFlagsScheduleBudgetReceiptAndOpenLoopConflicts() throws {
        let db = try container(), context = db.mainContext
        let base = Date().addingTimeInterval(3600)
        let t1 = AssistantRecord(kind: .task, title: "Dentist", content: "Checkup")
        t1.dueDate = base
        let t2 = AssistantRecord(kind: .task, title: "Nubank call", content: "Interview")
        t2.dueDate = base.addingTimeInterval(20 * 60)
        context.insert(t1)
        context.insert(t2)

        let main = try ContinuousChatStore.resume(in: context).0
        let side = try ContinuousChatStore.createSideChat(title: "Trip Planning", in: context)
        context.insert(ChatMessage(
            content: "My Lisbon budget cap is $1,800.",
            role: "user", timestamp: Date().addingTimeInterval(-10 * 3600), conversationId: side.id))
        context.insert(ChatMessage(
            content: "The Lisbon flight booked at $2,200.",
            role: "user", timestamp: Date().addingTimeInterval(-2 * 3600), conversationId: main.id))
        context.insert(ChatMessage(
            content: "I need to reply to Maya about the lease renewal.",
            role: "user", timestamp: Date().addingTimeInterval(-12 * 3600), conversationId: main.id))

        let email = EmailMessage(
            messageId: "m-lisbon", subject: "Lisbon hotel confirmation",
            from: "hotel@example.com", to: [], body: "Order receipt total $2,050 charged today.", date: Date())
        context.insert(email)
        try context.save()

        let findings = ConflictRadarService.scan(in: context)
        XCTAssertTrue(findings.contains { $0.kind == .scheduleConflict })
        XCTAssertTrue(findings.contains { $0.kind == .budgetConflict && $0.title == "Cross-chat budget conflict" })
        XCTAssertTrue(findings.contains { $0.kind == .budgetConflict && $0.title == "Receipt exceeds chat budget" })
        XCTAssertTrue(findings.contains { $0.kind == .openLoop && $0.detail.contains("Maya") })

        let draftWarning = try XCTUnwrap(ConflictRadarService.checkDraft(
            "Let's spend $2,400 on Lisbon accommodation", activeConversationID: main.id, in: context))
        XCTAssertEqual(draftWarning.kind, .budgetConflict)
        XCTAssertNil(ConflictRadarService.checkDraft(
            "Let's spend $900 on Lisbon accommodation", activeConversationID: main.id, in: context))
    }

    func testLifeTrackersClassifyAndRespectExcludedSources() throws {
        let db = try container(), context = db.mainContext
        context.insert(EmailMessage(
            messageId: "bill-1", subject: "Electric Bill Statement",
            from: "billing@power.example", to: [], body: "Payment due $142.50 next week", date: Date()))
        context.insert(EmailMessage(
            messageId: "trip-1", subject: "Flight Itinerary",
            from: "air@example.com", to: [], body: "Flight departs Friday, check-in open.", date: Date()))
        context.insert(EmailMessage(
            messageId: "ship-1", subject: "Package Shipped",
            from: "ups@example.com", to: [], body: "Tracking 1Z999 out for delivery.", date: Date()))
        let passportDoc = DriveDocument(
            fileId: "doc-pass", name: "Passport.pdf", mimeType: "application/pdf",
            size: 100, modifiedTime: Date())
        passportDoc.extractedText = "Passport expires March 2027"
        context.insert(passportDoc)
        let excluded = AssistantRecord(kind: .activity, title: "Excluded", content: "email:bill-1")
        excluded.kind = "excluded"
        context.insert(excluded)
        try context.save()

        let tracked = LifeTrackerService.extract(in: context)
        XCTAssertFalse(tracked.contains { $0.title == "Electric Bill Statement" })
        XCTAssertTrue(tracked.contains { $0.category == .trips })
        XCTAssertTrue(tracked.contains { $0.category == .deliveries })
        XCTAssertTrue(tracked.contains { $0.category == .expirations })
    }

    func testGoogleOAuthCallbackValidationChecksSchemeStateAndErrors() {
        let valid = URL(string: "com.fibo.app:/oauth2redirect?code=abc123&state=s1")!
        XCTAssertEqual(
            Configuration.GoogleOAuth.validatedAuthorizationCode(
                from: valid, expectedScheme: "com.fibo.app", expectedState: "s1"),
            "abc123"
        )
        // Drive reversed-client-ID scheme (case-insensitive)
        let driveValid = URL(string: "COM.GOOGLEUSERCONTENT.APPS.123:/oauth2redirect?code=drv9&state=d1")!
        XCTAssertEqual(
            Configuration.GoogleOAuth.validatedAuthorizationCode(
                from: driveValid, expectedScheme: "com.googleusercontent.apps.123", expectedState: "d1"),
            "drv9"
        )
        // State mismatch, missing state, wrong scheme, error query, empty code must all fail closed.
        XCTAssertNil(Configuration.GoogleOAuth.validatedAuthorizationCode(
            from: valid, expectedScheme: "com.fibo.app", expectedState: "wrong"))
        XCTAssertNil(Configuration.GoogleOAuth.validatedAuthorizationCode(
            from: URL(string: "com.fibo.app:/oauth2redirect?code=abc123")!,
            expectedScheme: "com.fibo.app", expectedState: "s1"))
        XCTAssertNil(Configuration.GoogleOAuth.validatedAuthorizationCode(
            from: valid, expectedScheme: "other.scheme", expectedState: "s1"))
        XCTAssertNil(Configuration.GoogleOAuth.validatedAuthorizationCode(
            from: URL(string: "com.fibo.app:/oauth2redirect?code=abc123&state=s1&error=access_denied")!,
            expectedScheme: "com.fibo.app", expectedState: "s1"))
        XCTAssertNil(Configuration.GoogleOAuth.validatedAuthorizationCode(
            from: URL(string: "com.fibo.app:/oauth2redirect?code=&state=s1")!,
            expectedScheme: "com.fibo.app", expectedState: "s1"))
    }

    func testDailyBriefWidgetSnapshotAndDeepLinks() throws {
        let suiteName = "group.com.fibo.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let db = try container(), context = db.mainContext
        let task = AssistantRecord(kind: .task, title: "Submit taxes", content: "Annual return")
        task.dueDate = Date().addingTimeInterval(-1800)
        context.insert(task)
        try context.save()

        let brief = DailyBriefService.build(in: context)
        XCTAssertEqual(brief.dueTasks.count, 1)
        XCTAssertTrue(brief.spokenSummary.contains("Submit taxes"))

        WidgetSnapshotStore.update(from: brief, defaults: defaults)
        let loaded = WidgetSnapshotStore.load(defaults: defaults)
        XCTAssertEqual(loaded.dueCount, 1)
        XCTAssertTrue(loaded.topItems.contains("Submit taxes"))

        XCTAssertEqual(FiboDeepLink(url: URL(string: "fibo://chat")!), .chat)
        XCTAssertEqual(FiboDeepLink(url: URL(string: "fibo://today")!), .today)
        XCTAssertEqual(FiboDeepLink(url: URL(string: "fibo://trackers")!), .trackers)
        XCTAssertEqual(FiboDeepLink(url: URL(string: "fibo://history")!), .history)
        XCTAssertEqual(FiboDeepLink(url: URL(string: "fibo://ask?prompt=Plan%20my%20day")!), .ask("Plan my day"))
        XCTAssertNil(FiboDeepLink(url: URL(string: "https://example.com")!))
    }

}

#if !targetEnvironment(simulator)
/// Requires Metal and an already installed model. Only synthetic prompts go to the provider.
@MainActor
final class LocalInferenceStressTests: XCTestCase {
    func testStoppingLocalStreamReleasesGenerationGate() async throws {
        let gemma = ModelCatalog.models.first { $0.family == "Gemma" && $0.parameters == "1B" && $0.isInstalled }
        let path = gemma?.localDirectory.path ?? Configuration.LocalModel.path
        guard !path.isEmpty, ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            throw XCTSkip("Requires an installed MLX model.")
        }
        let provider = LocalLLMProvider(modelPath: path)
        let log = DiagnosticsService.shared
        let start = Date()
        let task = Task {
            for try await chunk in provider.streamComplete(systemPrompt: "Write a long response.",
                userMessage: "List 100 flowers and describe each one.", history: []) where !chunk.isEmpty {
                withUnsafeCurrentTask { $0?.cancel() }
                break
            }
        }
        try await task.value
        let bill = RetrievedChunk(id: "invoice", sourceId: "invoice", type: "gmail", title: "Electric bill",
            text: "Your payment of $142 is due June 14.", subtitle: "Acme Power",
            sourceDate: Date(), score: 1, sourceVersion: nil)
        let context = RAGService.buildContextBlock([bill], maxChars: 1200, balanceAcrossSources: true)
        let answer = try await provider.complete(systemPrompt: "Summarize the amount due and deadline.",
            userMessage: context, history: [],
            maxOutputTokens: 50, temperature: 0)
        XCTAssertTrue(answer.contains("142"), answer)
        XCTAssertFalse(answer.contains(TurnBoundary.marker))
        let calls = log.generations().filter { $0.timestamp >= start }
        print("Stop test: \(calls.map(\.model)), \(calls.map(\.outcome))")
        XCTAssertEqual(calls.map(\.outcome), [.cancelled, .success])
    }

    func testDatedScienceQuestionAnswersTheExplanation() async throws {
        let path = Configuration.LocalModel.path
        guard !path.isEmpty, ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            throw XCTSkip("Install and select an MLX model to exercise local inference.")
        }
        let service = RAGService(provider: LocalLLMProvider(modelPath: path))
        let question = "Why does the sky appear blue on Thursday, December 24, 2026?"
        let history = [(role: "user", content: "What do you know about me?"),
                       (role: "assistant", content: "I don't have any saved personal facts.")]
        var answer = ""
        for try await event in service.streamResponse(to: question, history: history) {
            if case .token(let text) = event { answer += text }
        }
        XCTAssertTrue(answer.localizedCaseInsensitiveContains("scatter"), answer)
        XCTAssertFalse(answer.localizedCaseInsensitiveContains("personal facts"), answer)
    }

    func testInstalledModelDecidesWhenWebLookupIsNeeded() async throws {
        let path = Configuration.LocalModel.path
        guard !path.isEmpty, ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            throw XCTSkip("Install and select an MLX model to exercise local inference.")
        }
        let previous = UserDefaults.standard.object(forKey: PrivacyPolicy.strictLocalKey)
        defer { UserDefaults.standard.set(previous, forKey: PrivacyPolicy.strictLocalKey) }
        UserDefaults.standard.set(false, forKey: PrivacyPolicy.strictLocalKey)
        let provider = LocalLLMProvider(modelPath: path)
        for (message, wantsLive) in [
            ("Why does the sky appear blue on Thursday, December 24, 2026?", false),
            ("Is the Golden Gate Bridge closed to traffic this morning?", true),
        ] {
            var rawDecision = ""
            let decision = await WebSearchService.decideLookup(for: message) { prompt, input in
                rawDecision = try await provider.complete(systemPrompt: prompt, userMessage: input, history: [],
                                                          maxOutputTokens: 48, temperature: 0)
                return rawDecision
            }
            if wantsLive {
                guard case .search(let query, live: true) = decision else {
                    XCTFail("Expected live lookup, got \(String(describing: decision)); raw: \(rawDecision.debugDescription)")
                    continue
                }
                XCTAssertTrue(query.localizedCaseInsensitiveContains("Golden Gate"), query)
            } else {
                XCTAssertTrue(decision == nil || decision == .local, "Raw: \(rawDecision.debugDescription)")
            }
        }
    }

    func testInstalledModelPredictsANaturalRetryAfterGmailSignIn() async throws {
        let path = Configuration.LocalModel.path
        guard !path.isEmpty, ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            throw XCTSkip("Install and select an MLX model to exercise local inference.")
        }
        let suggestions = await AssistantOrchestrator.suggestFollowUps(
            question: "Summarize my emails",
            answer: GmailChatFailure.reply(for: EmailServiceError.reauthorizationRequired),
            modelPath: path,
            recent: [(role: "user", content: "I need to catch up on work messages.")],
            canRetry: true
        )
        let retry = try XCTUnwrap(suggestions.first(where: \.retriesPreviousRequest), suggestions.map(\.label).joined(separator: " | "))
        XCTAssertTrue(["sign", "connect", "log"].contains { retry.label.localizedCaseInsensitiveContains($0) }, retry.label)
        XCTAssertTrue(["email", "gmail", "inbox"].contains { retry.label.localizedCaseInsensitiveContains($0) }, retry.label)
    }

    func testInstalledModelSuggestsAGroundedNextStep() async throws {
        let path = Configuration.LocalModel.path
        guard !path.isEmpty, ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            throw XCTSkip("Install and select an MLX model to exercise local inference.")
        }
        var raw = ""
        let provider = LocalLLMProvider(modelPath: path)
        let suggestions = await FollowUpAgent.suggest(
            question: "How do I grow tomatoes on a balcony?",
            answer: "Use a deep container, give tomatoes six hours of direct sun, and water when the top inch of soil dries."
        ) { prompt, input, history in
            raw = try await provider.complete(systemPrompt: prompt, userMessage: input, history: history,
                                              maxOutputTokens: 64, temperature: 0)
            return raw
        }
        XCTAssertFalse(suggestions.isEmpty, raw)
        for suggestion in suggestions {
            XCTAssertTrue(["container", "sun", "water", "soil", "tomato"].contains {
                suggestion.prompt.localizedCaseInsensitiveContains($0)
            }, suggestion.prompt)
        }
    }

    func testInstalledModelRecallsADecisionFromCompactedConversation() async throws {
        let path = Configuration.LocalModel.path
        guard !path.isEmpty, ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            throw XCTSkip("Install and select an MLX model to exercise local inference.")
        }
        let database = try ModelContainer(for: Conversation.self, ChatMessage.self,
                                         configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = database.mainContext
        let conversation = Conversation(title: "Project planning")
        context.insert(conversation)
        let opening = [
            ChatMessage(content: "We decided to name the migration project Harbor Lantern. Use that exact title.",
                        role: "user", conversationId: conversation.id),
            ChatMessage(content: "Understood. The migration project's title is Harbor Lantern.",
                        role: "assistant", conversationId: conversation.id),
        ]
        let recent = (1...8).map {
            ChatMessage(content: "Checklist review update \($0).", role: $0.isMultiple(of: 2) ? "assistant" : "user",
                        conversationId: conversation.id)
        }
        for message in opening + recent { context.insert(message) }
        try context.save()
        let provider = LocalLLMProvider(modelPath: path)
        try await ConversationMemoryAgent.compact(conversation: conversation, messages: opening + recent, in: context) { prompt, input in
            try await provider.complete(systemPrompt: prompt, userMessage: input, history: [],
                                        maxOutputTokens: 300, temperature: 0)
        }
        let summary = try XCTUnwrap(conversation.summary)
        XCTAssertTrue(summary.localizedCaseInsensitiveContains("Harbor Lantern"), summary)
        let rag = RAGService(provider: provider)
        var answer = ""
        for try await event in rag.streamResponse(
            to: "What name did we decide on earlier for the migration project?",
            history: recent.map { ($0.role, $0.content) }, conversationSummary: summary
        ) {
            if case .token(let text) = event { answer += text }
        }
        XCTAssertTrue(answer.localizedCaseInsensitiveContains("Harbor Lantern"), answer)
    }

    func testRepeatedOnDeviceGeneration() async throws {
        let path = Configuration.LocalModel.path
        guard !path.isEmpty, ModelFiles.validate(at: URL(fileURLWithPath: path)) else {
            throw XCTSkip("Install and select an MLX model to exercise local inference.")
        }
        let provider = LocalLLMProvider(modelPath: path)
        let rag = RAGService(provider: provider)
        let log = DiagnosticsService.shared
        let started = Date()
        let lifecycle = BackgroundModelRelease()
        for round in 1...20 {
            let prompt = "My parcel code is MAPLE-\(800 + round). Repeat only the code."
            let first = try await provider.complete(systemPrompt: "Answer briefly.", userMessage: prompt,
                history: [], maxOutputTokens: 32, temperature: 0)
            XCTAssertTrue(first.contains(String(800 + round)), "First response: \(first)")
            let history = [(role: "user", content: prompt), (role: "assistant", content: first)]
            var followUp = ""
            for try await event in rag.streamResponse(to: "What was my parcel code?", history: history) {
                if case .token(let text) = event { followUp += text }
            }
            XCTAssertTrue(followUp.contains(String(800 + round)), "First: \(first), follow-up: \(followUp)")
            let mail = RetrievedChunk(id: "msg", sourceId: "msg", type: "gmail", title: "Electric bill",
                text: "Your payment of $\(100 + round) is due June 14.", subtitle: "Acme Power",
                sourceDate: Date(), score: 1, sourceVersion: nil)
            let context = RAGService.buildContextBlock([mail], maxChars: 1200, balanceAcrossSources: true)
            let summary = try await provider.complete(systemPrompt: "Summarize the amount due and deadline.",
                userMessage: context, history: [], maxOutputTokens: 80, temperature: 0)
            XCTAssertTrue(summary.contains(String(100 + round)))
            let text = try await DocumentCapture.extract(data: Data("Meeting room \(200 + round) in Lisbon.".utf8),
                                                         mimeType: "text/plain")
            let room = try await provider.complete(systemPrompt: Configuration.LLM.attachmentPrompt,
                userMessage: "CONTEXT: [1] \(text)\nQUESTION: Which room?", history: [], maxOutputTokens: 64, temperature: 0)
            XCTAssertTrue(room.contains(String(200 + round)))
            if round == 1 {
                XCTAssertTrue(RAGService.shared.isLocalModelLoaded)
                await LocalGenerationGate.shared.releaseWhenIdle()
                let resident = await MLXModelCache.shared.containsModel(at: path)
                XCTAssertFalse(resident)
                XCTAssertFalse(RAGService.shared.isLocalModelLoaded)
                XCTAssertEqual(Configuration.LocalModel.path, path)
                XCTAssertTrue(RAGService.shared.isReady)
            } else if round.isMultiple(of: 5) {
                let background = ContinuousClock.now
                lifecycle.enteredBackground(now: background)
                await lifecycle.becameActive(now: background.advanced(by: .seconds(301)))
                let resident = await MLXModelCache.shared.containsModel(at: path)
                XCTAssertFalse(resident)
            }
        }
        let calls = log.generations().filter { $0.timestamp >= started }
        XCTAssertEqual(calls.count, 60) // One exact recall per round bypasses inference.
        XCTAssertTrue(calls.allSatisfy { $0.outcome == .success })
        print("Fibo stress: \(calls.first?.model ?? "none") \(calls.count) calls, peak \(calls.map(\.peakMB).max() ?? 0) MB")
    }
}
#endif
