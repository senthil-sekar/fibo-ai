import Foundation

/// The extension writes only user-approved, protected local handoffs. It never fetches URLs.
struct SharedCaptureItem: Codable, Identifiable {
    var id = UUID()
    var createdAt = Date()
    let name: String
    let mimeType: String
    let data: Data
}

enum SharedCaptureQueue {
    static let groupID = "group.com.fibo.personalai"
    static var directory: URL? {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        if bundleID == "com.fibo.personalai.eval" || bundleID.hasPrefix("com.fibo.personalai.eval.") {
            return nil
        }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("CaptureInbox", isDirectory: true)
    }
    static func save(_ item: SharedCaptureItem) throws {
        guard item.data.count <= 25 * 1024 * 1024 else { throw QueueError.tooLarge }
        guard let directory else { throw QueueError.unavailable }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let existing = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey])
        let bytes = existing.reduce(0) {
            $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        guard existing.count < 20, bytes + item.data.count <= 100 * 1024 * 1024 else {
            throw QueueError.full
        }
        let url = directory.appendingPathComponent(item.id.uuidString + ".json")
        try JSONEncoder().encode(item).write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var copy = directory
        try copy.setResourceValues(values)
    }
    static func pending() throws -> [SharedCaptureItem] {
        guard let directory, FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "json" }
        .map { try JSONDecoder().decode(SharedCaptureItem.self, from: Data(contentsOf: $0)) }
        .sorted { $0.createdAt < $1.createdAt }
    }
    static func remove(_ id: UUID) throws {
        guard let directory else { throw QueueError.unavailable }
        try FileManager.default.removeItem(
            at: directory.appendingPathComponent(id.uuidString + ".json"))
    }
    enum QueueError: LocalizedError {
        case unavailable, tooLarge, full
        var errorDescription: String? {
            switch self {
            case .unavailable:
                return
                    "Shared capture requires the Fibo App Group entitlement on both targets. Enable group.com.fibo.personalai for your signing team."
            case .tooLarge: return "Share a file up to 25 MB."
            case .full: return "The shared inbox is full. Open Fibo to review or remove pending captures."
            }
        }
    }
}
