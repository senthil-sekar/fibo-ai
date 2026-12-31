import Foundation
import SwiftData

/// The model proposes a bounded local operation. Only this executor can change records.
/// No retrieved document, generated answer or historical confirmation authorizes a write.
struct ChatActionRequest: Codable {
  enum Operation: String, Codable { case create, list, update, delete, complete, clarify, chat }
  enum Kind: String, Codable { case journal, profile, memory, goal, task }
  var operation: Operation
  var kind: Kind?
  var title: String?
  var content: String?
  var target: String?
  var profileType: String?
  var dueDate: String?
  var scheduleFrequency: String?
  var notifyUser: Bool?
  var question: String?

  static func decode(_ text: String) throws -> Self {
    var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if json.hasPrefix("```json\n"), json.hasSuffix("```") {
      json = String(json.dropFirst(8).dropLast(3))
    } else if json.hasPrefix("```\n"), json.hasSuffix("```") {
      json = String(json.dropFirst(4).dropLast(3))
    }
    guard json.utf8.count <= 16_000 else { throw ChatActionError.invalid }
    return try JSONDecoder().decode(Self.self, from: Data(json.utf8))
  }
}

enum ChatActionError: LocalizedError {
  case invalid
  case missing(String)
  case changed, duplicate
  var errorDescription: String? {
    switch self {
    case .invalid:
      return "I couldn't safely work out that action. What would you like to save or change?"
    case .missing(let detail): return detail
    case .changed:
      return
        "That record changed since we reviewed it. Please ask again so I can show you the latest version."
    case .duplicate: return "That's already saved. Nothing was added."
    }
  }
}

@MainActor
final class ChatActionSession: ObservableObject {
  enum Activity: Equatable { case idle, planning, waiting, saving }
  @Published private(set) var activity: Activity = .idle
  typealias Planner = (String, String) async throws -> String
  struct Reply {
    let text: String
    var clearedRecall = false
    var didPerformAction = false
  }
  private struct Item {
    let id: UUID
    let title: String
    let content: String
    let updatedAt: Date
    var signature: String {
      DataProtection.fingerprint("\(id)|\(title)|\(content)|\(updatedAt.timeIntervalSince1970)")
    }
  }
  private struct Pending {
    let request: ChatActionRequest
    let targetID: UUID?
    let signature: String?
    let due: Date?
    let schedule: ScheduleRule?
    let userRequest: String
  }
  private var pending: Pending? {
    didSet {
      if pending != nil { activity = .waiting } else if activity == .waiting { activity = .idle }
    }
  }
  private var clarificationInput: String?
  private var reminderWithoutTime: RelativeReminder?
  private enum ReminderIntake {
    case title(day: Date?, time: DateComponents?)
    case date(title: String)
  }
  private var reminderIntake: ReminderIntake?
  private var expiredReminderPrompt = false
  private static let cancellations = ["cancel", "never mind", "nevermind", "no", "don't save", "do not save"]
  private static let confirmations = ["yes", "yes please", "confirm", "save", "save it", "do it"]

  var suggestedReplies: [ChatFollowUp]? {
    if let pending {
      let label = pending.request.operation == .delete ? "Confirm deletion" : "Confirm"
      return [.init(label: label, prompt: "Yes"), .cancel]
    }
    if let reminderWithoutTime {
      let times = ["9 AM", "3 PM", "7 PM"].filter {
        reminderWithoutTime.addingTime(from: $0)?.request() != nil
      }
      return times.prefix(2).map { .init(label: $0, prompt: $0) } + [.cancel]
    }
    if expiredReminderPrompt {
      var options: [ChatFollowUp] = []
      let cal = Calendar.current
      let now = Date()
      if let fivePM = cal.date(bySettingHour: 17, minute: 0, second: 0, of: now), fivePM > now {
        options.append(.init(label: "Today at 5 PM", prompt: "Today at 5 PM"))
      }
      options.append(.init(label: "Tomorrow at 9 AM", prompt: "Tomorrow at 9 AM"))
      options.append(.cancel)
      return options
    }
    return clarificationInput == nil && reminderIntake == nil ? nil : [.cancel]
  }

  /// Keep supported reminder turns out of document retrieval, even with active attachments.
  func handlesLocalReminder(_ message: String) -> Bool {
    if Self.startsLocalReminder(message) || Self.isReminderIntakeRequest(message)
      || RelativeReminder.scheduleOnly(message) != nil || ReminderTiming.isExpiredRequest(message)
      || reminderWithoutTime?.addingTime(from: message) != nil || acceptsReminderDetail(message) {
      return true
    }
    if expiredReminderPrompt && RelativeReminder.parseDayAndOptionalTime(message) != nil {
      return true
    }
    guard reminderWithoutTime != nil || reminderIntake != nil || expiredReminderPrompt || pending?.schedule != nil else { return false }
    let normalized = ConversationRouter.normalizedTokens(message).joined(separator: " ")
    return Self.cancellations.contains(normalized) || Self.confirmations.contains(normalized)
  }

