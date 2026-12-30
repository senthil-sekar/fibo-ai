import Charts
import SwiftData
import SwiftUI

// MARK: - #4 Daily Brief Card (shown at top of TodayView)

struct DailyBriefCard: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var context
    let brief: DailyBriefSnapshot
    let isRefreshing: Bool
    let onRefresh: () -> Void
    let onAskFibo: (String) -> Void
    let onError: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FiboCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        FiboIconTile(
                            icon: brief.isAllClear ? "checkmark.seal.fill" : "sparkles",
                            tint: brief.isAllClear ? .green : palette.accent
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Daily Brief")
                                .font(.subheadline.weight(.semibold))
                            Text(brief.headline)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button(action: onRefresh) {
                            if isRefreshing {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 28, height: 28)
                                    .background(palette.accent.opacity(0.12), in: Circle())
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh Daily Brief")
                    }

                    // Compact status counters
                    HStack(spacing: 8) {
                        briefPill(count: brief.dueTasks.count, label: "Due", tint: brief.dueTasks.isEmpty ? .secondary : palette.accent)
                        briefPill(count: brief.conflicts.count, label: "Conflicts", tint: brief.conflicts.isEmpty ? .secondary : .orange)
                        briefPill(count: brief.openLoops.count, label: "Loops", tint: brief.openLoops.isEmpty ? .secondary : .blue)
                    }

                    if !brief.conflicts.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Conflict Radar", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            ForEach(brief.conflicts.prefix(3)) { finding in
                                findingRow(finding, tint: .orange)
                            }
                        }
                    }

                    if !brief.openLoops.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Open Loops", systemImage: "arrow.uturn.right.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                            ForEach(brief.openLoops.prefix(3)) { finding in
                                findingRow(finding, tint: .blue)
                            }
                        }
                    }

                    if !brief.dueTasks.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Quick Actions", systemImage: "checklist")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            ForEach(brief.dueTasks.prefix(3)) { task in
                                HStack(spacing: 8) {
                                    Text(task.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Button("Done") {
                                        Task {
                                            do {
                                                try await DailyBriefService.complete(task, in: context)
                                                onRefresh()
                                            } catch { onError(error.localizedDescription) }
                                        }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(palette.fill, in: Capsule())
                                    .buttonStyle(.plain)

                                    Button("Snooze") {
                                        Task {
                                            do {
                                                try await DailyBriefService.snooze(task, days: 1, in: context)
                                                onRefresh()
                                            } catch { onError(error.localizedDescription) }
                                        }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if !brief.learnedTopics.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Your Topics & Habits", systemImage: "brain.head.profile")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(brief.learnedTopics) { topic in
                                        Button {
                                            onAskFibo(topic.prompt)
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "sparkle")
                                                    .font(.caption2)
                                                Text(topic.label)
                                                    .font(.caption.weight(.medium))
                                            }
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(palette.accent.opacity(0.11), in: Capsule())
                                            .overlay(Capsule().strokeBorder(palette.accent.opacity(0.18), lineWidth: 0.5))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            Text("Learned on-device from your recent chats and saved items.")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("DailyBriefCard")
        }
    }

    private func briefPill(count: Int, label: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text("\(count)")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(0.10), in: Capsule())
    }

    private func findingRow(_ finding: RadarFinding, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: finding.icon)
                .font(.caption)
                .foregroundStyle(tint)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(finding.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Ask") {
                onAskFibo(finding.suggestedPrompt)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.12), in: Capsule())
            .buttonStyle(.plain)
        }
    }
}

// MARK: - #3 Auto-Extracted Life Trackers View

