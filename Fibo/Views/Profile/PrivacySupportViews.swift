//
//  PrivacySupportViews.swift
//  Fibo
//
//  In-app Privacy Policy and Support screens, linked from Settings → About.
//  The same text is published on the web (docs/privacy-policy.md and
//  docs/support.html) because Apple requires public URLs; keep them in sync.
//

import SwiftUI
import UIKit

// MARK: - Privacy Policy

struct PrivacyPolicyView: View {
    var body: some View {
        Form {
            Section {
                Text("Last updated: December 17, 2026")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(
                    "Fibo is a personal AI assistant that runs on your iPhone. The AI model runs on your phone. Your chats stay on your phone."
                )
            }

            Section("What stays on your phone") {
                Text("• Your chats with Fibo")
                Text("• The AI model you download")
                Text("• Your settings and saved memories in the app")
                Text("• Backups you make in the app. Backups are encrypted.")
                Text(
                    "We do not run a server that collects your chats. We do not sell your data. We do not show ads. We do not track you."
                )
            }

            Section("What can leave your phone, only if you turn it on") {
                Text(
                    "Fibo works with no account and no sign-in. Some features are optional. They send data out only when you use them:"
                )
                Text(
                    "• Model download. When you download an AI model, the app gets the model file from Hugging Face. Your chats are not sent."
                )
                Text(
                    "• Web search. If you ask Fibo to search the web, your search words go to the search service you pick (for example Wikipedia, DuckDuckGo, or Tavily with your own Tavily key)."
                )
                Text(
                    "• Gmail and Google Drive. If you sign in with Google, Fibo can read your email and Drive files to answer your questions. This is read-only. Fibo cannot send email or change your files. Your Google sign-in token is stored in the iPhone Keychain. You can sign out at any time in the app, and you can remove Fibo's access in your Google account settings."
                )
                Text(
                    "• Voice. If you use voice, the app uses your microphone and speech recognition to turn your voice into text, only while you are speaking to it."
                )
                Text(
                    "• Calendar and reminders. If you allow it, Fibo can read and add calendar events and reminders on your phone, to help you plan."
                )
                Text(
                    "• Face ID. If you turn on Face ID lock, Face ID is handled by iOS. Fibo never sees your face data."
                )
            }

            Section("Children") {
                Text("Fibo is not made for young children. AI chat can produce open-ended text.")
            }

            Section("Changes") {
                Text("If this policy changes, we will update this page and change the date at the top.")
            }

            Section("Contact") {
                if let mailURL = URL(string: "mailto:fibo.ai.app.support@gmail.com") {
                    Link("Questions about privacy: fibo.ai.app.support@gmail.com", destination: mailURL)
                } else {
                    Text("Questions about privacy: fibo.ai.app.support@gmail.com")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Support

struct SupportView: View {
    @ObservedObject private var diagnostics = DiagnosticsService.shared
    @State private var copiedDiagnostics = false

    var body: some View {
        Form {
            Section {
                Text("Fibo is a personal AI assistant that runs on your iPhone. No account is needed.")
                if let mailURL = URL(string: "mailto:fibo.ai.app.support@gmail.com") {
                    Link(destination: mailURL) {
                        Label("Email fibo.ai.app.support@gmail.com", systemImage: "envelope")
                    }
                }
                Text("Please include your iPhone model and iOS version.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Chat does not work yet") {
                Text(
                    "First download a model: Settings → Browse Models. The small model is about 0.7 GB. The recommended one is about 1.8 GB. Please use Wi-Fi. Chat works after the download."
                )
            }

            Section("Replies are slow") {
                Text(
                    "The AI runs on your phone, so replies take some seconds. Fibo is best on iPhone 15 Pro or newer. Older iPhones may be slow."
                )
            }

            Section("Gmail or Google Drive sign-in fails") {
                Text(
                    "These features are optional. In the current test build, Google sign-in works only for testers added on Google's side. If sign-in fails, email us and we will add you."
                )
            }

            Section("Your data") {
                Text("Your chats stay on your phone.")
                NavigationLink("Read the privacy policy") {
                    PrivacyPolicyView()
                }
            }

            Section("Diagnostics") {
                LabeledContent("Build", value: diagnostics.build)
                LabeledContent("Memory headroom", value: "\(DiagnosticsService.availableMemoryMB()) MB")
                LabeledContent("Confirmed crashes (MetricKit)", value: "\(diagnostics.confirmedCrashCount)")
                if diagnostics.generationCount > 0 {
                    let calls = diagnostics.generations()
                    LabeledContent("Recent model calls", value: "\(calls.count)")
                    LabeledContent("Successful", value: "\(calls.filter { $0.outcome == .success }.count)")
                    LabeledContent("Failed", value: "\(calls.filter { $0.outcome == .failure }.count)")
                    LabeledContent("Cancelled", value: "\(calls.filter { $0.outcome == .cancelled }.count)")
                    if let last = calls.last {
                        LabeledContent("Last call", value: "\(last.milliseconds) ms")
                        LabeledContent("Sampled peak memory", value: "\(last.peakMB) MB")
                    }
                }
                if let unexpected = diagnostics.lastUnexpectedTermination {
                    Text(unexpected)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Button(copiedDiagnostics ? "Copied diagnostics" : "Copy diagnostics report") {
                    UIPasteboard.general.string = diagnostics.formattedReport()
                    copiedDiagnostics = true
                }
                ShareLink("Share diagnostics report", item: diagnostics.formattedReport())
                if diagnostics.recentEventsCount > 0 || diagnostics.generationCount > 0 || !diagnostics.breadcrumbs().isEmpty {
                    Button("Clear diagnostics log", role: .destructive) {
                        diagnostics.clear()
                        copiedDiagnostics = false
                    }
                }
                Text("This build’s report includes the last 100 model calls, including follow-ups, with timing, outcomes and app memory samples. It excludes chat, file and email contents. Clearing the log removes all builds’ diagnostics.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Support")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Third-Party Licenses & Attribution

private struct ThirdPartyNotice: Identifiable {
    let title: String
    let subtitle: String
    let urlString: String?
    var id: String { title }
}

struct ThirdPartyLicensesView: View {
    private static let modelNotices: [ThirdPartyNotice] = [
        ThirdPartyNotice(
            title: "Meta Llama 3.2 (Built with Llama)",
            subtitle: "Llama 3.2 1B and 3B weights are licensed under the Meta Llama 3.2 Community License.",
            urlString: "https://www.llama.com/llama3_2/license/"
        ),
        ThirdPartyNotice(
            title: "Google Gemma 3",
            subtitle: "Gemma 3 1B and 4B weights are provided under the Gemma Terms of Use.",
            urlString: "https://ai.google.dev/gemma/terms"
        ),
        ThirdPartyNotice(
            title: "Alibaba Qwen (2.5 & 3)",
            subtitle: "Qwen 2.5 3B, Qwen 3 1.7B, and Qwen 3 4B weights are licensed under Apache License 2.0.",
            urlString: "https://www.apache.org/licenses/LICENSE-2.0"
        ),
        ThirdPartyNotice(
            title: "Microsoft Phi-4 Mini",
            subtitle: "Phi-4 Mini weights are licensed under the MIT License.",
            urlString: "https://opensource.org/licenses/MIT"
        ),
        ThirdPartyNotice(
            title: "Mistral 7B",
            subtitle: "Mistral 7B Instruct weights are licensed under Apache License 2.0.",
            urlString: "https://www.apache.org/licenses/LICENSE-2.0"
        ),
    ]

    private static let searchNotices: [ThirdPartyNotice] = [
        ThirdPartyNotice(
            title: "Wikipedia (CC BY-SA 4.0)",
            subtitle: "Reference article summaries retrieved via the English Wikipedia API are licensed under Creative Commons Attribution-ShareAlike 4.0 with source links shown in chat.",
            urlString: "https://creativecommons.org/licenses/by-sa/4.0/"
        ),
        ThirdPartyNotice(
            title: "DuckDuckGo Instant Answer API",
            subtitle: "Optional reference summaries with source attribution links.",
            urlString: "https://duckduckgo.com"
        ),
        ThirdPartyNotice(
            title: "Tavily Web Search",
            subtitle: "Optional live search when enabled with your own Tavily API key.",
            urlString: "https://tavily.com"
        ),
    ]

    private static let packageNotices: [ThirdPartyNotice] = [
        ThirdPartyNotice(
            title: "MLX Swift & MLX Swift LM",
            subtitle: "Apple Silicon / Metal inference frameworks (MIT License).",
            urlString: "https://github.com/ml-explore/mlx-swift"
        ),
        ThirdPartyNotice(
            title: "Swift Transformers, Swift HuggingFace & Swift Jinja",
            subtitle: "Tokenization, Hub client, and chat template libraries (Apache License 2.0).",
            urlString: "https://github.com/huggingface/swift-transformers"
        ),
        ThirdPartyNotice(
            title: "Swift Crypto, Collections, Numerics, ASN1 & Syntax",
            subtitle: "Swift ecosystem libraries (Apache License 2.0).",
            urlString: "https://github.com/apple/swift-crypto"
        ),
        ThirdPartyNotice(
            title: "EventSource & yyjson",
            subtitle: "Streaming and JSON parsing libraries (MIT License).",
            urlString: "https://github.com/mattt/EventSource"
        ),
    ]

    var body: some View {
        Form {
            Section {
                Text(
                    "Fibo does not bundle third-party AI model weights inside the app. When you download an optional model, it is retrieved directly from mlx-community on Hugging Face under the model's respective license."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }

            noticeSection("On-Device AI Models", items: Self.modelNotices)
            noticeSection("Optional Online Search", items: Self.searchNotices)
            noticeSection("Open-Source Libraries", items: Self.packageNotices)
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Third-Party Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func noticeSection(_ title: String, items: [ThirdPartyNotice]) -> some View {
        Section(title) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.weight(.medium))
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let urlString = item.urlString, let url = URL(string: urlString) {
                        Link(urlString, destination: url)
                            .font(.caption2)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}
