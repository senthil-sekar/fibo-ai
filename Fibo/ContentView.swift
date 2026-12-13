//
//  ContentView.swift
//  Fibo
//

import SwiftData
import SwiftUI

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
            JournalView()
                .tabItem {
                    Image(systemName: AppState.Tab.journal.icon).accessibilityLabel(AppState.Tab.journal.rawValue)
                }
                .tag(AppState.Tab.journal)

            ProfileView()
                .tabItem {
                    Image(systemName: AppState.Tab.profile.icon).accessibilityLabel(AppState.Tab.profile.rawValue)
                }
                .tag(AppState.Tab.profile)
        }
        .tint(.indigo)
    }
}

// MARK: - Onboarding View
struct OnboardingView: View {
    @EnvironmentObject var appState: AppState
    @State private var currentPage = 0

    let pages: [(title: String, description: String, icon: String)] = [
        (
            "Welcome to Fibo",
            "Your personal memory and AI run on this device. Strict Local mode blocks cloud AI and connected services. Download a model once to use AI offline.",
            "brain.head.profile"
        ),
        (
            "Capture Your Life", "Write about your experiences, skills, education, and personal growth.",
            "pencil.and.outline"
        ),
        (
            "Ask Anything",
            "Ask about saved information, inspect its sources, and correct what Fibo remembers. Set up a model from Today when you are ready.",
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
                            .foregroundStyle(.indigo.gradient)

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
                    .background(.indigo.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 50)
        }
        .background(
            LinearGradient(
                colors: [.indigo.opacity(0.1), .purple.opacity(0.05)],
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
