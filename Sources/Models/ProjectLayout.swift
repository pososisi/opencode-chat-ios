import Foundation

/// The workspace is a container, not an agent project. New chats and project
/// creation use direct children; nested agent-generated folders stay files.
enum ProjectLayout {
    static let defaultFolder = "new-project"
    static let defaultTitle = "New project"

    static func path(_ value: String) -> String {
        guard value.hasPrefix("/") else { return "" }
        return (value as NSString).standardizingPath
    }

    static func defaultPath(root: String) -> String {
        let root = path(root)
        guard !root.isEmpty, root != "/" else { return "" }
        return (root as NSString).appendingPathComponent(defaultFolder)
    }

    static func isDirectChild(_ candidate: String, root: String) -> Bool {
        let container = path(root), child = path(candidate)
        guard !container.isEmpty, container != "/", !child.isEmpty, child != container,
              (child as NSString).deletingLastPathComponent == container else { return false }
        return !(child as NSString).lastPathComponent.hasPrefix(".")
    }

    static func slug(_ value: String) -> String? {
        let name = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
        guard !name.isEmpty, name.count <= 80,
              name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "_-.".unicodeScalars.contains($0) }),
              let first = name.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first) || "_-".unicodeScalars.contains(first) else { return nil }
        return name
    }

    static func title(_ candidate: String) -> String {
        let leaf = (candidate as NSString).lastPathComponent
        return leaf == defaultFolder ? defaultTitle : leaf
    }

    static func ordered(_ candidates: [String], root: String) -> [String] {
        let paths = Set(candidates.map(path).filter { isDirectChild($0, root: root) })
        let first = defaultPath(root: root)
        return paths.sorted {
            if $0 == first { return $1 != first }
            if $1 == first { return false }
            return $0 < $1
        }
    }

    static func restoredDirectory(_ original: String?, sourceRoot: String, targetRoot: String) -> String {
        // Fresh backups are rooted at the container and preserve relative
        // project paths. An old root-only session must not reopen the container.
        let source = path(sourceRoot), target = path(targetRoot)
        guard !source.isEmpty, !target.isEmpty,
              let original, path(original).hasPrefix(source + "/") else { return defaultPath(root: targetRoot) }
        let relative = String(path(original).dropFirst(source.count + 1))
        guard let leaf = relative.split(separator: "/").first, !leaf.hasPrefix(".") else { return defaultPath(root: targetRoot) }
        return (target as NSString).appendingPathComponent(String(leaf))
    }
}
