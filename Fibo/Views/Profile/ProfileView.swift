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
            .scrollContentBackground(.hidden)
            .background(FiboBackdrop())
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
    @AppStorage(FiboAppearance.storageKey) private var appearance = FiboAppearance.system
    @AppStorage(FiboTextSize.storageKey) private var textSize = FiboTextSize.system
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
            settingsScrollContent
                .background(settingsBackground)
                .overlay(alignment: .top) { settingsHeaderOverlay }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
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
                .onChange(of: rag.isLocalModelLoaded) { _, loaded in
                    if !loaded { unloadRequested = false }
                }
        }
        .modifier(FiboDisplayPreferences())
    }

    private var settingsBackground: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            RadialGradient(
                colors: [palette.accent.opacity(0.11), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 420
            )
            RadialGradient(
                colors: [palette.accent.opacity(0.08), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 380
            )
        }
        .ignoresSafeArea()
    }

    private var settingsHeaderOverlay: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                FiboCompanion(
                    state: .idle,
                    isActive: true,
                    diameter: 28,
                    interactive: false,
                    allowsStylePicker: false,
                    accessibilityIdentifier: nil
                )
                ViewThatFits(in: .horizontal) {
                    Text("Settings & Privacy")
                    Text("Settings")
                }
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .modifier(FluidGlassModifier(shape: Capsule()))
            Spacer(minLength: 0)

            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .modifier(FluidGlassModifier(shape: Capsule()))
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var settingsScrollContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                privacySection
                notificationsSection
                if !strictLocal || !emailAccounts.isEmpty {
                    emailSection
                }
                connectedSourcesSection
                appearanceSection
                localModelSection
                dataSection
                aboutSection
            }
            .frame(maxWidth: 540)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .contentMargins(.top, 60, for: .scrollContent)
    }

    private var privacySection: some View {
        SettingsSectionGroup(title: "Privacy") {
            SettingsCardContainer {
                HStack(spacing: 12) {
                    SettingsIconTile(icon: "lock.shield.fill", palette: palette)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Strict Local mode")
                            .font(.subheadline.weight(.semibold))
                        Text("Blocks web search, Google sync, and synced calendars when turned on.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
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
                        .labelsHidden()
                        .tint(palette.accent)
                }
            }

            SettingsCardContainer {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        SettingsIconTile(icon: "faceid", palette: palette)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Face ID / Passcode Lock")
                                .font(.subheadline.weight(.semibold))
                            Text("Protect Fibo when reopening the app.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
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
                            .labelsHidden()
                            .tint(palette.accent)
                            .disabled(isUpdatingAppLock)
                    }
                    if let appLockError {
                        Text(appLockError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            NavigationLink {
                OnlineSearchForm()
                    .navigationTitle("Online search")
            } label: {
                SettingsCardRow(
                    icon: "globe",
                    title: "Online search",
                    subtitle: "Wikipedia & DuckDuckGo keyless search, or Tavily",
                    palette: palette,
                    trailingCheck: !strictLocal
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Online search")
        }
    }

    private var notificationsSection: some View {
        SettingsSectionGroup(title: "Notifications") {
            SettingsCardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        SettingsIconTile(icon: "bell.badge.fill", palette: palette)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reminders & Routines")
                                .font(.subheadline.weight(.semibold))
                            Text("Ask Fibo in Chat to schedule local notifications.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    #if DEBUG
                    Button {
                        Task {
                            do {
                                try await LocalScheduleService.sendTestNotification()
                                notificationStatus = "Test notification scheduled for 2 seconds from now."
                            } catch {
                                notificationStatus = error.localizedDescription
                            }
                        }
                    } label: {
                        Label("Send test notification", systemImage: "bell.and.waves.left.and.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.accent.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    if let notificationStatus {
                        Text(notificationStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    #endif
                }
            }
        }
    }

    private var emailSection: some View {
        SettingsSectionGroup(title: "Email Accounts") {
            if emailAccounts.isEmpty {
                Button {
                    showEmailConnection = true
                } label: {
                    SettingsCardRow(
                        icon: "envelope.badge.fill",
                        title: "Connect Email Account",
                        subtitle: "Read-only on-demand Gmail lookups via Keychain",
                        palette: palette
                    )
                }
                .buttonStyle(.plain)
            } else {
                ForEach(emailAccounts) { account in
                    NavigationLink {
                        EmailAccountSettingsView(account: account)
                    } label: {
                        SettingsCardContainer {
                            EmailAccountRow(account: account)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    showEmailConnection = true
                } label: {
                    SettingsCardRow(
                        icon: "plus.circle.fill",
                        title: "Add Another Account",
                        subtitle: "Connect another Gmail inbox",
                        palette: palette
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var connectedSourcesSection: some View {
        SettingsSectionGroup(title: "Connected Sources") {
            let status = ConnectionStatusLabel(isConnected: drive.isAuthenticated)
            NavigationLink {
                DriveView()
            } label: {
                SettingsCardContainer {
                    HStack(spacing: 12) {
                        SettingsIconTile(icon: "externaldrive.fill", palette: palette)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Google Drive")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            status.font(.caption)
                        }
                        Spacer(minLength: 8)
                        if drive.isAuthenticated {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.green)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Google Drive")
            .accessibilityValue(status.title)
        }
    }

    private var appearanceSection: some View {
        SettingsSectionGroup(title: "Appearance") {
            displayPicker("Appearance", icon: "circle.lefthalf.filled", id: "SettingsAppearance",
                          selection: $appearance, title: { $0.rawValue.capitalized })
            displayPicker("Text size", icon: "textformat.size", id: "SettingsTextSize",
                          selection: $textSize, title: { $0.title })
            Menu {
                Picker("Color palette", selection: $palette) {
                    ForEach(FiboPalette.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } label: {
                SettingsCardContainer {
                    HStack(spacing: 12) {
                        SettingsIconTile(icon: "paintpalette.fill", palette: palette)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Color palette")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(palette.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 12, height: 12)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Color palette")
            .accessibilityValue(palette.title)
            .accessibilityIdentifier("SettingsColorPalette")

            NavigationLink {
                AvatarStyleSettingsView()
            } label: {
                SettingsCardContainer {
                    HStack(spacing: 12) {
                        AvatarSettingsRow()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("SettingsFiboAvatarRow")
        }
    }

    private func displayPicker<Option: CaseIterable & Hashable>(
        _ label: String, icon: String, id: String, selection: Binding<Option>, title: @escaping (Option) -> String
    ) -> some View {
        let value = title(selection.wrappedValue)
        return Menu {
            Picker(label, selection: selection) {
                ForEach(Array(Option.allCases), id: \.self) { option in
                    Text(title(option)).tag(option)
                }
            }
        } label: {
            SettingsCardRow(icon: icon, title: label, subtitle: value, palette: palette,
                            chevron: "chevron.up.chevron.down")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
    }

    // MARK: - Model status

    private var localModelSection: some View {
        SettingsSectionGroup(title: "AI Engine & Model") {
            NavigationLink {
                AIProviderSettingsView()
            } label: {
                SettingsCardRow(
                    icon: "sparkles",
                    title: "AI Engine",
                    subtitle: LLMService.activeBackendLabel,
                    palette: palette,
                    trailingCheck: rag.isReady
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                ModelBrowserView()
            } label: {
                SettingsCardRow(
                    icon: "cpu.fill",
                    title: "Browse Models",
                    subtitle: modelStatusSubtitle,
                    palette: palette,
                    trailingCheck: rag.isReady
                )
            }
            .buttonStyle(.plain)

            SettingsCardContainer {
                HStack(spacing: 12) {
                    SettingsIconTile(icon: "memorychip", palette: palette)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(unloadRequested ? "Unloading Model…" : "Unload Model")
                            .font(.subheadline.weight(.semibold))
                        Text("Frees RAM after any active reply; stays downloaded.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Unload") {
                        unloadRequested = true
                        Task { await LocalGenerationGate.shared.releaseWhenIdle() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(rag.isLocalModelLoaded && !unloadRequested ? palette.accent : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        (rag.isLocalModelLoaded && !unloadRequested ? palette.accent : Color.secondary).opacity(0.12),
                        in: Capsule()
                    )
                    .disabled(!rag.isLocalModelLoaded || unloadRequested)
                }
            }

            NavigationLink {
                InferenceSettingsView()
            } label: {
                SettingsCardRow(
                    icon: "slider.horizontal.3",
                    title: "Advanced Inference",
                    subtitle: "Context budget, temperature & generation tuning",
                    palette: palette
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var modelStatusSubtitle: String {
        if !LocalModelRuntime.supportsInference && rag.localModelAssessment == .available {
            return "Model files available · generation unavailable"
        } else if rag.isLocalModelLoaded {
            return "Loaded in memory and ready"
        } else if rag.isReady && readiness.checkedPath == Configuration.LocalModel.path {
            return "Ready on device · not loaded yet"
        } else if rag.isReady {
            return "Files available — run check in Browse Models"
        } else {
            return "No complete model selected yet"
        }
    }

    private var dataSection: some View {
        SettingsSectionGroup(title: "Data & Recovery") {
            NavigationLink {
                BackupView()
            } label: {
                SettingsCardRow(
                    icon: "lock.doc.fill",
                    title: "Encrypted backup & restore",
                    subtitle: "Portable recovery key, zero credentials stored",
                    palette: palette
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                ActionHistoryView()
            } label: {
                SettingsCardRow(
                    icon: "clock.arrow.circlepath",
                    title: "Action History",
                    subtitle: "Review changes Fibo made with one-tap undo",
                    palette: palette
                )
            }
            .buttonStyle(.plain)

            SettingsCardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        SettingsIconTile(icon: "arrow.triangle.2.circlepath", palette: palette)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Search Index")
                                .font(.subheadline.weight(.semibold))
                            Text(rag.isProcessing ? rag.processingStatus : (indexStatus ?? "Rebuild local memory & document embeddings"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if rag.isProcessing {
                            ProgressView()
                        } else {
                            Button("Rebuild") {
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
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                    }
                    if let persistError = vectorStore.lastPersistError {
                        Label(persistError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private var aboutSection: some View {
        SettingsSectionGroup(title: "About & Help") {
            Button {
                showSetupGuide = true
            } label: {
                SettingsCardRow(
                    icon: "book.pages.fill",
                    title: "Setup & Usage Guide",
                    subtitle: "Replay the 6-step onboarding & setup guide",
                    palette: palette
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("SettingsSetupGuideButton")

            NavigationLink {
                SupportView()
            } label: {
                SettingsCardRow(
                    icon: "stethoscope",
                    title: "Support & Diagnostics",
                    subtitle: "Help, crash reports & memory headroom on device",
                    palette: palette,
                    trailingCheck: true
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                PrivacyPolicyView()
            } label: {
                SettingsCardRow(
                    icon: "hand.raised.fill",
                    title: "Privacy Policy",
                    subtitle: "How Fibo handles your local data & permissions",
                    palette: palette
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                TermsAndDisclaimerView()
            } label: {
                SettingsCardRow(
                    icon: "exclamationmark.shield.fill",
                    title: "Terms & AI Disclaimer",
                    subtitle: "Acceptable use, AI limitations & liability",
                    palette: palette
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                ThirdPartyLicensesView()
            } label: {
                SettingsCardRow(
                    icon: "doc.text.fill",
                    title: "Third-Party Licenses",
                    subtitle: "Open-source libraries and model attributions",
                    palette: palette
                )
            }
            .buttonStyle(.plain)

            SettingsCardContainer {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Fibo")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("Version 1.0.0")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Text("All memories, chat history, and imported files stay stored on this device. Fibo by Senthil Sekar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SettingsSectionGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            VStack(spacing: 10) {
                content()
            }
        }
    }
}

private struct SettingsCardContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.03), radius: 4, y: 1)
    }
}

private struct SettingsIconTile: View {
    let icon: String
    let palette: FiboPalette

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(palette.accent.opacity(0.12))
                .frame(width: 36, height: 36)
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
        }
    }
}

private struct SettingsCardRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let palette: FiboPalette
    var trailingCheck: Bool = false
    var chevron = "chevron.right"

    var body: some View {
        SettingsCardContainer {
            HStack(spacing: 12) {
                SettingsIconTile(icon: icon, palette: palette)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if trailingCheck {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
                Image(systemName: chevron)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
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

// MARK: - AI Engine Settings (MLX / Apple Intelligence / Opt-in BYO Cloud)

struct AIProviderSettingsView: View {
    @Environment(\.fiboPalette) private var palette
    @AppStorage(LLMService.backendKey) private var selectedBackendRaw = AIBackend.appleIntelligence.rawValue
    @AppStorage(LLMService.cloudPresetKey) private var presetRaw = CloudProviderPreset.openAI.rawValue
    @AppStorage(LLMService.cloudModelKey) private var modelID = ""
    @AppStorage(LLMService.cloudCustomURLKey) private var customBaseURL = ""
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocal = PrivacyPolicy.strictLocalDefault
    @AppStorage(LLMService.thinkingModeValueKey) private var thinkingModeRaw = LLMService.ThinkingMode.auto.rawValue

    private var thinkingModeBinding: Binding<LLMService.ThinkingMode> {
        Binding(
            get: { LLMService.ThinkingMode(rawValue: thinkingModeRaw) ?? LLMService.thinkingMode },
            set: {
                thinkingModeRaw = $0.rawValue
                LLMService.thinkingMode = $0
            }
        )
    }

    @State private var apiKeyInput = ""
    @State private var hasSavedKey = false
    @State private var statusBanner: String?

    private var selectedBackend: AIBackend {
        AIBackend(rawValue: selectedBackendRaw) ?? .localMLX
    }

    private var selectedPreset: CloudProviderPreset {
        CloudProviderPreset(rawValue: presetRaw) ?? .openAI
    }

    var body: some View {
        Form {
            Section {
                ForEach(AIBackend.allCases) { backend in
                    Button {
                        selectedBackendRaw = backend.rawValue
                        statusBanner = nil
                        RAGService.shared.refreshReadiness()
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: selectedBackend == backend ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedBackend == backend ? palette.accent : .secondary)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(backend.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(backendSubtitle(for: backend))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Active Engine")
            } footer: {
                Text("Retrieval, reminders, journals, and Keychain secrets always stay on your device. Apple Intelligence uses iOS 26+ guided generation with zero download.")
            }

            Section {
                Picker("Think before answering", selection: thinkingModeBinding) {
                    ForEach(LLMService.ThinkingMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text("Auto thinks only on comparisons, decisions, planning, attached files, and complex follow-ups—keeping quick questions fast. On enables deeper reasoning on every reply (slower).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Reasoning")
            }

            if selectedBackend == .appleIntelligence {
                Section("Apple Intelligence Status") {
                    Label(
                        FoundationModelsRuntime.statusDescription,
                        systemImage: FoundationModelsRuntime.isAvailable ? "checkmark.seal.fill" : "info.circle"
                    )
                    .font(.subheadline)
                    .foregroundStyle(FoundationModelsRuntime.isAvailable ? .green : .secondary)
                }
            }

            if selectedBackend == .cloudAPI {
                if strictLocal {
                    Section {
                        Label(
                            "Strict Local is ON — Cloud API requests are blocked and Fibo falls back to on-device AI. Turn off Strict Local in Privacy to use your key.",
                            systemImage: "lock.shield.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }

                Section("Cloud Provider (BYO Key)") {
                    Picker("Provider", selection: $presetRaw) {
                        ForEach(CloudProviderPreset.allCases) { preset in
                            Text(preset.title).tag(preset.rawValue)
                        }
                    }
                    .onChange(of: presetRaw) { _, _ in
                        loadKeyStatus()
                        if modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || CloudProviderPreset.allCases.map(\.defaultModel).contains(modelID) {
                            modelID = selectedPreset.defaultModel
                        }
                        RAGService.shared.refreshReadiness()
                    }

                    if selectedPreset == .custom {
                        TextField("Base URL (e.g. http://127.0.0.1:1234/v1)", text: $customBaseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }

                    TextField("Model ID", text: $modelID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    SecureField(hasSavedKey ? "Key saved in Keychain — enter to replace" : "Paste API key", text: $apiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button("Save Key") {
                            let clean = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            do {
                                try KeychainService.shared.saveAPIKey(clean, for: selectedPreset.keychainAccount)
                                apiKeyInput = ""
                                hasSavedKey = true
                                statusBanner = "Saved securely in Keychain."
                                RAGService.shared.refreshReadiness()
                            } catch {
                                statusBanner = "Couldn't save key: \(error.localizedDescription)"
                            }
                        }
                        .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        if hasSavedKey {
                            Button("Remove Key", role: .destructive) {
                                try? KeychainService.shared.deleteAPIKey(for: selectedPreset.keychainAccount)
                                hasSavedKey = false
                                statusBanner = "API key removed from Keychain."
                                RAGService.shared.refreshReadiness()
                            }
                        }
                    }

                    if let statusBanner {
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("API Key")
                } footer: {
                    Text("Stored strictly in the iOS Keychain on this device. Never synced, backed up, or logged.")
                }
            }
        }
        .navigationTitle("AI Engine")
        .onAppear {
            if modelID.isEmpty { modelID = selectedPreset.defaultModel }
            loadKeyStatus()
        }
    }

    private func backendSubtitle(for backend: AIBackend) -> String {
        switch backend {
        case .appleIntelligence:
            return FoundationModelsRuntime.statusDescription
        default:
            return backend.subtitle
        }
    }

    private func loadKeyStatus() {
        hasSavedKey = !LLMService.cloudAPIKey(for: selectedPreset).isEmpty
    }
}

#Preview {
    ProfileView()
        .modelContainer(for: [ProfileItem.self], inMemory: true)
}
