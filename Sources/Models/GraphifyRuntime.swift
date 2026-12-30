import Foundation

/// A local, code-only integration. Never install global hooks or change agent
/// configuration. A fresh venv is published only after its CLI passes a check.
enum GraphifyRuntime {
    static let version = "0.9.134"
    static let executable = "$HOME/.local/share/openedchat/integration-isolator.py"

    static func probeScript(engine: String) -> String { "ENGINE=" + engine + "\n" + #"""
    set -eu
    if [ -x /usr/bin/python3 ] && /usr/bin/python3 -I -c 'import sys, venv, ensurepip; assert (3,11,5) <= sys.version_info[:3] < (3,15,0)' >/dev/null 2>&1; then
      printf 'OPENED_GRAPHIFY_PYTHON=%s\n' "$(/usr/bin/python3 -I -c 'import sys; print(".".join(map(str,sys.version_info[:3])))')"
    fi
    state=$(/usr/bin/python3 -I "$HOME/.local/share/openedchat/integration-isolator.py" status "$ENGINE" graphify)
    printf '%s\n' "$state"
    if printf '%s\n' "$state" | grep -Fxq OPENED_INTEGRATION_INSTALLED=1; then
        printf 'OPENED_GRAPHIFY_INSTALLED\n'
    fi
    printf 'OPENED_GRAPHIFY_PROBE_OK\n'
    """# }

    static func installScript(engine: String) -> String { "ENGINE=" + engine + "\n" + #"""
    set -eu
    umask 077
    /usr/bin/python3 -I -c 'import sys, venv, ensurepip; assert (3,11,5) <= sys.version_info[:3] < (3,15,0)'
    base="$HOME/.local/share/openedchat/graphify"
    mkdir -p "$base"
    lock="$base/.opened-activation.lock"
    mkdir -- "$lock" || { echo 'Graphify operation already running'; exit 1; }
    trap 'rmdir -- "$lock"' EXIT
    manager="$HOME/.local/share/openedchat/integration-isolator.py"
    state=$(/usr/bin/python3 -I "$manager" status "$ENGINE" graphify)
    if printf '%s\n' "$state" | grep -Fxq OPENED_INTEGRATION_INSTALLED=1; then
      printf 'OPENED_GRAPHIFY_INSTALLED\n'
      exit 0
    fi
    envdir="$(mktemp -d "$base/runtime.XXXXXXXX")"
    link="$envdir.link"
    trap 'rm -f "$link"; if [ "$(readlink "$base/current" || true)" != "$envdir" ]; then rm -rf "$envdir"; fi; rmdir -- "$lock"' EXIT
    /usr/bin/python3 -I "$manager" stage "$ENGINE" graphify --stage "$envdir" -- /usr/bin/python3 -I -m venv "$envdir"
    /usr/bin/python3 -I "$manager" stage "$ENGINE" graphify --stage "$envdir" -- "$envdir/bin/python" -I -m pip --isolated install --disable-pip-version-check --no-input --no-cache-dir --retries 1 --timeout 20 --index-url https://pypi.org/simple --only-binary=:all: 'graphifyy==0.9.134'
    /usr/bin/python3 -I "$manager" stage "$ENGINE" graphify --stage "$envdir" -- "$envdir/bin/python" -I -c 'from importlib.metadata import version; assert version("graphifyy") == "0.9.134"'
    /usr/bin/python3 -I "$manager" stage "$ENGINE" graphify --stage "$envdir" -- "$envdir/bin/graphify" --help >/dev/null
    ln -s "$envdir" "$link"
    mv -Tf "$link" "$base/current"
    printf 'OPENED_GRAPHIFY_INSTALLED\n'
    """# }

    static func command(_ script: String) -> String {
        "bash -c '" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
