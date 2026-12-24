import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct EncryptedBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BackupView: View {
    @Environment(\.modelContext) private var context
    @State private var exportKey = BackupCrypto.makeKey()
    @State private var importKey = ""
    @State private var document: EncryptedBackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var status: String?
    @State private var acknowledged = false
    var body: some View {
        Form {
            Section("Export encrypted backup") {
                Text("Save this recovery key separately. Fibo cannot recover your backup without it.").font(
                    .callout)
                Text(exportKey).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                ShareLink(item: exportKey) { Label("Save recovery key", systemImage: "key") }
                Toggle("I saved my recovery key", isOn: $acknowledged)
                Button("Create encrypted backup") {
                    do {
                        document = EncryptedBackupDocument(
                            data: try BackupService.export(from: context, key: exportKey))
                        exporting = true
                    } catch { status = error.localizedDescription }
                }.disabled(!acknowledged)
                Text(
                    "Includes saved sources, memories, tasks, outputs, and chat history. Excludes API keys, OAuth tokens, downloaded AI models, and network preferences. Your chosen destination may be cloud storage."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section("Restore backup") {
                SecureField("Recovery key", text: $importKey).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text(
                    "Adds missing records without overwriting current records. Restored accounts need reconnection. Rebuild the AI index after restoring. Forgotten-source exclusions remain enforced."
                ).font(.caption)
                Button("Choose encrypted backup") { importing = true }.disabled(importKey.isEmpty)
            }
            if let status { Section { Text(status).textSelection(.enabled) } }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Backup and restore")
        .fileExporter(
            isPresented: $exporting, document: document, contentType: .data,
            defaultFilename: "Fibo-\(Date().formatted(.iso8601.year().month().day())).fibobackup"
        ) { result in
            switch result {
            case .success: status = "Encrypted backup saved. Keep its recovery key separately."
            case .failure(let error): status = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 150 * 1024 * 1024
                else { throw AssistantError.tooLarge }
                let data = try Data(contentsOf: url)
                let count = try BackupService.restore(data, key: importKey, container: context.container)
                importKey = ""
                status =
                    "Restored \(count) missing records. Use Settings → Rebuild index from saved items to restore search."
            } catch { status = error.localizedDescription }
        }
    }
}
