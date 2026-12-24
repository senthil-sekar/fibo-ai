//
//  ChatMessage.swift
//  Fibo
//
//  SwiftData models for chat messages and conversations
//

import Foundation
import SwiftData

@Model
final class ChatMessage {
    var id: UUID
    var content: String
    var role: String  // "user" or "assistant"
    var timestamp: Date
    var conversationId: UUID
    
    // Context used for RAG
    var contextIds: [String]?  // IDs of retrieved documents
    var contextSnippets: [String]?  // Snippets shown to user
    var contextTitles: [String]?  // Titles of documents
    var contextTypes: [String]?  // Types (email, journal, etc.)
    var contextScores: [Float]?  // Relevance scores
    
    var contextDates: [Date?]?
    var contextData: Data?
    var isReminderReply: Bool?
    var suggestedFollowUps: [String]?

    // Feedback
    var isHelpful: Bool?
    var feedback: String?
    
    init(
        id: UUID = UUID(),
        content: String = "",
        role: String = MessageRole.user.rawValue,
        timestamp: Date = Date(),
        conversationId: UUID = UUID(),
        contextIds: [String]? = nil,
        contextSnippets: [String]? = nil,
        contextTitles: [String]? = nil,
        contextTypes: [String]? = nil,
        contextScores: [Float]? = nil,
        isHelpful: Bool? = nil,
        feedback: String? = nil
    ) {
        self.id = id
        self.content = content
        self.role = role
        self.timestamp = timestamp
        self.conversationId = conversationId
        self.contextIds = contextIds
        self.contextSnippets = contextSnippets
        self.contextTitles = contextTitles
        self.contextTypes = contextTypes
        self.contextScores = contextScores
        self.isHelpful = isHelpful
        self.feedback = feedback
    }
    
    var isUser: Bool {
        role == MessageRole.user.rawValue
    }
    
    var isAssistant: Bool {
        role == MessageRole.assistant.rawValue
    }

    var isDetachedFromStore: Bool {
        isDeleted || (modelContext == nil && persistentModelID.storeIdentifier != nil)
    }
}

@Model
final class Conversation {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool
    var summary: String?
    var summaryThroughMessageID: UUID?
    var activeAttachmentIDs: [String]? = nil
    
    init(
        id: UUID = UUID(),
        title: String = "New Conversation",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        summary: String? = nil,
        summaryThroughMessageID: UUID? = nil,
        activeAttachmentIDs: [String]? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.summary = summary
        self.summaryThroughMessageID = summaryThroughMessageID
        self.activeAttachmentIDs = activeAttachmentIDs
    }
}

/// Consolidates older sessions without removing any message, feedback or source snapshot.
/// All future turns use the same conversation ID, including after restoring a backup.
@MainActor
enum ContinuousChatStore {
    static func resume(in context: ModelContext) throws -> (Conversation, [ChatMessage]) {
        let conversations = try context.fetch(FetchDescriptor<Conversation>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        let messages = try context.fetch(FetchDescriptor<ChatMessage>(
            sortBy: [SortDescriptor(\.timestamp)]))
        let conversation = conversations.first ?? Conversation(title: "Fibo")
        if conversations.isEmpty { context.insert(conversation) }
        if messages.contains(where: { $0.conversationId != conversation.id })
            || conversation.summaryThroughMessageID.map({ id in !messages.contains(where: { $0.id == id }) }) == true {
            conversation.summary = nil
            conversation.summaryThroughMessageID = nil
        }
        for message in messages where message.conversationId != conversation.id {
            message.conversationId = conversation.id
        }
        for previous in conversations where previous.id != conversation.id { context.delete(previous) }
        if let latest = messages.last { conversation.updatedAt = max(conversation.updatedAt, latest.timestamp) }
        do { if context.hasChanges { try context.save() } }
        catch { context.rollback(); throw error }
        return (conversation, messages)
    }
}

// MARK: - Message Role
enum MessageRole: String, Codable {
    case user = "user"
    case assistant = "assistant"
    case system = "system"
}

// MARK: - Suggested Questions
struct ChatFollowUp: Identifiable {
    let label: String
    let prompt: String
    let retriesPreviousRequest: Bool
    let isAction: Bool

    var id: String { prompt }
    var storedValue: String {
        if retriesPreviousRequest { return "RETRY: \(label)" }
        if isAction { return "ACT: \(prompt)" }
        return "ASK: \(prompt)"
    }

    static func isPrediction(_ value: String) -> Bool {
        value.hasPrefix("ASK:") || value.hasPrefix("RETRY:") || value.hasPrefix("ACT:")
    }

    init(label: String, prompt: String, retriesPreviousRequest: Bool = false, isAction: Bool = false) {
        self.label = label
        self.prompt = prompt
        self.retriesPreviousRequest = retriesPreviousRequest
        self.isAction = isAction
    }

