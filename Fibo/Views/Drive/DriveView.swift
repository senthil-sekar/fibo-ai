import SwiftUI

struct DriveView: View {
    @ObservedObject private var drive = DriveService.shared

    var body: some View {
        Form {
            Section {
                Label("Not included in this version", systemImage: "iphone")
                    .font(.subheadline.weight(.semibold))
                Text("Import PDFs, notes, and documents from the Files app or Share Sheet in Library. Imported files stay on your device and support offline fuzzy and semantic search.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if drive.isAuthenticated {
                Section {
                    Button("Disconnect legacy session", role: .destructive) { drive.disconnect() }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Documents")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { DriveView() }
}
