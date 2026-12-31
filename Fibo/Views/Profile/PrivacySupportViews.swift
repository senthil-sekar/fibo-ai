//
//  PrivacySupportViews.swift
//  Fibo
//
//  In-app Privacy Policy, Terms & AI Disclaimer, and Support screens, linked from Settings → About.
//  The same text is published on the web (docs/privacy-policy.md, docs/terms.md, and
//  docs/support.html, deployed on gh-pages) because Apple requires public URLs; keep them in sync.
//

import SwiftUI
import UIKit

// MARK: - Privacy Policy

struct PrivacyPolicyView: View {
    var body: some View {
        Form {
            Section {
                Text("Last updated: December 30, 2026")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(
                    "Fibo is a personal AI assistant that runs primarily on your device (iPhone, iPad, or Mac). By default, AI inference runs on your device and your chats stay on your device."
                )
            }

            Section("What stays on your device") {
                Text("• Your chats with Fibo")
                Text("• Downloaded local AI models (if you choose to download one)")
                Text("• Your settings, saved memories, notes, journals, and local indexes")
                Text("• Backups you make in the app. Backups are encrypted.")
                Text("• API keys and Google sign-in tokens (stored in the system Keychain)")
                Text(
                    "We do not run a server that collects your chats. We do not sell your data. We do not show ads. We do not track you."
                )
            }

            Section("AI processing options") {
                Text(
                    "Fibo supports three AI engines that you can switch between in Settings → AI Engine:"
                )
                Text(
                    "• Apple Intelligence (default on supported devices). Uses Apple’s on-device Foundation Models framework (iOS 26+) with no model download. Processing stays on your device."
                )
                Text(
                    "• Local MLX models (offline). Open-source models you choose to download from Hugging Face run entirely on your device. Your chats are not sent to Hugging Face."
                )
                Text(
                    "• Bring-your-own cloud AI provider (optional). If you add your own API key (for example OpenAI, Anthropic, Google Gemini, or a custom OpenAI-compatible endpoint), the prompts and relevant context needed to answer your request are sent directly from your device to that provider using your key, under that provider’s own privacy policy. Fibo never receives your API key or prompts."
                )
                Text(
                    "You can turn on Strict Local mode in Settings to block optional network requests (including Google integrations, web search, and cloud AI providers) while keeping on-device AI available."
                )
            }

            Section("What can leave your device, only if you turn it on") {
                Text(
                    "Fibo works with no account and no sign-in. Some features are optional and send data out only when you use them:"
                )
                Text(
                    "• Model download. When you download a local AI model, the app fetches the model files from Hugging Face. Your chats are not sent."
                )
                Text(
                    "• Web search. If you ask Fibo to search the web, your search words go to the search provider used (for example Wikipedia, DuckDuckGo, or Tavily if you configure your own Tavily API key). When you paste a URL to summarize, the app fetches that page."
                )
                Text(
                    "• Location (nearby stores & places). Only when you ask Fibo to find nearby stores or places, the app requests your current location once (“When In Use”) to run a nearby search through Apple Maps. Your location is not tracked in the background and is not stored by Fibo."
                )
                Text(
                    "• Gmail and Google Drive. If you connect Google, Fibo uses read-only access (openid, userinfo.email, gmail.readonly, drive.readonly) to answer your questions about your emails and files. Fibo cannot send email or modify or delete your Drive files. Your Google tokens are stored in the system Keychain. You can disconnect at any time in Settings, and you can revoke Fibo’s access in your Google Account settings."
                )
                Text(
                    "• Voice. If you use voice input, the app uses your microphone and Apple Speech Recognition to turn speech into text only while you are speaking."
                )
                Text(
                    "• Calendar and reminders. If you allow it, Fibo reads and creates calendar events and reminders on your device to help you plan."
                )
                Text(
                    "• Face ID. If you enable Face ID lock, Face ID is handled by iOS. Fibo never sees your biometric data."
                )
            }

            Section("Google API Services User Data Policy (Limited Use)") {
                Text(
                    "Fibo’s use and transfer to any other app of information received from Google APIs adheres to the Google API Services User Data Policy, including the Limited Use requirements:"
                )
                Text(
                    "• Fibo accesses Gmail and Google Drive data solely to provide and improve user-facing features you explicitly request (searching, summarizing, and answering questions about your own messages and files)."
                )
                Text(
                    "• Fibo does not use Google user data for advertising, does not sell or transfer it to data brokers or third parties (except to a cloud AI provider you personally configure with your own API key when you ask a question that requires that context), and does not allow humans to read it except when necessary for security, legal compliance, or with your explicit consent."
                )
                Text(
                    "• Google user data is never used to train, fine-tune, or improve any shared or generalized AI or machine-learning model."
                )
                Text(
                    "• Deleting chats or saved items in Fibo removes their local copies from the app; disconnecting Google stops further reads and clears stored tokens from the Keychain."
                )
            }

            Section("Children") {
                Text("Fibo is not made for young children. AI chat can produce open-ended text.")
            }

            Section("Changes") {
                Text("If this policy changes, we will update this page and change the date at the top. Material changes may require renewed acceptance in the app.")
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

// MARK: - Terms of Use & AI Disclaimer

struct TermsAndDisclaimerView: View {
    var body: some View {
        Form {
            Section {
                Text("Last updated: December 29, 2026")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(
                    "Fibo is a personal AI assistant developed by Senthil Sekar. By using Fibo (including beta builds distributed through Apple TestFlight), you agree to these Terms of Use, this AI Disclaimer, and our Privacy Policy. Features may change and beta builds expire, so keep your own backups of important information."
                )
            }

            Section("Eligibility") {
                Text("You must be at least 18 years old (or the age of majority in your jurisdiction) to use Fibo. Fibo is not intended for children.")
            }

            Section("Acceptable Use & Your Responsibility") {
                Text(
                    "You are solely responsible for how you use Fibo, the prompts, files, and accounts you provide, and any actions you take based on its outputs. You agree not to use Fibo to request, generate, upload, or facilitate content that is:"
                )
                Text("• Harmful, dangerous, or promotes self-harm, violence, or illegal activity.")
                Text("• Sexually explicit, abusive, harassing, hateful, or exploitative.")
                Text("• Fraudulent, deceptive, defamatory, or infringes another person’s privacy or intellectual property rights.")
                Text("• Intended to bypass safety safeguards, probe unauthorized systems, or distribute spam or malware.")
                Text("You are responsible for any misuse of the platform and for complying with all applicable laws.")
            }

            Section("AI Disclaimer & Limitations") {
                Text(
                    "Fibo generates responses using AI models (on-device Apple Intelligence, downloaded local models, or optional third-party API providers you configure). AI outputs are generated automatically and may be inaccurate, incomplete, biased, outdated, offensive, or otherwise harmful."
                )
                Text(
                    "• No liability for AI responses. Fibo and Senthil Sekar are not responsible or liable for any potentially harmful, inaccurate, offensive, or unintended response produced by an AI model, or for any decisions or actions you take based on it."
                )
                Text(
                    "• Not professional advice. Fibo does not provide medical, legal, financial, tax, safety, or emergency advice. Always verify important facts against original, authoritative sources and consult a qualified professional when needed."
                )
                Text(
                    "• Review before acting. Always verify dates, times, recipients, amounts, and details before creating calendar events, reminders, or acting on suggested next steps."
                )
            }

            Section("Accounts, API Keys & Third-Party Services") {
                Text(
                    "Connect only accounts, emails, files, and API keys you own or have permission to access. Optional services—such as Google (Gmail and Drive), Hugging Face model downloads, Wikipedia, DuckDuckGo, Tavily, or bring-your-own cloud AI providers—are governed by their own terms and privacy policies."
                )
                Text(
                    "You are responsible for any usage fees, rate limits, and data sent to third-party services you enable. You can disconnect Google accounts or remove saved API keys at any time in Settings."
                )
            }

            Section("Privacy & Local Data") {
                Text(
                    "See the Privacy Policy for details on local storage, optional integrations, and Keychain credentials. Because data stays on your device, you are responsible for keeping your device secure and maintaining encrypted backups of data you want to preserve."
                )
            }

            Section("Software, Models & Content Ownership") {
                Text(
                    "The Fibo source code license describes reuse and attribution of the app’s code. Third-party open-source libraries and downloaded models (such as Gemma) are governed by their own separate licenses and terms of use. See Settings → Third-Party Licenses in the app. You retain ownership of the content you provide to Fibo."
                )
            }

            Section("No Warranty & Limitation of Liability") {
                Text(
                    "Fibo is provided “as is” and “as available,” without warranties of any kind, express or implied, including merchantability, fitness for a particular purpose, accuracy, or uninterrupted availability."
                )
                Text(
                    "To the fullest extent permitted by law, Fibo and Senthil Sekar shall not be liable for any indirect, incidental, special, consequential, or punitive damages, or any loss of data, revenue, or goodwill arising out of or related to your use of Fibo or any AI-generated output."
                )
            }

            Section("Updates & Contact") {
                Text(
                    "We may update these Terms and AI Disclaimer from time to time. When material changes are made, we will update the date above and may require renewed consent in the app before continuing."
                )
                if let mailURL = URL(string: "mailto:fibo.ai.app.support@gmail.com") {
                    Link("Questions: fibo.ai.app.support@gmail.com", destination: mailURL)
                } else {
                    Text("Questions: fibo.ai.app.support@gmail.com")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Terms & AI Disclaimer")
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
                NavigationLink("Read Terms & AI Disclaimer") {
                    TermsAndDisclaimerView()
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
