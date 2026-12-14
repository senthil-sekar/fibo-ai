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
    var activeAttachmentIDs: [String]? = nil
    
    init(
        id: UUID = UUID(),
        title: String = "New Conversation",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        summary: String? = nil,
        activeAttachmentIDs: [String]? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.summary = summary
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
struct SuggestedQuestion: Identifiable {
    let id = UUID()
    let question: String
    let category: String
    let icon: String
    
    static let defaults: [SuggestedQuestion] = [
        SuggestedQuestion(
            question: "What are my top skills?",
            category: "Skills",
            icon: "star.fill"
        ),
        SuggestedQuestion(
            question: "Summarize my career journey",
            category: "Career",
            icon: "briefcase.fill"
        ),
        SuggestedQuestion(
            question: "What were my goals this year?",
            category: "Goals",
            icon: "target"
        ),
        SuggestedQuestion(
            question: "What makes me unique?",
            category: "Personal",
            icon: "person.fill"
        ),
        SuggestedQuestion(
            question: "What have I learned recently?",
            category: "Learning",
            icon: "book.fill"
        ),
        SuggestedQuestion(
            question: "What are my happiest memories?",
            category: "Memories",
            icon: "heart.fill"
        ),
        SuggestedQuestion(
            question: "Am I qualified for a senior developer role?",
            category: "Career",
            icon: "checkmark.seal.fill"
        ),
        SuggestedQuestion(
            question: "What patterns do you see in my journal?",
            category: "Insights",
            icon: "chart.line.uptrend.xyaxis"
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