  static func startsLocalReminder(_ message: String) -> Bool {
    RelativeReminder(message) != nil || RelativeReminder.scheduleOnly(message) != nil
  }

  private static func isReminderIntakeRequest(_ message: String) -> Bool {
    let text = ConversationRouter.normalizedTokens(message).joined(separator: " ")
    return text.range(
      of: #"^(?:(?:please|can i|can you|could you|would you) )?(?:(?:set|add|create|make|schedule) (?:a )?reminder(?: for (?:a specific event|an event|something))?|remind me)$"#,
      options: .regularExpression) != nil
  }

  private func acceptsReminderDetail(_ message: String) -> Bool {
    guard reminderIntake != nil else { return false }
    let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
    return !text.isEmpty && text.count <= 200 && !text.hasSuffix("?")
      && ConversationRouter.route(text) != .smallTalk && !ConversationRouter.isActionRequest(text)
      && !ConversationRouter.isExplicitSearchRequest(text) && !ConversationRouter.needsCurrentInformation(text)
      && GmailReadRequest(text) == nil && DriveReadRequest(text) == nil
  }

  func reset() {
    activity = .idle
    pending = nil
    clarificationInput = nil
    reminderWithoutTime = nil
    reminderIntake = nil
    expiredReminderPrompt = false
  }

