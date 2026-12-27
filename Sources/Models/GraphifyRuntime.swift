import Foundation

/// A local, code-only integration. Never install global hooks or change agent
/// configuration. A fresh venv is published only after its CLI passes a check.
enum GraphifyRuntime {
    static let version = "0.9.134"
    static let executable = "$HOME/.local/share/openedchat/graphify/current/bin/graphify"

    static let probeScript = #"""
    set -eu
    if command -v python3 >/dev/null && python3 -c 'import sys, venv, ensurepip; assert (3,11,5) <= sys.version_info[:3] < (3,15,0)' >/dev/null 2>&1; then
      printf 'OPENED_GRAPHIFY_PYTHON=%s\n' "$(python3 -c 'import sys; print(".".join(map(str,sys.version_info[:3])))')"
    fi
    exe="$HOME/.local/share/openedchat/graphify/current/bin/graphify"
    if [ -x "$exe" ] && "$exe" --help >/dev/null 2>&1; then
      printf 'OPENED_GRAPHIFY_INSTALLED\n'
    fi
    printf 'OPENED_GRAPHIFY_PROBE_OK\n'
    """#

    static let installScript = #"""
    set -eu
    umask 077
    python3 -c 'import sys, venv, ensurepip; assert (3,11,5) <= sys.version_info[:3] < (3,15,0)'
    base="$HOME/.local/share/openedchat/graphify"
    mkdir -p "$base"
    if [ -x "$base/current/bin/graphify" ] && "$base/current/bin/graphify" --help >/dev/null 2>&1; then
      printf 'OPENED_GRAPHIFY_INSTALLED\n'
      exit 0
    fi
    envdir="$(mktemp -d "$base/runtime.XXXXXXXX")"
    link="$envdir.link"
    trap 'rm -f "$link"; if [ "$(readlink "$base/current" || true)" != "$envdir" ]; then rm -rf "$envdir"; fi' EXIT
    python3 -m venv "$envdir"
    PIP_CONFIG_FILE=/dev/null "$envdir/bin/python" -m pip --isolated install --disable-pip-version-check --no-input --no-cache-dir --retries 1 --timeout 20 --index-url https://pypi.org/simple --only-binary=:all: 'graphifyy==0.9.134'
    "$envdir/bin/python" -c 'from importlib.metadata import version; assert version("graphifyy") == "0.9.134"'
    "$envdir/bin/graphify" --help >/dev/null
    ln -s "$envdir" "$link"
    mv -Tf "$link" "$base/current"
    printf 'OPENED_GRAPHIFY_INSTALLED\n'
    """#

    static func command(_ script: String) -> String {
        "bash -c '" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
