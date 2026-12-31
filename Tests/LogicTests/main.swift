// Logic tests for ConversationRouter. Run with scripts/test-logic.sh (no Xcode test target needed).
import Foundation
var failures = 0
func check(_ cond: Bool, _ msg: String) { if !cond { failures += 1; print("FAIL:", msg) } }
for joke in ["Tell me a dad joke", "Can you tell me another dad joke?", "Give me some clean jokes"] {
    check(ConversationRouter.intentPlan(for: joke).kind == .writing, "creative request stays local: \(joke)")
}
check(ConversationRouter.intentPlan(for: "What's my dad’s birthday?").kind == .personalLookup, "family lookup stays private")
check(ConversationRouter.currentOffice(in: "Who is the prime minister of india?") == "prime minister of india", "verify incumbent")
check(ConversationRouter.needsCurrentInformation("Who's the mayor of Boston?"), "current mayor needs verification")
for question in ["Who was the president of France in 2000?", "Who is the president of my club?", "Write a story about the prime minister of India"] {
    check(ConversationRouter.currentOffice(in: question) == nil, "not a public incumbent lookup: \(question)")
}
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
let draft = ConversationRouter.draftStarterPrompt
check(ConversationRouter.route(draft) == .writing, "draft uses local writing route")
check(ConversationRouter.directReply(for: draft) == ConversationRouter.draftIntakeReply, "draft asks for recipient and purpose without a model")
check(ConversationRouter.route("Write a reminder email about today's meeting") == .writing, "dated drafts stay in the writing route")
check(ConversationRouter.route("Could you please help me write a note?") == .writing, "polite lead-ins don't change writing intent")
check(!ConversationRouter.isExplicitSearchRequest("Draft a note that says: search the web for tickets"), "don't browse instructions quoted in a draft")
check(ConversationRouter.isWritingTurn(.followUp, after: draft), "short draft refinements stay local")
check(ConversationRouter.answersDraftIntake("For my manager. I need Friday off.", after: ConversationRouter.draftIntakeReply), "recipient and topic continue drafting")
check(!ConversationRouter.answersDraftIntake("What's the weather today?", after: ConversationRouter.draftIntakeReply), "new questions still use their own route")
check(ConversationRouter.isWakeScheduleQuestion("What time will I wake up every day?"), "wake schedule uses the local read path")
check(ConversationRouter.isWakeScheduleQuestion("What time do I wake up?"), "wake schedule matches without frequency")
check(!ConversationRouter.isWakeScheduleQuestion("What time should I wake up every day?"), "advice isn't a saved schedule lookup")
check(ConversationRouter.isDayPlanRequest("Help me make a simple plan for my day."), "day plan starter uses local task planning")
check(!ConversationRouter.isDayPlanRequest("What's the weather today?"), "unrelated question isn't day planning")
check(ConversationRouter.isSimpleMathQuery("what is 1 +2 ?"), "simple arithmetic query skips retrieval")
check(ConversationRouter.directReply(for: "what is 1 +2 ?") == "3", "screenshot arithmetic prompt gets a direct result")
check(ConversationRouter.directReply(for: "calculate -2 times 4") == "-8", "direct arithmetic supports signed operands")
check(ConversationRouter.directReply(for: "8 / 0") == "Division by zero is undefined.", "direct arithmetic handles division by zero")
check(GmailReadRequest("Check my inbox")?.isInboxOverview == true, "inbox checks use the briefing route")
check(GmailReadRequest("Check my inbox")?.limit == 8, "inbox briefing checks a bounded batch")
for prompt in ["summarize my emal", "summarize my email", "Summarise my emails", "Can you summarize my emial?", "check my emai"] {
    let request = GmailReadRequest(prompt)
    check(request?.isInboxOverview == true && request?.query == "in:inbox category:primary newer_than:7d", "focused inbox summary: \(prompt)")
    check(ConversationRouter.intentPlan(for: prompt).kind == .emailLookup, "mailbox routing: \(prompt)")
}
check(GmailReadRequest("re-summarize my emails")?.resummarize == true, "resummarize bypasses seen filter")
check(GmailReadRequest("Summarize my emails from today")?.query == "in:inbox category:primary" || GmailReadRequest("Summarize my emails from today")?.query.contains("after:") == true, "explicit date range keeps custom window")
for s in ["What is the gold rate today in my area?", "What is the gold price in the dollar", "bitcoin price today", "gas price near me", "exchange rate USD to INR"] {
    check(ConversationRouter.needsCurrentInformation(s), "live rate/price query requires live web search: \(s)")
}
for prompt in ["What is my email address?", "Draft my emal", "summarize my meal", "summarize my emal address"] {
    check(GmailReadRequest(prompt) == nil, "avoid accidental inbox access: \(prompt)")
}
check(GmailReadRequest("Check my inbox about rent")?.isInboxOverview == false, "specific inbox questions keep their search intent")
let primary = GmailReadRequest("Get me only the primary emails", previous: "Can you summarize my recent email")
check(GmailReadRequest("Can you summarize my recent email")?.isInboxOverview == true, "recent email summary uses the inbox briefing")
let widerBriefing = GmailReadRequest("Summarize my emails today, including promotions")
check(widerBriefing?.isInboxOverview == true && widerBriefing?.filtersInboxNoise == false
      && widerBriefing?.since != nil && widerBriefing?.query.contains("-category:") == false,
      "wider briefing honors the date range and includes promotions")
