//
//  ContentView.swift
//  Fibo
//

import SwiftData
import SwiftUI
import UIKit

enum FiboAppearance: String, CaseIterable {
    case system, light, dark
    static let storageKey = "fiboAppearance"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum FiboTextSize: String, CaseIterable {
    case system, small, medium, large, extraLarge, extraExtraLarge
    static let storageKey = "fiboTextSize"

    var title: String {
        switch self {
        case .extraLarge: "Extra large"
        case .extraExtraLarge: "Extra extra large"
        default: rawValue.capitalized
        }
    }

    func resolved(system: DynamicTypeSize) -> DynamicTypeSize {
        switch self {
        case .system: system
        case .small: .small
        case .medium: .large // Apple's default system size is .large, so Medium maps to default
        case .large: .xLarge
        case .extraLarge: .xxLarge
        case .extraExtraLarge: .xxxLarge
        }
    }
}

struct FiboDisplayPreferences: ViewModifier {
    @AppStorage(FiboAppearance.storageKey) private var appearance = FiboAppearance.system
    @AppStorage(FiboTextSize.storageKey) private var textSize = FiboTextSize.system

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.dynamicTypeSize) { size in
                size = textSize.resolved(system: size)
            }
            .preferredColorScheme(appearance.colorScheme)
    }
}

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
        case .indigo: (0x352858, 0xB1A6E9)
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
    @Environment(\.colorScheme) private var colorScheme

    private var baseColor: Color {
        if palette == .indigo {
            return colorScheme == .dark
                ? Color(red: 0x17 / 255.0, green: 0x13 / 255.0, blue: 0x24 / 255.0)
                : Color(red: 0xF6 / 255.0, green: 0xF1 / 255.0, blue: 0xE4 / 255.0)
        }
        return Color(uiColor: .systemGroupedBackground)
    }

    var body: some View {
        ZStack {
            baseColor
            if palette == .indigo {
                RadialGradient(
                    colors: [Color(red: 0xB1 / 255.0, green: 0xA6 / 255.0, blue: 0xE9 / 255.0).opacity(colorScheme == .dark ? 0.14 : 0.22), .clear],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: 420
                )
                RadialGradient(
                    colors: [Color(red: 0xF0 / 255.0, green: 0xC7 / 255.0, blue: 0x79 / 255.0).opacity(colorScheme == .dark ? 0.08 : 0.18), .clear],
                    center: .bottomTrailing,
                    startRadius: 10,
                    endRadius: 380
                )
            } else {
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
            if appState.isOnboarded && PrivacyPolicyConsent.isAccepted {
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
struct MainTabView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        if #available(iOS 26.0, *) {
            // Keep the tab bar expanded on Today and Library; Chat handles folding its own navigation.
            tabView.tabBarMinimizeBehavior(.never)
        } else {
            tabView
        }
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

// MARK: - Onboarding & Setup Guide
enum SetupGuidePage: Int, CaseIterable, Identifiable {
    case privacyAgreement
    case welcome
    case chooseCompanion
    case modelSetup
    case privacyAndSources
    case captureLife
    case askAnything

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .privacyAgreement: "Privacy & Terms"
        case .welcome: "Welcome to Fibo"
        case .chooseCompanion: "Choose Your Companion"
        case .modelSetup: "Choose Your AI"
        case .privacyAndSources: "Privacy & Sources"
        case .captureLife: "Capture Your Life"
        case .askAnything: "Ask Anything"
        }
    }

    var subtitle: String {
        switch self {
        case .privacyAgreement:
            "Before you start using Fibo, please review and agree to our Privacy Policy, Terms of Use, and AI Disclaimer."
        case .welcome:
            "Your friendly personal assistant. No account required, no ads, and your data stays under your control."
        case .chooseCompanion:
            "Preview each companion and pick the style that fits you. Choosing one also applies its matching palette."
        case .modelSetup:
            "Start immediately with Apple Intelligence (default), download an offline MLX model, or bring your own API key."
        case .privacyAndSources:
            "Stay offline with Strict Local mode, or opt in to read-only connections and online search."
        case .captureLife:
            "Save memories, notes, files, and reminders across Fibo's three simple tabs."
        case .askAnything:
            "Turn answers into action—tap suggested steps, view charts and tables, listen aloud, or copy text."
        }
    }

    var isRequired: Bool {
        self == .privacyAgreement || self == .modelSetup
    }

    var requirementLabel: String {
        switch self {
        case .privacyAgreement: "Required"
        case .modelSetup: "Required for AI chat"
        default: "Optional"
        }
    }

    var icon: String {
        switch self {
        case .privacyAgreement: "hand.raised.fill"
        case .welcome: "brain.head.profile"
        case .chooseCompanion: "face.smiling"
        case .modelSetup: "sparkles"
        case .privacyAndSources: "lock.shield"
        case .captureLife: "pencil.and.outline"
        case .askAnything: "bubble.left.and.text.bubble.right"
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fiboPalette) private var palette
    @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.defaultStyle.rawValue
    @AppStorage(FiboPalette.storageKey) private var storedPalette = FiboPalette.defaultPalette
    @AppStorage(FiboAppearance.storageKey) private var appearance = FiboAppearance.system
    @AppStorage(FiboTextSize.storageKey) private var textSize = FiboTextSize.medium
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocal = PrivacyPolicy.strictLocalDefault
    @AppStorage(LLMService.backendKey) private var selectedBackendRaw = AIBackend.appleIntelligence.rawValue
    @StateObject private var rag = RAGService.shared

    var isReplay = false
    @State private var currentPage = 0
    @State private var showModelBrowser = false
    @State private var showCloudSettings = false
    @State private var showFullPrivacyPolicy = false
    @State private var showTermsAndDisclaimer = false
    @State private var acceptedPolicy = PrivacyPolicyConsent.isAccepted
    @State private var confirmConnected = false

    private let pages = SetupGuidePage.allCases

    private var currentGuidePage: SetupGuidePage {
        SetupGuidePage(rawValue: currentPage) ?? .privacyAgreement
    }

    private var selectedBackend: AIBackend {
        AIBackend(rawValue: selectedBackendRaw) ?? .appleIntelligence
    }

    private var policySatisfied: Bool {
        isReplay || acceptedPolicy || PrivacyPolicyConsent.isAccepted
    }

    private var showsTopSkipButton: Bool {
        if isReplay { return true }
        guard policySatisfied else { return false }
        return !currentGuidePage.isRequired
    }

    private var canAdvance: Bool {
        if currentGuidePage == .privacyAgreement && !policySatisfied {
            return false
        }
        return true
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

                if currentGuidePage == .privacyAgreement && !policySatisfied {
                    Text(currentGuidePage.requirementLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                } else if currentGuidePage == .privacyAgreement && policySatisfied {
                    Label("Agreed", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.14), in: Capsule())
                } else if currentGuidePage.isRequired && !rag.isReady {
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
                        if currentGuidePage == .privacyAgreement && acceptedPolicy {
                            PrivacyPolicyConsent.accept()
                        }
                        if currentPage < pages.count - 1 {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                currentPage += 1
                            }
                        } else {
                            finishGuide()
                        }
                    } label: {
                        Text(currentPage == 0 && !isReplay
                             ? "Agree & Continue"
                             : (currentPage < pages.count - 1 ? "Next" : (isReplay ? "Done" : "Get Started")))
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                (canAdvance ? palette.fill : Color.secondary.opacity(0.45)).gradient,
                                in: RoundedRectangle(cornerRadius: 14)
                            )
                    }
                    .disabled(!canAdvance)
                    .accessibilityIdentifier("SetupGuideNextButton")
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(FiboBackdrop())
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
        .sheet(isPresented: $showCloudSettings) {
            NavigationStack {
                AIProviderSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") {
                                rag.refreshReadiness()
                                showCloudSettings = false
                            }
                        }
                    }
            }
        }
        .sheet(isPresented: $showFullPrivacyPolicy) {
            NavigationStack {
                PrivacyPolicyView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showFullPrivacyPolicy = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showTermsAndDisclaimer) {
            NavigationStack {
                TermsAndDisclaimerView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showTermsAndDisclaimer = false }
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
            guard acceptedPolicy || PrivacyPolicyConsent.isAccepted else {
                currentPage = SetupGuidePage.privacyAgreement.rawValue
                return
            }
            PrivacyPolicyConsent.accept()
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
            } else if page == .chooseCompanion {
                let selectedStyle = FiboAvatarStyle.resolve(avatarStyleRaw)
                VStack(spacing: 8) {
                    FiboCompanion(
                        state: .idle,
                        diameter: 108,
                        interactive: true,
                        allowsStylePicker: false,
                        accessibilityIdentifier: "OnboardingAvatarPreview"
                    )
                    HStack(spacing: 6) {
                        Text(selectedStyle.title)
                            .font(.subheadline.weight(.semibold))
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text(selectedStyle.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                }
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
        case .privacyAgreement:
            VStack(spacing: 12) {
                guideCard(
                    icon: "iphone",
                    title: "Local-first & private",
                    detail: "Chats, memories, files, and Keychain credentials stay on this device. Optional Gmail, Drive, web search, and BYO API keys run only when enabled."
                )
                guideCard(
                    icon: "exclamationmark.triangle.fill",
                    title: "AI disclaimer",
                    detail: "AI answers can be inaccurate, outdated, or harmful. Fibo is not responsible for AI-generated outputs. Verify critical facts; not medical, legal, or financial advice."
                )
                guideCard(
                    icon: "shield.lefthalf.filled",
                    title: "Responsible use",
                    detail: "Avoid harmful, illegal, abusive, or explicit requests. You must be 18+ and are solely responsible for how you use Fibo and any misuse of the platform."
                )

                HStack(spacing: 10) {
                    Button {
                        showFullPrivacyPolicy = true
                    } label: {
                        Label("Privacy Policy", systemImage: "hand.raised")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                    .accessibilityIdentifier("ReadFullPrivacyPolicyButton")

                    Button {
                        showTermsAndDisclaimer = true
                    } label: {
                        Label("Terms & AI Disclaimer", systemImage: "doc.text")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                    .accessibilityIdentifier("ReadTermsAndDisclaimerButton")
                }

                Toggle(isOn: $acceptedPolicy) {
                    Text("I agree to the Fibo Privacy Policy, Terms of Use, and AI Disclaimer.")
                        .font(.subheadline.weight(.medium))
                }
                .tint(palette.accent)
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(acceptedPolicy ? palette.accent.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: acceptedPolicy ? 1 : 0.5))
                .accessibilityIdentifier("AcceptPrivacyPolicyToggle")
            }

        case .welcome:
            VStack(spacing: 12) {
                guideCard(
                    icon: "iphone",
                    title: "Runs on your device",
                    detail: "AI generation, memory search, and backups stay local on your iPhone or Mac."
                )
                guideCard(
                    icon: "lock.shield",
                    title: "Privacy controls",
                    detail: "Turn on Strict Local mode anytime in Settings to block web search, Gmail, and cloud APIs and stay fully offline."
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text("Appearance")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)

                    setupDisplayPicker(
                        title: "Appearance",
                        icon: "circle.lefthalf.filled",
                        value: appearance.rawValue.capitalized,
                        id: "SetupAppearance"
                    ) {
                        ForEach(FiboAppearance.allCases, id: \.self) { option in
                            Button {
                                appearance = option
                            } label: {
                                HStack {
                                    Text(option.rawValue.capitalized)
                                    if appearance == option { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }

                    setupDisplayPicker(
                        title: "Text size",
                        icon: "textformat.size",
                        value: textSize.title,
                        id: "SetupTextSize"
                    ) {
                        ForEach(FiboTextSize.allCases, id: \.self) { option in
                            Button {
                                textSize = option
                            } label: {
                                HStack {
                                    Text(option.title)
                                    if textSize == option { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }

                    setupDisplayPicker(
                        title: "Color palette",
                        icon: "paintpalette.fill",
                        value: storedPalette.title,
                        dotColor: storedPalette.accent,
                        id: "SetupColorPalette"
                    ) {
                        ForEach(FiboPalette.allCases) { option in
                            Button {
                                storedPalette = option
                            } label: {
                                HStack {
                                    Text(option.title)
                                    if storedPalette == option { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                }
            }

        case .chooseCompanion:
            let selectedStyle = FiboAvatarStyle.resolve(avatarStyleRaw)
            VStack(alignment: .leading, spacing: 16) {
                ForEach(FiboAvatarStyle.Category.allCases) { category in
                    let styles = FiboAvatarStyle.allCases.filter { $0.category == category }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(category.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 94), spacing: 10)],
                            spacing: 10
                        ) {
                            ForEach(styles) { style in
                                let isSelected = selectedStyle == style
                                Button {
                                    avatarStyleRaw = style.rawValue
                                    storedPalette = style.matchingPalette
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack(alignment: .topTrailing) {
                                            FiboAvatarThumbnail(style: style, diameter: 54)
                                                .frame(maxWidth: .infinity)
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundStyle(style.matchingPalette.accent)
                                                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                                                    .offset(x: 4, y: -2)
                                            }
                                        }
                                        Text(style.title)
                                            .font(.caption.weight(isSelected ? .bold : .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                    }
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 8)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        isSelected
                                            ? style.matchingPalette.accent.opacity(0.14)
                                            : Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 14)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14)
                                            .strokeBorder(
                                                isSelected ? style.matchingPalette.accent : Color.primary.opacity(0.08),
                                                lineWidth: isSelected ? 1.5 : 0.5
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("OnboardingAvatarTile_\(style.rawValue)")
                                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                            }
                        }
                    }
                }
            }

        case .modelSetup:
            VStack(spacing: 12) {
                ForEach(AIBackend.allCases) { backend in
                    let isSelected = selectedBackend == backend
                    Button {
                        selectedBackendRaw = backend.rawValue
                        rag.refreshReadiness()
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? palette.accent : .secondary)
                                .font(.title3)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(backend.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if backend == .appleIntelligence {
                                        Text("Default")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.accent.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text(onboardingEngineDetail(for: backend))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(isSelected ? palette.accent.opacity(0.55) : Color.primary.opacity(0.07), lineWidth: isSelected ? 1.2 : 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("SetupEngine-\(backend.rawValue)")
                }

                if selectedBackend == .localMLX {
                    Button {
                        showModelBrowser = true
                    } label: {
                        Label(rag.isReady ? "Manage MLX Models" : "Browse & Download MLX Model (Qwen 3 4B recommended)", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                } else if selectedBackend == .cloudAPI {
                    Button {
                        showCloudSettings = true
                    } label: {
                        Label(LLMService.savedCloudConfig() != nil ? "Manage Cloud API Key" : "Configure Cloud API Key", systemImage: "key.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                }

                if !rag.isReady {
                    Text("You can switch engines anytime in Settings → AI Engine. Today, Library, and local reminders work right away even without an active AI model.")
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
                         ? "On — web search and Gmail are blocked. Only on-device AI and local files run."
                         : "Off — optional read-only Gmail and web search are allowed when you ask.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))

                guideCard(
                    icon: "envelope.badge",
                    title: "Gmail (optional)",
                    detail: "Read-only access—Fibo never sends emails. Connect in Settings → Email Accounts."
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

    private func onboardingEngineDetail(for backend: AIBackend) -> String {
        switch backend {
        case .appleIntelligence:
            return FoundationModelsRuntime.statusDescription
        case .localMLX:
            return "Offline open-weight model on your device. Qwen 3 4B (~2.3 GB) recommended; Llama 3.2 1B (~0.7 GB) for speed."
        case .cloudAPI:
            return strictLocal
                ? "Strict Local is ON — turn it off on the next step to use OpenAI, Anthropic, Gemini, or OpenRouter keys."
                : "Bring your own key for OpenAI, Anthropic, Gemini, OpenRouter, or a custom OpenAI-compatible URL."
        }
    }

    private func setupDisplayPicker<Content: View>(
        title: String,
        icon: String,
        value: String,
        dotColor: Color? = nil,
        id: String,
        @ViewBuilder menuContent: () -> Content
    ) -> some View {
        Menu {
            menuContent()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 34, height: 34)
                    .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(value)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 12, height: 12)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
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
