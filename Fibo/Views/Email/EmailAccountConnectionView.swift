//
//  EmailAccountConnectionView.swift
//  Fibo
//
//  Created with AI assistance
//

import SwiftUI
import SwiftData

struct EmailAccountConnectionView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var emailService: EmailService
    
    @State private var selectedProvider: EmailProvider = .gmail
    @State private var showError = false
    @State private var errorMessage = ""
    
    init(modelContext: ModelContext) {
        _emailService = StateObject(wrappedValue: EmailService(modelContext: modelContext))
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // Header
                    VStack(spacing: 12) {
                        Image(systemName: "envelope.circle.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(.blue.gradient)

                        Text("Connect Email Account")
                            .font(.title2)
                            .fontWeight(.bold)

                        Text("Ask Fibo to search or summarize Gmail. Connecting doesn't download your inbox.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                    .padding(.top, 32)

                    // Provider Selection
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Select Email Provider")
                            .font(.headline)
                            .padding(.horizontal)

                        VStack(spacing: 12) {
                            ForEach(EmailProvider.allCases, id: \.self) { provider in
                                ProviderButton(
                                    provider: provider,
                                    isSelected: selectedProvider == provider
                                ) {
                                    selectedProvider = provider
                                }
                            }
                        }
                        .padding(.horizontal)
                    }

                    // Features
                    VStack(alignment: .leading, spacing: 16) {
                        Text("What you can do")
                            .font(.headline)
                            .padding(.horizontal)

                        VStack(alignment: .leading, spacing: 12) {
                            FeatureRow(
                                icon: "magnifyingglass",
                                title: "Search on demand",
                                description: "Fetch only the messages relevant to your question"
                            )

                            FeatureRow(
                                icon: "lock.shield.fill",
                                title: "Read-only Gmail access",
                                description: "Fibo can't send or change email. Answers are generated on this device."
                            )
                        }
                        .padding(.horizontal)
                    }

                    Spacer(minLength: 32)

                    // Connect Button
                    VStack(spacing: 12) {
                        Button(action: connectAccount) {
                            HStack {
                                if emailService.isConnecting {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "link")
                                    Text("Connect \(selectedProvider.rawValue)")
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(selectedProvider == .gmail ? Color.red : Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        .disabled(
                            emailService.isConnecting
                            || selectedProvider == .outlook || selectedProvider == .icloud || selectedProvider == .other
                            || (selectedProvider == .gmail && !emailService.isConfigured())
                        )

                        if selectedProvider != .gmail {
                            Text("\(selectedProvider.rawValue) support coming soon")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else if !emailService.isConfigured() {
                            Text("Gmail isn't configured for this build — see docs/EMAIL_CONFIGURATION_GUIDE.md.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 32)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                    .disabled(emailService.isConnecting)
                }
            }
            .alert("Connection Error", isPresented: $showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
        }
    }
    
    private func connectAccount() {
        Task {
            do {
                guard let window = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .first?.windows.first else {
                    errorMessage = "Could not find window"
                    showError = true
                    return
                }
                
                _ = try await emailService.connectGmailAccount(presentationAnchor: window)
                dismiss()
            } catch {
                errorMessage = "Connection failed: \(error.localizedDescription)"
                showError = true
            }
        }
    }
}

// MARK: - Supporting Views

struct EmailSyncStatusView: View {
    @ObservedObject var service: EmailService

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(service.syncStatus ?? "Syncing emails…")
                    .font(.subheadline)
                Spacer()
                if service.canCancelSync {
                    Button("Stop sync") { service.cancelSync() }
                        .font(.subheadline)
                }
            }
            if service.syncProgress > 0 {
                ProgressView(value: service.syncProgress)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }
}

struct ProviderButton: View {
    let provider: EmailProvider
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: provider.iconName)
                    .font(.title2)
                    .foregroundColor(providerColor)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.rawValue)
                        .font(.headline)
                        .foregroundColor(.primary)
                    
                    if provider != .gmail {
                        Text("Coming soon")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                
                Spacer()
                
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(providerColor)
                }
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isSelected ? providerColor.opacity(0.1) : Color(uiColor: .secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? providerColor : Color.clear, lineWidth: 2)
            )
        }
        .disabled(provider != .gmail)
    }
    
    private var providerColor: Color {
        switch provider {
        case .gmail: return .red
        case .outlook: return .blue
        case .icloud: return .blue
        case .other: return .gray
        }
    }
}

struct FeatureRow: View {
    let icon: String
    let title: String
    let description: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.blue.gradient)
                .frame(width: 32)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                
                Text(description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
        }
    }
}

#Preview {
    EmailAccountConnectionView(modelContext: ModelContext(try! ModelContainer(for: EmailAccount.self)))
}
