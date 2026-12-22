#!/usr/bin/env bash
set -euo pipefail
umask 077
die() { echo "$*" >&2; exit 1; }
[[ $(id -u) != 0 ]] || die "Запустите от отдельного пользователя без прав root."
[[ $(uname -s) == Linux ]] || die "Нужен Linux."
for cmd in openssl flock; do
  command -v "$cmd" >/dev/null || die "Установите openssl и util-linux."
done
engine="${OPENED_ENGINE:-codex}"
case "$engine" in
  codex) dir="$HOME/.opened-chat/personal"; default_port=8787 ;;
  claude) dir="$HOME/.opened-chat/personal-claude"; default_port=8788 ;;
  hermes) dir="$HOME/.opened-chat/personal-hermes"; default_port=8789 ;;
  *) die "Выберите OPENED_ENGINE=codex, claude или hermes." ;;
esac
export OPENED_ENGINE="$engine"
mkdir -p "$dir" "$HOME/work"
chmod 700 "$dir"
exec 9>"$dir/start.lock"
# A stale PID is never enough to send a signal. Match UID, launch identity,
# start time and actual command line to this specific supervisor.
running_pid() {
  local pid started actual args
  read -r pid started < "$dir/supervisor.pid" || return 1
  [[ "$pid" =~ ^[1-9][0-9]*$ && "$started" =~ ^[0-9]+$ ]] || return 1
  [[ -r "/proc/$pid/stat" && "$(stat -c %u "/proc/$pid" 2>/dev/null)" == "$(id -u)" ]] || return 1
  actual=$(sed 's/^.*) //' "/proc/$pid/stat" | awk '{print $20}')
  [[ "$actual" == "$started" ]] || return 1
  args=$(tr '\0' '\n' < "/proc/$pid/cmdline")
  grep -Fxq "$dir/supervisor.sh" <<< "$args" || return 1
  printf '%s' "$pid"
}
action="${OPENED_ACTION:-}"
if ! flock -n 9; then
  echo "Сервер $engine уже запущен."
  if [[ -z "$action" && -r /dev/tty ]] && (true </dev/tty) 2>/dev/null; then
    read -r -p "[1] Оставить запущенным  [2] Остановить  [3] Перезапустить: " choice </dev/tty
    case "$choice" in 2) action=stop ;; 3) action=restart ;; *) action=status ;; esac
  fi
  case "${action:-status}" in
    stop|restart)
      pid=$(running_pid) || die "Нет проверенного процесса управления. Остановите старый сервер из его исходного терминала."
      kill -TERM "$pid"
      flock -w 20 9 || die "Сервер ещё завершает работу."
      echo "Сервер остановлен."
      [[ "$action" == restart ]] || exit 0
      ;;
    status) [[ ! -s "$dir/pair-link" ]] || cat "$dir/pair-link"; exit 0 ;;
    *) die "Неизвестное действие" ;;
  esac
else
  case "$action" in stop|status) echo "Сервер $engine остановлен."; exit 0 ;; esac
