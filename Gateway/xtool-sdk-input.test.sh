#!/usr/bin/env bash
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
sed -n "/^cat > .*<<'OPENED_IOS_SCRIPT'$/,/^OPENED_IOS_SCRIPT$/p" "$base/install.sh" | sed '1d;$d' > "$testdir/setup-ios.sh"
bash -n "$testdir/setup-ios.sh"
export HOME="$testdir/home"
export PATH="$HOME/bin:$PATH"
unset OPENED_XCODE
mkdir -p "$HOME/bin" "$HOME/Downloads"
cat > "$HOME/bin/swift" <<'SH'
#!/usr/bin/env bash
echo 'Swift version 6.4.4'
SH
cat > "$HOME/bin/xtool" <<'SH'
#!/usr/bin/env bash
set -eu
case "$1" in
  --version) echo 'xtool 1.26.0' ;;
  sdk) case "$2" in
    status) if [[ -f "$HOME/import" ]]; then echo Installed; else echo 'Not installed'; fi ;;
    install) printf '%s\n' "$@" > "$HOME/import" ;;
    *) exit 98 ;;
  esac ;;
  *) exit 99 ;;
esac
SH
cat > "$HOME/bin/curl" <<'SH'
#!/usr/bin/env bash
echo Unexpected network call >&2
exit 99
SH
chmod 700 "$HOME/bin/"*
run(){ bash "$testdir/setup-ios.sh" install > "$testdir/out"; }
run
grep -q @missing "$testdir/out"
[[ ! -e "$HOME/import" ]]
mkdir -p "$HOME/Downloads/Xcode.app/Contents/Developer"
run
grep -q @missing "$testdir/out"
[[ ! -e "$HOME/import" ]]
echo mock > "$HOME/Downloads/Xcode.app/Contents/Info.plist"
run
grep -Fxq "$HOME/Downloads/Xcode.app" "$HOME/import"
grep -Fxq -- --slim "$HOME/import"
rm -r "$HOME/Downloads/Xcode.app" "$HOME/import"
mkdir -p "$HOME/darwin.xtoolsdk"
echo mock > "$HOME/darwin.xtoolsdk/info.json"
run
grep -q @missing "$testdir/out"
[[ ! -e "$HOME/import" ]]
echo mock > "$HOME/darwin.xtoolsdk/toolset.json"
run
grep -Fxq "$HOME/darwin.xtoolsdk" "$HOME/import"
! grep -Fxq -- --slim "$HOME/import"
rm -r "$HOME/darwin.xtoolsdk" "$HOME/import"
mkdir -p "$testdir/owner with spaces/custom.xtoolsdk"
echo mock > "$testdir/owner with spaces/custom.xtoolsdk/info.json"
echo mock > "$testdir/owner with spaces/custom.xtoolsdk/toolset.json"
OPENED_XCODE="$testdir/owner with spaces/custom.xtoolsdk" run
grep -Fxq "$testdir/owner with spaces/custom.xtoolsdk" "$HOME/import"
rm "$HOME/import"
printf 'not an archive' > "$HOME/Downloads/Xcode_27.3.xip"
run
grep -q @missing "$testdir/out"
[[ ! -e "$HOME/import" ]]
printf 'xar!fixture' > "$HOME/Downloads/Xcode_27.3 2.XIP"
run
grep -Fxq "$HOME/Downloads/Xcode_27.3 2.XIP" "$HOME/import"
grep -Fxq -- --slim "$HOME/import"
echo "xtool SDK input tests passed: missing, invalid archive, versioned XIP and approved app/bundle paths"
