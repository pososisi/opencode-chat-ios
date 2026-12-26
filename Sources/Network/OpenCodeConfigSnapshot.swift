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

    /// The HTTP file route can report not found for an absolute path resolved
    /// relative to the active project. Check only the advertised path metadata
    /// (never print file contents or credentials to the shell output).
    static func existenceCommand(path: String) -> String? {
        guard validPath(path) else { return nil }
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        set -eu
        target=\(quoted)
        parent=$(dirname -- "$target")
        [ "$(realpath -m -- "$parent")" = "$parent" ] || exit 1
        check="$parent"
        while [ ! -e "$check" ]; do
            [ ! -L "$check" ] && [ "$check" != / ] || exit 1
            check=$(dirname -- "$check")
        done
        [ -d "$check" ] && [ -r "$check" ] && [ -x "$check" ] || exit 1
        [ ! -L "$target" ] || exit 1
        if [ -e "$target" ]; then
            [ -f "$target" ] && [ -r "$target" ] || exit 1
            echo OPENED_CONFIG_PRESENT
        else
            echo OPENED_CONFIG_ABSENT
        fi
        """
    }

    /// Last-resort bounded read over the authenticated shell for servers
    /// with a broken Files route. The caller removes the transient shell job
    /// and never exposes its base64 output in diagnostic logs or errors.
    static func fallbackReadCommand(path: String) -> String? {
        guard validPath(path), ["opencode.json", "opencode.jsonc"].contains((path as NSString).lastPathComponent) else { return nil }
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        set -eu
        target=\(quoted)
        [ ! -L "$target" ] && [ -f "$target" ] && [ -r "$target" ] || exit 1
        [ "$(realpath -e -- "$target")" = "$target" ] || exit 1
        size=$(stat -c %s -- "$target")
        [ "$size" -le 1048576 ] || exit 1
        base64 -w 0 -- "$target"
        """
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
