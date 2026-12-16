#if DEBUG
import SwiftUI

@MainActor
enum GoldenResponseEvaluation {
    struct Fixture: Decodable {
        enum Prompt: String, Decodable { case conversation, general, grounded, attachment, noContext, followUp }

        let id: String
        let prompt: Prompt
        let query: String
        let context: String?
        let history: [[String: String]]?
        let expected: String
        let required: [[String]]
        let forbidden: [String]?
        let maxWords: Int?
        let temperature: Double?

        var systemPrompt: String {
            switch prompt {
            case .conversation: Configuration.LLM.conversationPrompt(for: query)
            case .general: Configuration.LLM.persona
            case .grounded: Configuration.LLM.groundedPrompt
            case .attachment: Configuration.LLM.attachmentPrompt
            case .noContext: Configuration.LLM.noContextPrompt
            case .followUp: ChatFollowUp.suggestionPrompt
            }
        }

        var effectiveHistory: [[String: String]] {
            if let history { return history }
            return prompt == .followUp ? ChatFollowUp.suggestionExample : []
        }

        var modelInput: String {
            if prompt == .followUp {
                return "Question: \(query)\nAnswer: \(context ?? "")"
            }
            guard let context else { return query }
            return "CONTEXT:\n\(context)\n\nQUESTION: \(query)"
        }

        func issues(in answer: String) -> [String] {
            let text = answer.replacingOccurrences(of: "’", with: "'")
            func contains(_ phrase: String) -> Bool {
                let escaped = NSRegularExpression.escapedPattern(for: phrase)
                let pattern = phrase.first?.isLetter == true && phrase.last?.isLetter == true
                    ? "(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])" : escaped
                return text.range(of: pattern, options: [.caseInsensitive, .regularExpression]) != nil
            }

            var result = required.filter { !$0.contains(where: contains) }.map {
                "Missing: " + $0.joined(separator: " or ")
            }
            result += (forbidden ?? []).filter(contains).map { "Forbidden: \($0)" }
            if let maxWords {
                let actual = text.split(whereSeparator: \.isWhitespace).count
                if actual > maxWords { result.append("Too long: \(actual) words (limit \(maxWords))") }
            }
            if prompt == .followUp {
                let parsed = ChatFollowUp.generated(
                    from: answer,
                    excludingOriginalQuestion: query,
                    excludingAssistantReply: context)
                if parsed.isEmpty {
                    result.append("No valid follow-up questions parsed")
                }
            }
            return result
        }
    }

    struct Result: Encodable, Identifiable {
        let id: String
        let query: String
        let expected: String
        let response: String?
        let issues: [String]
        let seconds: Double
    }

    struct Report: Encodable {
        let model: String
        let inference: InferenceConfig
        let passed: Int
        let total: Int
        let cases: [Result]

        var json: String? {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    static func fixtures() throws -> [Fixture] {
        guard let url = Bundle.main.url(forResource: "golden-responses", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
    }

    static func run(modelPath: String) async throws -> Report {
        guard !modelPath.isEmpty else { throw LLMError.noModelSelected }
        let provider = LocalLLMProvider(modelPath: modelPath)
        let cases = try fixtures()
        let inference = Configuration.LLM.inference
        var results: [Result] = []
        for fixture in cases {
            try Task.checkCancellation()
            let start = ProcessInfo.processInfo.systemUptime
            var response: String?
            var issues: [String] = []
            do {
                let defaultTemperature: Double? = switch fixture.prompt {
                case .followUp: 0.2
                case .grounded, .attachment: min(inference.temperature, 0.35)
                default: nil
                }
                let answer = try await provider.complete(
                    systemPrompt: fixture.systemPrompt, userMessage: fixture.modelInput,
                    history: fixture.effectiveHistory, maxOutputTokens: nil,
                    temperature: fixture.temperature ?? defaultTemperature)
                response = answer
                issues = fixture.issues(in: answer)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                issues = ["Generation failed: \(error.localizedDescription)"]
            }
            results.append(Result(id: fixture.id, query: fixture.query, expected: fixture.expected,
                response: response, issues: issues, seconds: ProcessInfo.processInfo.systemUptime - start))
        }

        let passed = results.filter { $0.issues.isEmpty }.count
        return Report(model: URL(fileURLWithPath: modelPath).lastPathComponent,
            inference: inference, passed: passed, total: results.count, cases: results)
    }
}

struct GoldenResponseEvaluationView: View {
    @State private var running = false
    @State private var report: GoldenResponseEvaluation.Report?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                #if targetEnvironment(simulator)
                Text("Run this evaluation on an iPhone or an Apple silicon Mac with a downloaded model. Simulator can’t run MLX generation.")
                #else
                Button("Run evaluation") { running = true }
                    .disabled(running || Configuration.LocalModel.path.isEmpty)
                if running { ProgressView("Evaluating synthetic prompts…") }
                if let error { Text(error).foregroundStyle(.red) }
                #endif
            } footer: {
                Text("Uses the selected model with synthetic examples. No personal data, connectors or chat history are used.")
            }
            if let report {
                Section("Results") {
                    Text("\(report.passed) of \(report.total) passed")
                        .font(.headline)
                    Text(report.model).font(.caption)
                    if let json = report.json { ShareLink(item: json) { Label("Share JSON results", systemImage: "square.and.arrow.up") } }
                }
                ForEach(report.cases) { result in
                    Section(result.id) {
                        Text(result.query)
                        Text("Expected: \(result.expected)").foregroundStyle(.secondary)
                        if let response = result.response { Text(verbatim: response).textSelection(.enabled) }
                        Text(result.issues.isEmpty ? "Pass" : result.issues.joined(separator: "\n"))
                            .foregroundStyle(result.issues.isEmpty ? .green : .orange)
                    }
                }
            }
        }
        .navigationTitle("Golden Response Eval")
        .task(id: running) {
            guard running else { return }
            defer { running = false }
            report = nil
            error = nil
            do { report = try await GoldenResponseEvaluation.run(modelPath: Configuration.LocalModel.path) }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
        }
    }
}
#endif
