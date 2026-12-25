import Foundation

/// Fixed, owner-confirmed dependency. No agent-supplied package names, URLs,
/// installer commands, sudo, PATH edits or replacement of system Node.
enum IntegrationNodeRuntime {
    static let version = "24.24.0"
    // SHA-256 from the signed release manifest:
    // https://nodejs.org/en/blog/release/v24.24.0
    private static let base = #"$HOME/.opened-chat/node-v24.24.0"#

    static func probe(contextMode: Bool = false) -> String {
        let expression = contextMode
            ? "const [a,b]=process.versions.node.split(\".\").map(Number);process.exit(a>24||(a===24&&b>=15)?0:1)"
            : "process.exit(+process.versions.node.split(\".\")[0]>=22?0:1)"
        return """
        opened_node() {
          local p managed preferred="" marker="\(base)-preferred"
          if [[ -f "$marker" && -O "$marker" && ! -L "$marker" ]]; then
            IFS= read -r preferred < "$marker" || true
            if [[ "$preferred" =~ ^node-v24[.]24[.]0-recovery[.][A-Za-z0-9]{8}$ ]]; then
              preferred="$HOME/.opened-chat/$preferred/bin/node"
            else
              preferred=""
            fi
          fi
          for p in "$(command -v node 2>/dev/null || true)" "$preferred" "\(base)/bin/node" "\(base)"-recovery.*/bin/node; do
            [[ -n "$p" && "$p" = /* && -x "$p" ]] || continue
            if [[ "$p" = "\(base)"-recovery.*/bin/node ]]; then
              managed=${p%/bin/node}
              [[ -O "$managed" && ! -L "$managed" && ! -L "$managed/bin" && ! -L "$p" && -O "$p" ]] || continue
            fi
            if "$p" -e '\(expression)' </dev/null >/dev/null 2>&1; then
              if realpath -e -- "$p"; then return 0; fi
            fi
          done
          return 1
        }
        """
    }

    struct Installed: Equatable, Sendable {
        let path: String
        let version: String

        // Only the app's own dedicated runtime paths are reinstallable.
        // An independently installed Node (including nvm) is treated as system.
        var isManaged: Bool {
            let tail = Array(path.split(separator: "/").suffix(4))
            guard tail.count == 4, tail[0] == ".opened-chat", tail[2] == "bin", tail[3] == "node" else { return false }
            let directory = String(tail[1])
            return directory == "node-v24.24.0" ||
                directory.range(of: #"^node-v24[.]24[.]0-recovery[.][A-Za-z0-9]{8}$"#, options: .regularExpression) != nil
        }
    }

