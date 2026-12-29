import SwiftUI
import WidgetKit

private struct FiboWidgetSnapshot: Codable {
    let headline: String
    let dueCount: Int
    let conflictCount: Int
    let openLoopCount: Int
    let topItems: [String]
    let avatarName: String
    let updatedAt: Date

    static let appGroup = "group.com.fibo.personalai"
    static let storageKey = "fibo.widget.snapshot.v1"

    static let placeholder = FiboWidgetSnapshot(
        headline: "All clear today",
        dueCount: 0,
        conflictCount: 0,
        openLoopCount: 0,
        topItems: ["Tap to ask Fibo anything"],
        avatarName: "Drift",
        updatedAt: Date()
    )
}

private struct FiboWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: FiboWidgetSnapshot
}

private struct FiboWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> FiboWidgetEntry {
        FiboWidgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (FiboWidgetEntry) -> Void) {
        completion(FiboWidgetEntry(date: Date(), snapshot: loadSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FiboWidgetEntry>) -> Void) {
        let entry = FiboWidgetEntry(date: Date(), snapshot: loadSnapshot())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func loadSnapshot() -> FiboWidgetSnapshot {
        guard Bundle.main.bundleIdentifier != "com.fibo.personalai.eval.widget",
              let defaults = UserDefaults(suiteName: FiboWidgetSnapshot.appGroup),
              let data = defaults.data(forKey: FiboWidgetSnapshot.storageKey),
              let decoded = try? JSONDecoder().decode(FiboWidgetSnapshot.self, from: data)
        else { return .placeholder }
        return decoded
    }
}

private struct FiboWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FiboWidgetEntry

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("Fibo · \(entry.snapshot.avatarName)")
                    .font(.caption2.weight(.semibold))
                Text(entry.snapshot.headline)
                    .font(.caption)
                    .lineLimit(2)
            }
            .widgetURL(URL(string: "fibo://today"))
        case .accessoryInline:
            Label("Fibo: \(entry.snapshot.headline)", systemImage: "sparkles")
                .widgetURL(URL(string: "fibo://today"))
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.indigo)
                    Text("Fibo")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                }
                Text(entry.snapshot.headline)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if let first = entry.snapshot.topItems.first {
                    Text(first)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(URL(string: "fibo://today"))
        default:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Fibo Daily Brief", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.indigo)
                    Spacer()
                    Text("\(entry.snapshot.dueCount) due")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.indigo.opacity(0.14), in: Capsule())
                }
                Text(entry.snapshot.headline)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.snapshot.topItems.prefix(3), id: \.self) { line in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.indigo)
                                .frame(width: 5, height: 5)
                            Text(line)
                                .font(.caption)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    Link(destination: URL(string: "fibo://chat")!) {
                        Label("Ask", systemImage: "bubble.left.fill")
                            .font(.caption2.weight(.semibold))
                    }
                    Link(destination: URL(string: "fibo://today")!) {
                        Label("Today", systemImage: "sun.max.fill")
                            .font(.caption2.weight(.semibold))
                    }
                    Link(destination: URL(string: "fibo://trackers")!) {
                        Label("Trackers", systemImage: "chart.bar.fill")
                            .font(.caption2.weight(.semibold))
                    }
                }
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
    }
}

struct FiboDailyBriefWidget: Widget {
    let kind: String = "FiboDailyBriefWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FiboWidgetProvider()) { entry in
            FiboWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Fibo Daily Brief")
        .description("See due items, conflicts, and open loops right on your Home or Lock Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct FiboWidgetBundle: WidgetBundle {
    var body: some Widget {
        FiboDailyBriefWidget()
    }
}
