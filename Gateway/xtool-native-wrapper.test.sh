#!/usr/bin/env bash
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
sed -n '/^make_native_wrapper() {/,/^native_smoke() {/p' "$base/install.sh" | sed '$d' > "$testdir/wrapper.sh"
source "$testdir/wrapper.sh"
export CAPTURE="$testdir/capture"
cat > "$testdir/compiler" <<'COMPILER'
#!/bin/sh
printf '%s\n' "$@" > "$CAPTURE"
COMPILER
chmod 700 "$testdir/compiler"
make_native_wrapper "$testdir/wrapper" "$testdir/compiler" /private/sysroot /private/cache x86_64-unknown-linux-gnu
check_args() {
  "$testdir/wrapper" "$@"
  printf '%s\n' "$@" > "$testdir/expected"
  cmp "$testdir/expected" "$CAPTURE"
}
check_args -target arm64-apple-ios18.0 main.swift
check_args -target=arm64-apple-ios18.0 main.swift
check_args --target aarch64-unknown-linux-gnu main.swift
check_args -sdk /owner/iPhoneOS.sdk main.swift
check_args -Xcc -isysroot -Xcc /owner/iPhoneOS.sdk main.swift
check_args -resource-dir /owner/swift-resource main.swift
check_args @foo.rsp
check_args -print-target-info
"$testdir/wrapper" main.swift
printf '%s\n' -module-cache-path /private/cache -sdk /private/sysroot -use-ld=lld main.swift > "$testdir/expected"
cmp "$testdir/expected" "$CAPTURE"
"$testdir/wrapper" -target x86_64-unknown-linux-gnu -module-cache-path /owner/cache main.swift
printf '%s\n' -sdk /private/sysroot -use-ld=lld -target x86_64-unknown-linux-gnu -module-cache-path /owner/cache main.swift > "$testdir/expected"
cmp "$testdir/expected" "$CAPTURE"
echo 'Native Swift wrapper: host-only sysroot, explicit iOS/SDK/architecture/response-file pass-through, no duplicate cache flags.'
