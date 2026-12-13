import CryptoKit
import Foundation

/// Device file protection plus authenticated encryption for the derived vector cache.
/// Backups remain an OS/user setting; exclusion is a request, not a universal guarantee.
enum DataProtection {
    static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static var sourceDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SourceFiles", isDirectory: true)
    }
    static func protect(_ url: URL) throws {
        #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
        var copy = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try copy.setResourceValues(values)
    }
    static func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
            try data.write(to: url, options: .atomic)
        #endif
        try protect(url)
    }
    static func protectExistingFiles() throws {
        for directory in [
            FileManager.SearchPathDirectory.documentDirectory, .applicationSupportDirectory,
        ] {
            guard let root = FileManager.default.urls(for: directory, in: .userDomainMask).first,
                FileManager.default.fileExists(atPath: root.path)
            else { continue }
            try protectContents(of: root)
        }
    }
    static func protectContents(of root: URL) throws {
        let rootValues = try root.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard rootValues.isSymbolicLink != true else { return }
        try protect(root)
        let files = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let url = files?.nextObject() as? URL {
            // iOS apps on Mac receive system-managed links such as SyncServices.
            // Protect only owned contents, never a link or its external destination.
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                files?.skipDescendants()
                continue
            }
            try protect(url)
        }
    }
    static func deviceKey() throws -> SymmetricKey {
        if let saved = try? KeychainService.shared.retrieveAPIKey(for: "vector-encryption"),
            let bytes = Data(base64Encoded: saved), bytes.count == 32
        {
            return SymmetricKey(data: bytes)
        }
        let key = SymmetricKey(size: .bits256)
        let encoded = key.withUnsafeBytes { Data($0).base64EncodedString() }
        try KeychainService.shared.saveAPIKey(encoded, for: "vector-encryption")
        return key
    }
    static func seal(_ data: Data) throws -> Data {
        guard let encrypted = try AES.GCM.seal(data, using: deviceKey()).combined else {
            throw AssistantError.invalidArchive
        }
        return encrypted
    }
    static func open(_ data: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: deviceKey())
    }
}
