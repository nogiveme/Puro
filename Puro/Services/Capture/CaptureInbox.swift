import Foundation

/// App Intents run in the app target. No App Group, SwiftData or iCloud access is needed.
actor CaptureInbox {
    static let shared = CaptureInbox()
    static let enabledKey = "capture.allowShortcutDrafts"

    private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "CaptureDrafts")) {
        self.directory = directory
    }

    func drafts() throws -> [CaptureDraft] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        var result: [CaptureDraft] = []
        for file in files where file.pathExtension == "json" {
            let data = try Data(contentsOf: file)
            guard let draft = try? JSONDecoder().decode(CaptureDraft.self, from: data) else {
                // One unreadable file should not block the remaining drafts.
                let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if let modified, modified <= cutoff { try FileManager.default.removeItem(at: file) }
                continue
            }
            if draft.createdAt <= cutoff {
                try FileManager.default.removeItem(at: file)
            } else {
                result.append(draft)
            }
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    func save(_ draft: CaptureDraft) throws {
        try Task.checkCancellation()
        let active = try drafts()
        guard !active.contains(where: { $0.id == draft.id || $0.fingerprint == draft.fingerprint }) else {
            throw CaptureError.duplicate
        }
        guard active.count < 100 else { throw CaptureError.inboxFull }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let target = directory.appending(path: draft.id.uuidString + ".json")
        try JSONEncoder().encode(draft).write(to: target, options: [.atomic, .completeFileProtection])
    }

    func saveFromShortcut(_ draft: CaptureDraft) throws {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { throw CaptureError.disabled }
        try save(draft)
    }

    func remove(_ id: UUID) throws {
        let url = directory.appending(path: id.uuidString + ".json")
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    func removeAll() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }
}
