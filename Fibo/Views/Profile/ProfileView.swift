//
//  ProfileView.swift
//  Fibo
//
//  Profile management view with education, experience, and skills
//

import SwiftData
import SwiftUI

struct ProfileView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ProfileItem.createdAt, order: .reverse) private var profileItems: [ProfileItem]

    @State private var selectedType: ProfileType = .skill
    @State private var showingEditor = false
    @State private var selectedItem: ProfileItem?
    @State private var deletionError: String?

    var filteredItems: [ProfileItem] {
        profileItems.filter { $0.type == selectedType.rawValue }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Profile Header
                profileHeader

                // Type Picker
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(ProfileType.allCases, id: \.self) { type in
                            TypeChip(
                                type: type,
                                count: profileItems.filter { $0.type == type.rawValue }.count,
                                isSelected: selectedType == type
                            ) {
                                withAnimation {
                                    selectedType = type
                                }
                            }
                        }
                    }
                    .padding()
                }

                // Content
                if filteredItems.isEmpty {
                    emptyStateView
                } else {
                    itemsList
                }
            }
            .navigationTitle("Profile")
            .safeAreaInset(edge: .bottom) {
                if let deletionError { Text(deletionError).foregroundStyle(.red).padding() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selectedItem = nil
                        showingEditor = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                    }
                    .accessibilityLabel("New profile item")
                }
            }
            .sheet(isPresented: $showingEditor) {
                ProfileItemEditorView(item: selectedItem, defaultType: selectedType)
            }
            .sheet(item: $selectedItem) { item in
                ProfileItemDetailView(item: item)
            }
        }
    }

    // MARK: - Profile Header
    private var profileHeader: some View {
        VStack(spacing: 16) {
            // Avatar
            ZStack {
                Circle()
                    .fill(palette.fill.gradient)
                    .frame(width: 80, height: 80)

                Image(systemName: "person.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.white)
            }

            // Stats
            HStack(spacing: 30) {
                ProfileStat(
                    title: "Skills",
                    count: profileItems.filter { $0.type == ProfileType.skill.rawValue }.count)
                ProfileStat(
                    title: "Experience",
                    count: profileItems.filter { $0.type == ProfileType.experience.rawValue }.count)
                ProfileStat(
                    title: "Education",
                    count: profileItems.filter { $0.type == ProfileType.education.rawValue }.count)
            }
        }
        .padding()
        .background(
            LinearGradient(
                colors: [palette.accent.opacity(0.1), palette.accent.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    // MARK: - Items List
    private var itemsList: some View {
        List {
            ForEach(filteredItems) { item in
                ProfileItemRow(item: item)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedItem = item
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            deleteItem(item)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }

                        Button {
                            selectedItem = item
                            showingEditor = true
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .tint(palette.accent)
                    }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Empty State
    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: selectedType.icon)
                .font(.system(size: 50))
                .foregroundStyle(palette.accent.gradient)

            Text("No \(selectedType.rawValue)s Yet")
                .font(.title3)
                .fontWeight(.semibold)

            Text(
                "Add your \(selectedType.rawValue.lowercased())s to help your AI assistant understand you better."
            )
            .font(.body)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 40)

            Button {
                showingEditor = true
            } label: {
                Label("Add \(selectedType.rawValue)", systemImage: "plus")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding()
                    .background(palette.fill.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Spacer()
        }
    }

    private func deleteItem(_ item: ProfileItem) {
        let sourceID = item.id.uuidString
        modelContext.delete(item)
        do {
            try modelContext.save()
            RAGService.shared.removeSource(sourceID)
            deletionError = nil
        } catch { deletionError = "Could not delete this profile item. \(error.localizedDescription)" }
    }
}

// MARK: - Profile Stat
struct ProfileStat: View {
    let title: String
    let count: Int

    var body: some View {
        VStack(spacing: 4) {
            Text("\(count)")
                .font(.title2)
                .fontWeight(.bold)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Type Chip
struct TypeChip: View {
    let type: ProfileType
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: type.icon)
                    .font(.caption)
                Text(type.rawValue)
                    .font(.subheadline)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.2))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isSelected ? typeColor.gradient : Color(.systemGray5).gradient)
            .foregroundStyle(isSelected ? .white : .primary)
            .clipShape(Capsule())
        }
    }

    private var typeColor: Color {
        switch type.color {
        case "yellow": return .yellow
        case "purple": return .purple
        case "blue": return .blue
        case "green": return .green
        case "orange": return .orange
        case "pink": return .pink
        case "teal": return .teal
        case "red": return .red
        case "indigo": return .indigo
        default: return .gray
        }
    }
}

// MARK: - Profile Item Row
struct ProfileItemRow: View {
    @Environment(\.fiboPalette) private var palette
    let item: ProfileItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.title)
                    .font(.headline)

                Spacer()

                if item.isEmbedded {
                    Image(systemName: "brain")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if let level = item.proficiencyLevel {
                    ProficiencyBadge(level: level)
                }
            }

            if let subtitle = item.subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !item.content.isEmpty {
                Text(item.content)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }

            HStack {
                if let start = item.startDate {
                    Text(formatDateRange(start: start, end: item.endDate, isCurrent: item.isCurrent))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !item.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(item.tags.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.1))
                                .foregroundStyle(palette.accent)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func formatDateRange(start: Date, end: Date?, isCurrent: Bool) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM yyyy"

        var result = formatter.string(from: start)
        if let end = end {
            result += " - \(formatter.string(from: end))"
        } else if isCurrent {
            result += " - Present"
        }

        return result
    }
}

