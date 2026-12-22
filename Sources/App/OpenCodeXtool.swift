import Foundation
import CryptoKit

/// Uses the same bundled, checksum-verifying Linux installer as the Codex gateway.
/// No unrestricted remote URL or OpenCode password is handed to Feather.
enum OpenCodeXtool {
    static let pathPrefix = #"export PATH="$HOME/.opened-chat/personal/ios/bin:$HOME/.opened-chat/personal/ios/swift/usr/bin:$PATH"; "#
    static let enabledFile = #"$HOME/.opened-chat/personal/ios-opencode-enabled"#
    static let agentInstruction = """
    Opened Chat xtool integration is enabled on this OpenCode connection.
    When the user explicitly asks for an iOS build, work in the requested project and run:
    \(pathPrefix)xtool dev build --ipa --configuration release
    Use debug only if requested. Do not sign or request Apple signing credentials.
    If the SDK is missing, report that the user must put Xcode.xip on the server.
    Report the real build result and the path to the unsigned IPA inside the project.
    On success only, include [[xtool-ipa: relative/path/to/app.ipa]] on its own line,
    using the actual file path relative to the project directory; the iPhone provides a download card.
    Do not create external download links or expose the OpenCode password.
    """
    static func artifactPath(in message: String) -> String? {
        for line in message.split(whereSeparator: { $0.isNewline }) {
            let value = line.trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("[[xtool-ipa:"), value.hasSuffix("]]") else { continue }
            let path = String(value.dropFirst(12).dropLast(2)).trimmingCharacters(in: .whitespaces)
            guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"),
                  !path.contains("\\"), !path.contains(":"), path.hasSuffix(".ipa"),
                  !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." || $0.isEmpty })
            else { return nil }
            return path
        }
        return nil
    }

    static func key(_ server: String, _ suffix: String) -> String {
        let digest = SHA256.hash(data: Data(server.utf8)).map { String(format: "%02x", $0) }.joined()
        return "opencode.xtool." + digest + "." + suffix
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    static func setupCommand(enable: Bool) throws -> String {
        guard let url = Bundle.main.url(forResource: "install", withExtension: "sh"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let start = source.range(of: "<<'OPENED_IOS_SCRIPT'\n"),
              let end = source.range(of: "\nOPENED_IOS_SCRIPT", range: start.upperBound..<source.endIndex)
        else { throw GatewayError("Не найден встроенный установщик xtool.") }
        let script = String(source[start.upperBound..<end.lowerBound])
        let prepare = #"umask 077; mkdir -p "$HOME/.opened-chat/personal"; "#
        let mark = enable ? #"touch "$HOME/.opened-chat/personal/ios-opencode-enabled"; "# : ""
        let run = "bash -c " + quote(script) + " setup "
        let verify = """
        ; result=$?; case "$result" in
          0) echo @ready ;;
          3) echo @missing ;;
          *) echo @failed; exit "$result" ;;
        esac
        """
        return "bash -lc " + quote(prepare + mark + run + "install || exit $?; " + run + "check" + verify)
    }

    /// Fixed archive locations; the phone never supplies a path or interpolates user data.
    /// Two matching stamps on separate polls prevent starting an import while a file is growing.
    static var archiveCheckCommand: String {
        "bash -lc " + quote("""
        for file in "$HOME"/{,Downloads/}{Xcode,Xcode_27.1}.xip; do
            if [[ -s "$file" ]]; then
                printf '@archive:%s:' "$file"
                stat -c '%s:%Y' -- "$file"
                exit 0
            fi
        done
        echo @waiting
        """)
    }

    static var disableCommand: String {
        #"rm -f -- "$HOME/.opened-chat/personal/ios-opencode-enabled""#
    }
    static func buildCommand(configuration: String) -> String {
        "bash -lc " + quote(pathPrefix + "xtool dev build --ipa --configuration " + (configuration == "debug" ? "debug" : "release"))
    }
}
