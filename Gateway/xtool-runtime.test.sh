#!/usr/bin/env bash
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
# Same embedded script used by the phone and signed gateway.
sed -n "/^cat > .*<<'OPENED_IOS_SCRIPT'$/,/^OPENED_IOS_SCRIPT$/p" "$base/install.sh" | sed '1d;$d' > "$testdir/setup-ios.sh"
bash -n "$testdir/setup-ios.sh"
export HOME="$testdir/home"
ios="$HOME/.opened-chat/personal/ios"
mkdir -p "$HOME/bin" "$ios/bin" "$ios/swift/usr/bin"
export PATH="$HOME/bin:$PATH"
export fixture="$testdir" ios
cat > "$HOME/bin/swift-fixture" <<'MOCK'
#!/usr/bin/env bash
if [[ ${1:-} == package ]]; then
  [[ -x "${SWIFT_EXEC:-}" ]] || exit 2
  echo '{"name":"OpenedNativeSmoke"}'
  exit 0
fi
[[ ${1:-} == --version ]] || exit 2
if [[ ${UNKNOWN_LIBRARY:-0} == 1 ]]; then
  echo "swift: error while loading shared libraries: libunrelated.so.6: cannot open shared object file" >&2
  exit 127
fi
for lib in libncurses.so.6 libtinfo.so.6 libncursesw.so.6; do
  if [[ ${LD_LIBRARY_PATH:-} != "$ios/runtime-libs"* || ! -f "$ios/runtime-libs/$lib" ]]; then
    echo "swift: error while loading shared libraries: libncurses.so.6: cannot open shared object file" >&2
    exit 127
  fi
done
if [[ ${SECOND_LIBRARY:-0} == 1 && ! -f "$ios/runtime-libs/libsqlite3.so.0" ]]; then
  echo "swift: error while loading shared libraries: libsqlite3.so.0: cannot open shared object file" >&2
  exit 127
fi
echo "Swift version 6.4.4"
MOCK
cp "$HOME/bin/swift-fixture" "$ios/swift/usr/bin/swift"
chmod 700 "$ios/swift/usr/bin/swift"
cat > "$HOME/bin/swiftc" <<'MOCK'
#!/usr/bin/env bash
set -eu
if [[ ${1:-} == --version ]]; then echo "Swift version 6.4.4"; exit 0; fi
while (($#)); do
  if [[ "$1" == -o ]]; then
    printf '#!/bin/sh\necho 42\n' > "$2"; chmod 700 "$2"; exit 0
  fi
  shift
done
exit 2
MOCK
cat > "$HOME/bin/xtool" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  --version) echo 1.26.0 ;;
  'sdk status') echo Installed ;;
  *) exit 1 ;;
esac
MOCK
cat > "$HOME/bin/curl" <<'MOCK'
#!/usr/bin/env bash
echo "Unexpected giant toolchain download" >&2
exit 88
MOCK
cat > "$HOME/bin/apt-get" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$APT_CONFIG" == "$ios/setup."*/dependency-apt/config ]]
grep -Fq 'Acquire::AllowInsecureRepositories "false";' "$APT_CONFIG"
grep -Fq 'APT::Get::AllowUnauthenticated "false";' "$APT_CONFIG"
grep -Fq 'APT::Update::Error-Mode "any";' "$APT_CONFIG"
grep -Fq "Dir::State::status \"$(dirname "$APT_CONFIG")/status\";" "$APT_CONFIG"
grep -Fq "Dir::State::extended_states \"$(dirname "$APT_CONFIG")/extended_states\";" "$APT_CONFIG"
[[ -f "$(dirname "$APT_CONFIG")/status" && ! -s "$(dirname "$APT_CONFIG")/status" ]]
[[ -f "$(dirname "$APT_CONFIG")/extended_states" && ! -s "$(dirname "$APT_CONFIG")/extended_states" ]]
grep -Fq 'signed-by=/usr/share/keyrings/' "$(dirname "$APT_CONFIG")/sources.list"
! grep -qi 'trusted=yes\|allow-insecure=yes' "$(dirname "$APT_CONFIG")/sources.list"
case "$1" in
  update) echo update >> "$fixture/apt-log"; [[ ${BLOCK_APT:-0} != 1 ]] ;;
  download)
    echo download >> "$fixture/apt-log"
    shift
    [[ $# == 3 || $# == 1 ]]
    for requested in "$@"; do
      pkg=${requested%:*}; arch=${requested#*:}
      case "$pkg" in libncurses6) soname=libncurses.so.6 ;; libncursesw6) soname=libncursesw.so.6 ;; libtinfo6) soname=libtinfo.so.6 ;; libsqlite3-0) soname=libsqlite3.so.0 ;; *) exit 91 ;; esac
      mkdir -p "$pkg/DEBIAN" "$pkg/usr/lib"
      chmod 755 "$pkg/DEBIAN"
      printf 'Package: %s\nVersion: 1.0\nArchitecture: %s\nMaintainer: Fixture <none@example.invalid>\nDescription: test fixture\n' "$pkg" "$arch" > "$pkg/DEBIAN/control"
      # Any maintainer script execution would fail the test.
      printf '#!/bin/sh\nexit 99\n' > "$pkg/DEBIAN/postinst"
      chmod 755 "$pkg/DEBIAN/postinst"
      actual=$(/sbin/ldconfig -p | awk -v name="$soname" '$1==name {print $NF;exit}')
      [[ -f "$actual" ]]
      cp -L "$actual" "$pkg/usr/lib/$soname.1"
      ln -s "$soname.1" "$pkg/usr/lib/$soname"
      dpkg-deb -b "$pkg" "$pkg.deb" >/dev/null
    done ;;
  *) exit 92 ;;
