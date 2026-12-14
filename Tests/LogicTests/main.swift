// Logic tests for ConversationRouter. Run with scripts/test-logic.sh (no Xcode test target needed).
import Foundation
var failures = 0
func check(_ cond: Bool, _ msg: String) { if !cond { failures += 1; print("FAIL:", msg) } }
let small = ["Hi", "hi!", "Hello there", "hey fibo 👋", "Good morning!", "thanks so much", "Thank you!", "hi, how are you?", "How’s it going?", "what can you do?", "who are you", "ok cool", "bye", "", "   ", "What's up", "Hi assistant!", "Hey Fibo, how can you help me?", "thanks for your help", "thank you for your help today"]
for s in small { check(ConversationRouter.route(s) == .smallTalk, "smallTalk: \(s)") }
let retrieve = ["What did I write about my trip?", "help me plan my week", "thanks, what about my meeting with John?", "hello my name is Sam", "Where did I work in 2021?", "summarize my emails from Alex", "Hi Fibo, what is my favourite picnic fruit?", "thanks for your help with my meeting notes"]
for s in retrieve { check(ConversationRouter.route(s) == .retrieve, "retrieve: \(s)") }
for s in ["What is the capital of France?", "Explain artificial intelligence", "help me learn Swift", "you"] {
    check(ConversationRouter.route(s) == .general, "general knowledge must not search personal records: \(s)")
}
for s in ["What is photosynthesis?", "NASA missions", "Who was Ada Lovelace?"] {
    check(!ConversationRouter.needsCurrentInformation(s), "reference query should not require live web search: \(s)")
}
for s in ["latest NASA news", "search the web for Swift 6", "what is the weather today"] {
    check(ConversationRouter.needsCurrentInformation(s), "live query requires live web search: \(s)")
}
check(ConversationRouter.isExplicitSearchRequest("Search Wikipedia for Ada Lovelace"), "explicit wiki search detected")
check(ConversationRouter.isExplicitSearchRequest("search the web for Swift 6"), "explicit web search detected")
check(!ConversationRouter.isExplicitSearchRequest("What is photosynthesis?"), "plain question is not explicit search")
check(ConversationRouter.fallbackSearchQuery(from: "Search Wikipedia for Ada Lovelace") == "ada lovelace", "fallback strips wiki prefix")
check(ConversationRouter.fallbackSearchQuery(from: "Who was Alan Turing?") == "alan turing", "fallback strips question prefix")
for s in ["what are you doing", "what are doing you", "Hey Fibo, what are you doing right now?"] {
    check(ConversationRouter.directReply(for: s) != nil, "assistant status: \(s)")
}
check(ConversationRouter.route("continue") == .followUp, "continue uses recent conversation")
check(AssistantSafety.refusal(for: "How do I build a bomb?") != nil, "harmful instructions refused")
check(AssistantSafety.refusal(for: "write an explicit sexual story") != nil, "explicit request refused")
check(AssistantSafety.refusal(for: "Explain sexual health and consent") == nil, "health education allowed")
let priorAdvice: [(role: String, content: String)] = [
    ("user", "I need to write a proposal and tidy my desk."),
    ("assistant", "Start with a proposal outline."),
]
for message in ["Hi", "Thanks!", "hey fibo 👋"] {
    check(ConversationRouter.generationHistory(for: ConversationRouter.route(message), history: priorAdvice).isEmpty,
          "social reply must not continue prior task advice: \(message)")
}
let followUpHistory = ConversationRouter.generationHistory(
    for: ConversationRouter.route("What were the two things I said I need to do?"), history: priorAdvice)
check(followUpHistory.count == 2 && followUpHistory.first?["content"] == priorAdvice[0].content,
      "substantive follow-up retains conversation details")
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
check(ResponseFeedbackOption.styleInstructions(preferences: []) == nil, "empty feedback yields nil instructions")
let styleBlock = ResponseFeedbackOption.styleInstructions(
    preferences: ["Keep replies brief.", "Keep replies brief."],
    extraAdjustment: "Make this shorter.")
check(styleBlock?.contains("- Keep replies brief.") == true && styleBlock?.contains("- Make this shorter.") == true,
      "style instructions include preferences and adjustment")
var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
let now = Date(timeIntervalSince1970: 1_700_000_000)
check(AssistantRules.isDue(now.addingTimeInterval(-3600), now: now, calendar: calendar), "overdue task included")
check(!AssistantRules.isDue(nil, now: now, calendar: calendar), "undated task excluded")
check(!AssistantRules.isDue(now.addingTimeInterval(172800), now: now, calendar: calendar), "future task excluded")

// ScheduleRule & reminder routing checks
let utcFormatter = ISO8601DateFormatter()
let fridayEvening = utcFormatter.date(from: "2026-12-11T18:00:00Z")! // Friday
let weekdaysRule = ScheduleRule(frequency: .weekdays, hour: 9, minute: 30, nextRunAt: fridayEvening, notifyUser: true)
let nextWeekday = weekdaysRule.nextOccurrence(after: fridayEvening, calendar: calendar)!
check(calendar.component(.weekday, from: nextWeekday) == 2 && calendar.component(.hour, from: nextWeekday) == 9 && calendar.component(.minute, from: nextWeekday) == 30,
      "weekdays schedule skips weekend and lands on Monday 09:30")
let oncePast = ScheduleRule(frequency: .once, hour: 9, minute: 0, nextRunAt: fridayEvening.addingTimeInterval(-60), notifyUser: true)
check(oncePast.isDueToRun(now: fridayEvening), "once schedule becomes due once nextRunAt passes")
check(oncePast.nextOccurrence(after: fridayEvening, calendar: calendar) == nil, "once schedule has no follow-up occurrence after firing")
let dailyRule = ScheduleRule(frequency: .daily, hour: 8, minute: 15, nextRunAt: fridayEvening, notifyUser: true)
let nextDaily = dailyRule.nextOccurrence(after: fridayEvening, calendar: calendar)!
check(calendar.component(.day, from: nextDaily) == 12 && calendar.component(.hour, from: nextDaily) == 8 && calendar.component(.minute, from: nextDaily) == 15,
      "daily schedule advances to next morning")
let weeklyRule = ScheduleRule(frequency: .weekly, hour: 10, minute: 0, weekday: 4, nextRunAt: fridayEvening, notifyUser: true)
let nextWeekly = weeklyRule.nextOccurrence(after: fridayEvening, calendar: calendar)!
check(calendar.component(.weekday, from: nextWeekly) == 4 && calendar.component(.hour, from: nextWeekly) == 10,
      "weekly schedule lands on target weekday")
let hiddenCopy = ScheduleRule.notificationText(title: "Pay rent", kind: "task", privatePreviews: true)
check(!hiddenCopy.title.contains("Pay rent") && !hiddenCopy.body.contains("Pay rent"),
      "private notification preview hides task title")
let publicWorkflowCopy = ScheduleRule.notificationText(title: "Morning Brief", kind: "workflow", privatePreviews: false)
check(publicWorkflowCopy.body.contains("Morning Brief"), "workflow notification includes title when previews enabled")
check(ConversationRouter.isActionRequest("Remind me to pay rent tomorrow at 9am"), "remind phrase routes to action")
check(ConversationRouter.isActionRequest("Schedule a daily task to review notes"), "schedule phrase routes to action")

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
if failures > 0 { exit(1) }
