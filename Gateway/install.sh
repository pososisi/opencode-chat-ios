#!/usr/bin/env bash
set -euo pipefail
umask 077
die() { echo "$*" >&2; exit 1; }
[[ $(id -u) != 0 ]] || die "Запустите от отдельного пользователя без прав root."
[[ $(uname -s) == Linux ]] || die "Нужен Linux."
for cmd in openssl flock; do
  command -v "$cmd" >/dev/null || die "Установите openssl и util-linux."
done
dir="$HOME/.opened-chat/personal"
mkdir -p "$dir" "$HOME/work"
chmod 700 "$dir"
exec 9>"$dir/start.lock"
flock -n 9 || die "Сервер уже запущен для этого пользователя."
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
export GATEWAY_PORT="${GATEWAY_PORT:-8787}"
[[ "$GATEWAY_PORT" =~ ^[1-9][0-9]{0,4}$ && "$GATEWAY_PORT" -le 65535 ]] || die "Неверный порт"
[[ -d "$WORKSPACE" ]] || die "Папка WORKSPACE не существует"
host="${OPENED_HOST:-}"
if [[ -z "$host" ]]; then
  read -r -p "IP или домен сервера (либо готовый HTTPS-адрес прокси): " host </dev/tty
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
# Embedded by the iOS copy button or loaded next to this script.
source_file="$(dirname "$0")/server.mjs"
if [[ "$source_file" != "$dir/server.mjs" ]]; then cp "$source_file" "$dir/server.mjs"; fi
cd "$dir"
if [[ ! -x node_modules/.bin/codex ]]; then
  npm install --no-audit --no-fund --prefix "$dir" @openai/codex
fi
export PATH="$dir/node_modules/.bin:$PATH"
if [[ ! -s secret ]]; then openssl rand -hex 32 > secret; fi
export PAIR_SECRET="$(cat secret)"
echo "Opened Chat → Codex → Свой сервер. Вставьте ссылку ниже и нажмите Продолжить. Оставьте терминал открытым."
exec node server.mjs
