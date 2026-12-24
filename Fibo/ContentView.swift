//
//  ContentView.swift
//  Fibo
//

import SwiftData
import SwiftUI
import UIKit

enum FiboPalette: String, CaseIterable, Identifiable {
    case indigo, ocean, forest, berry
    case sky, teal, violet, ruby, amber, slate

    static let storageKey = "fiboColorPalette"
    static let defaultPalette = FiboAvatarStyle.defaultStyle.matchingPalette
    var id: Self { self }
    var title: String { rawValue.capitalized }

    var accent: Color { Color(uiColor: uiAccent) }
    var fill: Color { Color(uiColor: Self.color(colors.light)) }

    var uiAccent: UIColor {
        let colors = colors
        return UIColor { traits in
            Self.color(traits.userInterfaceStyle == .dark ? colors.dark : colors.light)
        }
    }

    private var colors: (light: UInt32, dark: UInt32) {
        switch self {
        case .indigo: (0x5146DE, 0xA39AFF)
        case .ocean: (0x075CB5, 0x75B7FF)
        case .forest: (0x16674C, 0x66CDA6)
        case .berry: (0xA32B67, 0xF091BE)
        case .sky: (0x006A90, 0x6BD7FF)
        case .teal: (0x006A63, 0x66E1DB)
        case .violet: (0x7934A8, 0xD7A1FC)
        case .ruby: (0xA6233B, 0xFF8A99)
        case .amber: (0x8C5300, 0xFFC563)
        case .slate: (0x48566B, 0xB5C4DB)
        }
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

private struct FiboPaletteKey: EnvironmentKey {
    static let defaultValue = FiboPalette.defaultPalette
}

extension EnvironmentValues {
    var fiboPalette: FiboPalette {
        get { self[FiboPaletteKey.self] }
        set { self[FiboPaletteKey.self] = newValue }
    }
}

// MARK: - Shared Visual System
struct FiboBackdrop: View {
    @Environment(\.fiboPalette) private var palette

    var body: some View {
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
}

struct FiboCard<Content: View>: View {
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

struct FiboIconTile: View {
    @Environment(\.fiboPalette) private var palette
    let icon: String
    var tint: Color? = nil

    var body: some View {
        let color = tint ?? palette.accent
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(color.opacity(0.12))
                .frame(width: 36, height: 36)
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
        }
    }
}

struct FiboSectionGroup<Content: View>: View {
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

struct FiboCardRow: View {
    let icon: String
    let title: String
    let subtitle: String?
    var tint: Color? = nil
    var trailingCheck: Bool = false

    var body: some View {
        FiboCard {
            HStack(spacing: 12) {
                FiboIconTile(icon: icon, tint: tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                if trailingCheck {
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
}

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Group {
            if appState.isOnboarded {
                MainTabView()
            } else {
                OnboardingView()
            }
        }
        .task {
            RAGService.shared.configure(modelContext: modelContext)
        }
    }
}

// MARK: - Main Tab View
@MainActor
final class ChatComposerState: ObservableObject {
    @Published var text = ""
    @Published var isFocused = false
    @Published var isMacFocused = false
    @Published var isLoading = false
    @Published var isFollowUpGenerating = false
    @Published var isActionSaving = false
    @Published var isRecording = false
    @Published var isStartingVoiceInput = false
    @Published var isImportingAttachments = false
    @Published var attachmentCount = 0
    @Published var modelReady = false
    @Published var canSend = false

    var onSend: () -> Void = {}
    var onStop: () -> Void = {}
    var onToggleVoice: () -> Void = {}
    var onChooseFiles: () -> Void = {}
    var onPickPhotos: () -> Void = {}

    var isEditing: Bool { isFocused || isMacFocused }

    static var usesNativeBottomAccessory: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.1, *) {
            return true
        }
        #endif
        return false
    }
}

struct MainTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.fiboPalette) private var palette
    @StateObject private var composer = ChatComposerState()

    var body: some View {
        tabView
            .environmentObject(composer)
            .modifier(NativeTabBarAccessoryModifier(
                isEnabled: appState.selectedTab == .chat,
                composer: composer,
                palette: palette
            ))
    }

    private var tabView: some View {
        TabView(selection: $appState.selectedTab) {
            ChatView()
                .tabItem {
                    Image(systemName: AppState.Tab.chat.icon).accessibilityLabel(AppState.Tab.chat.rawValue)
                }
                .tag(AppState.Tab.chat)

            TodayView()
                .tabItem { Image(systemName: AppState.Tab.today.icon).accessibilityLabel(AppState.Tab.today.rawValue) }
                .tag(AppState.Tab.today)
            AssistantLibraryView()
                .tabItem { Image(systemName: AppState.Tab.library.icon).accessibilityLabel(AppState.Tab.library.rawValue) }
                .tag(AppState.Tab.library)
        }
    }
}

private struct NativeTabBarAccessoryModifier: ViewModifier {
    let isEnabled: Bool
    @ObservedObject var composer: ChatComposerState
    let palette: FiboPalette

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.1, *) {
            content
                .tabBarMinimizeBehavior(composer.isEditing && isEnabled ? .never : .onScrollDown)
                .tabViewBottomAccessory(isEnabled: isEnabled) {
                    NativeChatBottomAccessory(composer: composer, palette: palette)
                }
        } else if #available(iOS 26.0, *) {
            content
                .tabBarMinimizeBehavior(composer.isEditing && isEnabled ? .never : .onScrollDown)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.1, *)
private struct NativeChatBottomAccessory: View {
    @ObservedObject var composer: ChatComposerState
    let palette: FiboPalette
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @FocusState private var isFocused: Bool

    private var isInline: Bool { placement == .inline && !composer.isEditing }

    var body: some View {
        HStack(spacing: isInline ? 5 : 8) {
            Menu {
                Button("Choose files", systemImage: "folder") { composer.onChooseFiles() }
                    .disabled(composer.attachmentCount >= 4)
                Button("Photo Library", systemImage: "photo") { composer.onPickPhotos() }
                    .disabled(composer.attachmentCount >= 4)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: isInline ? 14 : 16, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: isInline ? 28 : 32, height: isInline ? 28 : 32)
                    .background(palette.accent.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Attach files")
            .disabled(composer.isLoading || composer.isImportingAttachments)

            Button(action: composer.onToggleVoice) {
                Image(systemName: composer.isRecording ? "mic.fill" : "mic")
                    .font(.system(size: isInline ? 14 : 16, weight: .semibold))
                    .foregroundStyle(composer.isRecording ? .red : palette.accent)
                    .frame(width: isInline ? 28 : 32, height: isInline ? 28 : 32)
                    .background(
                        composer.isRecording ? Color.red.opacity(0.14) : palette.accent.opacity(0.12),
                        in: Circle()
                    )
            }
            .accessibilityLabel(composer.isRecording ? "Stop dictation" : "Start dictation")
            .accessibilityValue(composer.isRecording ? "Recording" : "Not recording")
            .disabled(composer.isLoading || !composer.modelReady || composer.isStartingVoiceInput)

            Group {
                if ProcessInfo.processInfo.isiOSAppOnMac {
                    MacChatInput(text: $composer.text, isFocused: $composer.isMacFocused)
                } else {
                    TextField("Ask me anything...", text: $composer.text, axis: isInline ? .horizontal : .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(isInline ? 1...1 : 1...3)
                        .focused($isFocused)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)

            if (composer.isLoading && !composer.isActionSaving) || composer.isFollowUpGenerating {
                Button(action: composer.onStop) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(palette.accent)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Stop generating")
            } else {
                Button(action: composer.onSend) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(composer.canSend ? palette.fill : Color.secondary.opacity(0.35), in: Circle())
                }
                .accessibilityLabel("Send message")
                .disabled(!composer.canSend)
            }
        }
        .padding(.horizontal, isInline ? 6 : 8)
        .padding(.vertical, isInline ? 4 : 6)
        .onChange(of: isFocused) { _, focused in
            if composer.isFocused != focused {
                withAnimation(.easeInOut(duration: 0.22)) {
                    composer.isFocused = focused
                }
            }
        }
    }
}
#endif

// MARK: - Onboarding & Setup Guide
enum SetupGuidePage: Int, CaseIterable, Identifiable {
    case welcome
    case modelSetup
    case privacyAndSources
    case captureLife
    case askAnything

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .welcome: "Welcome to Fibo"
        case .modelSetup: "Set Up Your AI"
        case .privacyAndSources: "Privacy & Sources"
        case .captureLife: "Capture Your Life"
        case .askAnything: "Ask Anything"
        }
    }

    var subtitle: String {
        switch self {
        case .welcome:
            "Your private, on-device AI assistant. No account required, no ads, and your chats stay on this device."
        case .modelSetup:
            "Download one AI model over Wi-Fi so Fibo can think and reply offline right on your device."
        case .privacyAndSources:
            "Stay offline with Strict Local mode, or opt in to read-only connections and online search."
        case .captureLife:
            "Save memories, notes, files, and reminders across Fibo's three simple tabs."
        case .askAnything:
            "Turn answers into action—tap suggested steps, view charts and tables, listen aloud, or copy text."
        }
    }

    var isRequired: Bool {
        self == .modelSetup
    }

    var requirementLabel: String {
        isRequired ? "Required for AI chat" : "Optional"
    }

    var icon: String {
        switch self {
        case .welcome: "brain.head.profile"
        case .modelSetup: "cpu"
        case .privacyAndSources: "lock.shield"
        case .captureLife: "pencil.and.outline"
        case .askAnything: "sparkles"
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fiboPalette) private var palette
    @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.defaultStyle.rawValue
    @AppStorage(FiboPalette.storageKey) private var storedPalette = FiboPalette.defaultPalette
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocal = PrivacyPolicy.strictLocalDefault
    @StateObject private var rag = RAGService.shared

    var isReplay = false
    @State private var currentPage = 0
    @State private var showModelBrowser = false
    @State private var confirmConnected = false

    private let pages = SetupGuidePage.allCases

    private var currentGuidePage: SetupGuidePage {
        SetupGuidePage(rawValue: currentPage) ?? .welcome
    }

    private var showsTopSkipButton: Bool {
        isReplay || !currentGuidePage.isRequired || rag.isReady
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: 8) {
                Text("\(currentPage + 1) of \(pages.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                if currentGuidePage.isRequired && !rag.isReady {
                    Text(currentGuidePage.requirementLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                } else if currentGuidePage.isRequired && rag.isReady {
                    Label("Ready", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.14), in: Capsule())
                } else {
                    Text(currentGuidePage.requirementLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }

                Spacer()

                if showsTopSkipButton {
                    Button(isReplay ? "Close" : "Skip") {
                        finishGuide()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("SetupGuideSkipButton")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 6)

            // Paged guide content
            TabView(selection: $currentPage) {
                ForEach(pages) { page in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 20) {
                            pageHeader(for: page)
                            pageDetails(for: page)
                        }
                        .frame(maxWidth: 520)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity)
                    }
                    .tag(page.rawValue)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // Footer controls
            VStack(spacing: 14) {
                HStack(spacing: 7) {
                    ForEach(pages) { page in
                        Capsule()
                            .fill(currentPage == page.rawValue ? palette.accent : Color.primary.opacity(0.16))
                            .frame(width: currentPage == page.rawValue ? 20 : 7, height: 7)
                            .animation(.easeInOut(duration: 0.2), value: currentPage)
                    }
                }

                HStack(spacing: 12) {
                    if currentPage > 0 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                currentPage -= 1
                            }
                        } label: {
                            Text("Back")
                                .font(.headline)
                                .frame(minWidth: 84)
                                .padding(.vertical, 14)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .foregroundStyle(.primary)
                    }

                    Button {
                        if currentPage < pages.count - 1 {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                currentPage += 1
                            }
                        } else {
                            finishGuide()
                        }
                    } label: {
                        Text(currentPage < pages.count - 1 ? "Next" : (isReplay ? "Done" : "Get Started"))
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(palette.fill.gradient, in: RoundedRectangle(cornerRadius: 14))
                    }
                }

                if !currentGuidePage.isRequired && currentPage < pages.count - 1 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            currentPage += 1
                        }
                    } label: {
                        Text("Skip this step")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("SetupGuideSkipStepButton")
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(
            LinearGradient(
                colors: [palette.accent.opacity(0.09), palette.accent.opacity(0.02)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
        .onAppear { rag.refreshReadiness() }
        .sheet(isPresented: $showModelBrowser) {
            NavigationStack {
                ModelBrowserView()
                    .navigationTitle("On-Device Models")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") {
                                rag.refreshReadiness()
                                showModelBrowser = false
                            }
                        }
                    }
            }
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

    private func finishGuide() {
        if isReplay {
            dismiss()
        } else {
            appState.completeOnboarding()
        }
    }

    @ViewBuilder
    private func pageHeader(for page: SetupGuidePage) -> some View {
        VStack(spacing: 12) {
            if page == .welcome {
                FiboCompanion(
                    state: .idle,
                    diameter: 96,
                    interactive: false,
                    allowsStylePicker: false,
                    accessibilityIdentifier: nil
                )
            } else {
                ZStack {
                    Circle()
                        .fill(palette.accent.opacity(0.14))
                        .frame(width: 72, height: 72)
                    Image(systemName: page.icon)
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(palette.accent.gradient)
                }
            }

            Text(page.title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)

            Text(page.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func pageDetails(for page: SetupGuidePage) -> some View {
        switch page {
        case .welcome:
            VStack(spacing: 12) {
                guideCard(
                    icon: "iphone",
                    title: "Runs on your device",
                    detail: "AI generation, memory search, and backups stay local on your iPhone or Mac."
                )
                guideCard(
                    icon: "lock.shield",
                    title: "Private by default",
                    detail: "Strict Local mode starts on—no online search or Google sync unless you enable it."
                )
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pick your companion")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(FiboAvatarStyle.allCases) { style in
                                let selected = FiboAvatarStyle.resolve(avatarStyleRaw) == style
                                Button {
                                    avatarStyleRaw = style.rawValue
                                    storedPalette = style.matchingPalette
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(style.matchingPalette.accent)
                                            .frame(width: 8, height: 8)
                                        Text(style.title)
                                            .font(.caption.weight(selected ? .semibold : .medium))
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(selected ? .white : .primary)
                                    .background(selected ? style.matchingPalette.fill : Color.primary.opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
            }

        case .modelSetup:
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: rag.isReady ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        .foregroundStyle(rag.isReady ? .green : palette.accent)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rag.isReady ? "AI model ready" : "No model downloaded yet")
                            .font(.subheadline.weight(.semibold))
                        Text(rag.isReady
                             ? "You can start chatting offline right away."
                             : "Use Wi-Fi for the one-time download. You can also do this later in Settings → Browse Models.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))

                guideCard(
                    icon: "hare",
                    title: "Small & fast (~0.7 GB)",
                    detail: "Llama 3.2 1B or Gemma 3 1B — quickest replies and lowest memory use."
                )
                guideCard(
                    icon: "sparkles.rectangle.stack",
                    title: "Recommended (~1.8 GB)",
                    detail: "Best balance for email summaries, planning, actions, and grounded answers."
                )

                Button {
                    showModelBrowser = true
                } label: {
                    Label(rag.isReady ? "Manage Models" : "Browse & Download Model", systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 12))

                if !rag.isReady {
                    Text("Required for AI chat. Today, Library, and local reminders work without a model—tap Next to continue and download one on Wi-Fi later.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }

        case .privacyAndSources:
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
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
                        .font(.subheadline.weight(.semibold))
                    Text(strictLocal
                         ? "On — web search, Gmail, and Google Drive are blocked. Only on-device AI and local files run."
                         : "Off — optional read-only Gmail, Google Drive, and web search are allowed when you ask.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))

                guideCard(
                    icon: "envelope.badge",
                    title: "Gmail & Google Drive (optional)",
                    detail: "Read-only access—Fibo never sends emails or edits Drive files. Connect in Settings → Email Accounts or Connected sources."
                )
                guideCard(
                    icon: "globe",
                    title: "Online search (optional)",
                    detail: "Use free Wikipedia & DuckDuckGo reference search, or add your own Tavily key for live web results."
                )
                guideCard(
                    icon: "faceid",
                    title: "App Lock & Encrypted Backups",
                    detail: "Turn on Face ID / passcode lock and export encrypted backups anytime in Settings."
                )
            }

        case .captureLife:
            VStack(spacing: 12) {
                guideCard(
                    icon: AppState.Tab.chat.icon,
                    title: "AI Chat",
                    detail: "Ask questions, draft writing, summarize emails or files, and tap suggested action buttons to run them."
                )
                guideCard(
                    icon: AppState.Tab.today.icon,
                    title: "Today",
                    detail: "Track open tasks, due reminders, recurring routines, and model status at a glance."
                )
                guideCard(
                    icon: AppState.Tab.library.icon,
                    title: "Library",
                    detail: "Save memories, goals, journals, workflows, and imported PDF, Word, text, or image files."
                )
                guideCard(
                    icon: "plus.circle",
                    title: "Attach files & set reminders",
                    detail: "Tap + in Chat to attach up to 4 files or photos. Say “Remind me tomorrow at 9 AM to...” and Fibo confirms before saving."
                )
            }

        case .askAnything:
            VStack(spacing: 12) {
                guideCard(
                    icon: "envelope.open",
                    title: "“Summarize my emails”",
                    detail: "Gets clean cards for each important update plus clickable action buttons to add tasks, open Calendar review, or look up orders & tracking."
                )
                guideCard(
                    icon: "chart.bar.xaxis",
                    title: "“Compare my bills in a chart”",
                    detail: "Renders native tables and interactive charts—switch between Bar, Line, and Pie views directly in Chat."
                )
                guideCard(
                    icon: "doc.on.doc",
                    title: "Sources, Voice & Copy",
                    detail: "Tap [1] or View Sources to verify facts, mic to dictate, speaker to listen aloud, or Copy to grab clean plain text."
                )
                guideCard(
                    icon: "gearshape",
                    title: "Revisit anytime",
                    detail: "You can reopen this guide anytime from Settings → About → Setup & Usage Guide."
                )
            }
        }
    }

    private func guideCard(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(palette.accent.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
}
