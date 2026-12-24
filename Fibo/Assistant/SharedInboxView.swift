import SwiftData
import SwiftUI

struct SharedInboxView: View {
    @Environment(\.modelContext) private var context
    @State private var items: [SharedCaptureItem] = []
    @State private var error: String?
    @State private var importing = false
    var body: some View {
        List {
            if items.isEmpty {
                Text("Use Share → Fibo in another app to save content for review here.").foregroundStyle(
                    .secondary)
            }
            ForEach(items) { item in
                Section(item.name) {
                    Text(
                        item.mimeType + " · "
                            + ByteCountFormatter.string(fromByteCount: Int64(item.data.count), countStyle: .file)
                    ).font(.caption)
                    if item.mimeType.hasPrefix("text/") {
                        Text(String(decoding: item.data.prefix(1000), as: UTF8.self)).lineLimit(8)
                    }
                    Button("Import locally") {
                        importing = true
                        Task {
                            defer { importing = false }
                            do {
                                _ = try await DocumentCapture.store(
                                    data: item.data, name: item.name, mimeType: item.mimeType, in: context)
                                try SharedCaptureQueue.remove(item.id)
                                reload()
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(importing)
                    Button("Discard", role: .destructive) {
                        do {
                            try SharedCaptureQueue.remove(item.id)
                            reload()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(importing)
                }
            }
            if importing { ProgressView("Importing on this device…") }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Shared inbox")
        .onAppear(perform: reload)
        .refreshable { reload() }
    }
    private func reload() {
        do {
            items = try SharedCaptureQueue.pending()
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
