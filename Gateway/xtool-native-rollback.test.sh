#!/usr/bin/env bash
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
sed -n '/^publish_private_sysroot() (/,/^verify_native_tools() {/p' "$base/install.sh" | sed '$d' > "$testdir/publish.sh"
# Execute actual publication/rollback shell body. Simulate only compiler and
# receipt boundaries to exercise failure without downloading the same packages.
source "$testdir/publish.sh"
native_smoke() { [[ ${FAIL_STAGE:-} != smoke ]]; }
make_native_wrapper() { printf 'new-wrapper\n' > "$1"; }
write_native_receipt() {
  printf 'new-checker\n' > "$ios/bin/opened-native-check"
  printf 'new-receipt\n' > "$ios/native-ready"
  [[ ${FAIL_STAGE:-} != receipt ]]
}
fixture() {
  ios="$testdir/ios-$1"; tmp="$testdir/tmp-$1"; mkdir -p "$ios"/{native-sysroot,bin} "$tmp/native-sysroot"
  printf old > "$ios/native-sysroot/prior"; printf new > "$tmp/native-sysroot/candidate"
  printf old-wrapper > "$ios/bin/opened-native-swiftc"; printf old-checker > "$ios/bin/opened-native-check"
  printf old-receipt > "$ios/native-ready"
}
for stage in smoke receipt; do
  fixture "$stage"
  if FAIL_STAGE="$stage" publish_private_sysroot /fake/swiftc x86_64-unknown-linux-gnu; then echo "Unexpected publication success"; exit 1; fi
  [[ -f "$ios/native-sysroot/prior" && ! -e "$ios/native-sysroot/candidate" && ! -e "$ios/native-ready" ]]
  [[ $(cat "$ios/bin/opened-native-swiftc") == old-wrapper && $(cat "$ios/bin/opened-native-check") == old-checker ]]
done
fixture success
publish_private_sysroot /fake/swiftc x86_64-unknown-linux-gnu
[[ -f "$ios/native-sysroot/candidate" && ! -e "$ios/native-sysroot/prior" && -s "$ios/native-ready" ]]
[[ $(cat "$ios/bin/opened-native-swiftc") == new-wrapper && $(cat "$ios/bin/opened-native-check") == new-checker ]]
if compgen -G "$ios/.native-sysroot-previous.*" >/dev/null; then echo "Unexpected backup after success"; exit 1; fi
echo 'Native sysroot final-location compile/receipt failure rollback and successful replacement passed.'