fi
export PATH="$dir/runtime/bin:$PATH"
if ! command -v npm >/dev/null || ! node -e 'process.exit(+process.versions.node.split(".")[0]<22 ? 1 : 0)' 2>/dev/null; then
  for cmd in curl tar gzip sha256sum; do
    command -v "$cmd" >/dev/null || die "Для установки Node.js нужен $cmd"
  done
  case "$(uname -m)" in
    x86_64) arch=x64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) die "Установите Node.js 22+ и npm для своей архитектуры." ;;
  esac
  echo "Устанавливаю Node.js 22 в домашний каталог…"
  tmp=$(mktemp -d "$dir/node.XXXXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
  (
    cd "$tmp"
    dist=https://nodejs.org/dist/latest-v22.x
    curl -fsS "$dist/SHASUMS256.txt" -o sums
    grep -E "^[0-9a-f]{64}  node-v22[.][0-9]+[.][0-9]+-linux-$arch[.]tar[.]gz$" sums > check
    [[ $(wc -l < check) == 1 ]]
    file=$(awk '{print $2}' check)
    curl -fsS "$dist/$file" -o "$file"
    sha256sum -c check
    mkdir runtime
    tar -xzf "$file" -C runtime --strip-components=1
    runtime/bin/node --version
  )
  mv -T "$tmp/runtime" "$dir/runtime"
  rm -rf -- "$tmp"
  trap - EXIT
fi
export WORKSPACE="${WORKSPACE:-$HOME/work}" DEVICE_FILE="$dir/device.json" OPENED_MODE=personal
export GATEWAY_PORT="${GATEWAY_PORT:-$default_port}"
[[ "$GATEWAY_PORT" =~ ^[1-9][0-9]{0,4}$ && "$GATEWAY_PORT" -le 65535 ]] || die "Неверный порт"
[[ -d "$WORKSPACE" ]] || die "Папка WORKSPACE не существует"
host="${OPENED_HOST:-}"
if [[ -z "$host" ]]; then
  last=$(cat "$dir/last-host" 2>/dev/null || true)
  if [[ -n "$last" ]]; then
    if (true </dev/tty) 2>/dev/null; then
      read -r -p "Использовать прежний адрес $last? [Y/n]: " reuse </dev/tty
      case "$reuse" in n|N|н|Н) ;; *) host="$last" ;; esac
    else
      host="$last"
    fi
  fi
  if [[ -z "$host" ]]; then
    read -r -p "IP или домен сервера (либо готовый HTTPS-адрес прокси): " host </dev/tty
  fi
