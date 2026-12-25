#!/usr/bin/env bash
# Engine-specific front door to the shared, integrity-checked Opened Chat installer.
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
export OPENED_ENGINE=hermes
export OPENED_HERMES_ONE_COMMAND=1
export OPENED_IOS="${OPENED_IOS:-0}"
if (( $# > 1 )); then echo "Usage: [start|stop|restart|status]" >&2; exit 2; fi
if (( $# == 1 )); then
  case "$1" in start) export OPENED_ACTION=start ;; stop|restart|status) export OPENED_ACTION="$1" ;; *) echo "Unknown action." >&2; exit 2 ;; esac
fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/setup.sh -o "$tmp/setup.sh"
SETUP_SHA256=7fec22bb4d9b83cbbcaedb80a44a21bf7b8648693b016ba97a8536f09cd2d14d
printf '%s  %s\n' "$SETUP_SHA256" "$tmp/setup.sh" | sha256sum -c -
bash "$tmp/setup.sh"
