import Foundation

/// A read-only snapshot of a file advertised by OpenCode's config API.
/// The absent state is separate from an empty or unreadable document.
struct OpenCodeConfigSnapshot {
    enum Failure: LocalizedError {
        case missing, invalid

        var errorDescription: String? {
            switch self {
            case .missing: return "OpenCode configuration file does not exist."
            case .invalid: return "OpenCode configuration is not a valid JSON object or path."
            }
        }
    }

    let path: String
    let originalText: String?
    let root: [String: Any]

    init(path: String, text: String?) throws {
        guard Self.validPath(path) else { throw Failure.invalid }
        self.path = path
        originalText = text
        if let text {
            guard let decoded = try? JSONSerialization.jsonObject(with: Data(text.utf8)), let object = decoded as? [String: Any] else {
                throw Failure.invalid
            }
            root = object
        } else {
            root = [:]
        }
    }

    static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path != "/" && !path.contains("\0") && !path.contains("\n") &&
            !path.contains("\r") && !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    }

    static func isMissing(status: Int, tag: String?, reportedPath: String?, message: String?, expectedPath: String) -> Bool {
        guard status == 404, validPath(expectedPath) else { return false }
        if tag == "FileNotFoundError", reportedPath == expectedPath { return true }
        return (tag == nil || tag == "FileNotFoundError") &&
            message == "File not found: " + expectedPath
    }

    /// Creation only for the standard filenames returned by the config API.
    /// The script carries no configuration contents or keys; shell noclobber
    /// makes concurrent creation fail instead of overwriting a user's file.
    static func createMissingCommand(path: String) -> String? {
        guard validPath(path), ["opencode.json", "opencode.jsonc"].contains((path as NSString).lastPathComponent) else { return nil }
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        set -eu
        target=\(quoted)
        parent=$(dirname -- "$target")
        [ "$(realpath -m -- "$parent")" = "$parent" ] || { echo 'Config parent is not a canonical directory' >&2; exit 1; }
        umask 077
        mkdir -p -- "$parent"
        [ -d "$parent" ] && [ -O "$parent" ] && [ ! -L "$parent" ] || { echo 'Config directory is not owned by the server user' >&2; exit 1; }
        [ ! -e "$target" ] && [ ! -L "$target" ] || { echo 'Config already exists; retry from its current contents' >&2; exit 1; }
        (set -C; printf '{}\\n' > "$target")
        """
    }
}