check(primary?.query == "in:inbox category:primary" && primary?.listPrimary == true, "TestFlight Primary inbox request")
check(GmailReadRequest("Only primary", previous: "Check my unread emails")?.query == "is:unread in:inbox category:primary", "preserve unread filter")
check(GmailReadRequest("Only primary") == nil, "ambiguous primary without mail context stays local")
check(GmailReadRequest("Summarize my primary emails")?.listPrimary == false, "explicit summaries still use inference")
check(GmailReadRequest("Show my primary emails")?.query == "in:inbox category:primary", "primary is a category, not a search keyword")
check(ConversationRouter.isSimpleMathQuery("15 * 4"), "bare arithmetic expression recognized")
check(!ConversationRouter.isSimpleMathQuery("What time is it?"), "clock question isn't arithmetic")
check(!ConversationRouter.isSimpleMathQuery("Remind me tomorrow at 3 PM"), "reminder isn't arithmetic")
check(ConversationRouter.isActionRequest("I want you to remind me on Wednesday about gift cash"),
      "conversational reminder commands are actions")
check(!ConversationRouter.isReminderCommand("How do I set a reminder?"), "reminder help is not a command")
check(ConversationRouter.directReply(for: "What day of the week is it?")?.hasPrefix("Today is ") == true, "weekday comes from device")
check(ConversationRouter.directReply(for: "What time is it right now?")?.hasSuffix("on your device.") == true, "clock comes from device")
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
check(AssistantRules.lexicalScore(query: "what is 1 +2 ?", text: "1. Buy milk 2. Call dentist") == 0, "single-digit numbers do not trigger lexical RAG matches")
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

// InferenceConfig defaults, clamping, and input history budget checks
let defaultsConfig = InferenceConfig.dailyDefault
check(defaultsConfig.tokenWindow == 4096 && defaultsConfig.maxInputTokens == 2048 && defaultsConfig.maxOutputTokens == 1024,
      "daily default token budgets are 4096 / 2048 / 1024")
check(abs(defaultsConfig.temperature - 0.7) < 0.001 && defaultsConfig.topK == 40 && abs(defaultsConfig.topP - 0.9) < 0.001,
      "daily default sampling params are 0.7 temp, 40 topK, 0.9 topP")
let extreme = InferenceConfig(tokenWindow: 1024, maxInputTokens: 9000, maxOutputTokens: 9000, temperature: 3.0, topK: -5, topP: 1.5).sanitized()
check(extreme.tokenWindow == 2048 && extreme.maxOutputTokens == 2048 && extreme.maxInputTokens == 1024 && extreme.temperature == 1.5 && extreme.topK == 0 && extreme.topP == 1.0,
      "sanitized clamps out-of-range inference parameters within window")
let tightBudget = InferenceConfig(tokenWindow: 2048, maxInputTokens: 512, maxOutputTokens: 512, temperature: 0.7, topK: 40, topP: 0.9)
let longHistory: [[String: String]] = [
    ["role": "user", "content": String(repeating: "old ", count: 600)],
    ["role": "assistant", "content": "Recent reply"],
    ["role": "user", "content": "Recent question"],
]
let trimmedHistory = tightBudget.trimHistory(longHistory, systemPrompt: "System", userMessage: "Now")
check(trimmedHistory.count == 2 && trimmedHistory.last?["content"] == "Recent question",
      "trimHistory drops oldest message while keeping latest turns inside input budget")
