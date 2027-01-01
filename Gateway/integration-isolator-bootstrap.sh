#!/usr/bin/env bash
set -euo pipefail
umask 077
engine="$1"
workspace="$2"
source_file="$(dirname "$0")/integration-isolator.py"
[[ -f "$source_file" && ! -L "$source_file" ]] || exit 1
/usr/bin/python3 -I "$source_file" install "$engine" --workspace-root "$workspace"
profile_source="$(dirname "$0")/host-profile.py"
[[ -f "$profile_source" && ! -L "$profile_source" ]] || exit 1
base="$HOME/.local/share/openedchat"
profile="$base/host-profile.py"
if [[ "${3:-}" != --profile-ready ]]; then
  /usr/bin/python3 -I "$profile_source" refresh >/dev/null
else
  /usr/bin/python3 -I "$profile" show >/dev/null
fi
for candidate in /usr/bin/bwrap /bin/bwrap /usr/local/bin/bwrap; do
  if [[ -f "$candidate" && -x "$candidate" && ! -w "$candidate" && ! -u "$candidate" && ! -g "$candidate" ]] && mode=$(stat -c %a "$candidate") && (( (8#$mode & 0022) == 0 )) && "$candidate" --version >/dev/null 2>&1; then
    exit 0
  fi
done
if [[ -x "$base/isolation-runtime/usr/bin/bwrap" ]]; then exit 0; fi
if [[ -e "$base/isolation-runtime" || -L "$base/isolation-runtime" ]]; then
  echo "Managed isolation runtime exists but is unavailable; integration execution remains blocked." >&2
  exit 0
fi
bootstrap() (
  set -euo pipefail
  [[ -d "$base" && ! -L "$base" && -O "$base" && "$(realpath -e "$base")" = "$base" ]] || exit 1
  lock="$base/.isolation-bootstrap.lock"
  mkdir -- "$lock" || exit 1
  stage=$(mktemp -d "$base/.isolation-download.XXXXXXXX") || { rmdir -- "$lock"; exit 1; }
  trap 'rm -rf -- "$stage"; rmdir -- "$lock"' EXIT
  mkdir -m 700 "$stage/extract"
  mkdir -p "$stage/runtime/usr/bin"
  /usr/bin/python3 -I "$profile" extract-deb bubblewrap "$stage/extract"
  binary="$stage/extract/usr/bin/bwrap"
  [[ -f "$binary" && ! -L "$binary" ]]
  install -m 700 "$binary" "$stage/runtime/usr/bin/bwrap"
  "$stage/runtime/usr/bin/bwrap" --version >/dev/null
  sha256sum "$stage/runtime/usr/bin/bwrap" | cut -d' ' -f1 > "$stage/runtime/.opened-bwrap-sha256"
  [[ ! -e "$base/isolation-runtime" && ! -L "$base/isolation-runtime" ]]
  mv -T --no-clobber "$stage/runtime" "$base/isolation-runtime"
  [[ -f "$base/isolation-runtime/.opened-bwrap-sha256" ]]
)
set +e
bootstrap
result=$?
set -e
if (( result != 0 )); then
  /usr/bin/python3 -I "$profile" hint bubblewrap >&2 || true
  echo "Bubblewrap could not be provisioned. Engine remains available; managed integration launches stay blocked." >&2
fi
