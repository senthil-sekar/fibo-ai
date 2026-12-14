//
//  ProfileView.swift
//  Fibo
//
//  Profile management view with education, experience, and skills
//

import SwiftData
import SwiftUI

struct ProfileView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ProfileItem.createdAt, order: .reverse) private var profileItems: [ProfileItem]

    @State private var selectedType: ProfileType = .skill
    @State private var showingEditor = false
    @State private var selectedItem: ProfileItem?
    @State private var showingSettings = false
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
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gear")
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selectedItem = nil
                        showingEditor = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                    }
                }
            }
            .sheet(isPresented: $showingEditor) {
                ProfileItemEditorView(item: selectedItem, defaultType: selectedType)
            }
            .sheet(item: $selectedItem) { item in
                ProfileItemDetailView(item: item)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }
    }

    // MARK: - Profile Header
    private var profileHeader: some View {
        VStack(spacing: 16) {
            // Avatar
            ZStack {
                Circle()
                    .fill(.indigo.gradient)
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

            // AI Sync Status
            let embeddedCount = profileItems.filter { $0.isEmbedded }.count
            HStack {
                Image(systemName: "brain")
                    .foregroundStyle(.green)
                Text("\(embeddedCount)/\(profileItems.count) synced to AI")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.green.opacity(0.1))
            .clipShape(Capsule())
        }
        .padding()
        .background(
            LinearGradient(
                colors: [.indigo.opacity(0.1), .purple.opacity(0.05)],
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
                        .tint(.indigo)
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
                .foregroundStyle(.indigo.gradient)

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
                    .background(.indigo.gradient)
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
                                .background(.indigo.opacity(0.1))
                                .foregroundStyle(.indigo)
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

    @AppStorage("strictLocalMode") private var strictLocal = true
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @State private var confirmConnected = false
    @State private var reminderTime = Date()
    @State private var privacyStatus: String?
    @AppStorage("autoSync") private var autoSync = true
    @AppStorage("llmMode") private var llmModeRaw = LLMProviderMode.localLLM.rawValue

    @StateObject private var rag = RAGService.shared
    @ObservedObject private var vectorStore = LocalVectorStore.shared
    @State private var showEmailConnection = false
    @State private var showEmailList = false
    @State private var showClearConfirm = false
    @State private var indexStatus: String?
    @State private var openAIKeyInput = ""
    @State private var openAIKeySaved = false

    private var llmMode: LLMProviderMode {
        LLMProviderMode(rawValue: llmModeRaw) ?? .localLLM
    }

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
                                    llmModeRaw = LLMProviderMode.localLLM.rawValue
                                    NetworkAccess.shared.cancelRemoteRequests()
                                    EmailService.placeholder.stopAutoSync()
                                } else {
                                    confirmConnected = true
                                }
                            }))
                    Toggle("Require Face ID or device passcode", isOn: $appLockEnabled)
                    NavigationLink("Online search") {
                        OnlineSearchForm(allowPrivacyLink: false)
                            .navigationTitle("Online search")
                    }
                    Text(
                        "Strict Local blocks cloud AI, Google refresh, and writes to synced calendars. Model downloads need internet and a separate tap. Exports and device backups depend on your chosen destinations."
                    ).font(.caption)
                    DatePicker(
                        "Opening reminder", selection: $reminderTime, displayedComponents: .hourAndMinute)
                    Button("Enable daily opening reminder") {
                        Task {
                            let parts = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
                            do {
                                try await OpeningReminder.schedule(hour: parts.hour ?? 9, minute: parts.minute ?? 0)
                                privacyStatus =
                                    "Reminder enabled. It invites you to open Fibo; AI refresh runs when opened."
                            } catch { privacyStatus = error.localizedDescription }
                        }
                    }
                    Button("Disable opening reminder") {
                        OpeningReminder.cancel()
                        privacyStatus = "Reminder disabled."
                    }
                    Button("Send test notification") {
                        Task {
                            do {
                                try await LocalScheduleService.sendTestNotification()
                                privacyStatus = "Test notification scheduled for 2 seconds from now."
                            } catch {
                                privacyStatus = error.localizedDescription
                            }
                        }
                    }
                    if let privacyStatus { Text(privacyStatus).font(.caption) }
                }
                Section("Email Accounts") {

                    if emailAccounts.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Button {
                                showEmailConnection = true
                            } label: {
                                Label("Connect Email Account", systemImage: "envelope.badge.fill")
                            }

                            Text(
                                "Connect your email to automatically import and analyze your emails. Google stores the source mailbox; imported copies and retrieval stay local. Cloud AI mode sends selected personal context to OpenAI."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(emailAccounts) { account in
                            EmailAccountRow(account: account) {
                                showEmailList = true
                            }
                        }

                        Button {
                            showEmailConnection = true
                        } label: {
                            Label("Add Another Account", systemImage: "plus")
                        }
                    }
                }

                Section {
                    Picker("AI Mode", selection: $llmModeRaw) {
                        ForEach(LLMProviderMode.allCases, id: \.rawValue) { mode in
                            Text(mode.displayName).tag(mode.rawValue)
                        }
                    }

                    .disabled(strictLocal)

                    if llmMode == .localLLM {
                        NavigationLink("Browse Models") {
                            ModelBrowserView()
                        }
                        modelStatusRow
                    } else {
                        SecureField("OpenAI API Key", text: $openAIKeyInput)
                            .onSubmit(saveOpenAIKey)
                        Button("Save Key", action: saveOpenAIKey)
                            .disabled(openAIKeyInput.isEmpty)
                        if openAIKeySaved {
                            Label("Key saved", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.caption)
                        }
                    }
                } header: {
                    Text("AI Mode")
                } footer: {
                    Text(llmMode.description)
                }
                .onAppear {
                    if strictLocal { llmModeRaw = LLMProviderMode.localLLM.rawValue }
                    openAIKeyInput = (try? KeychainService.shared.retrieveAPIKey(for: "openai")) ?? ""
                    openAIKeySaved = !openAIKeyInput.isEmpty
                }

                Section {
                    Toggle("Auto-index new entries", isOn: $autoSync)

                    Button("Index new items") {
                        Task {
                            let result = await RAGService.shared.syncAllEntries(
                                entries: journalEntries,
                                items: allProfileItems,
                                emails: allEmails,
                                documents: allDocuments
                            )
                            indexStatus =
                                result.failed == 0
                                ? "Indexed \(result.success) new item\(result.success == 1 ? "" : "s")"
                                : "Indexed \(result.success), \(result.failed) failed"
                        }
                    }
                    .disabled(!rag.isReady || rag.isProcessing)

                    Button("Rebuild index from saved items") {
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

                    Button("Clear AI Index", role: .destructive) {
                        showClearConfirm = true
                    }
                } header: {
                    Text("AI Index")
                } footer: {
                    Text(
                        "Rebuilding works offline from the copies saved on this device. "
                            + "Search keeps working while it runs, and anything that fails keeps its previous version."
                    )
                }

                Section("Data") {
                    NavigationLink("Encrypted backup and restore") { BackupView() }
                }

                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
                            .foregroundStyle(.secondary)
                    }

                    Link("Privacy Policy", destination: URL(string: "https://fibo.app/privacy")!)
                    Link("Terms of Service", destination: URL(string: "https://fibo.app/terms")!)
                    Text("Fibo by Senthil Sekar")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
            .sheet(isPresented: $showEmailList) {
                NavigationStack { EmailListView() }
            }
            .alert("Enable connected services?", isPresented: $confirmConnected) {
                Button("Enable") { strictLocal = false }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Google connections use the network. If you separately select OpenAI mode, your question, retrieved personal text, and recent chat history are sent to OpenAI. On-device generation remains available."
                )
            }
            .alert("Clear AI Index?", isPresented: $showClearConfirm) {
                Button("Clear", role: .destructive) { clearIndex() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "This deletes all on-device embeddings. Your journal, profile, emails, and documents stay — you can re-index them anytime."
                )
            }
        }
    }

    // MARK: - Model status

    @ViewBuilder
    private var modelStatusRow: some View {
        if rag.isReady && ModelReadiness.shared.checkedPath == Configuration.BYOK.localModelPath {
            Label("Ready · running on device", systemImage: "checkmark.circle.fill")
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

    private func saveOpenAIKey() {
        guard !openAIKeyInput.isEmpty else { return }
        try? KeychainService.shared.saveAPIKey(openAIKeyInput, for: "openai")
        openAIKeySaved = true
    }

    private func clearIndex() {
        RAGService.shared.clearIndex()
        for entry in journalEntries {
            entry.isEmbedded = false
            entry.embeddingId = nil
        }
        for item in allProfileItems {
            item.isEmbedded = false
            item.embeddingId = nil
        }
        for email in allEmails {
            email.isProcessedForAI = false
        }
        for doc in allDocuments {
            doc.isProcessedForAI = false
            doc.chunksCount = 0
        }
        indexStatus = "Index cleared. Use \"Rebuild index from saved items\" to restore search."
    }
}

// MARK: - Email Account Row
struct EmailAccountRow: View {
    let account: EmailAccount
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: account.provider.iconName)
                    .font(.title2)
                    .foregroundColor(providerColor)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 4) {
                    Text(account.email)
                        .font(.subheadline)
                        .foregroundColor(.primary)

                    HStack(spacing: 8) {
                        Text(account.provider.rawValue)
                            .font(.caption2)
                            .foregroundColor(.secondary)

                        if account.isConnected {
                            HStack(spacing: 2) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                                Text("Connected")
                                    .font(.caption2)
                            }
                            .foregroundColor(.green)
                        } else {
                            HStack(spacing: 2) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.caption2)
                                Text("Disconnected")
                                    .font(.caption2)
                            }
                            .foregroundColor(.orange)
                        }
                    }

                    if let lastSync = account.lastSyncDate {
                        Text("Last synced: \(lastSync.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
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

#Preview {
    ProfileView()
        .modelContainer(for: [ProfileItem.self], inMemory: true)
}
