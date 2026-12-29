import CryptoKit
import Foundation
import ImageIO
import PDFKit
import SwiftData
import UIKit
import UniformTypeIdentifiers
import Vision

/// Extraction stays on-device. Originals are retained separately from the rebuildable index.
enum DocumentCapture {
    static let supportedTypes: [UTType] = [
        .pdf, .plainText, .utf8PlainText, .text, .image, .commaSeparatedText,
        .rtf, UTType(filenameExtension: "docx")!, UTType(filenameExtension: "doc")!,
    ]
    static func extract(data: Data, mimeType: String) async throws -> String {
        guard data.count <= 25 * 1024 * 1024 else { throw AssistantError.tooLarge }
        return try await Task.detached(priority: .userInitiated) {
            if mimeType == "application/vnd.openxmlformats-officedocument.wordprocessingml.document" {
                return try WordDocumentText.docx(data)
            }
            if mimeType == "application/msword" { return try WordDocumentText.doc(data) }
            if mimeType == "application/rtf" || mimeType == "text/rtf" {
                return try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
            }
            if mimeType.contains("pdf") {
                guard let pdf = PDFDocument(data: data) else { throw AssistantError.unsupported }
                guard pdf.pageCount <= 100 else { throw AssistantError.tooLarge }
                var pages: [String] = []
                for i in 0..<pdf.pageCount {
                    try Task.checkCancellation()
                    guard let page = pdf.page(at: i) else { continue }
                    var text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if text.isEmpty {
                        let image = page.thumbnail(of: CGSize(width: 1600, height: 2200), for: .mediaBox)
                        if let cg = image.cgImage { text = try recognize(cg) }
                    }
                    if !text.isEmpty { pages.append("[Page \(i + 1)]\n\(text)") }
                }
                return pages.joined(separator: "\n\n")
            }
            if mimeType.hasPrefix("image/") {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                    let image = CGImageSourceCreateThumbnailAtIndex(
                        source, 0,
                        [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 2400,
                        ] as CFDictionary)
                else { throw AssistantError.unsupported }
                return try analyzeImage(image)
            }
            if mimeType.hasPrefix("text/") {
                guard let text = String(data: data, encoding: .utf8) else {
                    throw AssistantError.unsupported
                }
                return text
            }
            throw AssistantError.unsupported
        }.value
    }
    private static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
            separator: "\n")
    }

    /// Combines on-device OCR with Apple Vision scene/object classification and face detection
    /// so attached photos can be discussed even when they contain little or no readable text.
    /// Each Vision request runs independently so a missing Espresso/ANE context (e.g. Simulator
    /// or low-RAM conditions) never blocks text recognition or image metadata extraction.
    private static func analyzeImage(_ image: CGImage) throws -> String {
        let recognizedText = ((try? recognize(image)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var visualLabels: [String] = []
        do {
            let classifyRequest = VNClassifyImageRequest()
            try VNImageRequestHandler(cgImage: image).perform([classifyRequest])
            visualLabels = (classifyRequest.results ?? [])
                .filter { $0.confidence >= 0.25 }
                .prefix(10)
                .map { obs in
                    let label = obs.identifier.replacingOccurrences(of: "_", with: " ")
                    let pct = Int((obs.confidence * 100).rounded())
                    return "\(label) (\(pct)%)"
                }
        } catch {
            // Optional visual classification unavailable in this runtime; keep OCR + metadata.
        }

        var faceCount = 0
        do {
            let faceRequest = VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(cgImage: image).perform([faceRequest])
            faceCount = faceRequest.results?.count ?? 0
        } catch {
            // Optional face detection unavailable in this runtime; keep OCR + metadata.
        }

        let width = image.width
        let height = image.height
        let orientation = width == height ? "square" : (width > height ? "landscape" : "portrait")

        var sections: [String] = []
        if !recognizedText.isEmpty {
            sections.append(recognizedText)
        }
        var visualLines: [String] = ["[On-device visual analysis]"]
        visualLines.append("Image layout: \(width)x\(height) (\(orientation))")
        if !visualLabels.isEmpty {
            visualLines.append("Detected scenes and objects: \(visualLabels.joined(separator: ", "))")
        }
        if faceCount > 0 {
            visualLines.append("Faces detected: \(faceCount)")
        }
        if recognizedText.isEmpty {
            visualLines.append("Text found in image: none")
        }
        if !visualLabels.isEmpty || faceCount > 0 || recognizedText.isEmpty {
            sections.append(visualLines.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }
    @MainActor
    static func importFile(_ url: URL, in context: ModelContext) async throws -> DriveDocument {
        try await importFileWithStatus(url, in: context).document
    }

    @MainActor
    static func importFileWithStatus(_ url: URL, in context: ModelContext) async throws -> (document: DriveDocument, isDuplicate: Bool) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 25 * 1024 * 1024 else { throw AssistantError.tooLarge }
        let type = UTType(filenameExtension: url.pathExtension)
        let mime =
            type?.preferredMIMEType
            ?? (url.pathExtension == "md" ? "text/markdown" : "application/octet-stream")
        let data = try Data(contentsOf: url)
        return try await storeWithStatus(data: data, name: url.lastPathComponent, mimeType: mime, in: context)
    }
    @MainActor
    static func store(data: Data, name: String, mimeType: String, in context: ModelContext)
        async throws -> DriveDocument
    {
        try await storeWithStatus(data: data, name: name, mimeType: mimeType, in: context).document
    }

    @MainActor
    static func storeWithStatus(data: Data, name: String, mimeType: String, in context: ModelContext)
        async throws -> (document: DriveDocument, isDuplicate: Bool)
    {
        RAGService.shared.configure(modelContext: context)
        let id = "local-" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let all = try context.fetch(FetchDescriptor<DriveDocument>())
        if let existing = all.first(where: { $0.fileId == id }) {
            return (existing, true)
        }
        let text = try await extract(data: data, mimeType: mimeType).trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw mimeType.hasPrefix("image/") ? AssistantError.noImageText : AssistantError.emptyDocument
        }
        let record = DriveDocument(fileId: id, name: name, mimeType: mimeType, size: Int64(data.count))
        record.origin = "Files / capture"
        record.extractedText = text
        let folder = DataProtection.sourceDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = folder.appendingPathComponent(id)
        try DataProtection.write(data, to: original)
        record.localOriginalName = id
        context.insert(record)
        try context.save()
        do {
            record.chunksCount = try await RAGService.shared.index(IndexSource(document: record)!)
            record.markIndexed()
        } catch { record.lastError = "Saved locally. Search indexing needs a retry." }
        try context.save()
        return (record, false)
    }
}
