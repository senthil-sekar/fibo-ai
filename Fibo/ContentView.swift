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
struct MainTabView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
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

// MARK: - Onboarding View
struct OnboardingView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.fiboPalette) private var palette
    @State private var currentPage = 0

    let pages: [(title: String, description: String, icon: String)] = [
        (
            "Welcome to Fibo",
            "Your personal memory and AI stay on this device. To block connected services and online search, turn on Strict Local in Settings. Download a model once to use AI offline.",
            "brain.head.profile"
        ),
        (
            "Capture Your Life", "Write about your experiences, skills, education, and personal growth.",
            "pencil.and.outline"
        ),
        (
            "Ask Anything",
            "Ask about saved information, inspect its sources, and correct what Fibo remembers. Set up a model from Settings or Today when you are ready.",
            "sparkles"
        ),
    ]

    var body: some View {
        VStack(spacing: 30) {
            Spacer()

            TabView(selection: $currentPage) {
                ForEach(0..<pages.count, id: \.self) { index in
                    VStack(spacing: 20) {
                        Image(systemName: pages[index].icon)
                            .font(.system(size: 80))
                            .foregroundStyle(palette.accent.gradient)

                        Text(pages[index].title)
                            .font(.title)
                            .fontWeight(.bold)
                            .multilineTextAlignment(.center)

                        Text(pages[index].description)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .frame(height: 350)

            Spacer()

            Button {
                if currentPage < pages.count - 1 {
                    withAnimation {
                        currentPage += 1
                    }
                } else {
                    appState.completeOnboarding()
                }
            } label: {
                Text(currentPage < pages.count - 1 ? "Next" : "Get Started")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(palette.fill.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 50)
        }
        .background(
            LinearGradient(
                colors: [palette.accent.opacity(0.1), palette.accent.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
}
