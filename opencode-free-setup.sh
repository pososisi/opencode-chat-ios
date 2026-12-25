#!/usr/bin/env bash
# FREE uses the existing OpenCode server on this dedicated Linux account and
# the private OmniRoute instance initialized by Opened Chat. Never stop an
# unrelated router or delete credentials/history.
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
[[ $# -le 1 ]] || { echo "Usage: [start|stop]" >&2; exit 2; }
action="${1:-start}"
[[ "$action" = start || "$action" = stop ]] || { echo "Usage: [start|stop]" >&2; exit 2; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in opencode-install.sh omniroute-lifecycle.py; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
a1997b1e60a1fa4d2d2e438176c366fdfd405f26408d48f4281b290c1e947f4e  opencode-install.sh
f9878dce114fcc6d3a9507d9daf64b7a085d3a0ccafc527022b58fa25afdf48d  omniroute-lifecycle.py
HASHES
)
command -v python3 >/dev/null || { echo "Python 3 is required." >&2; exit 1; }
bash "$tmp/opencode-install.sh" "$action"
python3 "$tmp/omniroute-lifecycle.py" "$action"