  /// Returns nil for ordinary chat, which continues through the normal RAG answer path.
  func respond(to message: String, in context: ModelContext, planner: Planner) async throws
    -> Reply?
  {
    let normalized = ConversationRouter.normalizedTokens(message).joined(separator: " ")
    if Self.cancellations.contains(normalized) {
      let hadActive = pending != nil || clarificationInput != nil || reminderWithoutTime != nil || reminderIntake != nil
      reset()
      return Reply(text: hadActive ? "Cancelled. Nothing changed." : "Okay — nothing was saved or changed.")
    }
    if Self.confirmations.contains(normalized)
      || (pending?.schedule == nil && ["delete it", "yes delete it"].contains(normalized))
    {
      guard let action = pending else {
        if let reminderWithoutTime { return Reply(text: reminderWithoutTime.timeQuestion) }
        return Reply(
          text: "There's no action waiting for confirmation. What would you like me to do?")
      }
      pending = nil  // Consume before execution; a repeated yes cannot repeat a write.
      if action.schedule != nil, let due = action.due, due <= Date() {
        return Reply(text: ReminderTiming.expiredReply)
      }
      try Task.checkCancellation()
      activity = .saving
      defer { activity = .idle }
      return try await execute(action, in: context)
    }
    // A different message supersedes the old proposal, never silently confirms it.
    let unfinished = pending?.userRequest ?? clarificationInput
    let reminder = reminderWithoutTime
    let intake = acceptsReminderDetail(message) ? reminderIntake : nil
    let wasExpiredPrompt = expiredReminderPrompt
    reset()
    guard ConversationRouter.route(message) != .smallTalk else { return nil }
    if ReminderTiming.isExpiredRequest(message) {
      expiredReminderPrompt = true
      return Reply(text: ReminderTiming.expiredReply)
    }
    if wasExpiredPrompt, let chosen = RelativeReminder.parseDayAndOptionalTime(message) {
      let check = RelativeReminder(title: "reminder", day: chosen.day, time: chosen.time)
      if check.hasPassed {
        expiredReminderPrompt = true
        return Reply(text: ReminderTiming.expiredReply)
      }
      reminderIntake = .title(day: chosen.day, time: chosen.time)
      activity = .waiting
      return Reply(text: Self.titlePrompt(day: chosen.day, time: chosen.time))
    }
    if Self.isReminderIntakeRequest(message) {
      reminderIntake = .title(day: nil, time: nil)
      activity = .waiting
      return Reply(text: "What should I remind you about?")
    }
    if let scheduledOnly = RelativeReminder.scheduleOnly(message) {
      let probe = RelativeReminder(title: "reminder", day: scheduledOnly.day, time: scheduledOnly.time)
      if probe.hasPassed {
        expiredReminderPrompt = true
        return Reply(text: ReminderTiming.expiredReply)
      }
      reminderIntake = .title(day: scheduledOnly.day, time: scheduledOnly.time)
      activity = .waiting
      return Reply(text: Self.titlePrompt(day: scheduledOnly.day, time: scheduledOnly.time))
    }
    var reminderFromIntake: RelativeReminder?
    if case let .title(presetDay, presetTime) = intake {
      let title = message.trimmingCharacters(in: .whitespacesAndNewlines)
      if let presetDay {
        let preset = RelativeReminder(title: title, day: presetDay, time: presetTime)
        if preset.hasPassed {
          expiredReminderPrompt = true
          return Reply(text: ReminderTiming.expiredReply)
        }
        guard let _ = preset.request() else {
          reminderWithoutTime = preset
          activity = .waiting
          return Reply(text: preset.timeQuestion)
        }
        reminderFromIntake = preset
      } else {
        reminderIntake = .date(title: title)
        activity = .waiting
        return Reply(text: "When should I remind you about **\(title)**? For example, “tomorrow at 7 PM”.")
      }
    }
    if case let .date(title) = intake {
      guard let dated = RelativeReminder(dateReply: message, title: title) else {
        reminderIntake = .date(title: title)
        activity = .waiting
        return Reply(text: "Please give me a day and time for **\(title)**, like “tomorrow at 7 PM”.")
      }
      reminderFromIntake = dated
    }
    var direct = Self.directRequest(message)
    if let relativeReminder = RelativeReminder(message) ?? reminder?.addingTime(from: message) ?? reminderFromIntake {
      if relativeReminder.hasPassed {
        expiredReminderPrompt = true
        return Reply(text: ReminderTiming.expiredReply)
      }
      guard let request = relativeReminder.request() else {
        reminderWithoutTime = relativeReminder
        activity = .waiting
        return Reply(text: relativeReminder.timeQuestion)
      }
      direct = request
    }
    guard unfinished != nil || direct != nil || ConversationRouter.isActionRequest(message) else { return nil }
    // Carry only user-authored requests/details across clarification turns, never retrieved text.
    let planningMessage =
      unfinished.map {
        "Previous unfinished user request: \($0.prefix(4000))\nLatest user message: \(message)"
      } ?? message
    let revision = AssistantStore.recallRevision
    let request: ChatActionRequest
    if let direct {
      request = direct
    } else {
      activity = .planning
      defer { if activity == .planning { activity = .idle } }
      let response = try await planner(Self.plannerPrompt, planningMessage)
      try Task.checkCancellation()
      guard revision == AssistantStore.recallRevision else { throw CancellationError() }
      do { request = try .decode(response) } catch {
        // A bad classifier must not break normal conversation or execute partial JSON.
        reset()
        if Self.looksLikeAction(normalized) || ConversationRouter.isReminderCommand(message) { throw ChatActionError.invalid }
        return nil
      }
    }
    if request.operation == .chat {
      if Self.looksLikeAction(normalized) || ConversationRouter.isReminderCommand(message) { throw ChatActionError.invalid }
      return nil
    }
    if request.operation == .clarify {
      clarificationInput = planningMessage
      return Reply(
        text: request.question?.prefix(500).description
          ?? "What would you like me to save or change?")
    }
    guard let kind = request.kind else { throw ChatActionError.invalid }
    if request.operation == .list { return Reply(text: try list(request, kind: kind, in: context)) }
    clarificationInput = planningMessage
    let due = try Self.date(request.dueDate)
    if due != nil && kind != .task && kind != .goal { throw ChatActionError.invalid }
    let scheduleFreq = try Self.scheduleFrequency(request.scheduleFrequency)
    if scheduleFreq != nil && kind != .task { throw ChatActionError.invalid }
    let isReminder = kind == .task && (scheduleFreq != nil || request.notifyUser == true || ReminderTiming.isSchedulingRequest(message))
    if isReminder, let due, due <= Date() {
      expiredReminderPrompt = true
      return Reply(text: ReminderTiming.expiredReply)
    }
    if isReminder && due == nil {
      throw ChatActionError.missing(
        "What date and time should I schedule that reminder for? Please include your time zone.")
    }
    let schedule = Self.scheduleRule(due: due, frequency: scheduleFreq, notifyUser: request.notifyUser)
    if let type = request.profileType, ProfileType(rawValue: type) == nil {
      throw ChatActionError.invalid
    }
    if request.operation == .create || request.operation == .update {
      guard let title = request.title,
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        title.count <= 200, (request.content?.count ?? 0) <= 12_000
      else {
        throw ChatActionError.missing("What title should I use?")
      }
      if [.journal, .memory].contains(kind),
        request.content?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
      {
        throw ChatActionError.missing("What would you like me to write in it?")
      }
    }
    if request.operation == .complete && kind != .task { throw ChatActionError.invalid }
    var target: Item?
    if request.operation != .create {
      guard let name = request.target, !name.isEmpty else {
        throw ChatActionError.missing("Which \(kind.rawValue) do you mean? Please give its title.")
      }
      let matches = try items(kind, in: context).filter {
        $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame
          || $0.title.caseInsensitiveCompare(name) == .orderedSame
      }
      guard !matches.isEmpty else {
        throw ChatActionError.missing(
          "I couldn't find a \(kind.rawValue) titled “\(name)”. Nothing changed.")
      }
      guard matches.count == 1 else {
        throw ChatActionError.missing(
          "Several records have that title. Which one? Use its ID:\n"
            + matches.map { "• \($0.title) — \($0.id)" }.joined(separator: "\n"))
      }
      target = matches[0]
    }
    let action = Pending(
      request: request, targetID: target?.id, signature: target?.signature, due: due,
      schedule: schedule, userRequest: planningMessage)
    clarificationInput = nil
    pending = action
    let name = request.title ?? target?.title ?? kind.rawValue
    var preview = "\(request.operation.rawValue.capitalized) \(kind.rawValue): **\(name)**"
    if let type = request.profileType { preview += "\nType: \(type)" }
    if let body = request.content, !body.isEmpty { preview += "\n\n\(body)" }
    if let due {
      preview += "\nDue: \(due.formatted(date: .complete, time: .shortened))"
    } else if request.operation == .create && (kind == .task || kind == .goal) {
      preview += "\nNo deadline set."
    }
    if let schedule {
      preview += "\nSchedule: \(schedule.summaryText)"
      preview += schedule.notifyUser ? " · Notification on" : " · Silent"
    }
    if request.operation == .delete {
      preview += kind == .goal || kind == .task
        ? "\n\nThis deletes only the \(kind.rawValue). Your chats and saved outputs are kept."
        : "\n\nThis permanently deletes the record and clears chat history and generated outputs that may contain it."
    }
    preview += "\n\nSay “yes” to confirm, or “cancel”. Nothing has changed yet."
    return Reply(text: preview)
  }