    static func parseInstalled(_ output: String) -> Installed? {
        let lines = output.components(separatedBy: .newlines)
        guard lines.count == 2, lines[0].hasPrefix("OPENED_NODE:"),
              lines[1].hasPrefix("OPENED_NODE_VERSION:") else { return nil }
        let path = String(lines[0].dropFirst("OPENED_NODE:".count))
        let version = String(lines[1].dropFirst("OPENED_NODE_VERSION:".count))
        guard path.hasPrefix("/"), !path.contains("\0"), ["node", "nodejs"].contains((path as NSString).lastPathComponent),
              version.utf8.count <= 40,
              version.range(of: #"^v[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}([-+][A-Za-z0-9.-]+)?$"#, options: .regularExpression) != nil else { return nil }
        return Installed(path: path, version: version)
    }

    static func checkCommand(contextMode: Bool = false) -> String {
        probe(contextMode: contextMode) + #"""

        if p=$(opened_node); then
          v=$("$p" --version </dev/null) || { echo "Node.js version could not be verified." >&2; exit 1; }
          printf 'OPENED_NODE:%s\nOPENED_NODE_VERSION:%s\n' "$p" "$v"
        else
          printf 'OPENED_NODE_MISSING\n'
        fi
        """#
    }

    /// Only called after the owner confirms the exact dependency. The same
    /// fixed script can be prefixed to an already approved native install.
    static func ensureScript(contextMode: Bool = false, forceReinstall: Bool = false, allowInstall: Bool = true) -> String {
        probe(contextMode: contextMode) + #"""

        set -Eeuo pipefail
        stage="preflight"
        force_reinstall=\#(forceReinstall ? "true" : "false")
        allow_install=\#(allowInstall ? "true" : "false")
        trap 'rc=$?; printf "Node.js installation failed at %s (exit %s)\n" "$stage" "$rc" >&2; exit "$rc"' ERR
        if [[ "$force_reinstall" = true ]] || ! opened_node_path=$(opened_node); then
          [[ "$allow_install" = true ]] || { echo "Existing Node.js is no longer compatible. Recheck and choose installation." >&2; exit 1; }
          [[ "$(uname -s)" = Linux && "$(id -u)" != 0 ]] || { echo "Node runtime needs a dedicated non-root Linux user." >&2; exit 1; }
          for c in curl sha256sum tar gzip flock realpath mktemp; do
            command -v "$c" >/dev/null || { echo "Missing installer prerequisite: $c" >&2; exit 1; }
          done
          case "$(uname -m)" in
            x86_64) arch=x64; expected=dde10a3a9dc4b3a942ecd0aef322dd9ed3ad869eebe7988cfba8101efd6ea937 ;;
            aarch64|arm64) arch=arm64; expected=b6f6681e3560e4d61ffbcd6686e25640624276f4b6b28015647bbeee0fb9a5a8 ;;
            *) echo "Unsupported architecture for managed Node runtime." >&2; exit 1 ;;
          esac
          umask 077
          home=$(realpath -e -- "$HOME")
          state="$home/.opened-chat"
          mkdir -p -- "$state"
          [[ "$(realpath -e -- "$state")" = "$state" && -O "$state" && ! -L "$state" ]] || exit 1
          runtime="$state/node-v24.24.0"
          lock="$state/node-runtime.lock"
          [[ ! -L "$lock" ]] || exit 1
          exec 9>"$lock"
          stage="waiting for installer lock"
          flock -w 240 9 || { echo "Another Node.js installation is still running. Retry the check after it finishes." >&2; exit 1; }
          if [[ "$force_reinstall" = true ]] || ! opened_node_path=$(opened_node); then
            stage="checking existing runtime"
            # Keep a damaged or incompatible managed directory (and any
            # references to it) untouched. A verified parallel runtime can be
            # discovered by all dependency checks on future connections.
            recovering=false
            if [[ "$force_reinstall" = true ]]; then
              recovering=true
              echo "Reinstalling a separate verified Node.js; existing files are preserved."
            elif [[ -e "$runtime" || -L "$runtime" ]]; then
              recovering=true
              echo "Existing managed Node.js did not pass the version check; installing a verified separate copy."
            fi
            tmp=$(mktemp -d "$state/node-download.XXXXXXXX")
            trap 'rm -rf -- "$tmp"' EXIT
            file="node-v24.24.0-linux-$arch.tar.gz"
            stage="downloading archive"
            echo "Downloading verified Node.js v24.24.0"
            curl --proto '=https' --tlsv1.2 -fsS --max-time 180 "https://nodejs.org/dist/v24.24.0/$file" -o "$tmp/$file"
            stage="checking SHA-256"
            (cd "$tmp"; printf '%s  %s\n' "$expected" "$file" | sha256sum -c -)
            stage="extracting runtime"
            echo "Extracting verified Node.js archive"
            mkdir "$tmp/runtime"
            tar --no-same-owner --no-same-permissions -xzf "$tmp/$file" -C "$tmp/runtime" --strip-components=1
            stage="checking executable"
            echo "Checking Node.js executable and system libraries"
            [[ -x "$tmp/runtime/bin/node" ]] || { echo "Archive extracted but node is not executable." >&2; exit 1; }
            if ! node_version=$("$tmp/runtime/bin/node" --version 2>&1); then
              printf "Node.js cannot start on this server: %s\n" "$node_version" >&2
              echo "Check Linux architecture, glibc and executable mount permissions." >&2
              exit 1
            fi
            [[ "$node_version" = v24.24.0 ]] || { printf "Unexpected Node.js version: %s\n" "$node_version" >&2; exit 1; }
            if ! "$tmp/runtime/bin/node" -e 'process.exit(+process.versions.node.split(".")[0]>=22?0:1)' </dev/null; then
              echo "Node.js runtime execution check failed." >&2; exit 1
            fi
            stage="publishing runtime"
            echo "Publishing verified Node.js runtime"
            if [[ "$recovering" = true ]]; then
              # Reserve a private, unique destination on the same filesystem.
              # The empty directory is atomically replaced by the tested tree.
              runtime=$(mktemp -d "$state/node-v24.24.0-recovery.XXXXXXXX")
            else
              [[ ! -e "$runtime" && ! -L "$runtime" ]] || { echo "Runtime appeared during install. Existing files left unchanged." >&2; exit 1; }
            fi
            mv -T -- "$tmp/runtime" "$runtime"
            if [[ "$recovering" = true ]]; then
              stage="selecting verified runtime"
              marker="$state/node-v24.24.0-preferred"
              [[ ! -L "$marker" && ( ! -e "$marker" || ( -f "$marker" && -O "$marker" ) ) ]] || { echo "Invalid runtime preference file; existing files preserved." >&2; exit 1; }
              printf '%s\n' "${runtime##*/}" > "$tmp/preferred"
              mv -Tf -- "$tmp/preferred" "$marker"
            fi
            rm -rf -- "$tmp"
            trap - EXIT
            stage="verifying installed runtime"
            opened_node_path=$(opened_node) || { echo "Node.js was published but the final executable probe failed." >&2; exit 1; }
            [[ "$opened_node_path" = "$runtime/bin/node" ]] || { echo "New Node.js was not selected; previous files preserved." >&2; exit 1; }
          fi
          flock -u 9
          exec 9>&-
        fi
        stage="preparing PATH"
        export PATH="$(dirname -- "$opened_node_path"):$PATH"
        printf 'OPENED_NODE:%s\n' "$opened_node_path"
        printf 'Node.js ready: %s\n' "$("$opened_node_path" --version)"
        trap - ERR
        """#
    }
}
