import EventKit
import SwiftData
import SwiftUI
import UserNotifications

@MainActor
final class NativeActionService: ObservableObject {
    static let shared = NativeActionService()
    let store = EKEventStore()
    @Published private(set) var isWriting = false
    private init() {}
    func calendars(reminder: Bool) async throws -> [EKCalendar] {
        let granted =
            try await reminder ? store.requestFullAccessToReminders() : store.requestFullAccessToEvents()
        guard granted else { throw AssistantError.permissionDenied }
        return store.calendars(for: reminder ? .reminder : .event)
            .filter { $0.allowsContentModifications }
            .filter { !PrivacyPolicy.isStrict || $0.source.sourceType == .local }
    }
    func create(
        task: AssistantRecord, reminder: Bool, title: String, notes: String, date: Date?, end: Date,
        calendarID: String, context: ModelContext
    ) throws {
        guard !isWriting else { throw WorkflowService.WorkflowError.busy }
        guard task.externalID == nil && task.externalKind == nil else {
            throw ActionError.alreadySubmitted
        }
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AssistantError.emptyTitle
        }
        guard let calendar = store.calendar(withIdentifier: calendarID),
            calendar.allowsContentModifications,
            calendar.allowedEntityTypes.contains(reminder ? .reminder : .event)
        else { throw AssistantError.destinationMissing }
        guard !PrivacyPolicy.isStrict || calendar.source.sourceType == .local else {
            throw PrivacyPolicy.PolicyError.localOnly
        }
        if !reminder { guard let date, end > date else { throw AssistantError.invalidDate } }
        isWriting = true
        defer { isWriting = false }
        // Commit intent before writing externally. An interrupted/uncertain write is never retried blindly.
        task.externalKind = reminder ? "pending reminder" : "pending calendar event"
        try context.save()
        var wrote = false
        do {
            if reminder {
                let item = EKReminder(eventStore: store)
                item.title = title
                item.notes = notes
                item.calendar = calendar
                if let date {
                    item.dueDateComponents = Calendar.current.dateComponents(
                        [.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: date)
                }
                try store.save(item, commit: true)
                wrote = true
                task.externalID = item.calendarItemIdentifier
                task.externalKind = "reminder"
            } else if let date {
                let item = EKEvent(eventStore: store)
                item.title = title
                item.notes = notes
                item.calendar = calendar
                item.startDate = date
                item.endDate = end
                item.timeZone = .current
                try store.save(item, span: .thisEvent, commit: true)
                wrote = true
                task.externalID = item.eventIdentifier
                task.externalKind = "calendar event"
            }
            task.updatedAt = Date()
            AssistantStore.log("Created \(task.externalKind ?? "action")", in: context)
            try context.save()
        } catch {
            if !wrote {
                task.externalKind = nil
                try? context.save()
            }
            // If writing succeeded but local persistence failed, the pending state on disk blocks duplicates.
            throw error
        }
    }
    enum ActionError: LocalizedError {
        case alreadySubmitted
        var errorDescription: String? {
            "This task was already submitted or its prior action was interrupted. Check Calendar or Reminders before creating another task; Fibo will not duplicate it automatically."
        }
    }
}

struct NativeActionReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let task: AssistantRecord
    @ObservedObject private var service = NativeActionService.shared
    @State private var reminder = true
    @State private var title: String
    @State private var notes: String
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var end: Date
    @State private var calendars: [EKCalendar] = []
    @State private var calendarID = ""
    @State private var error: String?
    @State private var loading = false
    init(task: AssistantRecord) {
        self.task = task
        _title = State(initialValue: task.title)
        _notes = State(initialValue: task.content)
        _hasDate = State(initialValue: task.dueDate != nil)
        _date = State(initialValue: task.dueDate ?? Date())
        _end = State(initialValue: (task.dueDate ?? Date()).addingTimeInterval(3600))
    }
    var body: some View {
        NavigationStack {
            Form {
                Picker("Action", selection: $reminder) {
                    Text("Reminder").tag(true)
                    Text("Calendar event").tag(false)
                }.onChange(of: reminder) { _, _ in
                    calendars = []
                    calendarID = ""
                }
                TextField("Title", text: $title)
                TextEditor(text: $notes).frame(minHeight: 100)
                if reminder { Toggle("Confirmed due date", isOn: $hasDate) }
                if hasDate || !reminder { DatePicker(reminder ? "Due" : "Start", selection: $date) }
                if !reminder { DatePicker("End", selection: $end) }
                Button("Choose destination and grant access") {
                    loading = true
                    Task {
                        defer { loading = false }
                        do {
                            calendars = try await service.calendars(reminder: reminder)
                            calendarID = calendars.first?.calendarIdentifier ?? ""
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(loading)
                if !calendars.isEmpty {
                    Picker("Destination", selection: $calendarID) {
                        ForEach(calendars, id: \.calendarIdentifier) { calendar in
                            Text("\(calendar.title) · \(calendar.source.title)").tag(calendar.calendarIdentifier)
                        }
                    }
                }
                Text(
                    PrivacyPolicy.isStrict
                        ? "Strict Local allows only device-local destinations. If none exist, keep this as a Fibo task or explicitly enable connected services in Settings."
                        : "Your selected account may sync this title, notes, and date to its provider. Review the destination before confirming."
                )
                .font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Confirm and create \(reminder ? "reminder" : "event")") {
                    do {
                        try service.create(
                            task: task, reminder: reminder, title: title, notes: notes,
                            date: (hasDate || !reminder) ? date : nil, end: end, calendarID: calendarID,
                            context: context)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.disabled(
                    calendarID.isEmpty || title.isEmpty || service.isWriting || task.externalKind != nil)
            }
            .navigationTitle("Review action")
            .toolbar { Button("Cancel") { dismiss() }.disabled(service.isWriting) }
            .interactiveDismissDisabled(service.isWriting)
        }
    }
}

@MainActor
enum OpeningReminder {
    static func schedule(hour: Int, minute: Int) async throws {
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw AssistantError.permissionDenied
        }
        let content = UNMutableNotificationContent()
        content.title = "Your private Fibo"
        content.body = "Open Fibo to review your day."
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: hour, minute: minute), repeats: true)
        try await center.add(
            UNNotificationRequest(identifier: "fibo-opening-reminder", content: content, trigger: trigger)
        )
    }
    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            "fibo-opening-reminder"
        ])
    }
}