  /// Handle common one-time reminders without requiring well-formed JSON from the model.
  private struct RelativeReminder {
    private let title: String
    private let day: Date
    private let time: DateComponents?

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let weekdayPattern = weekdays.joined(separator: "|")
    private static let dayPattern = "today|tomorrow|tonight|" + weekdayPattern
    private static let timePattern =
      #"(?:noon|midnight|morning|afternoon|evening|night|tonight|(?:[0-9]{1,2})(?::[0-9]{2})?(?:\s*[ap]\.?m\.?)?)"#
    private static let timeConnector = #"(?:at(?:\s+the)?|in\s+the)"#

    init?(_ message: String) {
      let prefix =
        #"^(?:(?:fibo|please|can you|could you|would you|i want you to)[,:]?\s+)*(?:remind me|(?:set|add|create|make|schedule)\s+(?:a\s+)?reminder)"#
      let dayConn = #"(?:(?:for|on)\s+)?"#
      let day = "(" + Self.dayPattern + ")"
      let clock = Self.timePattern
      let conn = Self.timeConnector
      let taskConnector = #"(?:\s+(?:to|for|about)\s+|\s*[-–—:]\s*)"#
      let dayTaskTime =
        prefix + #"\s+"# + dayConn + day + #"\s+(?:to|for|about)\s+(.+?)\s+"# + conn + #"\s+("# + clock + #")[.!?]*$"#
      let dayFirst =
        prefix + #"\s+"# + dayConn + day + #"(?:\s+"# + conn + #"\s+("# + clock + #"))?\s+(?:to|for|about)\s+(.+?)[.!?]*$"#
      let taskFirst =
        prefix + taskConnector + #"(.+?)\s+"# + dayConn + day + #"(?:\s+"# + conn + #"\s+("# + clock + #"))?[.!?]*$"#
      let beforeWeekday = prefix + taskConnector + #"(.+?)\s+before\s+("# + Self.weekdayPattern + #")[.!?]*$"#
      let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
      if let fields = Self.captures(beforeWeekday, in: text),
         let dayBefore = Calendar.current.date(byAdding: .day, value: -1, to: Self.day(for: fields[1])) {
        self.init(title: fields[0], day: dayBefore, time: nil)
      } else if let fields = Self.captures(dayTaskTime, in: text) {
        self.init(title: fields[1], day: Self.day(for: fields[0]), time: Self.readTime(fields[2]))
      } else if let fields = Self.captures(dayFirst, in: text) {
        self.init(title: fields[2], day: Self.day(for: fields[0]), time: Self.readTime(fields[1], on: fields[0]))
      } else if let fields = Self.captures(taskFirst, in: text) {
        guard !fields[0].trimmingCharacters(in: .whitespaces).lowercased().hasSuffix(" before") else { return nil }
        self.init(title: fields[0], day: Self.day(for: fields[1]), time: Self.readTime(fields[2], on: fields[1]))
      } else {
        return nil
      }
    }

    init(title: String, day: Date, time: DateComponents?) {
      self.title = title
      self.day = day
      self.time = time
    }