esac
MOCK
chmod +x "$HOME/bin/"*
# Check must be read-only and report idle when Swift can't run.
set +e
bash "$testdir/setup-ios.sh" check > "$testdir/check" 2>&1
rc=$?
set -e
[[ "$rc" == 2 && ! -e "$testdir/apt-log" ]]
# Non-root setup repairs exact missing loader dependency, without re-download.
bash "$testdir/setup-ios.sh" install > "$testdir/out" 2>&1 || { cat "$testdir/out"; exit 1; }
grep -Fq @dependencies "$testdir/out"
grep -Fq @sdk "$testdir/out"
bash "$testdir/setup-ios.sh" check >/dev/null
[[ $(wc -l < "$testdir/apt-log") == 2 ]]
for lib in libncurses.so.6 libtinfo.so.6 libncursesw.so.6; do [[ -f "$ios/runtime-libs/$lib" ]]; done
bash "$testdir/setup-ios.sh" install >/dev/null
[[ $(wc -l < "$testdir/apt-log") == 2 ]]
# Failure doesn't write any library or download the huge Swift archive.
rm -rf "$ios/runtime-libs"
if BLOCK_APT=1 bash "$testdir/setup-ios.sh" install > "$testdir/blocked" 2>&1; then exit 1; fi
grep -Fq 'Missing Swift runtime' "$testdir/blocked"
[[ ! -e "$ios/runtime-libs" ]]
if UNKNOWN_LIBRARY=1 bash "$testdir/setup-ios.sh" install > "$testdir/unknown" 2>&1; then exit 1; fi
grep -Fq 'libunrelated.so.6' "$testdir/unknown"
[[ $(wc -l < "$testdir/apt-log") == 3 ]]
# Pending verified toolchain is repaired and promoted to the final location.
platform=$(. /etc/os-release; if [[ "$ID" == debian ]]; then echo "debian$VERSION_ID"; else echo "ubuntu$VERSION_ID"; fi)
cpu=$(uname -m); [[ "$cpu" != arm64 ]] || cpu=aarch64
mv "$ios/swift" "$ios/swift-pending-$platform-$cpu-6.4.4"
bash "$testdir/setup-ios.sh" install > "$testdir/pending" 2>&1
[[ -x "$ios/swift/usr/bin/swift" && ! -e "$ios/swift-pending-$platform-$cpu-6.4.4" ]]
bash "$testdir/setup-ios.sh" check >/dev/null
[[ $(wc -l < "$testdir/apt-log") == 5 ]]
# The loader can reveal another dependency after ncurses is restored.
# Reuse the signed package index and install only the exact next SONAME.
rm -rf "$ios/runtime-libs"
SECOND_LIBRARY=1 bash "$testdir/setup-ios.sh" install > "$testdir/multiple" 2>&1
[[ -f "$ios/runtime-libs/libsqlite3.so.0" ]]
grep -Fq 'Swift: missing libsqlite3.so.0' "$testdir/multiple"
[[ $(wc -l < "$testdir/apt-log") == 8 ]]
SECOND_LIBRARY=1 bash "$testdir/setup-ios.sh" check >/dev/null
echo 'xtool runtime: missing ncurses and sequential dependency recovery, readonly check, retry and failed dependencies passed'
