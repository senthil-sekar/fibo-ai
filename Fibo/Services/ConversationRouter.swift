//
//  ConversationRouter.swift
//  Fibo
//
//  Decides how a chat message is answered before any retrieval runs.
//  General questions skip personal retrieval; follow-ups retain the latest topic.
//  Questions about personal records use retrieval. Foundation-only so it can be
//  unit-tested without the app.
//

import Foundation

struct DriveReadRequest {
    let terms: [String]
    let comparesFiles: Bool

    static func mentionsDrive(_ message: String) -> Bool {
        message.range(of: #"\b(?:google drive|my drive|(?:in|on|from|search|check)\s+drive)\b"#,
                      options: [.regularExpression, .caseInsensitive]) != nil
    }

    init(terms: [String], comparesFiles: Bool = false) {
        self.terms = Array(terms.prefix(6)).map { String($0.prefix(64)) }
        self.comparesFiles = comparesFiles
    }

    static func requestsComparison(_ text: String) -> Bool {
        !Set(ConversationRouter.normalizedTokens(text)).isDisjoint(with: ["compare", "contrast", "versus", "difference", "differences"])
    }

    static func expandSearchTerms(_ tokens: [String]) -> [String] {
        var expanded: [String] = []
        for token in tokens {
            let lower = token.lowercased()
            let additions: [String]
            switch lower {
            case "birthday", "bday", "birthdate", "born":
                additions = [token, "birth", "dob"]
            case "mom", "mother":
                additions = [token, lower == "mom" ? "mother" : "mom"]
            case "dad", "father":
                additions = [token, lower == "dad" ? "father" : "dad"]
            case "passport", "license", "visa":
                additions = [token]
            default:
                additions = [token]
            }
            for item in additions where !expanded.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) {
                expanded.append(item)
            }
        }
        return Array(expanded.prefix(6)).map { String($0.prefix(64)) }
    }

    static func subjectTerms(from terms: [String]) -> [String] {
        let genericDocWords: Set<String> = [
            "birthday", "birth", "bday", "birthdate", "dob", "born",
            "passport", "license", "licence", "driver", "driving", "visa", "id",
            "resume", "cv", "tax", "taxes", "receipt", "invoice", "bill", "statement",
            "insurance", "policy", "certificate", "form", "contract", "letter",
            "scan", "copy", "photo", "image", "pdf", "doc", "docs", "file", "folder",
        ]
        return terms.filter { !genericDocWords.contains($0.lowercased()) }
    }

    static func followUp(for message: String, previousUserMessages: [String]) -> DriveReadRequest? {
        guard !ConversationRouter.isExplicitSearchRequest(message) else { return nil }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        // Match corrections/refinements like "These are my spouses, find my moms" or "Not mine, check my mom's".
        let isRefinement = lower.range(
            of: #"\b(?:these are|that'?s|thats|not)\b.{0,35}\b(?:mine|my|spouse'?s?|wife'?s?|husband'?s?|wrong|other|find|check|search|mom'?s?|mother'?s?|dad'?s?|father'?s?|sister'?s?|brother'?s?)\b|\b(?:find|check|search)\s+(?:for\s+)?(?:my|her|his)\b"#,
            options: .regularExpression
        ) != nil
        guard isRefinement else { return nil }
        guard let priorDrivePrompt = previousUserMessages.reversed().first(where: Self.mentionsDrive),
              let prior = DriveReadRequest(priorDrivePrompt) else { return nil }
        let newPersonWords = Self.extractRelationshipTerms(from: trimmed)
        let priorDocWords = prior.terms.filter { term in
            !["mom", "mother", "dad", "father", "wife", "husband", "spouse", "brother", "sister", "son", "daughter"].contains(term.lowercased())
        }
        let combined = Self.expandSearchTerms(newPersonWords + priorDocWords)
        guard !combined.isEmpty else { return nil }
        return DriveReadRequest(terms: combined, comparesFiles: Self.requestsComparison(trimmed) || prior.comparesFiles)
    }

    private static func extractRelationshipTerms(from lower: String) -> [String] {
        var found: [String] = []
        let mappings: [(String, String)] = [
            (#"\b(?:mom|moms|mom's|mother|mother's)\b"#, "mom"),
            (#"\b(?:dad|dads|dad's|father|father's)\b"#, "dad"),
            (#"\b(?:wife|wife's)\b"#, "wife"),
            (#"\b(?:husband|husband's)\b"#, "husband"),
            (#"\b(?:spouse|spouse's|spouses)\b"#, "spouse"),
            (#"\b(?:sister|sister's)\b"#, "sister"),
            (#"\b(?:brother|brother's)\b"#, "brother"),
            (#"\b(?:son|son's)\b"#, "son"),
            (#"\b(?:daughter|daughter's)\b"#, "daughter"),
        ]
        // Prefer the corrected target after "find", "check", "not ... ," or "search" when present.
        let focus = lower.range(of: #"\b(?:find|check|search|instead|for)\b(.*)$"#, options: .regularExpression)
            .map { String(lower[$0]) } ?? lower
        for (pattern, canonical) in mappings {
            if focus.range(of: pattern, options: .regularExpression) != nil {
                found.append(canonical)
            }
        }
        if found.isEmpty {
            for (pattern, canonical) in mappings where lower.range(of: pattern, options: .regularExpression) != nil {
                found.append(canonical)
            }
        }
        return found
    }

    init?(_ message: String) {
        guard Self.mentionsDrive(message), !ConversationRouter.isExplicitSearchRequest(message) else { return nil }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .regularExpression]
        guard text.range(of: #"\b(?:search|find|show|open|read|summari[sz]e|compare|check|look|list|latest|recent|what|which|extract|scrap(?:e)?|get|tell|give|has)\b"#, options: options) != nil,
            text.range(of: #"^(?:(?:please|can you|could you|would you)\s+)*(?:connect|disconnect|upload|delete|remove|rename|move|share|schedule|remind)\b|^how (?:do|can|does|should)\b|^(?:what is|what's)\s+google drive[?!.]*$"#, options: options) == nil
        else { return nil }
        let withoutSource = text.replacingOccurrences(
            of: #"\b(?:google drive|my drive|(?:in|on|from|search|check)\s+drive)\b"#, with: " ", options: options)
        let filler: Set<String> = [
            "a", "an", "the", "my", "me", "i", "we", "us", "our", "in", "on", "from", "for", "can", "could", "would",
            "will", "should", "may", "might", "please", "you", "your", "her", "his", "their", "about", "what", "does",
            "do", "did", "say", "show", "find", "search", "check", "look", "up", "read", "open", "list", "summarize",
            "summarise", "summary", "of", "and", "or", "to", "compare", "give", "tell", "get", "see", "have", "has",
            "had", "was", "were", "are", "is", "want", "need", "know", "original", "doc", "docs", "folder", "folders",
            "file", "files", "document", "documents", "pdf", "data", "content", "contents", "info", "information",
            "details", "extract", "scrap", "scrape", "recent", "recently", "latest", "last", "modified", "today", "any",
            "some", "all", "this", "that", "there", "here", "where", "when", "who", "which", "how", "why", "reply",
            "back", "with",
        ]
        let nameOrTopic = withoutSource.split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map { token -> String in
                let raw = String(token)
                let lower = raw.lowercased()
                if lower.hasSuffix("'s") { return String(raw.dropLast(2)) }
                if lower == "moms" || lower == "dads" { return String(raw.dropLast()) }
                return raw
            }
            .filter { !$0.isEmpty && !filler.contains($0.lowercased()) }
        terms = Self.expandSearchTerms(nameOrTopic)
        comparesFiles = Self.requestsComparison(text)
    }
}

/// Turns a mailbox question into Gmail search terms without sending the chat,
/// assistant history, or local records to a query planner.
struct GmailReadRequest {
    let query: String
    let limit: Int
    let isLatestLookup: Bool
    let isInboxOverview: Bool
    let filtersInboxNoise: Bool
    let resummarize: Bool
    let primaryOnly: Bool
    let listPrimary: Bool
    let listUnread: Bool
    var canAnswerWithoutModel: Bool { isLatestLookup || listPrimary || listUnread }
    let since: Date?
    let until: Date?
    var fetchLimit: Int { filtersInboxNoise ? limit + 4 : limit }

    // Accept common transpositions and missing letters only in a complete inbox request.
    private static func isOverview(_ message: String) -> Bool {
        contains(
            #"^(?:(?:please|can you|could you|would you|fibo)[ ,:]+)*(?:check|re-?summari[sz]e|summari[sz]e|catch me up on|what['’]s new in|what is new in)\s+(?:all\s+)?(?:my|the)\s+(?:inbox|(?:recent\s+|primary\s+)?(?:g-?mail|(?:e-?mail|emal|emial|emai)s?))(?:\s+(?:from\s+)?(?:today|yesterday|this week|last week))?(?:\s+again)?(?:,?\s+(?:including|include)\s+(?:promotions|everything))?(?:\s+please)?[?!.]*$"#,
            in: message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func mentionsMailbox(_ message: String) -> Bool {
        message.range(of: #"\b(?:g-?mail|e-?mails?|inbox|mailbox)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || isOverview(message)
    }

    init?(matchingTerms terms: [String], limit: Int = 4) {
        var cleaned: [String] = []
        for raw in terms {
            let term = Self.searchTerm(raw)
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            guard term.count >= 2 else { continue }
            let formatted = term.contains(" ") ? "\"\(term)\"" : term
            if !cleaned.contains(where: { $0.caseInsensitiveCompare(formatted) == .orderedSame }) {
                cleaned.append(formatted)
            }
            if cleaned.count >= 6 { break }
        }
        guard !cleaned.isEmpty else { return nil }
        let grouped = cleaned.count == 1 ? cleaned[0] : "(\(cleaned.joined(separator: " OR ")))"
        self.query = grouped
        self.limit = min(max(limit, 1), 5)
        self.isLatestLookup = false
        self.isInboxOverview = false
        self.filtersInboxNoise = false
        self.resummarize = false
        self.primaryOnly = false
        self.listPrimary = false
        self.listUnread = false
        self.since = nil
        self.until = nil
    }

    init?(_ message: String, previous: String? = nil, now: Date = Date(), calendar: Calendar = .current) {
        let shortFilter = Self.contains(
            #"^(?:only |just )?(?:the )?primary(?: only| ones)?$"#,
            in: ConversationRouter.normalizedTokens(message).joined(separator: " "))
        let prior = shortFilter || message.localizedCaseInsensitiveContains("primary")
            ? previous.flatMap { Self($0, now: now, calendar: calendar) } : nil
        if shortFilter && prior == nil { return nil }
        let prompt = shortFilter ? "Show my primary emails" : message.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = prompt.lowercased()
        primaryOnly = Self.contains(#"\bprimary\s+(?:e-?mails?|inbox|mailbox)\b|\bin(?: the| my)? primary(?: tab)?[?!.]*$"#, in: text)
        guard Self.mentionsMailbox(text), !ConversationRouter.isExplicitSearchRequest(text),
            primaryOnly || Self.contains(#"\b(my|gmail|inbox|mailbox|last|latest|recent|unread|unopened|today|yesterday|received|got)\b"#, in: text)
                || Self.contains(#"\b(find|search|show|read|check|summari[sz]e)\b"#, in: text),
            !Self.contains(#"^(?:(?:please|can you|could you|would you|fibo)[ ,:]+)*(?:send|write|compose|draft|reply|respond|forward|delete|remove|forget|archive|trash|label|mark|unsubscribe|connect|disconnect|sync|import|remind|schedule)\b"#, in: text),
            !Self.contains(#"\b(how (?:do|can|does|should)|what is an?|what's an?)\b"#, in: text),
            !Self.contains(#"\b(?:g-?mail|e-?mail)\s+(?:address|account|settings|password|app|api)\b"#, in: text),
            !Self.contains(#"\b(saved|offline|local)\s+(?:e-?mails?|inbox|mailbox)\b"#, in: text)
        else { return nil }

        listPrimary = primaryOnly && Self.contains(
            #"^(?:(?:please|can you|could you|fibo)[ ,:]+)*(?:(?:get|show|list|give|fetch|find)(?: me)? )?(?:(?:my|the|only|just|unread|recent|latest) )*primary (?:e-?mails?|inbox|mailbox)(?: (?:only|today|yesterday|this week|last week))?[?!.]*$"#,
            in: text)
        let inherited = listPrimary && !Self.contains(#"\b(?:today|yesterday|week)\b"#, in: text) ? prior : nil
        var start = inherited?.since
        var end = inherited?.until
        let today = calendar.startOfDay(for: now)
        if Self.contains(#"\byesterday\b"#, in: text) {
            start = calendar.date(byAdding: .day, value: -1, to: today)
            end = today
        } else if Self.contains(#"\btoday\b"#, in: text) {
            start = today
            end = calendar.date(byAdding: .day, value: 1, to: today)
        } else if Self.contains(#"\bthis week\b"#, in: text) {
            start = calendar.dateInterval(of: .weekOfYear, for: now)?.start
        } else if Self.contains(#"\blast week\b"#, in: text),
                  let week = calendar.dateInterval(of: .weekOfYear, for: now) {
            start = calendar.date(byAdding: .weekOfYear, value: -1, to: week.start)
            end = week.start
        }
        since = start
        until = end
        isInboxOverview = Self.isOverview(text)
        resummarize = Self.contains(
            #"\b(?:re-?summari[sz]e|from scratch|already summari[sz]ed)\b|\bagain[?!.]*$"#, in: text)
        filtersInboxNoise = isInboxOverview && !Self.contains(
            #"\ball (?:my|the)\b|\b(?:including|include) (?:promotions|everything)\b"#, in: text)
        // Identifying the latest message is a lookup, not a request to summarize its body.
        isLatestLookup = Self.contains(
            #"^(?:(?:please|fibo)[ ,:]+)*(?:(?:what is|what['’]s|show me|find|which is|tell me)\s+)?(?:my|the)\s+(?:last|latest|newest|most recent)\s+(?:e-?mail|gmail message)[?!.]*$"#,
            in: text)

        var filters: [String] = []
        var hasCustomTopicOrSender = false
        // Gmail date strings default to Pacific time; seconds apply the user's calendar instead.
        if let start { filters.append("after:\(Int(start.timeIntervalSince1970))") }
        if let end { filters.append("before:\(Int(end.timeIntervalSince1970))") }
        if Self.contains(#"\b(?:unread|unopened)\b"#, in: text) || inherited?.query.split(separator: " ").contains("is:unread") == true {
            filters.append("is:unread")
        }
        if Self.contains(#"\bstarred\b"#, in: text) { filters.append("is:starred") }
        if isInboxOverview {
            filters.append("in:inbox")
            if filtersInboxNoise {
                filters.append("category:primary")
                if start == nil && end == nil {
                    filters.append("newer_than:7d")
                }
            }
        } else if primaryOnly {
            filters += ["in:inbox", "category:primary"]
        } else if Self.contains(#"\bsent (?:mail|e-?mails?)\b|\be-?mails? (?:that )?i sent\b"#, in: text) {
            filters.append("in:sent")
        } else if Self.contains(#"\binbox\b"#, in: text) {
            filters.append("in:inbox")
        }

        // Explicit Gmail syntax is passed through only after an explicit Gmail search command.
        if let raw = Self.capture(#"\bsearch\s+g-?mail\s*:\s*(.+)$"#, in: prompt) {
            filters.append(raw)
            hasCustomTopicOrSender = true
        } else {
            if let sender = Self.capture(#"\bfrom\s+(?!(?:today|yesterday|this week|last week)\b)(.+?)(?=\s+(?:about|regarding|today|yesterday|this week|last week)\b|[?!]|$)"#, in: prompt) {
                let term = Self.searchTerm(sender)
                if !term.isEmpty {
                    filters.append("from:\"\(term)\"")
                    hasCustomTopicOrSender = true
                }
            }
            let topic = Self.capture(#"\b(?:about|regarding|search\s+(?:my\s+)?(?:g-?mail|inbox|mailbox|e-?mails?)\s+for)\s+(.+?)(?=\s+(?:from|today|yesterday|this week|last week)\b|[?!]|$)"#, in: prompt)
                ?? (primaryOnly ? nil : Self.capture(#"\b(?:find|show|search for)\s+(?:me\s+)?(?:my\s+)?(?!(?:the|last|latest|recent|unread|unopened|starred|sent|all|any)\b)(.+?)\s+e-?mails?\b"#, in: prompt))
            if let topic {
                let words = Self.searchTerm(topic).split(whereSeparator: \.isWhitespace)
                if !words.isEmpty {
                    filters += words.prefix(8).map { "\"\($0)\"" }
                    hasCustomTopicOrSender = true
                }
            }
            if filters.isEmpty {
                filters.append("in:inbox")
            } else if !filters.contains("in:sent") && !filters.contains("in:inbox") {
                filters += ["-in:sent", "-in:drafts"]
            }
        }
        query = filters.joined(separator: " ")
        listUnread = !isInboxOverview && !primaryOnly && !isLatestLookup && !hasCustomTopicOrSender && filters.contains("is:unread")

        let count = Self.capture(#"\b(?:last|latest|recent|first)\s+(\d{1,3})\s+(?:g-?mail|e-?mails?|messages?)\b"#, in: text).flatMap(Int.init)
        let singular = Self.contains(#"\b(?:last|latest|newest|most recent)\s+(?:e-?mail|message)\b"#, in: text)
        limit = count.map { min(max($0, 1), 5) } ?? (singular ? 1 : isInboxOverview ? 8 : 5)
    }

    private static func contains(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range].prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func searchTerm(_ value: String) -> String {
        value.replacingOccurrences(of: #"[^\p{L}\p{N}@._+\-\s]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum ConversationRouter {

    enum Route: Equatable {
        /// Greetings, thanks, "who are you": answer conversationally, no retrieval.
        case smallTalk
        case general
        /// Drafting and editing use the user's instructions rather than automatic search.
        case writing
        case followUp
        /// Questions about the user's saved information.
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
        "cancel", "never mind", "nevermind", "stop", "no thanks", "nope", "forget it",
        "bye", "goodbye", "see you", "see you later", "later",
        "how are you", "how are you doing", "how is it going", "hows it going",
        "how's it going", "what's up", "whats up", "sup",
        "who are you", "what are you", "what is your name", "what's your name",
        "whats your name", "what can you do", "what do you do", "help",
        "how can you help", "how can you help me", "can you help me",
        "thank you for your help", "thanks for your help",
        "what is fibo", "what's fibo", "whats fibo",
        "nice to meet you", "pleased to meet you",
        "what are you doing", "what are doing you", "what you doing", "are you busy",
    ].map { $0.split(separator: " ").map(String.init) }
    .sorted { $0.count > $1.count }   // longest match first

    /// Words that may decorate small talk without changing its meaning.
    private static let fillers: Set<String> = [
        "there", "fibo", "again", "so", "much", "a", "lot", "very", "buddy",
        "friend", "assistant", "and", "today", "too", "you", "all", "oh", "well", "um",
    ]

    static func route(_ message: String) -> Route {
        let tokens = normalizedTokens(message)
        guard !tokens.isEmpty else { return .smallTalk }
        if consumesEntirely(tokens) { return .smallTalk }
        let text = tokens.joined(separator: " ")
        if isWritingRequest(text) { return .writing }
        if ["continue", "go on", "tell me more", "more", "explain more", "why", "basics"].contains(text)
            || (tokens.contains(where: anaphora.contains) && tokens.count <= 8)
            || ["near me", "for me", "where i live", "where i work"].contains(where: text.contains) {
            return .followUp
        }
        let words = Set(tokens)
        if words.contains("my") || words.contains("mine") || isActionRequest(message)
            || ["what did i", "where did i", "when did i", "what have i", "what were the"].contains(where: text.hasPrefix) {
            return .retrieve
        }
        return .general
    }

    static func directReply(for message: String, now: Date = Date()) -> String? {
        if isGreeting(message) { return "Hi! What would you like to work on?" }
        if isCapabilitiesQuestion(message) {
            return "I can help you plan your day, draft or edit writing, find things you've saved, and set reminders. What would you like to try?"
        }
        if isDraftStarter(message) { return draftIntakeReply }
        if let answer = arithmeticReply(for: message) { return answer }
        let query = normalizedTokens(message).joined(separator: " ")
        switch query {
        case "what time is it", "what time is it now", "what time is it right now",
             "what's the current time", "what is the current time", "what's the time", "what is the time":
            return "It’s \(now.formatted(date: .omitted, time: .shortened)) on your device."
        case "what day is it", "what day is it today", "what day of the week is it", "what day of the week is today":
            return "Today is \(now.formatted(.dateTime.weekday(.wide)))."
        case "what's today's date", "what is today's date", "today's date",
             "what's the date", "what is the date", "what's the date today", "what is the date today",
             "current date", "what's today date", "what is today date":
            return "Today is \(now.formatted(date: .complete, time: .omitted))."
        case "what's today's date and time", "what is today's date and time", "today's date and time",
             "what's the date and time", "what is the date and time", "date and time",
             "current date and time", "what's today date and time", "what is today date and time":
            return "It’s \(now.formatted(date: .complete, time: .shortened)) on your device."
        case "stop", "stop checking", "stop now", "halt":
            return "Stopped."
        default:
            break
        }
        if query == "how do reminders work" {
            return "Tell me what to remind you about and when, for example: Remind me tomorrow at 9 AM to water the plants. I’ll show you the details and ask you to confirm before saving."
        }
        let text = normalizedTokens(message).filter { !["fibo", "hey", "hi", "now", "right"].contains($0) }.joined(separator: " ")
        if ["what are you doing", "what are doing you", "what you doing", "are you busy"].contains(text) {
            return "I'm here with you, ready to help. Want to chat, work through a question, or get something done?"
        }
        return nil
    }

    static func isWakeScheduleQuestion(_ message: String) -> Bool {
        let query = normalizedTokens(message).joined(separator: " ")
        return query.range(of: #"^(?:(?:what time|when) (?:will|do) i wake up(?: (?:every day|every morning|daily|on weekdays))?|what(?:'s| is) my (?:(?:daily|recurring|usual) )?wake up (?:time|reminder|schedule))$"#,
                           options: .regularExpression) != nil
    }

    static func isSimpleMathQuery(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.range(of: #"\d"#, options: .regularExpression) != nil else { return false }
        return trimmed.range(
            of: #"^(?:(?:what(?:'s| is)|calculate|compute|evaluate|solve)\s+)?[-+]?\d+(?:\.\d+)?(?:\s*(?:\+|-|\*|x|×|/|÷|plus|minus|times|divided by)\s*[-+]?\d+(?:\.\d+)?)+[\s?=]*$"#,
            options: .regularExpression
        ) != nil
    }

    private static func arithmeticReply(for message: String) -> String? {
        let query = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pattern = #"^(?:(?:what(?:'s|’s| is)|calculate|compute|evaluate|solve)\s+)?([+-]?[0-9]+(?:\.[0-9]+)?)\s*(\+|-|\*|x|×|/|÷|plus|minus|times|divided by)\s*([+-]?[0-9]+(?:\.[0-9]+)?)[\s?=]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: query, range: NSRange(query.startIndex..., in: query)) else { return nil }
        let parts = (1...3).compactMap { Range(match.range(at: $0), in: query).map { String(query[$0]) } }
        let locale = Locale(identifier: "en_US_POSIX")
        guard parts.count == 3, var left = Decimal(string: parts[0], locale: locale),
              var right = Decimal(string: parts[2], locale: locale) else { return nil }

        var result = Decimal.zero
        let error: Decimal.CalculationError
        switch parts[1] {
        case "+", "plus": error = NSDecimalAdd(&result, &left, &right, .plain)
        case "-", "minus": error = NSDecimalSubtract(&result, &left, &right, .plain)
        case "*", "x", "×", "times": error = NSDecimalMultiply(&result, &left, &right, .plain)
        default:
            guard right != .zero else { return "Division by zero is undefined." }
            error = NSDecimalDivide(&result, &left, &right, .plain)
        }
        guard error == .noError || error == .lossOfPrecision else { return nil }
        return NSDecimalNumber(decimal: result).description(withLocale: Locale.current)
    }

    static func isDayPlanRequest(_ message: String) -> Bool {
        let query = normalizedTokens(message).joined(separator: " ")
        return [
            "plan my day",
            "help me plan my day",
            "make a plan for my day",
            "make a simple plan for my day",
            "help me make a plan for my day",
            "help me make a simple plan for my day",
            "plan today",
            "what should i do today",
        ].contains(query)
    }

    static let draftStarterPrompt = "Help me draft a short message."
    static let draftIntakeReply = "Sure — who’s it for, and what would you like to say?"

    static func isDraftStarter(_ message: String) -> Bool {
        ["help me draft a short message", "draft a message", "help me write a message",
         "help me draft a short message first ask who it's for and what i want to say"]
            .contains(normalizedTokens(message).joined(separator: " "))
    }

    private static func isWritingRequest(_ normalizedText: String) -> Bool {
        let prefixes = ["help me ", "can you ", "could you ", "please "]
        var request = normalizedText
        while let prefix = prefixes.first(where: request.hasPrefix) {
            request = String(request.dropFirst(prefix.count))
        }
        let commands = ["draft ", "write ", "compose ", "rewrite ", "rephrase ", "shorten ", "proofread ",
                        "make it shorter", "make it more formal", "make it friendlier"]
        return commands.contains(where: request.hasPrefix) || isJokeRequest(request)
    }

    static func isJokeRequest(_ message: String) -> Bool {
        normalizedTokens(message).joined(separator: " ").range(
            of: #"^(?:(?:please|can you|could you|would you|fibo) )*(?:(?:tell|give|share|make up|write) (?:me )?)?(?:(?:a|an|another|some|funny|good|short|clean|bad|best|your|the|\d+) )*(?:dad )?jokes?(?: |$)"#,
            options: .regularExpression) != nil
    }

    static func isWritingTurn(_ route: Route, after previousUserMessage: String?) -> Bool {
        route == .writing || (route == .followUp && previousUserMessage.map(Self.route) == .writing)
    }

    static func answersDraftIntake(_ message: String, after reply: String?) -> Bool {
        guard reply == draftIntakeReply, !isExplicitSearchRequest(message), !isActionRequest(message),
              route(message) != .smallTalk else { return false }
        let text = normalizedTokens(message).joined(separator: " ")
        return !["what ", "what's ", "when ", "where ", "who ", "why ", "how "].contains(where: text.hasPrefix)
    }

    static func isCapabilitiesQuestion(_ message: String) -> Bool {
        ["what can you do", "what can fibo do", "how can you help", "how can you help me"]
            .contains(normalizedTokens(message).joined(separator: " "))
    }

    static func isGreeting(_ message: String) -> Bool {
        let greeting = normalizedTokens(message).filter { !fillers.contains($0) }.joined(separator: " ")
        return ["hi", "hello", "hey", "hiya", "howdy", "yo", "greetings",
                "good morning", "good afternoon", "good evening", "morning"].contains(greeting)
    }

    /// Some models wrap an entire one-line greeting in quotation marks.
    static func greetingDisplayText(_ reply: String) -> String {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isNewline), text.count > 2,
              (text.first == "\"" && text.last == "\"") || (text.first == "“" && text.last == "”") else { return reply }
        let unquoted = text.dropFirst().dropLast()
        guard !unquoted.contains("\""), !unquoted.contains("“"), !unquoted.contains("”") else { return reply }
        return String(unquoted)
    }

    static func isReminderCommand(_ message: String) -> Bool {
        let text = normalizedTokens(message).joined(separator: " ")
        return text.range(
            of: #"^(?:(?:fibo|please|can you|could you|would you|i want you to) )*(?:remind me|(?:set|add|create|make|schedule) (?:a )?reminder)(?: |$)"#,
            options: .regularExpression) != nil
    }

    static func isActionRequest(_ message: String) -> Bool {
        let text = normalizedTokens(message).joined(separator: " ")
        let verbs = ["add", "save", "remember", "journal", "log", "create", "update", "edit", "delete", "remove", "forget", "mark", "list", "show", "remind", "schedule", "set"]
        let words = Set(normalizedTokens(message))
        let records: Set<String> = ["skill", "skills", "journal", "journals", "entry", "entries", "memory", "memories", "goal", "goals", "task", "tasks", "profile", "education", "experience", "certification", "certifications", "reminder", "reminders", "routine", "routines"]
        return isReminderCommand(message)
            || ["remember ", "journal ", "delete ", "remove ", "forget ", "mark ", "update ", "edit ", "remind ", "schedule "].contains(where: text.hasPrefix)
            || (!words.isDisjoint(with: verbs) && (!words.isDisjoint(with: records) || words.contains("my")))
    }

    static func isExplicitSearchRequest(_ message: String) -> Bool {
        let text = normalizedTokens(message).joined(separator: " ")
        let phrases = [
            "search the web", "search online", "web search", "live search",
            "use online", "check online", "go online", "use the web", "use internet",
            "search internet", "look online", "look up online", "look it up online", "find online",
            "search wikipedia", "search wiki", "look up on wikipedia", "on wikipedia",
            "search duckduckgo",
        ]
        // A command embedded in text the user wants drafted isn't a request to browse.
        return !isWritingRequest(text) && phrases.contains(where: text.contains)
    }

    /// Only a standalone, present-tense question about a named public office.
    /// Never turn a personal or historical question into a current lookup.
    static func currentOffice(in message: String) -> String? {
        guard !message.contains("@"), !message.contains("://"), !message.contains(where: \.isNewline) else { return nil }
        let words = normalizedTokens(message)
        guard words.count <= 20, Set(words).isDisjoint(with: ["my", "our", "your", "previous", "former", "first", "in", "before", "after"]),
              !words.contains(where: { $0.contains(where: \.isNumber) }) else { return nil }
        var text = words.joined(separator: " ")
        // Strip explicit online/ask lead-ins like "use online and tell me who is president of india".
        text = text.replacingOccurrences(
            of: #"^(?:(?:please|can you|could you|would you|use online|check online|go online|search online|search the web|look up online|use wikipedia|search wikipedia)(?: and| for| to)?\s+)*(?:tell me\s+)?"#,
            with: "",
            options: .regularExpression)
        guard let prefix = text.range(of: #"^(?:who is|who's|who serves as|who is serving as) (?:the )?(?:current |incumbent )?"#, options: .regularExpression) else { return nil }
        let office = String(text[prefix.upperBound...])
            .replacingOccurrences(of: #" (?:today|now|right now|currently)$"#, with: "", options: .regularExpression)
        if office == "president" || office == "u s president" || office == "us president" {
            return "president of the united states"
        }
        guard office.range(of: #"^(?:prime minister|president|governor|mayor|chancellor) of [\p{L}']+(?: [\p{L}']+){0,5}$"#, options: .regularExpression) != nil else { return nil }
        return office
    }

    static func isPublicTransitStatus(_ message: String) -> Bool {
        let tokens = normalizedTokens(message)
        let words = Set(tokens)
        return ["is", "are", "was", "were"].contains(tokens.first ?? "")
            && words.isDisjoint(with: ["my", "our", "me", "your", "private"])
            && !words.isDisjoint(with: ["bridge", "tunnel", "highway", "airport", "ferry", "subway", "motorway"])
            && !words.isDisjoint(with: ["open", "closed", "blocked", "running", "delayed", "suspended"])
    }

    static func needsCurrentInformation(_ message: String) -> Bool {
        if currentOffice(in: message) != nil { return true }
        if isPublicTransitStatus(message) { return true }
        let tokens = normalizedTokens(message)
        let words = Set(tokens)
        let alwaysLiveWords: Set<String> = [
            "weather", "forecast", "news", "breaking",
        ]
        if !words.isDisjoint(with: alwaysLiveWords) { return true }
        let text = tokens.joined(separator: " ")
        let livePhrases = [
            "search the web", "search online", "web search", "live search",
            "look up online", "look it up online", "find online",
            "latest ", "stock price", "share price", "stock market",
            "current price", "current rate", "current score", "current president", "current ceo",
            "who is the president", "who is the ceo", "live score", "live scores",
            "live stream", "live updates", "today's weather", "weather today",
            "today's news", "news today", "tonight's game", "tonight's score",
            "right now",
            "gold rate", "gold price", "silver rate", "silver price",
            "oil price", "gas price", "fuel price", "bitcoin price", "btc price",
            "eth price", "crypto price", "exchange rate", "currency rate",
            "spot price", "market price", "price today", "rate today",
            "price in the dollar", "price in usd", "price per ounce", "price per gram",
            "in my area", "near me",
        ]
        return livePhrases.contains(where: text.contains)
    }

    static func fallbackSearchQuery(from message: String) -> String {
        let tokens = normalizedTokens(message)
        let prefixes: [[String]] = [
            ["use", "online", "and", "tell", "me", "who", "is", "the"],
            ["use", "online", "and", "tell", "me", "who", "is"],
            ["use", "online", "and", "tell", "me"],
            ["use", "online", "and"],
            ["use", "online"],
            ["check", "online", "for"],
            ["check", "online"],
            ["can", "you", "search", "wikipedia", "for"],
            ["can", "you", "search", "the", "web", "for"],
            ["can", "you", "search", "online", "for"],
            ["please", "search", "wikipedia", "for"],
            ["please", "search", "the", "web", "for"],
            ["please", "search", "online", "for"],
            ["search", "wikipedia", "for"],
            ["search", "wiki", "for"],
            ["search", "the", "web", "for"],
            ["search", "online", "for"],
            ["look", "up", "on", "wikipedia"],
            ["look", "up", "online"],
            ["look", "up"],
            ["can", "you", "tell", "me", "about"],
            ["tell", "me", "about"],
            ["what", "is", "the"],
            ["what", "are", "the"],
            ["what", "is"],
            ["what", "are"],
            ["who", "is", "the"],
            ["who", "was"],
            ["who", "is"],
            ["explain"],
        ]
        for prefix in prefixes where tokens.count > prefix.count && Array(tokens.prefix(prefix.count)) == prefix {
            return tokens.dropFirst(prefix.count).prefix(8).joined(separator: " ")
        }
        return tokens.prefix(8).joined(separator: " ")
    }

    /// Self-contained social messages don't need prior task advice in the model's input.
    /// Keep the stored conversation intact: substantive follow-ups still receive it.
    static func generationHistory(
        for route: Route, history: [(role: String, content: String)]
    ) -> [[String: String]] {
        guard route != .smallTalk && route != .general else { return [] }
        let relevant: [(role: String, content: String)]
        if route == .followUp,
            let start = history.lastIndex(where: { $0.role == "user" && [.general, .writing, .retrieve].contains(Self.route($0.content)) }) {
            relevant = Array(history[start...].suffix(6))
        } else { relevant = Array(history.suffix(10)) }
        return relevant.map {
            ["role": $0.role, "content": String($0.content.prefix(800))]
        }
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

    // MARK: - Intent Decider & Prompt Builder (zero-RAM deterministic stage)

    struct IntentPlan {
        enum Kind: String {
            case smallTalk
            case writing
            case webSearch
            case driveLookup
            case emailLookup
            case personalLookup
            case general
            case followUp
        }

        enum Source: String {
            case local
            case drive
            case email
            case web
        }

        let kind: Kind
        let explicitSource: Source?
        let searchTerms: [String]

        /// Rewrites short or ambiguous user messages into a crisp, task-oriented
        /// instruction line for small on-device models (Llama 3.2 1B/3B).
        func goalLine(for query: String) -> String {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            switch kind {
            case .driveLookup:
                return "Find the answer in the user's Google Drive files for: \(trimmed)"
            case .emailLookup:
                return "Find the answer in the user's emails for: \(trimmed)"
            case .personalLookup:
                if !searchTerms.isEmpty {
                    let termsText = searchTerms.prefix(4).joined(separator: ", ")
                    return "Find the user's saved personal fact (\(termsText)) to answer: \(trimmed)"
                }
                return "Find the answer in the user's saved records for: \(trimmed)"
            case .webSearch:
                return "Answer using the provided web excerpts: \(trimmed)"
            case .writing, .smallTalk, .general, .followUp:
                return trimmed
            }
        }
    }

    private static let intentStopWords: Set<String> = [
        "a", "an", "the", "my", "me", "i", "we", "us", "our", "in", "on", "at", "from", "for", "of", "to", "with",
        "can", "could", "would", "will", "should", "may", "might", "please", "you", "your", "do", "does", "did",
        "is", "are", "was", "were", "be", "been", "being", "have", "has", "had", "what", "what's", "when", "where",
        "who", "which", "how", "why", "find", "out", "tell", "give", "show", "get", "know", "look", "up", "check",
        "search", "about", "remember", "saved", "save", "info", "information", "details", "there", "here", "any",
        "some", "this", "that", "it", "and", "or",
    ]

    /// Classifies user intent, extracts expanded lookup terms, and identifies any
    /// explicitly requested source without loading an extra model into RAM.
    static func intentPlan(for message: String, route precomputedRoute: Route? = nil) -> IntentPlan {
        let resolvedRoute = precomputedRoute ?? route(message)
        let explicitDrive = DriveReadRequest(message)
        if let explicitDrive {
            return IntentPlan(kind: .driveLookup, explicitSource: .drive, searchTerms: explicitDrive.terms)
        }
        if GmailReadRequest.mentionsMailbox(message) {
            let tokens = extractLookupTerms(from: message)
            return IntentPlan(kind: .emailLookup, explicitSource: .email, searchTerms: tokens)
        }
        if isExplicitSearchRequest(message) {
            return IntentPlan(kind: .webSearch, explicitSource: .web, searchTerms: extractLookupTerms(from: message))
        }
        switch resolvedRoute {
        case .smallTalk:
            return IntentPlan(kind: .smallTalk, explicitSource: nil, searchTerms: [])
        case .writing:
            return IntentPlan(kind: .writing, explicitSource: nil, searchTerms: [])
        case .followUp:
            return IntentPlan(kind: .followUp, explicitSource: nil, searchTerms: extractLookupTerms(from: message))
        case .retrieve:
            return IntentPlan(kind: .personalLookup, explicitSource: nil, searchTerms: extractLookupTerms(from: message))
        case .general:
            // Catch short elliptical personal fact lookups like "mom birthday?" or "passport number?"
            let words = Set(normalizedTokens(message))
            let personalHints = ["birthday", "bday", "birthdate", "dob", "passport", "license", "ssn", "visa",
                                 "anniversary", "phone number", "address", "flight", "reservation", "insurance",
                                 "mom", "mother", "dad", "father", "wife", "husband", "son", "daughter", "sister", "brother"]
            let normalizedMessage = " " + normalizedTokens(message).joined(separator: " ") + " "
            let matchesPersonalHint = personalHints.contains { hint in
                if hint.contains(" ") { return normalizedMessage.contains(" \(hint) ") }
                return words.contains(hint) || words.contains(hint + "s") || words.contains(hint + "'s")
            }
            if matchesPersonalHint {
                return IntentPlan(kind: .personalLookup, explicitSource: nil, searchTerms: extractLookupTerms(from: message))
            }
            return IntentPlan(kind: .general, explicitSource: nil, searchTerms: [])
        }
    }

    static func extractLookupTerms(from message: String) -> [String] {
        let tokens = message.split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map { raw -> String in
                let token = String(raw)
                return token.lowercased().hasSuffix("'s") ? String(token.dropLast(2)) : token
            }
            .filter { !$0.isEmpty && !intentStopWords.contains($0.lowercased()) }
        return DriveReadRequest.expandSearchTerms(tokens)
    }
}

// MARK: - Structured Email Digest (zero-RAM pre-extraction for small local models)

struct EmailDigest {
    enum Category: String {
        case billing
        case meeting
        case action
        case update

        var briefingSection: String {
            switch self {
            case .action: "Action needed"
            case .billing, .meeting: "Bills and dates"
            case .update: "Important updates"
            }
        }

        var label: String {
            switch self {
            case .billing: return "BILL / PAYMENT"
            case .meeting: return "MEETING / EVENT"
            case .action: return "ACTION NEEDED"
            case .update: return "UPDATE"
            }
        }
    }

    let senderName: String
    let subject: String
    let category: Category
    let amounts: [String]
    let dateHints: [String]
    let suggestedReminderPrompt: String?

    func contextTagLine() -> String {
        var parts = ["Type: \(category.label)"]
        if !amounts.isEmpty {
            parts.append("Amounts: \(amounts.joined(separator: ", "))")
        }
        if !dateHints.isEmpty {
            parts.append("Dates/Times: \(dateHints.joined(separator: ", "))")
        }
        return parts.joined(separator: " | ")
    }

    /// Higher priority first; nil means bulk mail excluded from a focused briefing.
    static func briefingPriority(subject: String, sender: String, body: String, labels: [String]) -> Int? {
        let labels = Set(labels)
        if !labels.isDisjoint(with: ["CATEGORY_PROMOTIONS", "CATEGORY_SOCIAL", "CATEGORY_FORUMS"]) { return nil }
        if !labels.isDisjoint(with: ["IMPORTANT", "STARRED"]) { return 3 }
        let title = subject.lowercased()
        let transactional = title.range(
            of: #"\b(?:receipt|invoice|payment|refund|security alert|appointment|order confirmation|delivery|shipment|scheduled|rescheduled)\b"#,
            options: .regularExpression) != nil
        if !transactional && title.range(
            of: #"\b(?:newsletter|daily roundup|weekly digest|flash sale|limited[ -]time offer|exclusive deal|shop now)\b|\d+%\s+off\b"#,
            options: .regularExpression) != nil { return nil }
        let digest = extract(subject: subject, sender: sender, body: String(body.prefix(1_200)))
        if digest.category != .update || title.contains("security alert") { return 2 }
        return transactional ? 1 : 0
    }

    static func cleanSenderName(_ raw: String) -> String {
        let withoutAngle = raw
            .replacingOccurrences(of: #"\s*<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        if !withoutAngle.isEmpty { return withoutAngle }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extract(subject: String, sender: String, body: String) -> EmailDigest {
        let senderName = cleanSenderName(sender)
        let combined = "\(subject)\n\(body)"
        let lower = combined.lowercased()

        let amounts = matches(
            in: combined,
            pattern: #"(?:\$|USD\s*)[0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{2})?"#,
            limit: 3
        )
        let dateHints = matches(
            in: combined,
            pattern: #"(?:(?:due(?:\s+(?:on|by))?\s+)?(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+[0-9]{1,2}(?:,\s*[0-9]{4})?|\b(?:tomorrow|today|tonight)(?:\s+(?:at|in the)\s+(?:[0-9]{1,2}(?::[0-9]{2})?\s*(?:[ap]\.?m\.?)?|morning|afternoon|evening|night))?|\b[0-9]{1,2}/[0-9]{1,2}(?:/[0-9]{2,4})?|\b[0-9]{1,2}(?::[0-9]{2})?\s*(?:[ap]\.?m\.?))"#,
            limit: 3
        )

        let billingSignals = ["payment due", "amount due", "bill", "invoice", "statement", "autopay", "overdue", "balance due", "minimum payment", "subscription renewal"]
        let meetingSignals = ["meeting", "appointment", "calendar", "zoom", "google meet", "teams meeting", "interview", "rsvp", "invitation", "reschedule", "call with"]
        let actionSignals = ["action required", "please review", "please confirm", "verify your", "expires", "deadline", "reply by", "respond by", "sign ", "submit "]

        let category: Category
        if billingSignals.contains(where: { lower.contains($0) }) || (!amounts.isEmpty && lower.contains("due")) {
            category = .billing
        } else if meetingSignals.contains(where: { lower.contains($0) }) {
            category = .meeting
        } else if actionSignals.contains(where: { lower.contains($0) }) {
            category = .action
        } else {
            category = .update
        }

        let shortSubject = subject
            .replacingOccurrences(of: #"^(?:re|fwd|fw)\s*:\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let titleBase = shortSubject.isEmpty ? senderName : String(shortSubject.prefix(48))
        let suggestedPrompt: String?
        switch category {
        case .billing:
            let amountSuffix = amounts.first.map { " (\($0))" } ?? ""
            suggestedPrompt = "Set a reminder for tomorrow at 9 AM to pay \(titleBase)\(amountSuffix)"
        case .meeting:
            suggestedPrompt = "Set a reminder for tomorrow at 9 AM to prepare for \(titleBase)"
        case .action:
            suggestedPrompt = "Set a reminder for tomorrow at 9 AM to review \(titleBase)"
        case .update:
            suggestedPrompt = nil
        }

        return EmailDigest(
            senderName: senderName,
            subject: subject,
            category: category,
            amounts: amounts,
            dateHints: dateHints,
            suggestedReminderPrompt: suggestedPrompt
        )
    }

    static func reminderPrompts(
        from items: [(subject: String, sender: String, body: String)],
        limit: Int = 2
    ) -> [String] {
        var seen = Set<String>()
        var prompts: [String] = []
        for item in items {
            let digest = extract(subject: item.subject, sender: item.sender, body: item.body)
            guard let prompt = digest.suggestedReminderPrompt else { continue }
            let key = prompt.lowercased()
            if seen.insert(key).inserted {
                prompts.append(prompt)
            }
            if prompts.count >= limit { break }
        }
        return prompts
    }

    private static func matches(in text: String, pattern: String, limit: Int) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var results: [String] = []
        for match in regex.matches(in: text, range: range) {
            guard let swiftRange = Range(match.range, in: text) else { continue }
            let value = text[swiftRange].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && !results.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) {
                results.append(value)
            }
            if results.count >= limit { break }
        }
        return results
    }
}

// MARK: - Native Chat Chart Spec (zero-RAM Swift Charts payload)

struct ChatChartSpec: Codable, Equatable {
    enum ChartType: String, Codable {
        case bar
        case line
        case pie
    }

    struct Point: Codable, Equatable {
        let label: String
        let value: Double
    }

    let type: ChartType
    let title: String?
    let unit: String?
    let points: [Point]

    static func parse(language: String?, body: String) -> ChatChartSpec? {
        let lang = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard ["fibo-chart", "chart", "fibo-graph", "graph"].contains(lang) else { return nil }
        return parse(json: body)
    }

    static func parse(json: String) -> ChatChartSpec? {
        var cleaned = json.trimmingCharacters(in: .whitespacesAndNewlines)
        // Tolerate trailing commas before } or ] emitted by small local models.
        cleaned = cleaned.replacingOccurrences(of: #",\s*([}\]])"#, with: "$1", options: .regularExpression)
        guard let data = cleaned.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ChatChartSpec.self, from: data)
        else { return nil }
        let validPoints = decoded.points.filter {
            !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.value.isFinite
        }
        guard !validPoints.isEmpty, validPoints.count <= 24 else { return nil }
        let placeholderLabels: Set<String> = [
            "example", "example value", "sample", "sample value", "placeholder",
            "your label", "category name", "title", "metric",
        ]
        if validPoints.allSatisfy({ placeholderLabels.contains($0.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }) {
            return nil
        }
        if validPoints.count == 1 {
            let only = validPoints[0].label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if only.contains("example") || only.contains("sample") || ["value", "label", "item"].contains(only) {
                return nil
            }
        }
        if decoded.type == .pie, validPoints.contains(where: { $0.value < 0 }) {
            return nil
        }
        let cleanedTitle = decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedUnit = decoded.unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatChartSpec(
            type: decoded.type,
            title: (cleanedTitle?.isEmpty == false) ? cleanedTitle : nil,
            unit: (cleanedUnit?.isEmpty == false) ? cleanedUnit : nil,
            points: Array(validPoints.prefix(24))
        )
    }

    /// Infers a grounded chart from a Markdown table when one column holds clean numeric metrics
    /// (never order IDs, years, zip codes, tracking numbers, or phone numbers).
    static func inferred(fromTable headers: [String], rows: [[String]]) -> ChatChartSpec? {
        guard headers.count >= 2, (2...16).contains(rows.count) else { return nil }
        let blockedHeaderTerms = [
            "id", "order", "tracking", "phone", "zip", "postal", "code", "year",
            "date", "sku", "model", "serial", "account", "invoice", "number", "no.", "#",
        ]
        let labelIndex = 0
        for col in 1..<headers.count {
            let header = headers[col].trimmingCharacters(in: .whitespacesAndNewlines)
            let headerLower = header.lowercased()
            if blockedHeaderTerms.contains(where: { headerLower.contains($0) }) { continue }
            var points: [Point] = []
            var inferredUnit: String?
            var allValid = true
            var sawCurrencyOrPercent = false
            for row in rows where row.count > col && row.count > labelIndex {
                let rawLabel = row[labelIndex]
                    .replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawLabel.isEmpty,
                      parseMetric(rawLabel) == nil,
                      let parsed = parseMetric(row[col]) else {
                    allValid = false
                    break
                }
                if let unit = parsed.unit {
                    sawCurrencyOrPercent = true
                    if inferredUnit == nil { inferredUnit = unit }
                    else if inferredUnit != unit { allValid = false; break }
                }
                points.append(Point(label: String(rawLabel.prefix(24)), value: parsed.value))
            }
            guard allValid, points.count == rows.count else { continue }
            // Skip plain 4-digit year columns (1900...2100) or huge un-typed ID-like integers.
            if !sawCurrencyOrPercent {
                let looksLikeYears = points.allSatisfy {
                    $0.value == floor($0.value) && (1900...2100).contains($0.value)
                }
                let looksLikeIDs = points.contains { abs($0.value) >= 100_000 && $0.value == floor($0.value) }
                if looksLikeYears || looksLikeIDs { continue }
            }
            let sum = points.reduce(0) { $0 + $1.value }
            let allNonNegative = points.allSatisfy { $0.value >= 0 }
            let type: ChartType = (inferredUnit == "%" && allNonNegative && (95...105).contains(sum) && points.count <= 8)
                ? .pie
                : .bar
            return ChatChartSpec(
                type: type,
                title: header.isEmpty ? nil : header,
                unit: inferredUnit,
                points: points
            )
        }
        return nil
    }

    private static func parseMetric(_ raw: String) -> (value: Double, unit: String?)? {
        var text = raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("/"), !text.contains(":") else { return nil }
        var unit: String?
        if text.hasPrefix("$") { unit = "$"; text.removeFirst() }
        else if text.hasPrefix("€") { unit = "€"; text.removeFirst() }
        else if text.hasPrefix("£") { unit = "£"; text.removeFirst() }
        if text.hasSuffix("%") {
            if unit != nil { return nil }
            unit = "%"
            text.removeLast()
        }
        text = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Double(text), value.isFinite else { return nil }
        return (value, unit)
    }
}

extension ConversationRouter {
    /// True when the user asks for a chart, graph, plot, or visual breakdown.
    static func wantsChart(_ message: String) -> Bool {
        message.range(
            of: #"\b(?:chart|graph|plot|histogram|visuali[sz]e|visual representation|bar graph|pie chart|line graph|line chart|donut chart)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}
