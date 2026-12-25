import Foundation

/// Server-local account. This is deliberately not an integration API key.
enum TelegramAccount {
    static let version = "0.12.1"
    static let engines = ["opencode", "opencode-free", "codex", "claude", "hermes", "ensemble"]

    static func base(_ engine: String) -> String? {
        guard engines.contains(engine) else { return nil }
        return "$HOME/.local/share/openedchat/accounts/" + engine + "/telegram"
    }

    private static let prelude = #"""
    set -eu
    umask 077
    export LC_ALL=C
    case "$(uname -s):$(uname -m)" in
      Linux:x86_64) arch=amd64; archive_hash=3535613e95b86a8d004a5a09e31fa0f1f0e70f90fa55e088674e2d7cf104ad05; binary_hash=2896bb1146396e680c0268700dc122b1860316958a0bd64aaf8e100b36e379c9 ;;
      Linux:aarch64|Linux:arm64) arch=arm64; archive_hash=935891f2c318adb456f3a399627add9ce5ac2218265961509d466881a4ebd10b; binary_hash=84528147849cc03269608903fffd076d027035707f965f4bb54dcafedc67098c ;;
      *) echo OPENED_TG_UNSUPPORTED; exit 0 ;;
    esac
    for util in sha256sum timeout realpath; do
      command -v "$util" >/dev/null || { echo OPENED_TG_DEPENDENCIES; exit 0; }
    done
    valid_binary() {
      [ -d "$base" ] && [ "$(realpath "$base")" = "$base" ] && [ -O "$base" ] &&
      [ -f "$base/tg" ] && [ ! -L "$base/tg" ] && [ -O "$base/tg" ] &&
      [ -x "$base/tg" ] && printf '%s  %s\n' "$binary_hash" "$base/tg" | sha256sum -c - >/dev/null 2>&1 &&
      timeout 10 "$base/tg" --help >/dev/null 2>&1
    }
    """#

    private static let installBody = #"""
    if valid_binary; then echo OPENED_TG_INSTALLED; exit 0; fi
    if [ -e "$base/tg" ] || [ -L "$base/tg" ]; then echo OPENED_TG_INVALID; exit 0; fi
    for util in curl tar mktemp; do
      command -v "$util" >/dev/null || { echo OPENED_TG_DEPENDENCIES; exit 0; }
    done
    mkdir -p -- "$base"
    [ "$(realpath "$base")" = "$base" ] && [ -O "$base" ] || { echo OPENED_TG_INVALID; exit 0; }
    chmod 700 "$base"
    temp=$(mktemp -d "$base/.install.XXXXXX")
    trap 'rm -rf -- "$temp"' EXIT
    curl -fsSL --max-time 180 --retry 1 "https://github.com/gotd/cli/releases/download/v0.12.1/tg_0.12.1_linux_${arch}.tar.gz" -o "$temp/release.tar.gz" || { echo OPENED_TG_DOWNLOAD; exit 0; }
    printf '%s  %s\n' "$archive_hash" "$temp/release.tar.gz" | sha256sum -c - >/dev/null || { echo OPENED_TG_INVALID; exit 0; }
    tar -xOzf "$temp/release.tar.gz" tg > "$temp/tg"
    printf '%s  %s\n' "$binary_hash" "$temp/tg" | sha256sum -c - >/dev/null || { echo OPENED_TG_INVALID; exit 0; }
    chmod 700 "$temp/tg"
    timeout 10 "$temp/tg" --help >/dev/null 2>&1 || { echo OPENED_TG_INVALID; exit 0; }
    ln -- "$temp/tg" "$base/tg" 2>/dev/null || true
    valid_binary || { echo OPENED_TG_INVALID; exit 0; }
    echo OPENED_TG_INSTALLED
    """#

    private static let checkBody = #"""
    if ! valid_binary; then
      if [ -e "$base/tg" ] || [ -L "$base/tg" ]; then echo OPENED_TG_INVALID; else echo OPENED_TG_MISSING; fi
      exit 0
    fi
    # Never output phone, username, session data, config or raw auth errors.
    if [ ! -f "$base/gotd.cli.yaml" ] || [ -L "$base/gotd.cli.yaml" ]; then echo OPENED_TG_INSTALLED; exit 0; fi
    found=0
    for session in "$base"/gotd.session.default.user.*.json; do
      if [ -f "$session" ] && [ ! -L "$session" ] && [ -s "$session" ]; then found=1; break; fi
    done
    [ "$found" = 1 ] || { echo OPENED_TG_INSTALLED; exit 0; }
    unset TG_ACCOUNT TG_PASSWORD TG_PROXY APP_ID APP_HASH BOT_TOKEN
    if timeout 25 "$base/tg" --config "$base/gotd.cli.yaml" --account default whoami >/dev/null 2>&1 </dev/null; then
      echo OPENED_TG_CONNECTED
    else
      echo OPENED_TG_UNVERIFIED
    fi
    """#

    static func command(_ engine: String, install: Bool) -> String? {
        guard let base = base(engine) else { return nil }
        return "bash -c " + quote("base=\"\(base)\"\n" + prelude + "\n" + (install ? installBody : checkBody))
    }

    /// Only for an interactive SSH/server console owned by the user. No secret,
    /// login code goes to the agent or the application's shell log.
    static func loginCommand(_ engine: String) -> String? {
        guard let base = base(engine) else { return nil }
        let script = "base=\"\(base)\"\n" + prelude + "\n" + #"""
        set -eu
        umask 077
        [ -t 0 ] && [ -t 1 ] || { echo 'Use an interactive server console, not an agent chat.'; exit 1; }
        valid_binary || { echo 'Install and verify Telegram CLI first.'; exit 1; }
        [ ! -L "$base/gotd.cli.yaml" ] || { echo 'Invalid config path.'; exit 1; }
        unset TG_ACCOUNT TG_PASSWORD TG_PROXY APP_ID APP_HASH BOT_TOKEN
        if [ ! -e "$base/gotd.cli.yaml" ]; then
          read -r -p 'Telegram api_id: ' APP_ID
          read -r -s -p 'Telegram api_hash: ' APP_HASH; printf '\n'
          [[ "$APP_ID" =~ ^[0-9]+$ && "$APP_HASH" =~ ^[A-Fa-f0-9]{32}$ ]] || { echo 'Invalid API credentials.'; exit 1; }
          APP_ID="$APP_ID" APP_HASH="$APP_HASH" "$base/tg" --config "$base/gotd.cli.yaml" --account default init
          unset APP_ID APP_HASH
        fi
        saved=$(stty -g)
        trap 'stty "$saved"' EXIT
        trap 'exit 130' INT TERM
        echo 'Enter phone, Telegram code and 2FA password when requested. Input is hidden.'
        stty -echo
        "$base/tg" --config "$base/gotd.cli.yaml" --account default login --phone=
        """#
        return "bash -c " + quote(script)
    }

    static func logoutCommand(_ engine: String) -> String? {
        guard let base = base(engine) else { return nil }
        return "\"\(base)/tg\" --config \"\(base)/gotd.cli.yaml\" --account default logout"
    }

    private static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
