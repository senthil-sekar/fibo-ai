// Logic tests for ConversationRouter. Run with scripts/test-logic.sh (no Xcode test target needed).
import Foundation
var failures = 0
func check(_ cond: Bool, _ msg: String) { if !cond { failures += 1; print("FAIL:", msg) } }
let small = ["Hi", "hi!", "Hello there", "hey fibo 👋", "Good morning!", "thanks so much", "Thank you!", "hi, how are you?", "How’s it going?", "what can you do?", "who are you", "ok cool", "bye", "", "   ", "What's up"]
for s in small { check(ConversationRouter.route(s) == .smallTalk, "smallTalk: \(s)") }
let retrieve = ["What did I write about my trip?", "help me plan my week", "thanks, what about my meeting with John?", "hello my name is Sam", "you", "Where did I work in 2021?", "What is the capital of France?", "summarize my emails from Alex"]
for s in retrieve { check(ConversationRouter.route(s) == .retrieve, "retrieve: \(s)") }
let prev = "What did I write about the Lisbon trip?"
check(ConversationRouter.retrievalQuery(for: "what about last week?", previousUserMessage: prev) == "\(prev) what about last week?", "follow-up opener")
check(ConversationRouter.retrievalQuery(for: "when was that?", previousUserMessage: prev) == "\(prev) when was that?", "anaphora")
check(ConversationRouter.retrievalQuery(for: "What are my top skills?", previousUserMessage: prev) == "What are my top skills?", "standalone")
check(ConversationRouter.retrievalQuery(for: "when was that?", previousUserMessage: nil) == "when was that?", "no previous")
check(ConversationRouter.retrievalQuery(for: "tell me everything you know about the project I started last spring with them", previousUserMessage: prev).hasPrefix("tell me"), "long message not merged")
check(AssistantRules.lexicalScore(query: "my Lisbon trip", text: "Lisbon trip notes") == 1, "lexical whole-word match")
check(AssistantRules.lexicalScore(query: "Lisbon", text: "Paris") == 0, "unrelated text")
for path in ["../secret", "/private", "a/../secret", #"a\b"#, "https://remote"] {
    check(!AssistantRules.safeRelativePath(path), "unsafe path rejected: \(path)")
}
check(AssistantRules.safeRelativePath("tokenizer/config.json"), "safe relative model path")
var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
let now = Date(timeIntervalSince1970: 1_700_000_000)
check(AssistantRules.isDue(now.addingTimeInterval(-3600), now: now, calendar: calendar), "overdue task included")
check(!AssistantRules.isDue(nil, now: now, calendar: calendar), "undated task excluded")
check(!AssistantRules.isDue(now.addingTimeInterval(172800), now: now, calendar: calendar), "future task excluded")
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
if failures > 0 { exit(1) }
