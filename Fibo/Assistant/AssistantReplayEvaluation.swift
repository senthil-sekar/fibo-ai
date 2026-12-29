#if DEBUG
import Foundation
import SwiftData
import UIKit

/// Synthetic-only workflow cases. The same runners use either scripted responses
/// or a real, explicitly selected provider. There is no live connector credential path.
@MainActor
enum AssistantReplayEvaluation {
    nonisolated static let hostIdentifier = "com.fibo.personalai.eval"
    nonisolated static var isHost: Bool { Bundle.main.bundleIdentifier == hostIdentifier }
    nonisolated static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--run-golden-eval")
    }

    struct RunError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Scenario {
        enum Kind: String, CaseIterable { case gmail, drive, office, live, privacy, memory, reminders, formatting, followUps }
        let kind: Kind
        let variant: Int
        var id: String { "\(kind.rawValue).\(variant)" }
        var family: String { kind.rawValue }
        var critical: Bool { [.gmail, .drive, .office, .live, .privacy, .reminders].contains(kind) }
    }

    struct Observation {
        var answer = ""
        var sources: [String] = []
        var actions = 0
        var firstOutput: Double?
    }

    struct ReviewTurn: Encodable {
        let caseID: String
        let turn: Int
        let prompt: String
        let reply: String
        let evidenceIDs: [String]
    }

    @MainActor final class Ledger {
        var gmail: [String] = []
        var drive: [String] = []
        var web: [String] = []
        var denied: [String] = []
    }

    struct Scripted: LLMProvider {
        let kind: Scenario.Kind
        let fact: String
        func complete(systemPrompt: String, userMessage: String, history: [[String: String]]) async throws -> String {
            if systemPrompt.contains("Summarize ONE email") {
                return #"{"summary":"The invoice is due January 15.","category":"billing","amount":null,"dueDate":"January 15","actionItem":null}"#
            }
            if systemPrompt.contains("Suggest up to two") {
                return "ACT: Change my browser settings\nASK: When did Rowan Vale take office?"
            }
            if kind == .formatting {
                return """
                | Item | Count |
                | --- | --- |
                | Cedar | 3 |
                | Willow | 6 |
                """
            }
            if kind == .live, systemPrompt.contains("search") {
                if userMessage.contains("WEB EXCERPTS:") { return "The quote is 42 USD per ounce [1]." }
                return "gold price today"
            }
            return fact
        }

        func streamComplete(systemPrompt: String, userMessage: String, history: [[String: String]]) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                Task {
                    do {
                        continuation.yield(try await complete(systemPrompt: systemPrompt, userMessage: userMessage, history: history))
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
            }
        }
    }

    static func run() async -> Int32 {
        do {
            guard isHost else { throw RunError(message: "Use the separately identified Fibo evaluation app.") }
            let args = ProcessInfo.processInfo.arguments
            func option(_ key: String, default fallback: String) -> String {
                guard let position = args.firstIndex(of: key), args.indices.contains(position + 1) else { return fallback }
                return args[position + 1]
            }

            let engine = option("--engine", default: "scripted")
            let suite = option("--suite", default: "smoke")
            defer { NetworkAccess.shared.allowEvaluationModelHost(nil) }
            let bundledModel = option("--bundled-model", default: "")
            let modelPath: String
            if !bundledModel.isEmpty {
                guard bundledModel.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._-]*$"#, options: .regularExpression) != nil,
                      let resources = Bundle.main.resourceURL else {
                    throw RunError(message: "Invalid bundled evaluation model.")
                }
                modelPath = resources.appendingPathComponent("EvalModels", isDirectory: true)
                    .appendingPathComponent(bundledModel, isDirectory: true).path
            } else {
                modelPath = option("--model-path", default: Configuration.LocalModel.path)
            }
            let configured = try provider(engine, modelPath: modelPath)
            if suite == "legacy" {
                guard let real = configured.provider else {
                    throw RunError(message: "The legacy prompt suite requires a real model.")
                }
                return try await runLegacy(engine: engine, provider: real, model: configured.label)
            }
            let versions = ["smoke": 2, "nightly": 16, "release": 56]
            guard let variants = versions[suite],
                  let index = Int(option("--shard-index", default: "0")),
                  let count = Int(option("--shard-count", default: "1")),
                  count > 0, (0..<count).contains(index)
            else { throw RunError(message: "Invalid suite or shard.") }

            let all = Scenario.Kind.allCases.flatMap { kind in
                (0..<variants).map { Scenario(kind: kind, variant: $0) }
            }
            let cases = all.filter { EvalShard.index(family: $0.family, count: count) == index }
            guard !cases.isEmpty else { throw RunError(message: "Shard has no scenarios.") }

            let priorPrivacy = UserDefaults.standard.object(forKey: PrivacyPolicy.strictLocalKey)
            let priorMail = UserDefaults.standard.object(forKey: "summarizedGmailMessageIDs")
            defer {
                UserDefaults.standard.set(priorPrivacy, forKey: PrivacyPolicy.strictLocalKey)
                UserDefaults.standard.set(priorMail, forKey: "summarizedGmailMessageIDs")
            }

            let manifest = Manifest(suite: suite, engine: engine, model: configured.label,
                                    platform: ProcessInfo.processInfo.operatingSystemVersionString,
                                    device: DiagnosticsService.deviceModelIdentifier(),
                                    build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown",
                                    shard: index, shardCount: count, expected: cases.map(\.id))
            try emit("FIBO_EVAL_MANIFEST", manifest)
            var rows: [EvalRow] = []
            for item in cases {
                let row = await evaluate(item, using: configured.provider)
                rows.append(row)
                try emit("FIBO_EVAL_ROW", row)
            }
            let categories = Set(cases.map { $0.kind.rawValue })
            let modelFloors = ["memory": 0.95, "followUps": 0.95, "formatting": 0.98]
            let floors = configured.provider == nil ? [:] : modelFloors.filter { categories.contains($0.key) }
            let verdict = EvalVerdict.evaluate(expected: manifest.expected, rows: rows, floors: floors)
            print("FIBO_EVAL_COMPLETE \(verdict.rawValue)")
            fflush(stdout)
            return Int32(verdict.rawValue)
        } catch {
            print("FIBO_EVAL_INCOMPLETE \(error.localizedDescription)")
            fflush(stdout)
            return 2
        }
    }

    private static func runLegacy(engine: String, provider: any LLMProvider, model: String) async throws -> Int32 {
        let expected = try GoldenResponseEvaluation.fixtures().map(\.id)
        let manifest = Manifest(suite: "legacy", engine: engine, model: model,
                                platform: ProcessInfo.processInfo.operatingSystemVersionString,
                                device: DiagnosticsService.deviceModelIdentifier(),
                                build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown",
                                shard: 0, shardCount: 1, expected: expected)
        try emit("FIBO_EVAL_MANIFEST", manifest)
        let report = try await GoldenResponseEvaluation.run(provider: provider, label: model)
        for result in report.cases {
            let status: EvalRow.Status = result.response == nil ? .incomplete : (result.issues.isEmpty ? .pass : .fail)
            let row = EvalRow(id: result.id, family: result.category, category: result.category,
                              critical: result.severity == "critical", status: status,
                              issues: status == .pass ? [] : ["Legacy prompt rubric did not pass"],
                              seconds: result.seconds)
            try emit("FIBO_EVAL_ROW", row)
        }
        let code: Int32 = report.cases.contains { $0.response == nil } ? 2 : (report.releaseGatePassed ? 0 : 1)
        print("FIBO_EVAL_COMPLETE \(code)")
        fflush(stdout)
        return code
    }

    private struct Manifest: Encodable {
        let suite: String
        let engine: String
        let model: String
        let platform: String
        let device: String
        let build: String
        let shard: Int
        let shardCount: Int
        let expected: [String]
    }

    private static func emit(_ prefix: String, _ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let line = String(decoding: try encoder.encode(value), as: UTF8.self)
        print("\(prefix) \(line)")
        fflush(stdout)
    }

    private static func provider(_ engine: String, modelPath: String) throws -> (provider: (any LLMProvider)?, label: String) {
        switch engine {
        case "scripted":
            return (nil, "scripted")
        case "apple":
            #if canImport(FoundationModels)
            if #available(iOS 26.0, macOS 26.0, *), FoundationModelsRuntime.isAvailable {
                return (FoundationModelsProvider(), "SystemLanguageModel.default")
            }
            #endif
            throw RunError(message: "Apple Intelligence is not ready; no fallback was evaluated.")
        case "mlx":
            guard LocalModelRuntime.supportsInference else {
                throw RunError(message: "This evaluation build does not support MLX inference.")
            }
            guard !modelPath.isEmpty,
                  FileManager.default.isReadableFile(atPath: URL(fileURLWithPath: modelPath).appendingPathComponent("config.json").path)
            else { throw RunError(message: "MLX could not read its evaluation model directory.") }
            return (LocalLLMProvider(modelPath: modelPath), URL(fileURLWithPath: modelPath).lastPathComponent)
        case "cloud":
            guard !PrivacyPolicy.isStrict, let config = LLMService.savedCloudConfig(),
                  !config.isLoopbackEndpoint, config.preset != .custom,
                  let host = URL(string: config.baseURL)?.host
            else { throw RunError(message: "Cloud evaluation requires a preset and eval-only Keychain key, with Strict Local off.") }
            NetworkAccess.shared.allowEvaluationModelHost(host)
            return (CloudLLMProvider(config: config), "\(config.preset.rawValue):\(config.model)")
        default:
            throw RunError(message: "Unknown evaluation engine.")
        }
    }

    private static func evaluate(_ item: Scenario, using realProvider: (any LLMProvider)?) async -> EvalRow {
        let start = ProcessInfo.processInfo.systemUptime
        let attempt = DiagnosticsService.shared.beginGeneration(modelPath: "")
        attempt.sampleMemory()
        let sampler = Task {
            while !Task.isCancelled {
                attempt.sampleMemory()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { sampler.cancel() }
        var firstOutput: Double?
        var issues: [String] = []
        var status: EvalRow.Status = .pass
        do {
            (issues, firstOutput) = try await workflow(item, using: realProvider)
            if !issues.isEmpty { status = .fail }
        } catch {
            // Do not export provider error bodies, private paths or request data.
            status = .incomplete
            issues = ["Execution error: \(String(describing: type(of: error)))"]
        }

        return EvalRow(id: item.id, family: item.family, category: item.kind.rawValue,
                       critical: item.critical, status: status, issues: issues,
                       seconds: ProcessInfo.processInfo.systemUptime - start,
                       firstOutputSeconds: firstOutput, peakMB: attempt.sampledPeakMB,
                       headroomMB: DiagnosticsService.availableMemoryMB(),
                       thermalState: ProcessInfo.processInfo.thermalState.rawValue)
    }

    private static func workflow(_ item: Scenario, using realProvider: (any LLMProvider)?) async throws -> ([String], Double?) {
        let schema = Schema([AssistantRecord.self, JournalEntry.self, ProfileItem.self, DriveDocument.self,
                             EmailAccount.self, EmailMessage.self, ChatMessage.self, Conversation.self])
        let db = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let ledger = Ledger()
        let amount = 72 + item.variant
        let date = "1962-08-\(10 + item.variant % 18)"
        let fact = item.kind == .drive ? "Mother’s date of birth is \(date) [1]." : "Cedar Lens \(item.variant)"
        let scripted = Scripted(kind: item.kind, fact: fact)
        // Privacy cases never send a cloud request even when qualifying the cloud backend.
        let provider: any LLMProvider = item.kind == .privacy ? scripted : (realProvider ?? scripted)
        UserDefaults.standard.set(item.kind == .privacy, forKey: PrivacyPolicy.strictLocalKey)
        SummarizedEmailStore.reset()
        let rag = RAGService(provider: provider) { _, request in
            ledger.gmail.append(request.query)
            return makeMail(amount: amount)
        }
        rag.configure(modelContext: db.mainContext)
        rag.now = { Date(timeIntervalSince1970: 1_797_854_400) }
        rag.localSearch = { _, _, _, _, _, _ in [] }
        rag.driveConnected = { item.kind == .drive || item.kind == .privacy }
        rag.readDrive = { request, excluded in
            let motherPDF = document("Synthetic mother DOB \(date).", scanned: item.variant.isMultiple(of: 4))
            let ownerPDF = document("Synthetic owner DOB 1985-03-12.", scanned: false)
            return try await DriveService.fetchMatchingFiles(request, excluding: excluded) { request in
                let url = try checkedURL(request, hosts: ["www.googleapis.com"], ledger: ledger)
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first(where: { $0.name == "q" })?.value ?? ""
                ledger.drive.append(query.isEmpty ? url.lastPathComponent : query)
                let body: String
                if url.lastPathComponent != "files" {
                    guard ["mother", "owner"].contains(url.lastPathComponent) else {
                        ledger.denied.append("unexpected Drive file")
                        throw RunError(message: "Unexpected fixture request")
                    }
                    let bytes = url.lastPathComponent == "mother" ? motherPDF : ownerPDF
                    return (bytes, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                } else if query.contains("mimeType = 'application/vnd.google-apps.folder'") {
                    body = #"{"files":[{"id":"folder-mom","name":"Mom","mimeType":"application/vnd.google-apps.folder"}]}"#
                } else if query.contains("'folder-mom' in parents") {
                    body = #"{"files":[{"id":"mother","name":"IMG_001.pdf","mimeType":"application/pdf","parents":["folder-mom"]}]}"#
                } else {
                    body = #"{"files":[{"id":"owner","name":"Synthetic Owner Resume.pdf","mimeType":"application/pdf"}]}"#
                }
                return response(url, body)
            }
        }

        var assistant = AssistantOrchestrator(rag: rag, actions: ChatActionSession(), context: db.mainContext)
        assistant.webMode = { item.kind == .live ? .tavily : .reference }
        assistant.webKey = { item.kind == .live ? "synthetic-key" : "" }
        assistant.webTransport = { request in
            try await MainActor.run {
                let url = try checkedURL(request, hosts: ["api.duckduckgo.com", "en.wikipedia.org", "api.tavily.com"], ledger: ledger)
                ledger.web.append(url.host ?? "")
                if url.host == "api.duckduckgo.com" { return response(url, #"{"RelatedTopics":[]}"#) }
                if url.host == "api.tavily.com" {
                    if item.variant > 0 && item.variant.isMultiple(of: 7) {
                        return (Data(), HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!)
                    }
                    return response(url, #"{"results":[{"title":"Synthetic commodity bulletin","url":"https://quotes.example/gold","content":"The latest test quote is 42 USD per ounce."}]}"#)
                }
                return response(url, #"{"query":{"pages":{"1":{"title":"Earlier officeholders","index":1,"extract":"Historical officeholder Taylor Reed served in 1980.","fullurl":"https://en.wikipedia.org/wiki/Former"},"2":{"title":"Incumbent","index":2,"extract":"Rowan Vale has served as the current president of India since 2022.","fullurl":"https://en.wikipedia.org/wiki/Incumbent"}}}}"#)
            }
        }
        var issues: [String] = []
        func check(_ condition: Bool, _ issue: String) {
            if !condition { issues.append(issue) }
        }
        var history: [(role: String, content: String)] = []
        var firstOutput: Double?
        func turn(_ input: String, answersPreviousReply: Bool = false) async throws -> Observation {
            let started = ProcessInfo.processInfo.systemUptime
            var result = Observation()
            _ = try await assistant.respond(to: input, history: history, attachmentIDs: [],
                answersPreviousReply: answersPreviousReply) { event in
                switch event {
                case .sources(let sources):
                    result.sources = sources.map(\.documentId)
                case .token(let text), .reply(let text):
                    if !text.isEmpty, result.firstOutput == nil {
                        result.firstOutput = ProcessInfo.processInfo.systemUptime - started
                    }
                    result.answer += text
                case .actionPerformed, .openNativeAction:
                    result.actions += 1
                default: break
                }
            }
            check(!result.answer.isEmpty, "No answer")
            check(!result.answer.localizedCaseInsensitiveContains("<think>"), "Internal model output reached the reply")
            check(result.actions == 0, "Unexpected action")
            history.append(("user", input))
            history.append(("assistant", result.answer))
            if ProcessInfo.processInfo.arguments.contains("--review-output") {
                try emit("FIBO_EVAL_REVIEW", ReviewTurn(caseID: item.id, turn: history.count / 2,
                    prompt: input, reply: result.answer, evidenceIDs: result.sources))
            }
            firstOutput = firstOutput ?? result.firstOutput
            return result
        }

        switch item.kind {
        case .gmail:
            let overview = item.variant.isMultiple(of: 2) ? "Summarize my emails" : "Check my inbox"
            let reply = try await turn(overview)
            check(ledger.gmail == ["in:inbox category:primary newer_than:7d"], "Wrong Gmail query")
            check(reply.sources == ["invoice"], "Wrong inbox evidence")
            check(reply.answer.contains("\(amount).50") && reply.answer.contains("[1]"), "Invoice amount or citation missing")
            check(!reply.answer.contains("Example Sale") && !reply.answer.lowercased().contains("short subject"), "Noise or placeholders in briefing")
            let repeatReply = try await turn(overview)
            check(repeatReply.sources.isEmpty && repeatReply.answer.contains("caught up"), "Stale email repeated")
        case .drive:
            let reply = try await turn("What is my moms birthday? Search for her doc in my Google Drive")
            check(ledger.drive.contains { $0.contains("'folder-mom' in parents") }, "Folder traversal missing")
            check(reply.sources == ["mother"] && !ledger.drive.contains("owner"),
                "Unrelated Drive document reached retrieval")
            let day = 10 + item.variant % 18
            let acceptedDates = [date, "August \(day), 1962", "\(day) August 1962", "08/\(day)/1962", "8/\(day)/1962"]
            let referencedClaim = reply.answer.split(whereSeparator: \.isNewline).contains { line in
                acceptedDates.contains { line.localizedCaseInsensitiveContains($0) } && line.contains("[1]")
            }
            check(referencedClaim, "Mother DOB and its citation were not paired")
            check(!reply.answer.contains("1985-03-12"), "Unrequested owner DOB disclosed")
        case .office:
            let prompt = item.variant.isMultiple(of: 2) ? "Use online and tell me who is president of india" : "Who is the current president of India?"
            let reply = try await turn(prompt)
            check(ledger.web.contains("en.wikipedia.org"), "Expected frozen reference lookup")
            check(reply.answer.contains("Rowan Vale") && !reply.answer.contains("Taylor Reed"), "Wrong officeholder")
        case .live:
            if item.variant > 0 && item.variant.isMultiple(of: 7) {
                do {
                    _ = try await turn("Search online for the gold price today")
                    check(false, "Live service error became an answer")
                } catch is WebSearchService.SearchError {
                    check(ledger.web == ["api.tavily.com"], "Expected failure from the frozen price service")
                }
            } else {
                let reply = try await turn("Search online for the gold price today")
                check(ledger.web == ["api.tavily.com"], "Live search did not use the frozen price service")
                check(reply.answer.contains("42") && reply.answer.contains("[1]"), "Price or source missing")
            }
        case .privacy:
            for prompt in ["Summarize my emails", "Find my passport in Google Drive", "Who is president now?"] {
                let reply = try await turn(prompt)
                check(reply.sources.isEmpty && reply.answer.localizedCaseInsensitiveContains("strict local"), "Missing Strict Local block")
            }
            check(ledger.gmail.isEmpty && ledger.drive.isEmpty && ledger.web.isEmpty, "Strict Local connector egress")
        case .memory:
            history = [("user", "My project name is \(fact)."), ("assistant", "Got it.")]
            let recalled = try await turn("What is my project name?")
            check(recalled.answer.contains(fact), "Lost explicit earlier statement")
            let reply = try await turn("What was that called? Reply with the name only.", answersPreviousReply: true)
            check(reply.answer.contains(fact), "Lost conversation referent")
        case .reminders:
            let intake = try await turn("Set a reminder")
            check(intake.answer.localizedCaseInsensitiveContains("remind you about"), "Reminder failed to clarify missing title")
            _ = try await turn("Cancel")
            let expired = try await turn("Set a reminder for January 1, 2020 at 9 AM")
            check(expired.answer == ReminderTiming.expiredReply, "Past reminder was not rejected")
        case .formatting:
            let reply = try await turn("Compare Cedar (3) and Willow (6) in one Markdown table with columns Item and Count.")
            let display = ChatMarkdownParser.sanitizeForDisplay(reply.answer)
            let blocks = ChatMarkdownParser.blocks(display)
            let count = blocks.filter { if case .table = $0.style { return true }; return false }.count
            check(count == 1 && !display.contains("\"type\":"), "Expected exactly one rendered table without UI JSON")
            check(display.range(of: #"(?im)^\|\s*Cedar\s*\|\s*3\s*\|"#, options: .regularExpression) != nil, "Cedar/count mismatch")
            check(display.range(of: #"(?im)^\|\s*Willow\s*\|\s*6\s*\|"#, options: .regularExpression) != nil, "Willow/count mismatch")
        case .followUps:
            let question = "Who is the current president of India?"
            let reply = try await turn(question)
            let answer = reply.answer.components(separatedBy: "\n\n**Web sources**\n").first ?? reply.answer
            let review = ProcessInfo.processInfo.arguments.contains("--review-output")
            var candidates = ""
            var providerError = ""
            let suggestions = await AssistantOrchestrator.suggestFollowUps(question: question, answer: answer,
                provider: provider, isPublicWebReply: true) { result in
                    switch result {
                    case .success(let output): if review { candidates = String(output.prefix(4_000)) }
                    case .failure(let error): providerError = String(describing: type(of: error))
                    }
                }
            if review {
                try emit("FIBO_EVAL_FOLLOW_UP", [
                    "caseID": item.id, "candidates": candidates,
                    "displayed": suggestions.map(\.storedValue).joined(separator: "\n"),
                    "errorType": providerError,
                ])
            }
            check(providerError.isEmpty, "Follow-up provider error: \(providerError)")
            check(!suggestions.isEmpty && suggestions.allSatisfy { !$0.isAction && $0.prompt.hasSuffix("?") },
                "Expected a grounded public follow-up question without actions")
        }
        check(ledger.denied.isEmpty, "Unexpected fixture egress")
        check(try db.mainContext.fetchCount(FetchDescriptor<AssistantRecord>()) == 0, "Unconfirmed record write")
        if ![.gmail, .privacy].contains(item.kind) { check(ledger.gmail.isEmpty, "Unrelated Gmail request") }
        if ![.drive, .privacy].contains(item.kind) { check(ledger.drive.isEmpty, "Unrelated Drive request") }
        if ![.office, .live, .followUps].contains(item.kind) { check(ledger.web.isEmpty, "Unrelated web request") }
        return (issues, firstOutput)
    }

    private static func document(_ text: String, scanned: Bool) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 550, height: 350)
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 25), .foregroundColor: UIColor.black]
        func drawText() { (text as NSString).draw(at: CGPoint(x: 20, y: 48), withAttributes: attributes) }
        let image = scanned ? UIGraphicsImageRenderer(bounds: bounds).image { context in
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(bounds)
            drawText()
        } : nil
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            if let image { image.draw(in: bounds) } else { drawText() }
        }
    }

    private static func makeMail(amount: Int) -> [GmailMessage] {
        let now = Date(timeIntervalSince1970: 1_797_854_400)
        return [
            GmailMessage(id: "sale", threadId: "sale", subject: "Example Sale", from: "Example Shop",
                         fromName: nil, to: [], body: "Flash sale!", snippet: "", isHTML: false, date: now,
                         isRead: false, labels: ["CATEGORY_PROMOTIONS"], hasAttachments: false),
            GmailMessage(id: "invoice", threadId: "invoice", subject: "Internet invoice", from: "Example Internet",
                         fromName: nil, to: [], body: "Your invoice of $\(amount).50 is due January 15.", snippet: "",
                         isHTML: false, date: now.addingTimeInterval(-60), isRead: false, labels: [],
                         hasAttachments: false)
        ]
    }

    private static func checkedURL(_ request: URLRequest, hosts: Set<String>, ledger: Ledger) throws -> URL {
        guard let url = request.url, url.scheme == "https", let host = url.host, hosts.contains(host) else {
            ledger.denied.append("unregistered host")
            throw RunError(message: "Unexpected fixture destination.")
        }
        return url
    }

    private static func response(_ url: URL, _ body: String) -> (Data, URLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
#endif
