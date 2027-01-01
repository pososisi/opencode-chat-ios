#!/usr/bin/env bash
# Opt-in actual compiler + signed repository test; never installs system packages.
set -euo pipefail
[[ -n ${OPENED_TEST_SWIFT:-} && -x "$OPENED_TEST_SWIFT" ]] || { echo 'SKIP: set OPENED_TEST_SWIFT to an actual Swift 6.4+ driver'; exit 0; }
swift=$(realpath "$OPENED_TEST_SWIFT")
# swift is commonly a symlink to swift-driver; invoke the named driver paths.
toolchain=$(dirname "$swift")
[[ -x "$toolchain/swift" && -x "$toolchain/swiftc" ]]
base=$(cd "$(dirname "$0")" && pwd)
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
sed -n "/^cat > .*<<'OPENED_IOS_SCRIPT'$/,/^OPENED_IOS_SCRIPT$/p" "$base/install.sh" | sed '1d;$d' > "$testdir/setup-ios.sh"
export HOME="$testdir/home"
export PATH="$HOME/bin:/usr/bin:/bin"
export OPENED_REAL_SWIFT="$toolchain/swift" OPENED_REAL_SWIFTC="$toolchain/swiftc"
export OPENED_CAPTURE="$testdir/capture"
ios="$HOME/.opened-chat/personal/ios"
mkdir -p "$HOME/bin"
cat > "$HOME/bin/swift" <<'MOCK'
#!/usr/bin/env bash
exec "$OPENED_REAL_SWIFT" "$@"
MOCK
cat > "$HOME/bin/swiftc" <<'MOCK'
#!/usr/bin/env bash
if [[ ${CAPTURE_ONLY:-0} == 1 ]]; then printf '%s\n' "$@" > "$OPENED_CAPTURE"; exit 0; fi
if [[ ${1:-} == -print-target-info || ${1:-} == --version ]]; then exec "$OPENED_REAL_SWIFTC" "$@"; fi
# Force the same native-link fallback path as a minimal Linux server, while
# executing the actual signed-private-sysroot compilation, not a fake result.
for arg in "$@"; do [[ "$arg" == -sdk ]] && exec "$OPENED_REAL_SWIFTC" "$@"; done
echo "Fixture: native libc development sysroot missing" >&2
exit 88
MOCK
cat > "$HOME/bin/xtool" <<'MOCK'
#!/usr/bin/env bash
case "$*" in --version) echo 1.26.0 ;; 'sdk status') echo 'Not installed' ;; *) exit 99 ;; esac
MOCK
cat > "$HOME/bin/curl" <<'MOCK'
#!/usr/bin/env bash
echo "Unexpected Swift/xtool toolchain download" >&2
exit 99
MOCK
chmod 700 "$HOME/bin/"*
bash "$testdir/setup-ios.sh" tools > "$testdir/log" 2>&1 || { cat "$testdir/log"; exit 1; }
cat "$testdir/log"
grep -Fxq @nativeDependencies "$testdir/log"
grep -Fxq @toolsReady "$testdir/log"
grep -Fq "Native Swift compiler and SwiftPM manifest verified." "$testdir/log"
[[ -s "$ios/native-sysroot/.opened-packages" && -s "$ios/native-ready" ]]
[[ $(wc -l < "$ios/native-sysroot/.opened-packages") == 10 ]]
"$ios/bin/opened-native-check"
set +e
bash "$testdir/setup-ios.sh" check > "$testdir/status"
code=$?
set -e
[[ "$code" == 3 ]]
grep -Fxq @toolsReady "$testdir/status"
printf 'print(42)\n' > "$testdir/real.swift"
"$ios/bin/opened-native-swiftc" "$testdir/real.swift" -o "$testdir/real"
[[ $("$testdir/real") == 42 ]]
# Apple's explicit cross SDK/target and opaque response-file args must not
# get any Linux flags, even with the private native environment active.
CAPTURE_ONLY=1 "$ios/bin/opened-native-swiftc" -target arm64-apple-ios18.0 -sdk /owner/iPhoneOS.sdk "$testdir/real.swift"
printf '%s\n' -target arm64-apple-ios18.0 -sdk /owner/iPhoneOS.sdk "$testdir/real.swift" > "$testdir/expected"
cmp "$testdir/expected" "$OPENED_CAPTURE"
CAPTURE_ONLY=1 "$ios/bin/opened-native-swiftc" -target=arm64-apple-ios18.0 "$testdir/real.swift"
printf '%s\n' -target=arm64-apple-ios18.0 "$testdir/real.swift" > "$testdir/expected"
cmp "$testdir/expected" "$OPENED_CAPTURE"
CAPTURE_ONLY=1 "$ios/bin/opened-native-swiftc" -sdk /owner/iPhoneOS.sdk "$testdir/real.swift"
printf '%s\n' -sdk /owner/iPhoneOS.sdk "$testdir/real.swift" > "$testdir/expected"
cmp "$testdir/expected" "$OPENED_CAPTURE"
CAPTURE_ONLY=1 "$ios/bin/opened-native-swiftc" @arguments.rsp
printf '%s\n' @arguments.rsp > "$testdir/expected"
cmp "$testdir/expected" "$OPENED_CAPTURE"
printf '\n# changed compiler\n' >> "$HOME/bin/swiftc"
if "$ios/bin/opened-native-check"; then echo "Stale compiler receipt accepted"; exit 1; fi
echo 'Real Swift native private signed sysroot, SwiftPM manifest, print(42), cross-target pass-through and stale receipt rejection passed.'