fi
unset OPENED_TLS
if [[ "$host" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]+)?/?$ ]]; then
  export OPENED_URL="${host%/}"
  if [[ "$OPENED_URL" == https://*.sbx.sandboxes-cloud.docker.com ]]; then
    echo "Docker Sandboxes: проверьте публикацию порта $GATEWAY_PORT. Сохраните ссылку в тайне."
  else
    echo "Направьте HTTPS на 127.0.0.1:$GATEWAY_PORT"
  fi
else
  [[ "$host" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || die "Введите IPv4 или домен без порта"
  san="DNS:$host"
  if [[ "$host" =~ ^[0-9.]+$ ]]; then san="IP:$host"; fi
  export OPENED_TLS="$dir" OPENED_URL="https://$host:$GATEWAY_PORT"
  if [[ ! -s "$dir/key.pem" || ! -s "$dir/cert.pem" || "$(cat "$dir/host" 2>/dev/null || true)" != "$host" ]] ||
     ! openssl x509 -in "$dir/cert.pem" -checkend 86400 -noout >/dev/null; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 180 -sha256 \
      -subj "/CN=$host" -addext "subjectAltName=$san" -addext "extendedKeyUsage=serverAuth" \
      -keyout "$dir/key.pem" -out "$dir/cert.pem"
    echo "$host" > "$dir/host"
  fi
  echo "Разрешите TCP $GATEWAY_PORT только для своих устройств."
fi
printf '%s\n' "$host" > "$dir/last-host"
# Embedded by the iOS copy button or loaded next to this script.
source_file="$(dirname "$0")/server.mjs"
if [[ "$source_file" != "$dir/server.mjs" ]]; then cp "$source_file" "$dir/server.mjs"; fi
for module in claude-engine.mjs hermes-engine.mjs agent-instructions.mjs; do
  module_file="$(dirname "$0")/$module"
  if [[ -s "$module_file" && "$module_file" != "$dir/$module" ]]; then cp "$module_file" "$dir/$module"; fi
done
cd "$dir"
if [[ "$engine" == codex && ! -x node_modules/.bin/codex ]]; then
  npm install --no-audit --no-fund --prefix "$dir" @openai/codex
fi
export PATH="$dir/node_modules/.bin:$HOME/.local/bin:$HOME/bin:$PATH"
if [[ "$engine" == claude ]] && ! command -v claude >/dev/null; then
  die "Установите Claude Code и войдите в свой аккаунт: https://code.claude.com/docs/en/setup"
fi
if [[ "$engine" == hermes ]]; then
  if [[ -z ${OPENED_HERMES_API_KEY:-} && -n ${API_SERVER_KEY:-} ]]; then
    OPENED_HERMES_API_KEY="$API_SERVER_KEY"
  fi
  if [[ -z ${OPENED_HERMES_API_KEY:-} && -s "$dir/hermes-api-key" ]]; then
    OPENED_HERMES_API_KEY="$(cat "$dir/hermes-api-key")"
  fi
  if [[ -z ${OPENED_HERMES_API_KEY:-} ]]; then
    if (true </dev/tty) 2>/dev/null; then
      read -r -s -p "API key of the local Hermes gateway (API_SERVER_KEY): " OPENED_HERMES_API_KEY </dev/tty
      echo
    else
      die "Configure OPENED_HERMES_API_KEY for the local Hermes gateway first."
    fi
  fi
  [[ -n "$OPENED_HERMES_API_KEY" && ${#OPENED_HERMES_API_KEY} -le 4096 ]] || die "Invalid Hermes API key."
  printf '%s' "$OPENED_HERMES_API_KEY" > "$dir/hermes-api-key"
  chmod 600 "$dir/hermes-api-key"
  if [[ -z ${OPENED_HERMES_ALLOW_NATIVE_TOOLS:-} && -s "$dir/hermes-native" ]]; then
    OPENED_HERMES_ALLOW_NATIVE_TOOLS="$(cat "$dir/hermes-native")"
  fi
  if [[ -z ${OPENED_HERMES_ALLOW_NATIVE_TOOLS:-} ]]; then
    OPENED_HERMES_ALLOW_NATIVE_TOOLS=0
    if (true </dev/tty) 2>/dev/null; then
      read -r -p "Hermes uses native server permissions, not an isolated project. Enable per-turn confirmed native tools? [y/N]: " consent </dev/tty
      [[ "$consent" != y && "$consent" != Y ]] || OPENED_HERMES_ALLOW_NATIVE_TOOLS=1
    fi
  fi
  [[ "$OPENED_HERMES_ALLOW_NATIVE_TOOLS" == 0 || "$OPENED_HERMES_ALLOW_NATIVE_TOOLS" == 1 ]] || die "Invalid native tools setting."
  printf '%s' "$OPENED_HERMES_ALLOW_NATIVE_TOOLS" > "$dir/hermes-native"
  OPENED_HERMES_API_URL="${OPENED_HERMES_API_URL:-$(cat "$dir/hermes-url" 2>/dev/null || true)}"
  OPENED_HERMES_API_URL="${OPENED_HERMES_API_URL:-http://127.0.0.1:8642}"
  [[ "$OPENED_HERMES_API_URL" =~ ^http://(127[.]0[.]0[.]1|\[::1\])(:[0-9]{1,5})?/?$ ]] || die "Hermes must be local loopback."
  printf '%s' "$OPENED_HERMES_API_URL" > "$dir/hermes-url"
  export OPENED_HERMES_API_KEY OPENED_HERMES_ALLOW_NATIVE_TOOLS OPENED_HERMES_API_URL
fi
# Use the same fixed installer from the terminal and the paired phone.
ios="$HOME/.opened-chat/personal/ios"
export PATH="$ios/bin:$ios/swift/usr/bin:$PATH"
export OPENED_SETUP="$dir/setup-ios.sh"
cat > "$OPENED_SETUP" <<'OPENED_IOS_SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
umask 077
die() { echo "$*" >&2; exit 1; }
ios="$HOME/.opened-chat/personal/ios"
export PATH="$ios/bin:$ios/swift/usr/bin:$HOME/.local/share/swiftly/bin:$HOME/.swiftly/bin:$HOME/.local/bin:$HOME/bin:$PATH"
for cmd in flock; do command -v "$cmd" >/dev/null || die "Missing command: $cmd. Install util-linux on the server."; done
mkdir -p "$HOME/.opened-chat/personal"
exec 8>"$HOME/.opened-chat/personal/ios.lock"
flock -n 8 || die "Установка уже выполняется."
echo @check
if [[ ${1:-} == check ]]; then
  swift --version 2>/dev/null | grep -E '^Swift version (6[.]([4-9]|[1-9][0-9]+)|[7-9][.])' >/dev/null || exit 2
  xtool --version >/dev/null 2>&1 || exit 2
  status=$(xtool sdk status)
  [[ -n "$status" && "$status" != *"Not installed"* ]] || exit 3
  exit 0
fi
for cmd in curl tar gzip sha256sum; do command -v "$cmd" >/dev/null || die "Missing command: $cmd. Install the required packages on the server."; done
mkdir -p "$ios/bin"
tmp=$(mktemp -d "$ios/setup.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
download() { curl -fSL --progress-bar --proto '=https' --retry 2 --connect-timeout 15 --max-time 1800 "$1" -o "$2"; }
case "$(uname -m)" in
  x86_64) cpu=x86_64; suffix=''; digest=1db531d39dcc96e18d7365b990f4803b896b20bbb5c2b4c9aac4da860460f26d ;;
  aarch64|arm64) cpu=aarch64; suffix=-aarch64; digest=81075219339d1dc766dee6f1317bfd2713db6c2ea1642bf6e26943491a0f7616 ;;
  *) die "Для автоматической установки нужен x86_64 или ARM64." ;;
esac
if ! swift --version 2>/dev/null | grep -E '^Swift version (6[.]([4-9]|[1-9][0-9]+)|[7-9][.])' >/dev/null; then
  . /etc/os-release
  case "$ID-$VERSION_ID" in
    ubuntu-22.04|ubuntu-24.04|ubuntu-26.04) platform="ubuntu$VERSION_ID" ;;
    debian-12|debian-13) platform=debian12 ;;
    *) die "Unsupported Swift installation target: ${ID:-unknown} ${VERSION_ID:-unknown} ($(uname -m)). Install Swift 6.4 or later using https://www.swift.org/install/linux/ and make it available in PATH, then retry." ;;
  esac
  command -v gpg >/dev/null || die "Установите gnupg для проверки Swift."
  [[ $(df -Pk . | awk 'END{print $4}') -ge 5242880 ]] || die "Освободите 5 ГиБ для Swift."
  echo @swift
  echo "Устанавливаю Swift 6.4.4 в домашний каталог…"
  release=swift-6.4.4-RELEASE
  url="https://download.swift.org/swift-6.4.4-release/${platform//./}$suffix/$release/$release-$platform$suffix.tar.gz"
  mkdir -m 700 gpg
  download https://www.swift.org/keys/release-key-swift-6.x.asc key
  if gzip -t key 2>/dev/null; then gzip -dc key >key.asc; mv key.asc key; fi
  gpg --homedir "$tmp/gpg" --batch --dearmor -o gpg/release.gpg key
  download "$url.sig" sig
  echo @swiftDownload
  download "$url" swift.tar.gz
  echo @verify
  gpg --homedir "$tmp/gpg" --batch --no-default-keyring --keyring "$tmp/gpg/release.gpg" --status-fd 1 --verify sig swift.tar.gz |
    grep -F '[GNUPG:] VALIDSIG 52BB7E3DE28A71BE22EC05FFEF80A866B47A981F ' >/dev/null
  echo @extract
  mkdir swift
  tar -xzf swift.tar.gz --strip-components=1 -C swift
  swift/usr/bin/swift --version || die "Swift was downloaded but cannot run. Check system dependencies at https://www.swift.org/install/linux/."
  if [[ -d "$ios/swift" ]]; then mv "$ios/swift" old-swift; fi
  mv swift "$ios/swift"
fi
if ! xtool --version >/dev/null 2>&1; then
  echo "Устанавливаю xtool 1.26.0…"
  echo @xtoolDownload
  download "https://github.com/xtool-org/xtool/releases/download/1.26.0/xtool-$cpu.AppImage" xtool.AppImage
  echo @xtoolInstall
  echo "$digest  xtool.AppImage" | sha256sum -c -
  chmod 700 xtool.AppImage
  ./xtool.AppImage --appimage-extract >/dev/null
  squashfs-root/AppRun --version
  if [[ -d "$ios/xtool" ]]; then mv "$ios/xtool" old-xtool; fi
  mv squashfs-root "$ios/xtool"
  ln -sfn ../xtool/AppRun "$ios/bin/xtool"
fi
hash -r
swift --version
xtool --version
archive="${OPENED_XCODE:-$HOME/Xcode.xip}"
if [[ -z ${OPENED_XCODE:-} ]]; then
  for file in "$HOME"/{,Downloads/}{Xcode,Xcode_27.1}.xip; do
    if [[ -f "$file" ]]; then archive="$file"; break; fi
  done
fi
echo @sdk
status=$(xtool sdk status)
echo "iOS SDK: $status"
if [[ -z "$status" || "$status" == *"Not installed"* ]]; then
  if [[ -f "$archive" ]]; then
    echo @import
    xtool sdk install "$archive" --slim
    status=$(xtool sdk status)
    [[ -n "$status" && "$status" != *"Not installed"* ]] || exit 1
  else
    echo @missing
    echo "Для сборки IPA скачайте Xcode 27.1 с https://developer.apple.com/download/all/?q=Xcode"
    echo "Сохраните архив на сервере как ~/Xcode.xip для импорта SDK."
  fi
fi
OPENED_IOS_SCRIPT
if [[ ${OPENED_IOS:-0} == 1 ]]; then
  bash "$OPENED_SETUP" || echo "Настройка сборки iOS не завершена. Codex продолжит работу. Проверьте ошибку выше для импорта SDK." >&2
fi
if [[ ! -s secret ]]; then openssl rand -hex 32 > secret; fi
export PAIR_SECRET="$(cat secret)"
pin=system
if [[ -n ${OPENED_TLS:-} ]]; then
  pin=$(openssl x509 -in "$dir/cert.pem" -fingerprint -sha256 -noout | cut -d= -f2 | tr -d : | tr A-F a-f)
fi
printf '%s#oc1.%s.%s\n' "$OPENED_URL" "$pin" "$PAIR_SECRET" > "$dir/pair-link"
if [[ ${OPENED_FOREGROUND:-0} == 1 ]]; then
  echo "Opened Chat → $engine (foreground)."
  exec node server.mjs
fi
command -v setsid >/dev/null || die "Установите util-linux (setsid)."
cat > "$dir/supervisor.sh" <<'SUPERVISOR'
#!/usr/bin/env bash
set -uo pipefail
child=
stop() {
  trap '' TERM INT HUP
  if [[ -n "$child" ]]; then kill -TERM "$child" 2>/dev/null || true; wait "$child" || true; fi
  rm -f supervisor.pid
  exit 0
}
trap stop TERM INT HUP
started=$(sed 's/^.*) //' "/proc/$$/stat" | awk '{print $20}')
printf '%s %s\n' "$$" "$started" > supervisor.pid
delay=1
while true; do
  begin=$SECONDS
  node server.mjs &
  child=$!
  wait "$child"; result=$?
  child=
  echo "Gateway exited ($result); restarting in ${delay}s"
  (( SECONDS-begin < 60 )) || delay=1
  sleep "$delay" & child=$!; wait "$child" || true; child=
  delay=$(( delay < 16 ? delay * 2 : 30 ))
done
SUPERVISOR
chmod 700 "$dir/supervisor.sh"
: > "$dir/gateway.log"
nohup setsid bash "$dir/supervisor.sh" </dev/null >>"$dir/gateway.log" 2>&1 &
# The detached supervisor owns start.lock now; only return the connection
# link after the actual gateway binds.
for ((i=0;i<100;i++)); do
  if grep -q '^Opened Chat listening on ' "$dir/gateway.log"; then
    grep -m1 '^Opened Chat listening on ' "$dir/gateway.log"
    echo "Opened Chat → $engine. Сервер продолжит работу после закрытия терминала."
    cat "$dir/pair-link"
    exit 0
  fi
  sleep .1
done
die "Сервер запускается в фоне. Проверьте журнал: $dir/gateway.log"
