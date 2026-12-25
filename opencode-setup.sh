#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway/opencode-install.sh -o "$tmp/opencode-install.sh"
printf '%s  %s\n' 'a1997b1e60a1fa4d2d2e438176c366fdfd405f26408d48f4281b290c1e947f4e' "$tmp/opencode-install.sh" | sha256sum -c -
bash "$tmp/opencode-install.sh" "$@"
