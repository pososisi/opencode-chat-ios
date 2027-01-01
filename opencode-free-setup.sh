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
for file in opencode-install.sh omniroute-lifecycle.py integration-isolator.py integration-isolator-bootstrap.sh host-profile.py; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
3816e8ab53bbd6af27674ace16e2ba5a1e16524a34b6c2fdc13ee7458861b8ad  opencode-install.sh
bab6afde8ddba89d26b3fad4edff3ddb55f5bad0b52c3d0b791c9a5b7a1441a3  omniroute-lifecycle.py
c3652eceb52fdd8a51615da03030db6a0305dfa11dd77ddf2eb4bbf18b7c5383  integration-isolator.py
e0b5643114291f688d5714140ff724170aea254aee3c5ad6aeb223607d7c04d5  integration-isolator-bootstrap.sh
d2b0b3a7147087dd522aec0a5315986380487e62797ca241f29f3a5098c58937  host-profile.py
HASHES
)
command -v python3 >/dev/null || { echo "Python 3 is required." >&2; exit 1; }
bash "$tmp/opencode-install.sh" "$action"
python3 "$tmp/omniroute-lifecycle.py" "$action"
