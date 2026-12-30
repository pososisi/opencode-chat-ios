#!/usr/bin/env bash
set -euo pipefail
umask 077
engine="$1"
workspace="$2"
source_file="$(dirname "$0")/integration-isolator.py"
[[ -f "$source_file" && ! -L "$source_file" ]] || exit 1
/usr/bin/python3 -I "$source_file" install "$engine" --workspace-root "$workspace"
base="$HOME/.local/share/openedchat"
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
  for cmd in apt-get dpkg dpkg-deb timeout sha256sum; do
    command -v "$cmd" >/dev/null || exit 1
  done
  [[ -r /etc/os-release && -d "$base" && ! -L "$base" && -O "$base" && "$(realpath -e "$base")" = "$base" ]] || exit 1
  source /etc/os-release
  arch=$(dpkg --print-architecture)
  [[ "$arch" == amd64 || "$arch" == arm64 ]] || exit 1
  suite="${VERSION_CODENAME:-}"
  [[ "$suite" =~ ^[a-z][a-z0-9]*$ ]] || exit 1
  case "$ID" in
    ubuntu)
      keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg
      if [[ "$arch" == amd64 ]]; then
        mirror=https://archive.ubuntu.com/ubuntu
        security=https://security.ubuntu.com/ubuntu
      else
        mirror=https://ports.ubuntu.com/ubuntu-ports
        security="$mirror"
      fi ;;
    debian)
      keyring=/usr/share/keyrings/debian-archive-keyring.gpg
      mirror=https://deb.debian.org/debian
      security=https://deb.debian.org/debian-security ;;
    *) exit 1 ;;
  esac
  [[ -s "$keyring" ]] || exit 1
  lock="$base/.isolation-bootstrap.lock"
  mkdir -- "$lock" || exit 1
  stage=$(mktemp -d "$base/.isolation-download.XXXXXXXX") || { rmdir -- "$lock"; exit 1; }
  trap 'rm -rf -- "$stage"; rmdir -- "$lock"' EXIT
  apt="$stage/apt"
  mkdir -p "$apt"/{parts,sourceparts,lists/partial,cache/archives/partial,packages,extract} "$stage/runtime/usr/bin"
  printf 'deb [arch=%s signed-by=%s] %s %s main\n' "$arch" "$keyring" "$mirror" "$suite" > "$apt/sources.list"
  printf 'deb [arch=%s signed-by=%s] %s %s-updates main\n' "$arch" "$keyring" "$mirror" "$suite" >> "$apt/sources.list"
  printf 'deb [arch=%s signed-by=%s] %s %s-security main\n' "$arch" "$keyring" "$security" "$suite" >> "$apt/sources.list"
  cat > "$apt/config" <<APT_CONFIG
Dir::Etc::Parts "$apt/parts";
Dir::Etc::Main "/dev/null";
Dir::Etc::SourceList "$apt/sources.list";
Dir::Etc::SourceParts "$apt/sourceparts";
Dir::State::Lists "$apt/lists";
Dir::Cache "$apt/cache";
Acquire::AllowInsecureRepositories "false";
Acquire::AllowDowngradeToInsecureRepositories "false";
APT::Get::AllowUnauthenticated "false";
APT::Update::Error-Mode "any";
Acquire::https::Timeout "12";
Acquire::Retries "0";
APT_CONFIG
  export APT_CONFIG="$apt/config"
  timeout 90 apt-get update
  cd "$apt/packages"
  timeout 45 apt-get download "bubblewrap:$arch"
  shopt -s nullglob
  packages=(*.deb)
  [[ ${#packages[@]} == 1 ]]
  [[ "$(dpkg-deb -f "${packages[0]}" Package)" == bubblewrap && "$(dpkg-deb -f "${packages[0]}" Architecture)" == "$arch" ]]
  dpkg-deb -x "${packages[0]}" "$apt/extract"
  binary="$apt/extract/usr/bin/bwrap"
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
  echo "Bubblewrap could not be provisioned. Engine remains available; managed integration launches stay blocked." >&2
fi
