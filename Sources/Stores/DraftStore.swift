import Foundation

/// Text is small enough for `UserDefaults`, but attachments can be 20 MB, so
/// they are kept as files. A draft survives leaving the chat and the app.
enum DraftStore {
    struct Draft {
        var text: String
        var attachments: [PromptAttachment]

        static let empty = Draft(text: "", attachments: [])
    }

    private struct ManifestItem: Codable {
        let id: String
        let name: String
        let mime: String
        let file: String
    }

    private static let textPrefix = "openedchat.draft."
    private static let folderName = "Drafts"
    private static let manifestName = "manifest.json"

    static func load(sessionID: String) -> Draft {
        Draft(
            text: text(sessionID: sessionID),
            attachments: attachments(sessionID: sessionID)
        )
    }

    static func text(sessionID: String) -> String {
        UserDefaults.standard.string(forKey: textPrefix + sessionID) ?? ""
    }

    static func saveText(_ text: String, sessionID: String) {
        let key = textPrefix + sessionID
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(text, forKey: key)
        }
    }

    static func attachments(sessionID: String) -> [PromptAttachment] {
        let directory = directory(for: sessionID)
        guard let items = manifest(in: directory) else { return [] }
        return items.compactMap { item in
            let url = directory.appendingPathComponent(item.file, isDirectory: false)
            guard !TelegramSessionAttachment.sensitiveName(item.name),
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  !TelegramSessionAttachment.looksLikeSession(name: item.name, data: data) else { return nil }
            return PromptAttachment(
                id: UUID(uuidString: item.id) ?? UUID(),
                name: item.name,
                mimeType: item.mime,
                data: data
            )
        }
    }

    static func saveAttachments(_ attachments: [PromptAttachment], sessionID: String) {
        let directory = directory(for: sessionID)
        let manager = FileManager.default

        guard !attachments.isEmpty else {
            try? manager.removeItem(at: directory)
            return
        }

        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)

        var items: [ManifestItem] = []
        var kept = Set<String>()

        for attachment in attachments where !TelegramSessionAttachment.looksLikeSession(name: attachment.name, data: attachment.data) {
            let file = attachment.id.uuidString + ".bin"
            let url = directory.appendingPathComponent(file, isDirectory: false)
            kept.insert(file)

            let existingSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            if existingSize != attachment.data.count {
                try? attachment.data.write(to: url, options: .atomic)
            }

            items.append(
                ManifestItem(
                    id: attachment.id.uuidString,
                    name: attachment.name,
                    mime: attachment.mimeType,
                    file: file
                )
            )
        }

        if let previous = manifest(in: directory) {
            for item in previous where !kept.contains(item.file) {
                try? manager.removeItem(at: directory.appendingPathComponent(item.file, isDirectory: false))
            }
        }

        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: directory.appendingPathComponent(manifestName, isDirectory: false), options: .atomic)
        }
    }

    static func clear(sessionID: String) {
        UserDefaults.standard.removeObject(forKey: textPrefix + sessionID)
        try? FileManager.default.removeItem(at: directory(for: sessionID))
    }

    private static func manifest(in directory: URL) -> [ManifestItem]? {
        let url = directory.appendingPathComponent(manifestName, isDirectory: false)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([ManifestItem].self, from: data)
    }

    private static func directory(for sessionID: String) -> URL {
        let safe = sessionID
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
        return root.appendingPathComponent(safe, isDirectory: true)
    }

    private static var root: URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(folderName, isDirectory: true)
    }
}
