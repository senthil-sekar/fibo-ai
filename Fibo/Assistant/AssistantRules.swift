import Foundation

/// Pure logic shared with the command-line regression suite.
enum AssistantRules {
    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX"))
    }
    static func lexicalScore(query: String, text: String) -> Float {
        let stop: Set<String> = [
            "a", "an", "the", "is", "are", "what", "my", "i", "in", "on", "of", "to", "and", "me",
            "about",
        ]
        let terms = Set(ConversationRouter.normalizedTokens(query)).subtracting(stop)
        guard !terms.isEmpty else { return 0 }
        let words = Set(ConversationRouter.normalizedTokens(text))
        return Float(terms.intersection(words).count) / Float(terms.count)
    }
    static func isDue(_ due: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let due,
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        else { return false }
        return due < end
    }
    static func safeRelativePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\")
            && !path.split(separator: "/").contains("..") && !path.contains(":")
    }
}
