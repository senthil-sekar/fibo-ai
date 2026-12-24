import SwiftUI

struct DriveView: View {
    @ObservedObject private var drive = DriveService.shared
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocal = PrivacyPolicy.strictLocalDefault
    @State private var connecting = false
    @State private var showingError = false
    @State private var errorMessage = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: drive.isAuthenticated ? "Connected" : "Not connected")
                if drive.isAuthenticated {
                    LabeledContent("Access", value: "Read-only")
                }
            } footer: {
                Text("Ask Chat to find or summarize a file in Google Drive. Fibo reads matching files on demand without saving them.")
            }

            Section {
                if drive.isAuthenticated {
                    Button("Disconnect", role: .destructive) { drive.disconnect() }
                } else if connecting {
                    ProgressView("Connecting…")
                } else {
                    Button("Connect to Google Drive") {
                        Task {
                            connecting = true
                            defer { connecting = false }
                            do { try await drive.authenticate() }
                            catch {
                                errorMessage = error.localizedDescription
                                showingError = true
                            }
                        }
                    }
                }
            } footer: {
                if strictLocal {
                    Text("Strict Local is on. Turn it off in Settings to search Google Drive.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Google Drive")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Error", isPresented: $showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }
}

#Preview {
    NavigationStack { DriveView() }
}
