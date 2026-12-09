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