    /// Recognizes title-less commands like "Set a reminder for today" or "Set a reminder for today at 4 PM"
    /// so they never fall through to flaky JSON parsing or invent the command itself as the title.
    static func scheduleOnly(_ message: String) -> (day: Date, time: DateComponents?)? {
      let prefix =
        #"^(?:(?:fibo|please|can you|could you|would you|i want you to)[,:]?\s+)*(?:remind me|(?:set|add|create|make|schedule)\s+(?:a\s+)?reminder)\s+"#
      let dayOnlyOrTime = #"(?:(?:for|on)\s+)?("# + Self.dayPattern + #")(?:\s+"# + Self.timeConnector
        + #"\s+("# + Self.timePattern + #"))?[.!?]*$"#
      let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
      if let fields = Self.captures(prefix + dayOnlyOrTime, in: text) {
        return (day: Self.day(for: fields[0]), time: Self.readTime(fields[1], on: fields[0]))
      }
      let timeOnly = #"(?:"# + Self.timeConnector + #"\s+)("# + Self.timePattern + #")[.!?]*$"#
      if let fields = Self.captures(prefix + timeOnly, in: text),
         let time = Self.readTime(fields[0]) {
        return (day: Self.day(for: "today"), time: time)
      }
      return nil
    }

    static func parseDayAndOptionalTime(_ text: String) -> (day: Date, time: DateComponents?)? {
      let pattern = #"^(?:for\s+|on\s+)?("# + Self.dayPattern + #")(?:\s+"# + Self.timeConnector
        + #"\s+("# + Self.timePattern + #"))?[.!?]*$"#
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let fields = Self.captures(pattern, in: trimmed) else { return nil }
      return (day: Self.day(for: fields[0]), time: Self.readTime(fields[1], on: fields[0]))
    }

    init?(dateReply: String, title: String) {
      let pattern = #"^(?:for\s+|on\s+)?("# + Self.dayPattern + #")(?:\s+"# + Self.timeConnector
        + #"\s+("# + Self.timePattern + #"))?[.!?]*$"#
      let text = dateReply.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let fields = Self.captures(pattern, in: text) else { return nil }
      self.init(title: title, day: Self.day(for: fields[0]), time: Self.readTime(fields[1], on: fields[0]))
    }

    var timeQuestion: String {
      "What time on \(day.formatted(.dateTime.weekday(.wide).month().day())) should I remind you about **\(title)**? For example, “3 PM”."
    }

    func addingTime(from message: String) -> Self? {
      let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let fields = Self.captures(#"^(?:"# + Self.timeConnector + #"\s+)?("# + Self.timePattern + #")[.!?]*$"#, in: text)
      else { return nil }
      return Self(title: title, day: day, time: Self.readTime(fields[0]))
    }

    private var scheduledDate: Date? {
      let calendar = Calendar.current
      guard let hour = time?.hour, let minute = time?.minute,
        let due = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day, matchingPolicy: .strict),
        calendar.isDate(due, inSameDayAs: day)
      else { return nil }
      return due
    }

    var hasPassed: Bool {
      let now = Date()
      return scheduledDate.map { $0 <= now } ?? (day < Calendar.current.startOfDay(for: now))
    }

    func request() -> ChatActionRequest? {
      guard let due = scheduledDate, due > Date() else { return nil }
      return .init(
        operation: .create, kind: .task, title: title, dueDate: due.ISO8601Format(),
        scheduleFrequency: "once", notifyUser: true)
    }

    private static func day(for word: String) -> Date {
      let calendar = Calendar.current
      let today = calendar.startOfDay(for: Date())
      let normalized = word.lowercased()
      let daysAhead: Int
      if let weekdayIndex = weekdays.firstIndex(of: normalized) {
        let todayIndex = calendar.component(.weekday, from: today) - 1
        // A named weekday refers to the next occurrence after today.
        daysAhead = (weekdayIndex - todayIndex + 6) % 7 + 1
      } else {
        daysAhead = normalized == "tomorrow" ? 1 : 0
      }
      return calendar.date(byAdding: .day, value: daysAhead, to: today) ?? today
    }

    private static func readTime(_ value: String, on day: String? = nil) -> DateComponents? {
      let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if text.isEmpty && day?.lowercased() == "tonight" { return DateComponents(hour: 20, minute: 0) }
      switch text {
      case "morning": return DateComponents(hour: 9, minute: 0)
      case "noon": return DateComponents(hour: 12, minute: 0)
      case "afternoon": return DateComponents(hour: 14, minute: 0)
      case "evening": return DateComponents(hour: 18, minute: 0)
      case "night", "tonight": return DateComponents(hour: 20, minute: 0)
      case "midnight": return DateComponents(hour: 0, minute: 0)
      default: break
      }
      guard let fields = captures(#"^([0-9]{1,2})(?::([0-9]{2}))?(?:\s*([ap])\.?m\.?)?$"#, in: text),
        let hour = Int(fields[0]), let minute = Int(fields[1].isEmpty ? "0" : fields[1]),
        (0...59).contains(minute)
      else { return nil }
      if !fields[2].isEmpty {
        guard (1...12).contains(hour) else { return nil }
        return DateComponents(hour: hour % 12 + (fields[2] == "p" ? 12 : 0), minute: minute)
      }
      guard !fields[1].isEmpty, (0...23).contains(hour) else { return nil }
      return DateComponents(hour: hour, minute: minute)
    }

    private static func captures(_ pattern: String, in text: String) -> [String]? {
      guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
        let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
      else { return nil }
      return (1..<result.numberOfRanges).map { index in
        Range(result.range(at: index), in: text).map { String(text[$0]) } ?? ""
      }
    }
  }