struct LifeTrackersView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appState: AppState
    @State private var items: [LifeTrackerItem] = []
    @State private var selectedCategory: LifeTrackerItem.Category?

    private var filtered: [LifeTrackerItem] {
        guard let selectedCategory else { return items }
        return items.filter { $0.category == selectedCategory }
    }

    private var billTotalsByItem: [(title: String, amount: Double)] {
        items
            .filter { $0.category == .bills && ($0.amount ?? 0) > 0 }
            .prefix(6)
            .map { (String($0.title.prefix(14)), $0.amount ?? 0) }
    }

    private var countsByCategory: [(category: String, count: Int)] {
        LifeTrackerItem.Category.allCases.map { cat in
            (cat.rawValue, items.filter { $0.category == cat }.count)
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // Category filter pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill(title: "All", isActive: selectedCategory == nil) {
                            selectedCategory = nil
                        }
                        ForEach(LifeTrackerItem.Category.allCases) { category in
                            let count = items.filter { $0.category == category }.count
                            filterPill(
                                title: "\(category.rawValue) (\(count))",
                                isActive: selectedCategory == category
                            ) {
                                selectedCategory = category
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }

                // Native Swift Chart breakdown
                if !items.isEmpty {
                    FiboCard {
                        VStack(alignment: .leading, spacing: 10) {
                            let showBillsChart = (selectedCategory == .bills || selectedCategory == nil) && billTotalsByItem.count >= 2
                            Text(showBillsChart ? "Tracked Bills & Amounts" : "Items by Tracker")
                                .font(.subheadline.weight(.semibold))

                            if showBillsChart {
                                Chart(billTotalsByItem, id: \.title) { entry in
                                    BarMark(
                                        x: .value("Item", entry.title),
                                        y: .value("Amount", entry.amount)
                                    )
                                    .foregroundStyle(palette.accent.gradient)
                                    .cornerRadius(6)
                                }
                                .frame(height: 160)
                            } else {
                                Chart(countsByCategory, id: \.category) { entry in
                                    BarMark(
                                        x: .value("Category", entry.category),
                                        y: .value("Count", entry.count)
                                    )
                                    .foregroundStyle(palette.accent.gradient)
                                    .cornerRadius(6)
                                }
                                .frame(height: 150)
                            }
                        }
                    }
                }

                if filtered.isEmpty {
                    FiboCard {
                        HStack(spacing: 12) {
                            FiboIconTile(icon: "sparkles", tint: .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Nothing tracked yet")
                                    .font(.subheadline.weight(.semibold))
                                Text("Bills, trips, deliveries, and expiring documents from your chats, files, memories, and Gmail appear here automatically.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    ForEach(filtered) { item in
                        FiboCard {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 12) {
                                    FiboIconTile(icon: item.category.icon)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Text(item.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                        HStack(spacing: 6) {
                                            Text(item.sourceLabel)
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(palette.accent)
                                            Text("·")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                            Text(item.date.formatted(date: .abbreviated, time: .omitted))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                }
                                HStack {
                                    Spacer()
                                    Button {
                                        appState.pendingChatPrompt = item.suggestedPrompt
                                        appState.selectedTab = .chat
                                    } label: {
                                        Label("Ask Fibo", systemImage: "bubble.left.and.text.bubble.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 540)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .background(FiboBackdrop())
        .navigationTitle("Life Trackers")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { items = LifeTrackerService.extract(in: context) }
        .refreshable { items = LifeTrackerService.extract(in: context) }
    }

    private func filterPill(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isActive ? .white : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    isActive ? AnyShapeStyle(palette.fill) : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(Color.primary.opacity(isActive ? 0 : 0.08), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - #6 Action Audit & One-Tap Undo Timeline View

struct ActionHistoryView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var context
    @State private var entries: [ActionAuditEntry] = []
    @State private var showingClearAlert = false
    @State private var notice: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                if let notice {
                    FiboCard {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }

                if entries.isEmpty {
                    FiboCard {
                        HStack(spacing: 12) {
                            FiboIconTile(icon: "clock.arrow.circlepath", tint: .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("No actions recorded yet")
                                    .font(.subheadline.weight(.semibold))
                                Text("Every reminder, memory, task, snooze, or side chat Fibo updates appears here with one-tap undo.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    ForEach(entries) { entry in
                        FiboCard {
                            HStack(alignment: .top, spacing: 12) {
                                FiboIconTile(
                                    icon: entry.icon,
                                    tint: entry.wasUndone ? .secondary : palette.accent
                                )
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(entry.wasUndone ? .secondary : .primary)
                                        .strikethrough(entry.wasUndone)
                                    Text(entry.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    HStack(spacing: 6) {
                                        Text(entry.operation.rawValue.capitalized)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(entry.wasUndone ? .secondary : palette.accent)
                                        Text("· \(entry.sourceLabel)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text("· \(entry.timestamp.formatted(.relative(presentation: .named)))")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer(minLength: 4)
                                if entry.canUndo {
                                    Button("Undo") {
                                        Task {
                                            do {
                                                let didUndo = try await ActionAuditStore.undo(entryID: entry.id, in: context)
                                                entries = ActionAuditStore.entries()
                                                notice = didUndo ? "Undid \"\(entry.title)\"." : "Nothing to undo."
                                            } catch {
                                                notice = error.localizedDescription
                                            }
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("UndoAction-\(entry.title)")
                                } else if entry.wasUndone {
                                    Text("Undone")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 540)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .background(FiboBackdrop())
        .navigationTitle("Action History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear", role: .destructive) {
                        showingClearAlert = true
                    }
                }
            }
        }
        .alert("Clear action history?", isPresented: $showingClearAlert) {
            Button("Clear log", role: .destructive) {
                ActionAuditStore.clear()
                entries = []
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the local audit timeline only. Your saved memories, tasks, and files stay untouched.")
        }
        .onAppear { entries = ActionAuditStore.entries() }
    }
}