check(ConversationRouter.route("Cancel") == .smallTalk,
      "standalone Cancel routes to smallTalk instead of general/search")
check(DriveReadRequest("Can i search my drive and find my mom birthday?")?.terms == ["mom", "mother", "birthday", "birth", "dob"],
      "DriveReadRequest drops filler pronouns and expands mom/birthday terms for Drive search")
let momDocReq = DriveReadRequest("What is my moms birthday? Search for her doc in my Google Drive")
check(momDocReq?.terms == ["mom", "mother", "birthday", "birth", "dob"],
      "DriveReadRequest normalizes moms and strips her/doc filler")
check(momDocReq.map { DriveReadRequest.subjectTerms(from: $0.terms) } == ["mom", "mother"],
      "DriveReadRequest.subjectTerms isolates person/subject terms from generic doc nouns")
check(ConversationRouter.isExplicitSearchRequest("Use online and tell me who is president of india"),
      "explicit 'use online' phrasing triggers search")
check(ConversationRouter.isExplicitSearchRequest("Check online for the latest weather"),
      "explicit 'check online' phrasing triggers search")
check(ConversationRouter.currentOffice(in: "Use online and tell me who is president of india") == "president of india",
      "currentOffice strips online/ask lead-in for president of india")
check(ConversationRouter.currentOffice(in: "Who is president now?") == "president of the united states",
      "bare 'Who is president now?' resolves to president of the united states")
check(ConversationRouter.currentOffice(in: "Who is the US president currently?") == "president of the united states"
      || ConversationRouter.currentOffice(in: "Who is the president currently?") == "president of the united states",
      "trailing 'currently' stripped on bare president lookup")
check(ConversationRouter.fallbackSearchQuery(from: "Use online and tell me who is president of india") == "president of india",
      "fallbackSearchQuery strips 'use online and tell me who is' prefix")

// Zero-RAM Intent Decider & Prompt Builder tests
let shortBirthday = ConversationRouter.intentPlan(for: "mom birthday?")
check(shortBirthday.kind == .personalLookup && shortBirthday.explicitSource == nil,
      "short 'mom birthday?' classifies as personalLookup without explicit source")
check(shortBirthday.searchTerms == ["mom", "mother", "birthday", "birth", "dob"],
      "short 'mom birthday?' expands mom/birthday/dob terms")
check(shortBirthday.goalLine(for: "mom birthday?").contains("Find the user's saved personal fact"),
      "goalLine expands terse lookup into explicit objective")

let driveBirthday = ConversationRouter.intentPlan(for: "Can i search my drive and find my mom birthday?")
check(driveBirthday.kind == .driveLookup && driveBirthday.explicitSource == .drive,
      "explicit drive query classifies as driveLookup")

let mailIntent = ConversationRouter.intentPlan(for: "check my email for flight confirmation")
check(mailIntent.kind == .emailLookup && mailIntent.explicitSource == .email,
      "explicit email query classifies as emailLookup")

let generalIntent = ConversationRouter.intentPlan(for: "Explain photosynthesis simply")
check(generalIntent.kind == .general && generalIntent.searchTerms.isEmpty,
      "general knowledge query skips lookup terms")

// Structured EmailDigest tests
let billDigest = EmailDigest.extract(
    subject: "Electric Bill Statement",
    sender: "\"Acme Power\" <billing@acmepower.com>",
    body: "Your payment due is $142.50 due Dec 22."
)
check(billDigest.senderName == "Acme Power", "EmailDigest strips raw email address from sender")
check(billDigest.category == .billing, "EmailDigest classifies bill email as billing")
check(billDigest.amounts.contains("$142.50"), "EmailDigest extracts dollar amount")
check(billDigest.contextTagLine().contains("BILL / PAYMENT") && billDigest.contextTagLine().contains("$142.50"),
      "EmailDigest contextTagLine includes category and amount")
check(billDigest.suggestedReminderPrompt?.contains("Set a reminder for tomorrow at 9 AM to pay") == true,
      "EmailDigest creates actionable bill reminder prompt")

