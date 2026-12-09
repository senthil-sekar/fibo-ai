//
//  ConversationRouter.swift
//  Fibo
//
//  Decides how a chat message is answered before any retrieval runs.
//  Greetings and small talk go straight to the model; everything else
//  searches the user's saved records first. Foundation-only so it can be
//  unit-tested without the app.
//

import Foundation

enum ConversationRouter {

    enum Route: Equatable {
        /// Greetings, thanks, "who are you": answer conversationally, no retrieval.
        case smallTalk
        /// Anything else: search personal records, then answer.
        case retrieve
    }

    // MARK: - Routing

    /// Phrases that, alone or chained together ("hi, how are you?"), make up
    /// a small-talk message. Matched against whole normalized tokens.
    private static let smallTalkPhrases: [[String]] = [
        "hi", "hello", "hey", "hiya", "howdy", "yo", "greetings",
        "good morning", "good afternoon", "good evening", "good night", "morning",
        "thanks", "thank you", "thx", "ty", "cheers", "appreciate it",
        "ok", "okay", "cool", "great", "nice", "awesome", "perfect", "got it",
        "bye", "goodbye", "see you", "see you later", "later",
        "how are you", "how are you doing", "how is it going", "hows it going",
        "how's it going", "what's up", "whats up", "sup",
        "who are you", "what are you", "what is your name", "what's your name",
        "whats your name", "what can you do", "what do you do", "help",
        "what is fibo", "what's fibo", "whats fibo",
        "nice to meet you", "pleased to meet you",
    ].map { $0.split(separator: " ").map(String.init) }
    .sorted { $0.count > $1.count }   // longest match first

    /// Words that may decorate small talk without changing its meaning.
    private static let fillers: Set<String> = [
        "there", "fibo", "again", "so", "much", "a", "lot", "very", "buddy",
        "friend", "and", "today", "too", "you", "all", "oh", "well", "um",
    ]

    static func route(_ message: String) -> Route {
        let tokens = normalizedTokens(message)
        guard !tokens.isEmpty else { return .smallTalk }
        return consumesEntirely(tokens) ? .smallTalk : .retrieve
    }

    /// True when the tokens are made up only of small-talk phrases and fillers,
    /// with at least one real phrase (so "you" alone isn't small talk).
    private static func consumesEntirely(_ tokens: [String]) -> Bool {
        var i = 0
        var matchedPhrase = false
        outer: while i < tokens.count {
            for phrase in smallTalkPhrases where i + phrase.count <= tokens.count {
                if Array(tokens[i..<(i + phrase.count)]) == phrase {
                    i += phrase.count
                    matchedPhrase = true
                    continue outer
                }
            }
            if fillers.contains(tokens[i]) {
                i += 1
                continue
            }
            return false
        }
        return matchedPhrase
    }

    // MARK: - Follow-ups

    /// Words that point back at something said earlier.
    private static let anaphora: Set<String> = [
        "it", "its", "that", "this", "those", "these", "them", "they",
        "he", "she", "him", "her", "his", "hers", "their", "there", "then",
    ]

    private static let followUpOpeners: [[String]] = [
        ["what", "about"], ["how", "about"], ["and"], ["also"], ["what", "else"],
        ["why"], ["when"], ["where"], ["who", "else"], ["more"],
    ]

    /// The text to search with. A short, elliptical follow-up ("what about
    /// last week?", "when was that?") is searched together with the previous
    /// user message so retrieval has something to match on.
    static func retrievalQuery(for message: String, previousUserMessage: String?) -> String {
        guard let previous = previousUserMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !previous.isEmpty else { return message }
        let tokens = normalizedTokens(message)
        guard !tokens.isEmpty, tokens.count <= 6 else { return message }

        let refersBack = tokens.contains(where: anaphora.contains)
        let opensAsFollowUp = followUpOpeners.contains { opener in
            tokens.count >= opener.count && Array(tokens.prefix(opener.count)) == opener
        }
        return (refersBack || opensAsFollowUp) ? "\(previous) \(message)" : message
    }

    // MARK: - Normalization

    /// Lowercased word tokens with punctuation and emoji removed.
    /// Apostrophes inside words are kept ("what's").
    static func normalizedTokens(_ text: String) -> [String] {
        let lowered = text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
        var cleaned = ""
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "'" {
                cleaned.unicodeScalars.append(scalar)
            } else {
                cleaned.append(" ")
            }
        }
        return cleaned
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }
}
