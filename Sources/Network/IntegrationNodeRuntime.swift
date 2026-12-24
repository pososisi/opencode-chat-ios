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
            ? "const [a,b]=process.versions.node.split('.').map(Number);process.exit(a>24||(a===24&&b>=15)?0:1)"
            : "process.exit(+process.versions.node.split('.')[0]>=22?0:1)"
        return """
        opened_node() {
          local p
          for p in "\(base)/bin/node" "$(command -v node 2>/dev/null || true)"; do
            [[ -n "$p" && "$p" = /* && -x "$p" ]] || continue
            if "$p" -e '\(expression)' </dev/null >/dev/null 2>&1; then
              realpath -e -- "$p"; return
            fi
          done
          return 1
        }
        """
    }

    static func checkCommand(contextMode: Bool = false) -> String {
        probe(contextMode: contextMode) + "\nif p=$(opened_node); then printf 'OPENED_NODE:%s\\n' \"$p\"; else printf 'OPENED_NODE_MISSING\\n'; fi"
    }

    /// Only called after the owner confirms the exact dependency. The same
    /// fixed script can be prefixed to an already approved native install.
    static func ensureScript(contextMode: Bool = false) -> String {
        probe(contextMode: contextMode) + #"""

        set -eu
        if ! opened_node_path=$(opened_node); then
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
          flock -w 240 9 || exit 1
          if ! opened_node_path=$(opened_node); then
            [[ ! -e "$runtime" && ! -L "$runtime" ]] || { echo "Existing managed runtime is invalid; no overwrite." >&2; exit 1; }
            tmp=$(mktemp -d "$state/node-download.XXXXXXXX")
            trap 'rm -rf -- "$tmp"' EXIT
            file="node-v24.24.0-linux-$arch.tar.gz"
            echo "Downloading verified Node.js v24.24.0"
            curl --proto '=https' --tlsv1.2 -fsS --max-time 180 "https://nodejs.org/dist/v24.24.0/$file" -o "$tmp/$file"
            (cd "$tmp"; printf '%s  %s\n' "$expected" "$file" | sha256sum -c -)
            mkdir "$tmp/runtime"
            tar --no-same-owner --no-same-permissions -xzf "$tmp/$file" -C "$tmp/runtime" --strip-components=1
            [[ "$("$tmp/runtime/bin/node" --version)" = v24.24.0 ]]
            [[ ! -e "$runtime" && ! -L "$runtime" ]]
            mv -T -- "$tmp/runtime" "$runtime"
            rm -rf -- "$tmp"
            trap - EXIT
            opened_node_path=$(opened_node)
          fi
          flock -u 9
          exec 9>&-
        fi
        export PATH="$(dirname -- "$opened_node_path"):$PATH"
        printf 'OPENED_NODE:%s\n' "$opened_node_path"
        """#
    }
}
