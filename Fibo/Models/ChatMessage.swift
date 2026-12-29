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
    var replyToMessageID: UUID? = nil
    var replyToRole: String? = nil
    var replyToSnippet: String? = nil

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
        feedback: String? = nil,
        replyToMessageID: UUID? = nil,
        replyToRole: String? = nil,
        replyToSnippet: String? = nil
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
        self.replyToMessageID = replyToMessageID
        self.replyToRole = replyToRole
        self.replyToSnippet = replyToSnippet
    }

    var replyContext: ChatReplyContext {
        ChatReplyContext(messageID: id, role: role, content: content, timestamp: timestamp)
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
    var isSideChat: Bool? = nil

    var isMainChat: Bool {
        isSideChat != true
    }
    
    init(
        id: UUID = UUID(),
        title: String = "New Conversation",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        summary: String? = nil,
        summaryThroughMessageID: UUID? = nil,
        activeAttachmentIDs: [String]? = nil,
        isSideChat: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.summary = summary
        self.summaryThroughMessageID = summaryThroughMessageID
        self.activeAttachmentIDs = activeAttachmentIDs
        self.isSideChat = isSideChat
    }
}

/// Consolidates older main-chat sessions without removing any message, feedback or source snapshot.
/// Side chats stay separate threads managed by the same assistant with shared cross-chat recall.
@MainActor
enum ContinuousChatStore {
    static let defaultSideChatTitle = "New side chat"
    private static let crossChatMaxCharacters = 900
    private static let crossChatStopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "have", "what", "when", "where",
        "which", "about", "your", "mine", "just", "like", "into", "want", "need", "help",
        "can", "could", "would", "should", "will", "please", "also", "more", "some", "any",
        "are", "was", "were", "has", "had", "did", "does", "not", "but", "our", "you", "fibo",
    ]

    static func resume(in context: ModelContext) throws -> (Conversation, [ChatMessage]) {
        let allConversations = try context.fetch(FetchDescriptor<Conversation>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        let conversations = allConversations.filter(\.isMainChat)
        let sideChatIDs = Set(allConversations.filter { !$0.isMainChat }.map(\.id))
        let allMessages = try context.fetch(FetchDescriptor<ChatMessage>(
            sortBy: [SortDescriptor(\.timestamp)]))
        let messages = allMessages.filter { !sideChatIDs.contains($0.conversationId) }
        let conversation = conversations.first ?? Conversation(title: "Fibo", isSideChat: false)
        if conversations.isEmpty { context.insert(conversation) }
        if conversation.isSideChat == nil { conversation.isSideChat = false }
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

    static func sideChats(in context: ModelContext) throws -> [Conversation] {
        let all = try context.fetch(FetchDescriptor<Conversation>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        return all.filter { !$0.isMainChat && !$0.isDeleted }
    }

    static func messages(for conversation: Conversation, in context: ModelContext) throws -> [ChatMessage] {
        let targetID = conversation.id
        let all = try context.fetch(FetchDescriptor<ChatMessage>(
            predicate: #Predicate<ChatMessage> { $0.conversationId == targetID },
            sortBy: [SortDescriptor(\.timestamp)]))
        return all.filter { !$0.isDetachedFromStore }
    }

    static func createSideChat(title: String = "", in context: ModelContext) throws -> Conversation {
        let cleaned = normalizedTitle(title, fallback: defaultSideChatTitle)
        let conversation = Conversation(title: cleaned, isSideChat: true)
        context.insert(conversation)
        do { try context.save() }
        catch { context.rollback(); throw error }
        return conversation
    }

    static func renameConversation(_ conversation: Conversation, title: String, in context: ModelContext) throws {
        guard !conversation.isMainChat else { return }
        let cleaned = normalizedTitle(title, fallback: defaultSideChatTitle)
        conversation.title = cleaned
        conversation.updatedAt = Date()
        do { try context.save() }
        catch { context.rollback(); throw error }
    }

    static func deleteSideChat(_ conversation: Conversation, in context: ModelContext) throws {
        guard !conversation.isMainChat else { return }
        let targetID = conversation.id
        let existing = try context.fetch(FetchDescriptor<ChatMessage>(
            predicate: #Predicate<ChatMessage> { $0.conversationId == targetID }))
        for message in existing { context.delete(message) }
        context.delete(conversation)
        do { try context.save() }
        catch { context.rollback(); throw error }
    }

    static func suggestedTitle(from firstMessage: String) -> String {
        let singleLine = firstMessage
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !singleLine.isEmpty else { return defaultSideChatTitle }
        let words = singleLine.split(separator: " ").prefix(6).joined(separator: " ")
        let clipped = words.count > 36 ? String(words.prefix(35)).trimmingCharacters(in: .whitespaces) + "…" : words
        return clipped.isEmpty ? defaultSideChatTitle : clipped
    }

    /// Surfaces compact, attributed notes and matching recent turns from other chats
    /// (Main chat and sibling Side chats) so one AI agent stays consistent without silos.
    static func crossChatContext(
        excluding activeConversation: Conversation,
        for query: String,
        in context: ModelContext
    ) throws -> String? {
        let allConversations = try context.fetch(FetchDescriptor<Conversation>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        let others = allConversations.filter { $0.id != activeConversation.id && !$0.isDeleted }
        guard !others.isEmpty else { return nil }

        let queryTokens = Set(ConversationRouter.normalizedTokens(query))
            .filter { $0.count >= 3 && !crossChatStopWords.contains($0) }
        let allMessages = try context.fetch(FetchDescriptor<ChatMessage>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))

        let isGlobalCheck = !queryTokens.isDisjoint(with: [
            "main", "side", "other", "conflict", "conflicts", "earlier", "decided", "agreed", "chat", "chats",
        ])

        var snippets: [(score: Int, updated: Date, line: String)] = []
        for other in others.prefix(8) {
            let label = other.isMainChat ? "Main chat" : "Side chat: \(other.title)"
            var bestScore = 0
            var excerptParts: [String] = []

            if let summary = other.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                let summaryTokens = Set(ConversationRouter.normalizedTokens(summary))
                let overlap = queryTokens.intersection(summaryTokens).count
                if overlap > 0 || isGlobalCheck {
                    bestScore += overlap * 3 + (isGlobalCheck ? 1 : 0)
                    excerptParts.append(String(summary.prefix(240)))
                }
            }

            let threadMessages = allMessages
                .filter { $0.conversationId == other.id && !$0.isDetachedFromStore }
                .prefix(20)
            var matchedTurns: [String] = []
            for message in threadMessages {
                let text = message.content
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let msgTokens = Set(ConversationRouter.normalizedTokens(text))
                let overlap = queryTokens.intersection(msgTokens).count
                let shouldInclude = overlap > 0 || (isGlobalCheck && matchedTurns.isEmpty)
                if shouldInclude {
                    bestScore += overlap * 2
                    let speaker = message.isUser ? "User" : "Fibo"
                    matchedTurns.append("\(speaker): \(String(text.prefix(160)))")
                    if matchedTurns.count >= 2 { break }
                }
            }
            if !matchedTurns.isEmpty {
                excerptParts.append(matchedTurns.reversed().joined(separator: " | "))
            }

            guard !excerptParts.isEmpty else { continue }
            // Keep one compact line per relevant conversation.
            let line = "[\(label)] \(excerptParts.joined(separator: " — "))"
            snippets.append((bestScore, other.updatedAt, line))
        }

        guard !snippets.isEmpty else { return nil }
        let ordered = snippets.sorted { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.updated > rhs.updated
        }
        var total = 0
        var selected: [String] = []
        for item in ordered {
            let line = String(item.line.prefix(340))
            if total + line.count + 1 > crossChatMaxCharacters && !selected.isEmpty { break }
            selected.append(line)
            total += line.count + 1
        }
        return selected.isEmpty ? nil : selected.joined(separator: "\n")
    }

    private static func normalizedTitle(_ raw: String, fallback: String) -> String {
        let trimmed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !trimmed.isEmpty else { return fallback }
        return String(trimmed.prefix(48))
    }
}

// MARK: - Message Role
enum MessageRole: String, Codable {
    case user = "user"
    case assistant = "assistant"
    case system = "system"
}

/// Identifies a specific recent or past chat message that a user is replying to.
struct ChatReplyContext: Sendable, Equatable {
    let messageID: UUID
    let role: String
    let content: String
    let timestamp: Date

    var isUser: Bool { role == MessageRole.user.rawValue }
    var speakerLabel: String { isUser ? "you" : "Fibo" }
    var promptSpeakerLabel: String { isUser ? "User" : "Fibo" }

    var snippet: String {
        let singleLine = content
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard singleLine.count > 120 else { return singleLine }
        return String(singleLine.prefix(119)).trimmingCharacters(in: .whitespaces) + "…"
    }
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
