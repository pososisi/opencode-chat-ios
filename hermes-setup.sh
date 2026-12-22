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
  case "$1" in start) unset OPENED_ACTION ;; stop|restart|status) export OPENED_ACTION="$1" ;; *) echo "Unknown action." >&2; exit 2 ;; esac
fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/setup.sh -o "$tmp/setup.sh"
SETUP_SHA256=a87bac2df2bf4cf631f86cea3a7890adfa2fd88dde21ebf84c7164b539bd3c9e
printf '%s  %s\n' "$SETUP_SHA256" "$tmp/setup.sh" | sha256sum -c -
bash "$tmp/setup.sh"
