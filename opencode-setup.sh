#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in opencode-install.sh integration-isolator.py integration-isolator-bootstrap.sh host-profile.py; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
59822b7f6cf333579d3edd6d2c7a97f5d7c3c946b27168b4ef90b4d673a2d81c  opencode-install.sh
80c1052063874e08312dd745a100c812873b2fb3652bf55971819659cef45129  integration-isolator.py
e0b5643114291f688d5714140ff724170aea254aee3c5ad6aeb223607d7c04d5  integration-isolator-bootstrap.sh
2c9932f907a080fa15d340f85ffe0fd077ef188078b3cc0bf336733d516bb824  host-profile.py
HASHES
)
bash "$tmp/opencode-install.sh" "$@"