@MainActor
enum LocalScheduleService {
    static let refreshTaskIdentifier = "com.fibo.personalai.schedule-refresh"

    private static var isTesting: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static func notificationIdentifiers(for id: UUID) -> [String] {
        let base = "fibo-schedule-\(id.uuidString)"
        return [base] + (2...6).map { "\(base)-d\($0)" }
    }

    static func requestPermission() async throws {
        guard !isTesting else { return }
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw AssistantError.permissionDenied
        }
    }

    static func cancelNotifications(for id: UUID) {
        guard !isTesting else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: notificationIdentifiers(for: id))
    }

    static func syncNotifications(for record: AssistantRecord) async {
        cancelNotifications(for: record.id)
        guard !isTesting,
              let schedule = record.schedule,
              schedule.isEnabled,
              schedule.notifyUser,
              !record.isCompleted else { return }
        if schedule.frequency == .once && (schedule.lastRunAt != nil || schedule.nextRunAt <= Date()) {
            return
        }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }

        let privatePreviews = UserDefaults.standard.bool(forKey: "appLockEnabled")
        let copy = ScheduleRule.notificationText(
            title: record.title, kind: record.kind, privatePreviews: privatePreviews)
        let content = UNMutableNotificationContent()
        content.title = copy.title
        content.body = copy.body
        content.sound = .default
        content.userInfo = ["fiboRecordID": record.id.uuidString, "fiboKind": record.kind]

        let calendar = Calendar.current
        let baseID = "fibo-schedule-\(record.id.uuidString)"
        switch schedule.frequency {
        case .once:
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: schedule.nextRunAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: baseID, content: content, trigger: trigger))
        case .daily:
            let comps = DateComponents(hour: schedule.hour, minute: schedule.minute)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            try? await center.add(UNNotificationRequest(identifier: baseID, content: content, trigger: trigger))
        case .weekly:
            let wd = schedule.weekday ?? calendar.component(.weekday, from: schedule.nextRunAt)
            let comps = DateComponents(hour: schedule.hour, minute: schedule.minute, weekday: wd)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            try? await center.add(UNNotificationRequest(identifier: baseID, content: content, trigger: trigger))
        case .weekdays:
            for wd in 2...6 {
                let comps = DateComponents(hour: schedule.hour, minute: schedule.minute, weekday: wd)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                try? await center.add(UNNotificationRequest(identifier: "\(baseID)-d\(wd)", content: content, trigger: trigger))
            }
        }
    }

    static func sendTestNotification() async throws {
        try await requestPermission()
        guard !isTesting else { return }
        let content = UNMutableNotificationContent()
        let privatePreviews = UserDefaults.standard.bool(forKey: "appLockEnabled")
        content.title = privatePreviews ? "Your private Fibo" : "Fibo notifications active"
        content.body = privatePreviews
            ? "Scheduled reminders and routines are ready."
            : "Local scheduled reminders and routines will notify you here."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        try await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "fibo-test-notification", content: content, trigger: trigger))
    }

    /// Runs any due local routines (workflows when `allowGeneration` is true) and advances due task reminders.
    @discardableResult
    static func runDueSchedules(
        in context: ModelContext,
        now: Date = Date(),
        allowGeneration: Bool = true
    ) async -> Int {
        let records = (try? AssistantStore.records(in: context)) ?? []
        var ran = 0
        for record in records where !record.isCompleted {
            guard var schedule = record.schedule, schedule.isDueToRun(now: now) else { continue }
            if record.kind == "workflow" {
                guard allowGeneration, !WorkflowService.shared.isRunning, !record.references.isEmpty else {
                    continue
                }
                let canGenerate = Configuration.llmMode == .openAI
                    ? !PrivacyPolicy.isStrict
                    : RAGService.shared.isReady
                guard canGenerate else { continue }
                do {
                    _ = try await WorkflowService.shared.run(
                        title: record.title, instruction: record.content,
                        references: record.references, in: context)
                } catch {
                    continue
                }
            } else if record.kind == "task" {
                AssistantStore.log("Scheduled reminder due: \(record.title)", in: context)
            } else {
                continue
            }
            schedule.lastRunAt = now
            if let next = schedule.nextOccurrence(after: now) {
                schedule.nextRunAt = next
                if record.kind == "task", record.dueDate != nil {
                    record.dueDate = next
                }
            } else {
                schedule.isEnabled = false
            }
            record.schedule = schedule
            record.updatedAt = now
            try? context.save()
            await syncNotifications(for: record)
            ran += 1
        }
        return ran
    }
}
