//
//  DriveView.swift
//  Fibo
//
//  Google Drive browser and document sync view
//

import SwiftUI
import SwiftData

struct DriveView: View {
    @Environment(\.modelContext) private var modelContext
    @StateObject private var driveService = DriveService.shared
    @Query private var importedDocuments: [DriveDocument]
    
    @State private var selectedFiles: Set<String> = []
    @State private var showingError = false
    @State private var errorMessage = ""
    @State private var navigationPath: [DriveFolder] = []

    private var isProcessing: Bool { driveService.isImporting }
    private var processingProgress: (current: Int, total: Int) { driveService.importProgress }

    private var statusByFileId: [String: DriveDocument.ImportStatus] {
        Dictionary(importedDocuments.map { ($0.fileId, $0.importStatus) },
                   uniquingKeysWith: { first, _ in first })
    }
    
    var body: some View {
        NavigationStack(path: $navigationPath) {
            Group {
                if !driveService.isAuthenticated {
                    notConnectedView
                } else if driveService.isLoading && driveService.files.isEmpty {
                    loadingView
                } else {
                    fileListView
                }
            }
            .navigationTitle("Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if driveService.isAuthenticated {
                            Button {
                                Task { await refreshFiles() }
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                            
                            Button {
                                Task { await syncSelectedFiles() }
                            } label: {
                                Label("Sync Selected (\(selectedFiles.count))", systemImage: "arrow.down.doc")
                            }
                            .disabled(selectedFiles.isEmpty || isProcessing)
                            
                            Button {
                                Task { await syncAllSupported() }
                            } label: {
                                Label("Sync All Documents", systemImage: "arrow.down.doc.fill")
                            }
                            .disabled(isProcessing)
                            
                            Divider()
                            
                            Button(role: .destructive) {
                                driveService.disconnect()
                            } label: {
                                Label("Disconnect", systemImage: "xmark.circle")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .navigationDestination(for: DriveFolder.self) { folder in
                DriveSubfolderView(folder: folder, driveService: driveService)
            }
            .alert("Error", isPresented: $showingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
        }
        .task {
            if driveService.isAuthenticated && driveService.files.isEmpty {
                await refreshFiles()
            }
        }
    }
    
    // MARK: - Views
    
    private var notConnectedView: some View {
        VStack(spacing: 24) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 80))
                .foregroundStyle(.indigo.gradient)
            
            VStack(spacing: 8) {
                Text("Connect Google Drive")
                    .font(.title2)
                    .fontWeight(.bold)
                
                Text("Access your documents, PDFs, and files to enhance your AI assistant's knowledge.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            
            Button {
                Task {
                    do {
                        try await driveService.authenticate()
                        await refreshFiles()
                    } catch {
                        errorMessage = error.localizedDescription
                        showingError = true
                    }
                }
            } label: {
                HStack {
                    Image(systemName: "link")
                    Text("Connect to Google Drive")
                }
                .font(.headline)
                .foregroundStyle(.white)
                .padding()
                .frame(maxWidth: .infinity)
                .background(.indigo)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal, 40)
            
            // Supported file types
            VStack(alignment: .leading, spacing: 12) {
                Text("Supported Files")
                    .font(.headline)
                
                HStack(spacing: 20) {
                    fileTypeLabel(icon: "doc.fill", name: "PDF")
                    fileTypeLabel(icon: "doc.text.fill", name: "Google Docs")
                    fileTypeLabel(icon: "tablecells.fill", name: "Sheets")
                    fileTypeLabel(icon: "doc.plaintext.fill", name: "Text")
                }

                Text("Text is extracted on your device. Scanned PDFs and Word files aren't supported yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 20)
        }
        .padding()
    }
    
    private func fileTypeLabel(icon: String, name: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.indigo)
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 60)
    }
    
    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Loading files...")
                .foregroundStyle(.secondary)
        }
    }
    
    private var fileListView: some View {
        List(selection: $selectedFiles) {
            // Status section
            if !driveService.syncStatus.isEmpty || isProcessing {
                Section {
                    HStack {
                        if isProcessing {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else if driveService.lastImportHadFailures {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        
                        VStack(alignment: .leading) {
                            Text(driveService.syncStatus)
                                .font(.subheadline)
                            
                            if processingProgress.total > 0 {
                                Text("\(processingProgress.current)/\(processingProgress.total) files")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            
            // Folders section
            let folders = driveService.files.filter { $0.isFolder }
            if !folders.isEmpty {
                Section("Folders") {
                    ForEach(folders) { folder in
                        NavigationLink(value: DriveFolder(id: folder.id, name: folder.name, parentId: "root")) {
                            FileRow(file: folder, isSelected: false)
                        }
                    }
                }
            }
            
            // Files section
            let files = driveService.files.filter { !$0.isFolder }
            if !files.isEmpty {
                Section("Files") {
                    ForEach(files) { file in
                        FileRow(file: file, isSelected: selectedFiles.contains(file.id),
                                status: statusByFileId[file.id])
                            .onTapGesture {
                                toggleSelection(file.id)
                            }
                    }
                }
            }
            
            if driveService.files.isEmpty {
                ContentUnavailableView(
                    "No Files",
                    systemImage: "doc",
                    description: Text("This folder is empty")
                )
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await refreshFiles()
        }
    }
    
    // MARK: - Functions
    
    private func toggleSelection(_ id: String) {
        if selectedFiles.contains(id) {
            selectedFiles.remove(id)
        } else {
            selectedFiles.insert(id)
        }
    }
    
    private func refreshFiles() async {
        do {
            _ = try await driveService.listFiles(folderId: "root")
        } catch DriveError.notAuthenticated {
            // Token is invalid, disconnect and require re-auth
            driveService.disconnect()
        } catch DriveError.authenticationFailed(let message) {
            // Auth failed, might need to reconnect
            if message.contains("401") || message.contains("invalid") || message.contains("expired") {
                driveService.disconnect()
            } else {
                errorMessage = message
                showingError = true
            }
        } catch {
            errorMessage = error.localizedDescription
            showingError = true
        }
    }
    
    private func syncSelectedFiles() async {
        let files = driveService.files.filter { selectedFiles.contains($0.id) }
        guard await driveService.importDocuments(files, into: modelContext) != nil else { return }
        selectedFiles.removeAll()
    }
    
    private func syncAllSupported() async {
        await driveService.importDocuments(driveService.files, into: modelContext)
    }
}

// MARK: - File Row

struct FileRow: View {
    let file: DriveFileItem
    let isSelected: Bool
    var status: DriveDocument.ImportStatus? = nil
    
    var body: some View {
        HStack(spacing: 12) {
            // Selection indicator
            if !file.isFolder {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? .indigo : .secondary)
            }
            
            // File icon
            Image(systemName: file.iconName)
                .font(.title2)
                .foregroundStyle(file.isFolder ? .yellow : .indigo)
                .frame(width: 32)
            
            // File info
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.body)
                    .lineLimit(1)
                
                HStack(spacing: 8) {
                    if !file.isFolder {
                        Text(file.formattedSize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    
                    Text(file.modifiedTime, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let status {
                    statusLabel(status)
                }
            }
            
            Spacer()
            
            // Status indicator
            if !file.isSupported && !file.isFolder {
                Text("Unsupported")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(.systemGray5))
                    .clipShape(Capsule())
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func statusLabel(_ status: DriveDocument.ImportStatus) -> some View {
        switch status {
        case .pending:
            Label("Saved · waiting to index", systemImage: "clock")
                .font(.caption2).foregroundStyle(.secondary)
        case .indexed(let chunks):
            Label("Indexed · \(chunks) passage\(chunks == 1 ? "" : "s")", systemImage: "checkmark.circle.fill")
                .font(.caption2).foregroundStyle(.green)
        case .noText:
            Label("No readable text", systemImage: "doc.questionmark")
                .font(.caption2).foregroundStyle(.orange)
        case .failed(let message):
            Label("Import failed: \(message)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption2).foregroundStyle(.red).lineLimit(2)
        }
    }
}

// MARK: - Subfolder View

struct DriveSubfolderView: View {
    let folder: DriveFolder
    @ObservedObject var driveService: DriveService
    @Environment(\.modelContext) private var modelContext
    @Query private var importedDocuments: [DriveDocument]
    
    @State private var files: [DriveFileItem] = []
    @State private var isLoading = true
    @State private var selectedFiles: Set<String> = []
    
    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading...")
            } else {
                List {
                    // Folders
                    let folders = files.filter { $0.isFolder }
                    if !folders.isEmpty {
                        Section("Folders") {
                            ForEach(folders) { subfolder in
                                NavigationLink(value: DriveFolder(id: subfolder.id, name: subfolder.name, parentId: folder.id)) {
                                    FileRow(file: subfolder, isSelected: false)
                                }
                            }
                        }
                    }
                    
                    // Files
                    let documents = files.filter { !$0.isFolder }
                    if !documents.isEmpty {
                        Section("Files") {
                            ForEach(documents) { file in
                                FileRow(file: file, isSelected: selectedFiles.contains(file.id),
                                        status: importedDocuments.first(where: { $0.fileId == file.id })?.importStatus)
                                    .onTapGesture {
                                        if selectedFiles.contains(file.id) {
                                            selectedFiles.remove(file.id)
                                        } else {
                                            selectedFiles.insert(file.id)
                                        }
                                    }
                            }
                        }
                    }
                    
                    if files.isEmpty {
                        ContentUnavailableView(
                            "Empty Folder",
                            systemImage: "folder",
                            description: Text("This folder has no files")
                        )
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(folder.name)
        .task {
            do {
                files = try await driveService.listFiles(folderId: folder.id)
                isLoading = false
            } catch {
                isLoading = false
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        await syncSelected()
                    }
                } label: {
                    Label("Sync (\(selectedFiles.count))", systemImage: "arrow.down.doc")
                }
                .disabled(selectedFiles.isEmpty || driveService.isImporting)
            }
        }
    }
    
    private func syncSelected() async {
        let chosen = files.filter { selectedFiles.contains($0.id) }
        guard await driveService.importDocuments(chosen, into: modelContext) != nil else { return }
        selectedFiles.removeAll()
    }
}

#Preview {
    DriveView()
        .modelContainer(for: DriveDocument.self, inMemory: true)
}
