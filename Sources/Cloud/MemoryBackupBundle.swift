import Foundation

struct MemoryBackupBundle {
    let id: String
    let createdAt: Date
    let files: [String: String]
    let sessionCount: Int
    let projectCount: Int

    var fileCount: Int {
        files.count
    }

    var includes: [String] {
        var result = ["chats"]
        if files.keys.contains(where: { $0.hasPrefix("github") }) {
            result.append("github")
        }
        if files.keys.contains(where: { $0.hasPrefix("codemagic") }) {
            result.append("codemagic")
        }
        if files["settings.json"] != nil {
            result.append("settings")
        }
        return result
    }
}
