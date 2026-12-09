import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let status = UILabel()
    private let saveButton = UIButton(type: .system)
    private var item: SharedCaptureItem?
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.numberOfLines = 0
        status.textAlignment = .center
        status.text = "Preparing your local capture…"
        saveButton.setTitle("Save to Fibo inbox", for: .normal)
        saveButton.isEnabled = false
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        let cancel = UIButton(type: .system)
        cancel.setTitle("Cancel", for: .normal)
        cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [status, saveButton, cancel])
        stack.axis = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        prepare()
    }
    private func prepare() {
        guard
            let attachment = (extensionContext?.inputItems as? [NSExtensionItem])?.flatMap({
                $0.attachments ?? []
            }).first
        else {
            status.text = "Share a PDF, image, text, or link."
            return
        }
        if attachment.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            attachment.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
                [weak self] value, error in
                guard let text = value as? String else {
                    self?.showError(error)
                    return
                }
                self?.ready(
                    SharedCaptureItem(name: "Shared note", mimeType: "text/plain", data: Data(text.utf8)))
            }
        } else if attachment.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            && !attachment.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        {
            attachment.loadItem(forTypeIdentifier: UTType.url.identifier) { [weak self] value, error in
                guard let url = value as? URL, ["http", "https"].contains(url.scheme?.lowercased() ?? "")
                else {
                    self?.showError(error)
                    return
                }
                self?.ready(
                    SharedCaptureItem(
                        name: "Shared link", mimeType: "text/plain", data: Data(url.absoluteString.utf8)))
            }
        } else {
            let type = [UTType.pdf, .image, .fileURL].first {
                attachment.hasItemConformingToTypeIdentifier($0.identifier)
            }
            guard let type else {
                status.text = "This format is not supported. Share a PDF, image, text, or link."
                return
            }
            attachment.loadFileRepresentation(forTypeIdentifier: type.identifier) {
                [weak self] url, error in
                guard let url else {
                    self?.showError(error)
                    return
                }
                do {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 25 * 1024 * 1024 else { throw SharedCaptureQueue.QueueError.tooLarge }
                    let resolved = UTType(filenameExtension: url.pathExtension) ?? type
                    guard
                        resolved.conforms(to: .pdf) || resolved.conforms(to: .image)
                            || resolved.conforms(to: .text)
                    else { throw ShareError.unsupported }
                    let data = try Data(contentsOf: url)
                    self?.ready(
                        SharedCaptureItem(
                            name: attachment.suggestedName ?? url.lastPathComponent,
                            mimeType: resolved.preferredMIMEType ?? "application/pdf", data: data))
                } catch { self?.showError(error) }
            }
        }
    }
    private func ready(_ item: SharedCaptureItem) {
        DispatchQueue.main.async {
            self.item = item
            self.status.text =
                "Save \(item.name) locally? Open Fibo to review and import it. Shared links are saved as text; their pages are not fetched."
            self.saveButton.isEnabled = true
        }
    }
    private func showError(_ error: Error?) {
        DispatchQueue.main.async {
            self.status.text = error?.localizedDescription ?? "Could not read this shared content."
        }
    }
    @objc private func save() {
        guard let item else { return }
        do {
            try SharedCaptureQueue.save(item)
            close()
        } catch { status.text = error.localizedDescription }
    }
    @objc private func close() { extensionContext?.completeRequest(returningItems: nil) }
    enum ShareError: LocalizedError {
        case unsupported
        var errorDescription: String? {
            "This format is not supported. Share a PDF, image, text, or link."
        }
    }
}
