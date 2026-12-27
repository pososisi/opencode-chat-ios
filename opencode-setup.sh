#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway/opencode-install.sh -o "$tmp/opencode-install.sh"
printf '%s  %s\n' '7de92a252e6fcf9d84c04ac413d058f9db79cdfadf327e4a412f3009738291b6' "$tmp/opencode-install.sh" | sha256sum -c -
bash "$tmp/opencode-install.sh" "$@"