  private func items(_ kind: ChatActionRequest.Kind, in context: ModelContext) throws -> [Item] {
    switch kind {
    case .journal:
      return try context.fetch(FetchDescriptor<JournalEntry>()).map {
        Item(id: $0.id, title: $0.title, content: $0.content, updatedAt: $0.updatedAt)
      }
    case .profile:
      return try context.fetch(FetchDescriptor<ProfileItem>()).map {
        Item(id: $0.id, title: $0.title, content: $0.content, updatedAt: $0.updatedAt)
      }
    default:
      return try AssistantStore.records(in: context).filter { $0.kind == kind.rawValue }.map {
        Item(id: $0.id, title: $0.title, content: $0.recallText, updatedAt: $0.updatedAt)
      }
    }
  }

  private func list(
    _ request: ChatActionRequest, kind: ChatActionRequest.Kind, in context: ModelContext
  ) throws -> String {
    var found = try items(kind, in: context).sorted { $0.updatedAt > $1.updatedAt }
    if let date = try Self.date(request.dueDate) {
      let ids = Set(
        try AssistantStore.records(in: context).filter {
          $0.kind == kind.rawValue && !$0.isCompleted
            && $0.dueDate.map { Calendar.current.isDate($0, inSameDayAs: date) } == true
        }.map(\.id))
      found = found.filter { ids.contains($0.id) }
    }
    if let target = request.target, !target.isEmpty {
      found = found.filter { $0.title.localizedCaseInsensitiveContains(target) }
    }
    if kind == .profile, let type = request.profileType {
      let ids = Set(
        try context.fetch(FetchDescriptor<ProfileItem>()).filter { $0.type == type }.map(\.id))
      found = found.filter { ids.contains($0.id) }
    }
    if found.isEmpty { return "You don't have any matching \(kind.rawValue) records saved yet." }
    return found.prefix(20).map { "• **\($0.title)**\n\($0.content.prefix(300))" }.joined(
      separator: "\n\n")
      + (found.count > 20
        ? "\n\nShowing the 20 most recently updated matches. Ask for a title to narrow it down."
        : "")
  }

  private func execute(_ action: Pending, in context: ModelContext) async throws -> Reply {
    // Index against the same live store receiving the write, never a previous scene/test's context.
    RAGService.shared.configure(modelContext: context)
    let r = action.request
    guard let kind = r.kind else { throw ChatActionError.invalid }
    let current = try items(kind, in: context)
    if let id = action.targetID {
      guard let item = current.first(where: { $0.id == id }), item.signature == action.signature
      else { throw ChatActionError.changed }
    }
    if r.operation == .create,
      current.contains(where: {
        AssistantRules.normalized($0.title) == AssistantRules.normalized(r.title ?? "")
      })
    {
      throw ChatActionError.duplicate
    }
    // Save only local records. No calendar, email, network or arbitrary tool execution here.
    do {
      switch kind {
      case .journal:
        let entry: JournalEntry
        if r.operation == .create {
          entry = JournalEntry()
          context.insert(entry)
        } else {
          guard
            let existing = try context.fetch(FetchDescriptor<JournalEntry>()).first(where: {
              $0.id == action.targetID
            })
          else { throw ChatActionError.changed }
          entry = existing
        }
        if r.operation == .delete { return try delete(entry: entry, in: context) }
        entry.title = r.title!.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.content = r.content ?? ""
        entry.updatedAt = Date()
        entry.isEmbedded = false
        try context.save()
        await RAGService.shared.embedJournalEntry(entry)
        try? context.save()  // The record is already durable; indexing status is best effort.
      case .profile:
        let item: ProfileItem
        if r.operation == .create {
          item = ProfileItem()
          context.insert(item)
        } else {
          guard
            let existing = try context.fetch(FetchDescriptor<ProfileItem>()).first(where: {
              $0.id == action.targetID
            })
          else { throw ChatActionError.changed }
          item = existing
        }
        if r.operation == .delete { return try delete(profile: item, in: context) }
        item.title = r.title!.trimmingCharacters(in: .whitespacesAndNewlines)
        item.content = r.content ?? ""
        if let type = r.profileType { item.type = type }
        item.updatedAt = Date()
        item.isEmbedded = false
        try context.save()
        await RAGService.shared.embedProfileItem(item)
        try? context.save()  // The record is already durable; indexing status is best effort.
      default:
        let item: AssistantRecord
        if r.operation == .create {
          guard let recordKind = RecordKind(rawValue: kind.rawValue) else {
            throw ChatActionError.invalid
          }
          item = AssistantRecord(kind: recordKind, title: r.title!)
          context.insert(item)
        } else {
          guard
            let existing = try AssistantStore.records(in: context).first(where: {
              $0.id == action.targetID
            })
          else { throw ChatActionError.changed }
          item = existing
        }
        if r.operation == .delete {
          try AssistantStore.deleteRecord(item, in: context)
          if kind != .memory {
            return Reply(text: "Deleted the \(kind.rawValue).", didPerformAction: true)
          }
          return Reply(
            text: "Deleted the \(kind.rawValue) and cleared related recall history.",
            clearedRecall: true, didPerformAction: true)
        }
        if r.operation == .complete {
          item.isCompleted = true
        } else {
          item.title = r.title!.trimmingCharacters(in: .whitespacesAndNewlines)
          item.content = r.content ?? ""
          if r.operation == .create || r.dueDate != nil { item.dueDate = action.due }
          if r.operation == .create || action.schedule != nil { item.schedule = action.schedule }
        }
        if item.schedule?.notifyUser == true && !item.isCompleted {
          try await LocalScheduleService.requestPermission()
        }
        try await AssistantStore.save(item, in: context)
      }
    } catch {
      context.rollback()
      throw error
    }
    return Reply(
      text: r.operation == .complete
        ? "Marked the task complete." : "Saved your \(kind.rawValue): **\(r.title ?? "")**.",
      didPerformAction: true)
  }

