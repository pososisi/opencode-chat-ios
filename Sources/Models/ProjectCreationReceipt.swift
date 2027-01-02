import Foundation
import CoreFoundation

/// Successful creation is separate from opening or restoring an existing
/// folder. A legacy managed server may create the project but cannot prove
/// that its root book exists; never infer book readiness or enable afterward.
struct ProjectCreationReceipt: Equatable {
    enum Book: Equatable { case ready, legacyServer }
    let path: String
    let book: Book

    static func parseManaged(root: String, name: String, response: [String: Any]) -> Self? {
        guard ProjectLayout.path(root) == root, ProjectLayout.slug(name) == name,
              let path = response["path"] as? String, path == root + "/" + name,
              ProjectLayout.isDirectChild(path, root: root) else { return nil }
        if response["created"] == nil, response["projectBook"] == nil {
            return Self(path: path, book: .legacyServer)
        }
        guard let created = response["created"] as? NSNumber,
              CFGetTypeID(created) == CFBooleanGetTypeID(), created.boolValue,
              let book = response["projectBook"] as? [String: Any],
              ProjectBookReceipt.parse(project: path, response: book) == .current(.ready) else { return nil }
        return Self(path: path, book: .ready)
    }

    enum NativeOutcome: String { case ready, exists, existingDefault, partial }
    static func nativeOutcome(_ output: String) -> NativeOutcome? {
        let prefix = "project-created-v1:"
        guard output.hasPrefix(prefix) else { return nil }
        return NativeOutcome(rawValue: String(output.dropFirst(prefix.count)))
    }
}
