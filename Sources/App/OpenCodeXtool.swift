import Foundation
import CryptoKit

/// Uses the same bundled, checksum-verifying Linux installer as the Codex gateway.
/// No unrestricted remote URL or OpenCode password is handed to Feather.
enum OpenCodeXtool {
    static let pathPrefix = #"export LD_LIBRARY_PATH="$HOME/.opened-chat/personal/ios/runtime-libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; export PATH="$HOME/.opened-chat/personal/ios/bin:$HOME/.opened-chat/personal/ios/swift/usr/bin:$HOME/.local/share/swiftly/bin:$HOME/.swiftly/bin:$HOME/.local/bin:$HOME/bin:$PATH"; "#
    static let agentInstruction = """
    Opened Chat provides owner-confirmed xtool installation and iOS builds directly in this chat.
    Check the current live xtool catalog first. If disabled, do not propose setup or build, reinstall it, or bypass the disabled integration. Only the owner can re-enable it.
    When the owner requests installation, reply with [[xtool-setup]] on its own line.
    When the owner requests an iOS build, finish the project edits, explain what will be built,
    then reply with [[xtool-build: release]] on its own line (debug only if requested).
    The owner will get a confirmation card scoped to this chat's project. Do not run the
    installer, xtool build, or other equivalent build commands yourself, even if installed.
    The card can install the tools first if needed. SwiftPM-compatible projects and the iOS SDK
    are required. Do not sign or ask for Apple signing credentials. Never invent a build result,
    artifact path, or external download link. Do not emit these markers for unrelated requests.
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

    static func setupCommand() throws -> String {
        guard let url = Bundle.main.url(forResource: "install", withExtension: "sh"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let start = source.range(of: "<<'OPENED_IOS_SCRIPT'\n"),
              let end = source.range(of: "\nOPENED_IOS_SCRIPT", range: start.upperBound..<source.endIndex)
        else { throw GatewayError("Не найден встроенный установщик xtool.") }
        let script = String(source[start.upperBound..<end.lowerBound])
        let prepare = #"umask 077; mkdir -p "$HOME/.opened-chat/personal"; "#
        let run = "bash -c " + quote(script) + " setup "
        let verify = """
        ; result=$?; case "$result" in
          0) echo @ready ;;
          3) echo @missing ;;
          *) echo @failed; exit "$result" ;;
        esac
        """
        return "bash -lc " + quote(prepare + run + "install || exit $?; " + run + "check" + verify)
    }

    /// An observation only: never invokes the installer or downloads dependencies.
    static func checkCommand() -> String {
        let command = pathPrefix + """
        if ! swift --version 2>/dev/null | grep -E '^Swift version (6[.]([4-9]|[1-9][0-9]+)|[7-9][.])' >/dev/null ||
           ! xtool --version >/dev/null 2>&1; then
            echo @notReady
            exit 0
        fi
        sdk=$(xtool sdk status 2>&1) || { printf '%s\\n' "$sdk"; echo @failed; exit 1; }
        printf '%s\\n' "$sdk"
        if [[ -z "$sdk" || "$sdk" == *"Not installed"* ]]; then echo @missing; else echo @ready; fi
        """
        return "bash -lc " + quote(command)
    }

    static func buildCommand(configuration: String, isFree: Bool = false) -> String {
        let engine = isFree ? "opencode-free" : "opencode"
        let guardCommand = """
        marker="$HOME/.local/share/openedchat/integration-state/\(engine)/xtool.disabled"
        if [ -e "$marker" ] || [ -L "$marker" ]; then echo @integrationDisabled; exit 4; fi
        """
        let command = guardCommand + "\n" + pathPrefix + """
        if ! swift --version >/dev/null 2>&1 || ! xtool --version >/dev/null 2>&1; then
            echo @needsSetup
            exit 2
        fi
        sdk=$(xtool sdk status 2>&1) || { printf '%s\n' "$sdk"; echo @needsSetup; exit 2; }
        if [[ -z "$sdk" || "$sdk" == *"Not installed"* ]]; then
            echo "$sdk"
            echo @needsSetup
            exit 3
        fi
        xtool dev build --ipa --configuration \(configuration == "debug" ? "debug" : "release") && echo @buildSuccess
        """
        return "bash -lc " + quote(command)
    }
}