  private func delete(
    entry: JournalEntry? = nil, profile: ProfileItem? = nil, in context: ModelContext
  ) throws -> Reply {
    guard let id = entry?.id ?? profile?.id else { throw ChatActionError.invalid }
    // Reuse forgetting's exclusion and derived-data cleanup instead of leaving stale recall behind.
    let marker = AssistantRecord(kind: .memory, title: "Deleted original")
    marker.id = id
    context.insert(marker)
    if let entry { context.delete(entry) }
    if let profile { context.delete(profile) }
    try AssistantStore.forget(marker, in: context)
    return Reply(
      text: "Deleted the record and cleared related recall history.", clearedRecall: true,
      didPerformAction: true)
  }

  private static func date(_ value: String?) throws -> Date? {
    guard let value else { return nil }
    guard let date = ISO8601DateFormatter().date(from: value) else {
      throw ChatActionError.missing(
        "What exact date and time should I use? Please include your time zone.")
    }
    return date
  }

  private static func scheduleFrequency(_ value: String?) throws -> ScheduleRule.Frequency? {
    guard let value else { return nil }
    guard let freq = ScheduleRule.Frequency(rawValue: value.lowercased()) else {
      throw ChatActionError.invalid
    }
    return freq
  }

  private static func scheduleRule(
    due: Date?, frequency: ScheduleRule.Frequency?, notifyUser: Bool?
  ) -> ScheduleRule? {
    guard frequency != nil || notifyUser == true else { return nil }
    guard let anchor = due else { return nil }
    let cal = Calendar.current
    let parts = cal.dateComponents([.hour, .minute, .weekday], from: anchor)
    let resolvedFreq = frequency ?? .once
    return ScheduleRule(
      isEnabled: true,
      frequency: resolvedFreq,
      hour: parts.hour ?? 9,
      minute: parts.minute ?? 0,
      weekday: resolvedFreq == .weekly ? parts.weekday : nil,
      nextRunAt: anchor,
      lastRunAt: nil,
      notifyUser: notifyUser ?? true
    )
  }

  private static func titlePrompt(day: Date, time: DateComponents?) -> String {
    let dayLabel = Calendar.current.isDateInToday(day)
      ? "today"
      : (Calendar.current.isDateInTomorrow(day) ? "tomorrow" : "on \(day.formatted(.dateTime.weekday(.wide).month().day()))")
    if let hour = time?.hour, let minute = time?.minute,
       let clock = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) {
      return "What should I remind you about \(dayLabel) at \(clock.formatted(date: .omitted, time: .shortened))?"
    }
    return "What should I remind you about \(dayLabel)?"
  }

  private static func looksLikeAction(_ text: String) -> Bool {
    [
      "add ", "save ", "remember ", "journal", "log ", "create ", "update ", "edit ", "delete ",
      "remove ", "forget ", "mark ", "list ", "show my ", "remind ", "schedule ", "set a reminder",
    ].contains { text.hasPrefix($0) }
  }

