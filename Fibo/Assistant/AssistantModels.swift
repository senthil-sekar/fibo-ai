import Foundation
import SwiftData

/// Local records used by memory, planning, reusable workflows and saved outputs.
/// References are snapshots for display; SourceDetailView resolves the current original.
@Model
final class AssistantRecord {
    var id: UUID = UUID()
    var kind: String = "memory"
    var title: String = ""
    var content: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var dueDate: Date?
    var parentID: UUID?
    var isCompleted: Bool = false
    var isConfirmed: Bool = true
    var referenceData: Data?
    var externalID: String?
    var externalKind: String?
    var scheduleData: Data?

    init(kind: RecordKind, title: String, content: String = "", references: [ChatContext] = []) {
        self.kind = kind.rawValue
        self.title = title
        self.content = content
        self.referenceData = try? JSONEncoder().encode(references)
    }

    var recordKind: RecordKind { RecordKind(rawValue: kind) ?? .memory }
    var references: [ChatContext] {
        get { referenceData.flatMap { try? JSONDecoder().decode([ChatContext].self, from: $0) } ?? [] }
        set { referenceData = try? JSONEncoder().encode(newValue) }
    }
    var schedule: ScheduleRule? {
        get { scheduleData.flatMap { try? JSONDecoder().decode(ScheduleRule.self, from: $0) } }
        set { scheduleData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var sourceID: String { id.uuidString }
    var recallText: String {
        var text = title + "\n" + content
        if kind == "goal" || kind == "task" {
            text += "\nStatus: " + (isCompleted ? "completed" : "open")
            if let dueDate { text += "\nUser-confirmed deadline: " + dueDate.ISO8601Format() }
        }
        if let schedule, schedule.isEnabled {
            text += "\nSchedule: " + schedule.summaryText
        }
        return text
    }
    var isRecallSource: Bool { ["memory", "goal", "task"].contains(kind) && isConfirmed }
}

enum RecordKind: String, CaseIterable, Codable, Identifiable {
    case memory, goal, task, output, workflow, activity
    var id: String { rawValue }
    var title: String {
        switch self {
        case .memory: return "Memories"
        case .goal: return "Goals"
        case .task: return "Tasks"
        case .output: return "Saved outputs"
        case .workflow: return "Workflows"
        case .activity: return "Activity"
        }
    }
    var icon: String {
        switch self {
        case .memory: return "brain"
        case .goal: return "target"
        case .task: return "checklist"
        case .output: return "doc.text"
        case .workflow: return "arrow.triangle.2.circlepath"
        case .activity: return "clock"
        }
    }
}