    static func predictedAction(from line: String) -> Self? {
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.hasPrefix("ACT:") else { return nil }
        let action = clean.dropFirst("ACT:".count)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”`* "))
        let words = ConversationRouter.normalizedTokens(action)
        guard (5...110).contains(action.count), words.count >= 3,
              !action.contains(where: \.isNewline), !action.contains("://"),
              !action.contains("["), AssistantSafety.refusal(for: action) == nil else { return nil }
        return Self(label: action, prompt: action, isAction: true)
    }

    static func predictedRetry(from line: String) -> Self? {
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.hasPrefix("RETRY:") else { return nil }
        let label = clean.dropFirst("RETRY:".count).trimmingCharacters(in: .whitespaces)
        guard (5...110).contains(label.count), !label.contains(where: \.isNewline),
              !label.contains("://"), AssistantSafety.refusal(for: label) == nil else { return nil }
        return Self(label: label, prompt: label, retriesPreviousRequest: true)
    }

    static let cancel = Self(label: "Cancel", prompt: "Cancel")
    private static let planDay = Self(label: "Plan my day", prompt: "Help me make a simple plan for my day.")
    static let greetingStarters = [
        Self(label: "What can Fibo do?", prompt: "What can you do?"),
        planDay,
    ]
    static let capabilityStarters = [
        planDay,
        Self(label: "Draft a message", prompt: ConversationRouter.draftStarterPrompt),
        Self(label: "Find saved info", prompt: "What do you remember about me?"),
        Self(label: "See a reminder example", prompt: "How do reminders work?"),
    ]

    private static let assistantVoicePrefixes = [
        "can i help with ", "can i help you", "could i help with ", "could i help you",
        "may i help you", "how can i help you", "how may i help you",
        "would you like me to ", "do you want me to ", "what would you like me to ",
    ]
    private static let assistantAddressPatterns = [
        #"\byou (?:want|need|plan|hope|prefer) to\b|\byou(?:'d| would) like to\b|\bwould you like to\b"#,
        #"^(?:what|which|who|when|where|how|why)\b.*\bdo you (?:want|plan|hope|prefer)\b"#,
        #"^are you (?:looking for|interested in)\b"#,
        #"^do you have (?:any )?(?:specific )?(?:goals|objectives|tasks|preferences)\b"#,
        #"^(?:what|which)\b.*\byour\b.*\b(?:priorities|goals|tasks|objectives|plans|availability|preferences)\b"#,
    ]
    static func generated(from output: String, excludingOriginalQuestion original: String? = nil,
                          excludingAssistantReply answer: String? = nil) -> [Self] {
        guard output.utf8.count <= 4_000 else { return [] }
        let lines = (try? JSONDecoder().decode([String].self, from: Data(output.utf8)))
            ?? output.components(separatedBy: .newlines)
        var seen: Set<String> = []
        var suggestions: [Self] = []
        let originalTokens = original.map(ConversationRouter.normalizedTokens)
        let answeredQuestions = (answer ?? "").components(separatedBy: "?").dropLast().map {
            " " + ConversationRouter.normalizedTokens($0).joined(separator: " ")
        }
        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            guard !trimmedLine.hasPrefix("RETRY:"), !trimmedLine.hasPrefix("ACT:") else { continue }
            let question = line.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"^(?:[-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^ASK:\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^(?:user\s+)?(?:follow[- ]?up\s+)?(?:question|suggestion)(?:\s+\d+)?\s*:\s*"#,
                                      with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”`* "))
            let words = ConversationRouter.normalizedTokens(question)
            let normalized = words.joined(separator: " ")
            guard question.hasSuffix("?"), question.count <= 110, (3...16).contains(words.count),
                  !question.contains(where: \.isNewline), !question.contains("://"), !question.contains("["),
                  AssistantSafety.refusal(for: question) == nil,
                  !assistantVoicePrefixes.contains(where: normalized.hasPrefix),
                  !assistantAddressPatterns.contains(where: { normalized.range(of: $0, options: .regularExpression) != nil }),
                  !answeredQuestions.contains(where: { $0.hasSuffix(" " + normalized) }),
                  normalized.range(of: #"^(what|which|who|when|where|how|why)\b.*\bdo i (want|intend|mean|prefer)\b"#,
                                   options: .regularExpression) == nil,
                  !normalized.contains("when i m asked"),
                  !normalized.contains("when i am asked"),
                  !normalized.hasPrefix("how do i know the answer is"),
                  originalTokens.map({ words != $0 }) ?? true,
                  !["can you explain more", "can you tell me more", "can you give an example", "what should i do next"].contains(normalized),
                  seen.insert(normalized).inserted else { continue }
            suggestions.append(Self(label: question, prompt: question))
            if suggestions.count == 3 { break }
        }
        return suggestions
    }

}

struct SuggestedQuestion: Identifiable {
    let id = UUID()
    let question: String
    let category: String
    let icon: String
    
    static let defaults: [SuggestedQuestion] = [
        SuggestedQuestion(
            question: "Remember that I prefer concise replies",
            category: "Memory",
            icon: "brain"
        ),
        SuggestedQuestion(
            question: "Remind me daily at 9am to plan my day",
            category: "Schedule",
            icon: "calendar.badge.clock"
        ),
        SuggestedQuestion(
            question: "Add Swift to my skills",
            category: "Profile",
            icon: "star.fill"
        ),
        SuggestedQuestion(
            question: "Journal: Today I wrapped up a big milestone",
            category: "Journal",
            icon: "book.fill"
        ),
        SuggestedQuestion(
            question: "What's due today?",
            category: "Today",
            icon: "checklist"
        ),
        SuggestedQuestion(
            question: "What do you remember about me?",
            category: "Recall",
            icon: "sparkles"
        )
    ]
}

// MARK: - Chat Context
struct ChatContext: Codable {
    let documentId: String
    let documentType: String  // "journal" or "profile"
    let title: String
    let snippet: String
    let relevanceScore: Float
    let date: Date?
    var sourceVersion: String? = nil
    var chunkID: String? = nil
}