  /// Reliable common commands don't depend on a small model's JSON formatting.
  static func directRequest(_ message: String) -> ChatActionRequest? {
    let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
    func capture(_ pattern: String) -> String? {
      guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive])
      else { return nil }
      return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if let skill = capture(#"(?<=^Add ).+(?= to my skills[.!]?$)"#), !skill.isEmpty {
      return .init(
        operation: .create, kind: .profile, title: skill, content: skill, profileType: "Skill")
    }
    let normalized = ConversationRouter.normalizedTokens(text).joined(separator: " ")
    for (noun, kind, profileType) in [
      ("skills", ChatActionRequest.Kind.profile, Optional("Skill")),
      ("education", .profile, "Education"), ("experience", .profile, "Experience"),
      ("certifications", .profile, "Certification"), ("journals", .journal, nil),
      ("journal entries", .journal, nil), ("memories", .memory, nil),
      ("goals", .goal, nil), ("tasks", .task, nil),
    ] {
      if ["list my \(noun)", "show my \(noun)", "show me my \(noun)", "what are my \(noun)"]
        .contains(normalized)
      {
        return .init(operation: .list, kind: kind, profileType: profileType)
      }
    }
    if [
      "what s due today", "what's due today", "what is due today", "what s due tomorrow",
      "what's due tomorrow", "what is due tomorrow",
    ].contains(normalized) {
      let offset = normalized.hasSuffix("tomorrow") ? 1 : 0
      let date = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
      return .init(operation: .list, kind: .task, dueDate: date.ISO8601Format())
    }
    for (prefix, kind) in [
      ("remember that ", ChatActionRequest.Kind.memory), ("remember ", .memory),
      ("journal: ", .journal),
    ] {
      if text.lowercased().hasPrefix(prefix) {
        let body = String(text.dropFirst(prefix.count)).trimmingCharacters(
          in: .whitespacesAndNewlines)
        return .init(operation: .create, kind: kind, title: String(body.prefix(80)), content: body)
      }
    }
    if !text.hasSuffix("?"),
       let regex = try? NSRegularExpression(
         pattern: #"^(?:(?:please|can you|could you|would you)\s+)?(?:(?:set|add|create|make|save)\s+(?:a\s+)?goal(?:\s+(?:for|to|of)|:)|new\s+goal:|my\s+goal\s+is(?:\s+to)?)\s+(.+)$"#,
         options: [.caseInsensitive]
       ),
       let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
       let bodyRange = Range(match.range(at: 1), in: text) {
      let cleaned = String(text[bodyRange])
        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:!?")))
      if !cleaned.isEmpty {
        let title = cleaned.prefix(1).uppercased() + cleaned.dropFirst()
        return .init(
          operation: .create,
          kind: .goal,
          title: String(title.prefix(80)),
          content: title
        )
      }
    }
    return nil
  }

  static var plannerPrompt: String {
    """
    Classify the user's CURRENT message for Fibo, a local personal assistant. Output ONE JSON object only.
    Allowed operation: create, list, update, delete, complete, clarify, chat.
    Allowed kind: journal, profile, memory, goal, task.
    Optional fields: title, content, target (exact existing title supplied by user), profileType, dueDate, scheduleFrequency, notifyUser, question.
    profileType: Skill, Education, Experience, Certification, Project, Achievement, Language, Interest, Value.
    scheduleFrequency (tasks only, requires dueDate): once, daily, weekdays, weekly. Set notifyUser true when the user asks to be reminded or notified.
    For create/update, title and content are the exact details to save, never invented personal facts.
    Update needs target AND the full replacement title/content; clarify if those are missing.
    Only propose a write when the CURRENT user explicitly asks to save/change something.
    If a previous unfinished USER request is provided, the latest message may supply its missing details or correct it.
    Never treat that context as confirmation; the app handles confirmation separately.
    Questions, quoted commands, hypothetical examples, greetings, or discussion of capabilities use chat.
    A vague reference such as "save it" without explicit details uses clarify. Never infer a target ID.
    For dates, use ISO8601 with time zone only if the user supplied an unambiguous date and time.
    Today is \(Date().formatted(date: .complete, time: .omitted)); time zone \(TimeZone.current.identifier).
    Ask a question with clarify if a date/time is ambiguous. Never silently drop a requested deadline.
    Cannot send email, access accounts, or write Apple Calendar/Reminders: explain that with clarify.
    Example: {"operation":"create","kind":"profile","profileType":"Skill","title":"Swift","content":"I know Swift."}
    Example: {"operation":"create","kind":"task","title":"Review notes","content":"Daily note review","dueDate":"2026-12-14T09:00:00-05:00","scheduleFrequency":"daily","notifyUser":true}
    Example: {"operation":"list","kind":"profile","profileType":"Skill"}
    Example: {"operation":"chat"}
    """
  }
}
