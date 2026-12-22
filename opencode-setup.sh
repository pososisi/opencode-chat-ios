#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway/opencode-install.sh -o "$tmp/opencode-install.sh"
printf '%s  %s\n' '738c5719ac96fc390b732f7b6a4197de42f9cbb6d49f9dc55967f9ab49d30ec0' "$tmp/opencode-install.sh" | sha256sum -c -
bash "$tmp/opencode-install.sh" "$@"