// MARK: - Proficiency Badge
struct ProficiencyBadge: View {
    let level: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { i in
                Circle()
                    .fill(i <= level ? Color.yellow : Color.gray.opacity(0.3))
                    .frame(width: 6, height: 6)
            }
        }
    }
}

// MARK: - Settings View
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var emailAccounts: [EmailAccount]
    @Query private var journalEntries: [JournalEntry]
    @Query private var allProfileItems: [ProfileItem]
    @Query private var allEmails: [EmailMessage]
    @Query private var allDocuments: [DriveDocument]

    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocal = PrivacyPolicy.strictLocalDefault
    @AppStorage(FiboPalette.storageKey) private var palette = FiboPalette.defaultPalette
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @State private var confirmConnected = false
    @State private var isUpdatingAppLock = false
    @State private var appLockError: String?
    @State private var unloadRequested = false
    #if DEBUG
    @State private var notificationStatus: String?
    #endif

    @StateObject private var rag = RAGService.shared
    @ObservedObject private var vectorStore = LocalVectorStore.shared
    @ObservedObject private var readiness = ModelReadiness.shared
    @ObservedObject private var drive = DriveService.shared
    @State private var showEmailConnection = false
    @State private var showSetupGuide = false
    @State private var indexStatus: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Privacy") {
                    Toggle(
                        "Strict Local mode",
                        isOn: Binding(
                            get: { strictLocal },
                            set: { value in
                                if value {
                                    strictLocal = true
                                    NetworkAccess.shared.cancelRemoteRequests()
                                } else {
                                    confirmConnected = true
                                }
                            }))
                    Toggle(
                        "Require Face ID or device passcode",
                        isOn: Binding(
                            get: { appLockEnabled },
                            set: { enable in
                                appLockError = nil
                                if enable {
                                    guard !isUpdatingAppLock else { return }
                                    isUpdatingAppLock = true
                                    Task {
                                        defer { isUpdatingAppLock = false }
                                        if await AppLock.shared.unlock() {
                                            appLockEnabled = true
                                        } else {
                                            appLockEnabled = false
                                            appLockError = AppLock.shared.error
                                        }
                                    }
                                } else {
                                    appLockEnabled = false
                                }
                            }))
                        .disabled(isUpdatingAppLock)
                    if let appLockError {
                        Text(appLockError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    NavigationLink("Online search") {
                        OnlineSearchForm()
                            .navigationTitle("Online search")
                    }
                    Text(
                        "Strict Local blocks online search, Google refresh, and writes to synced calendars. AI models always run on this device. Model downloads need internet and a separate tap."
                    ).font(.caption)
                }

                Section("Notifications") {
                    #if DEBUG
                    Button("Send test notification") {
                        Task {
                            do {
                                try await LocalScheduleService.sendTestNotification()
                                notificationStatus = "Test notification scheduled for 2 seconds from now."
                            } catch {
                                notificationStatus = error.localizedDescription
                            }
                        }
                    }
                    if let notificationStatus { Text(notificationStatus).font(.caption) }
                    #endif
                    Text("Ask Fibo in Chat to schedule reminders or recurring local routines.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !strictLocal || !emailAccounts.isEmpty {
                    Section("Email Accounts") {
                        if emailAccounts.isEmpty {
                            Button {
                                showEmailConnection = true
                            } label: {
                                Label("Connect Email Account", systemImage: "envelope.badge.fill")
                            }
                        } else {
                            ForEach(emailAccounts) { account in
                                NavigationLink {
                                    EmailAccountSettingsView(account: account)
                                } label: {
                                    EmailAccountRow(account: account)
                                }
                            }
                            Button {
                                showEmailConnection = true
                            } label: {
                                Label("Add Another Account", systemImage: "plus")
                            }
                        }
                    }
                }

                Section("Connected sources") {
                    let status = ConnectionStatusLabel(isConnected: drive.isAuthenticated)
                    NavigationLink {
                        DriveView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "externaldrive")
                                .font(.title2)
                                .foregroundStyle(.tint)
                                .frame(width: 32)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Google Drive")
                                    .font(.subheadline)
                                status.font(.caption2)
                            }
                        }
                    }
                    .accessibilityLabel("Google Drive")
                    .accessibilityValue(status.title)
                }

                Section("Appearance") {
                    Menu {
                        Picker("Color palette", selection: $palette) {
                            ForEach(FiboPalette.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                    } label: {
                        LabeledContent {
                            HStack(spacing: 6) {
                                Circle().fill(palette.accent).frame(width: 10, height: 10)
                                Text(palette.title)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption)
                            }
                            .foregroundStyle(.secondary)
                        } label: {
                            Label("Color palette", systemImage: "paintpalette")
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Color palette")
                    .accessibilityValue(palette.title)
                    .accessibilityIdentifier("SettingsColorPalette")

                    NavigationLink {
                        AvatarStyleSettingsView()
                    } label: {
                        AvatarSettingsRow()
                    }
                    .accessibilityIdentifier("SettingsFiboAvatarRow")
                }

                localModelSection

                Section("Data") {
                    NavigationLink("Encrypted backup and restore") { BackupView() }

                    Button("Rebuild search index") {
                        Task {
                            let report = await RAGService.shared.rebuildIndex(
                                entries: journalEntries,
                                items: allProfileItems,
                                emails: allEmails,
                                documents: allDocuments
                            )
                            indexStatus = report.summary
                        }
                    }
                    .disabled(rag.isProcessing)

                    if rag.isProcessing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(rag.processingStatus).font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let indexStatus {
                        Text(indexStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    if let persistError = vectorStore.lastPersistError {
                        Label(persistError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red)
                    }
                }

                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
                            .foregroundStyle(.secondary)
                    }

                    Text("All memories, chat history, and imported files stay stored on this device.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Fibo by Senthil Sekar")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button {
                        showSetupGuide = true
                    } label: {
                        Label("Setup & Usage Guide", systemImage: "book.pages")
                    }
                    .accessibilityIdentifier("SettingsSetupGuideButton")

                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Privacy Policy", systemImage: "lock.shield")
                    }
                    NavigationLink {
                        SupportView()
                    } label: {
                        Label("Support", systemImage: "questionmark.circle")
                    }
                    NavigationLink {
                        ThirdPartyLicensesView()
                    } label: {
                        Label("Third-Party Licenses", systemImage: "doc.text")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showEmailConnection) {
                EmailAccountConnectionView(modelContext: modelContext)
            }
            .sheet(isPresented: $showSetupGuide) {
                OnboardingView(isReplay: true)
            }
            .alert("Enable connected services?", isPresented: $confirmConnected) {
                Button("Enable") { strictLocal = false }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Connected services enable optional Google sync and online web search. Your AI model always runs on this device."
                )
            }
        }
    }

    // MARK: - Model status

    private var localModelSection: some View {
        Section {
            NavigationLink("Browse Models") {
                ModelBrowserView()
            }
            modelStatusRow
            Button(unloadRequested ? "Unloading Model…" : "Unload Model") {
                unloadRequested = true
                Task { await LocalGenerationGate.shared.releaseWhenIdle() }
            }
            .disabled(!rag.isLocalModelLoaded || unloadRequested)
            NavigationLink("Advanced Inference") {
                InferenceSettingsView()
            }
        } header: {
            Text("On-Device Model")
        } footer: {
            Text("Unloading frees memory after any active reply finishes. The model stays downloaded and reloads when Fibo needs it.")
        }
        .onChange(of: rag.isLocalModelLoaded) { _, loaded in
            if !loaded { unloadRequested = false }
        }
    }

    @ViewBuilder
    private var modelStatusRow: some View {
        if !LocalModelRuntime.supportsInference && rag.localModelAssessment == .available {
            Label("Model files available · generation unavailable", systemImage: "info.circle")
                .foregroundStyle(.secondary)
                .font(.caption)
        } else if rag.isLocalModelLoaded {
            Label("Loaded in memory", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        } else if rag.isReady && readiness.checkedPath == Configuration.LocalModel.path {
            Label("Ready · not loaded", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        } else {
            Label(
                rag.isReady
                    ? "Model files available — run generation check in Browse Models"
                    : "No complete model selected — Browse Models above", systemImage: "circle"
            )
            .foregroundStyle(.secondary)
            .font(.caption)
        }
    }
}

// MARK: - Email account settings
private struct EmailAccountSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocal = PrivacyPolicy.strictLocalDefault
    @State private var showConnection = false
    @State private var errorMessage: String?
    let account: EmailAccount

    var body: some View {
        Form {
            Section {
                LabeledContent("Address", value: account.email)
                LabeledContent("Status", value: account.isConnected ? "Connected" : "Disconnected")
                if account.provider == .gmail {
                    LabeledContent("Access", value: "Read-only")
                }
            } footer: {
                if account.provider == .gmail {
                    Text("Fibo searches Gmail when you ask about email in Chat.")
                }
            }

            Section {
                if account.isConnected {
                    Button("Disconnect Account", role: .destructive) {
                        do { try EmailService(modelContext: modelContext).disconnectAccount(account) }
                        catch { errorMessage = error.localizedDescription }
                    }
                } else if account.provider == .gmail {
                    Button("Reconnect Gmail") { showConnection = true }
                        .disabled(strictLocal)
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            } footer: {
                if account.isConnected {
                    Text("Disconnecting stops Gmail searches. It doesn’t delete previously saved email.")
                }
            }
        }
        .navigationTitle(account.provider.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showConnection) {
            EmailAccountConnectionView(modelContext: modelContext)
        }
    }
}

struct EmailAccountRow: View {
    let account: EmailAccount

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: account.provider.iconName)
                .font(.title2)
                .foregroundStyle(providerColor)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 4) {
                Text(account.email)
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    Text(account.provider.rawValue)
                        .foregroundStyle(.secondary)
                    ConnectionStatusLabel(isConnected: account.isConnected)
                }
                .font(.caption2)
            }
        }
    }

    private var providerColor: Color {
        switch account.provider {
        case .gmail: return .red
        case .outlook: return .blue
        case .icloud: return .blue
        case .other: return .gray
        }
    }
}

private struct ConnectionStatusLabel: View {
    let isConnected: Bool

    var title: LocalizedStringKey { isConnected ? "Connected" : "Disconnected" }

    var body: some View {
        Label(title, systemImage: isConnected ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(isConnected ? .green : .orange)
    }
}

#Preview {
    ProfileView()
        .modelContainer(for: [ProfileItem.self], inMemory: true)
}