let meetingDigest = EmailDigest.extract(
    subject: "Re: Design Review",
    sender: "Alex Rivera <alex@example.com>",
    body: "Reminder: Zoom meeting tomorrow at 2 PM to finalize the layout."
)
check(meetingDigest.category == .meeting, "EmailDigest classifies Zoom invite as meeting")
check(meetingDigest.suggestedReminderPrompt?.contains("Design Review") == true,
      "EmailDigest strips Re: prefix from meeting reminder prompt")

let updateDigest = EmailDigest.extract(
    subject: "Weekly Newsletter",
    sender: "Digest <news@example.com>",
    body: "Here are the top engineering stories from this week."
)
check(updateDigest.category == .update && updateDigest.suggestedReminderPrompt == nil,
      "EmailDigest leaves plain newsletters as update with no reminder chip")

let chipPrompts = EmailDigest.reminderPrompts(from: [
    (subject: "Electric Bill", sender: "Acme <b@acme.com>", body: "Payment due $142.50 due Dec 22"),
    (subject: "Team Sync", sender: "Alex <a@ex.com>", body: "Zoom meeting tomorrow at 2 PM"),
    (subject: "Newsletter", sender: "News <n@ex.com>", body: "Top stories this week"),
])
check(chipPrompts.count == 2, "EmailDigest.reminderPrompts returns only actionable reminder chips")

// Native ChatChartSpec tests
let barSpec = ChatChartSpec.parse(
    language: "fibo-chart",
    body: #"{"type":"bar","title":"Monthly Bills","unit":"$","points":[{"label":"Power","value":142.5},{"label":"Internet","value":79}]}"#
)
check(barSpec?.type == .bar && barSpec?.title == "Monthly Bills" && barSpec?.points.count == 2,
      "ChatChartSpec parses valid bar chart JSON")
check(ChatChartSpec.parse(language: "swift", body: #"{"type":"bar","points":[{"label":"A","value":1}]}"#) == nil,
      "ChatChartSpec ignores non-chart code blocks")
check(ChatChartSpec.parse(language: "fibo-chart", body: #"{"type":"pie","points":[{"label":"A","value":-5}]}"#) == nil,
      "ChatChartSpec rejects negative values in pie charts")
check(ChatChartSpec.parse(language: "fibo-chart", body: #"{"type":"line","points":[{"label":"A""#) == nil,
      "ChatChartSpec returns nil for incomplete streaming JSON")
check(ConversationRouter.wantsChart("Show a bar chart of my expenses"),
      "wantsChart detects bar chart request")
check(!ConversationRouter.wantsChart("What is the capital of France?"),
      "wantsChart ignores ordinary questions")
check(ChatChartSpec.parse(
    language: "fibo-graph",
    body: #"{"type":"bar","title":"Scores","points":[{"label":"A","value":10,},{"label":"B","value":20,},]}"#
)?.points.count == 2,
      "ChatChartSpec accepts fibo-graph alias and trailing commas")

let tableBar = ChatChartSpec.inferred(
    fromTable: ["Item", "Cost"],
    rows: [["Power", "$142.50"], ["Water", "$58.00"], ["Internet", "$79.99"]]
)
check(tableBar?.type == .bar && tableBar?.unit == "$" && tableBar?.points.count == 3,
      "ChatChartSpec infers currency bar chart from Markdown table")

let tablePie = ChatChartSpec.inferred(
    fromTable: ["Category", "Share"],
    rows: [["Housing", "45%"], ["Food", "25%"], ["Savings", "30%"]]
)
check(tablePie?.type == .pie && tablePie?.unit == "%" && tablePie?.points.count == 3,
      "ChatChartSpec infers pie chart from percentage table summing near 100")

check(ChatChartSpec.inferred(
    fromTable: ["Company", "Order ID"],
    rows: [["Bambu", "811349571153"], ["Acme", "992288334455"]]
) == nil,
      "ChatChartSpec does not plot order IDs")

check(ChatChartSpec.inferred(
    fromTable: ["Item", "Release"],
    rows: [["Alpha", "2024"], ["Beta", "2025"]]
) == nil,
      "ChatChartSpec does not plot plain year columns")
check(ChatChartSpec.parse(
    language: "fibo-chart",
    body: #"{"type":"bar","title":"Gold Price in the Dollar","unit":"troy ounces","points":[{"label":"Example Value","value":42}]}"#
) == nil,
      "ChatChartSpec rejects placeholder example-value charts")

try testSesame()
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
if failures > 0 { exit(1) }
