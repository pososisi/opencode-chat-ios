#!/usr/bin/env bash
set -euo pipefail
umask 077
die() { echo "$*" >&2; exit 1; }
[[ $(id -u) != 0 ]] || die "Запустите от отдельного пользователя без прав root."
for cmd in node npm openssl; do
  command -v "$cmd" >/dev/null || die "Установите Node.js 22+, npm и OpenSSL 1.1.1+."
done
node -e 'process.exit(Number(process.versions.node.split(".")[0]) < 22 ? 1 : 0)' || die "Нужен Node.js 22+"
dir="$HOME/.opened-chat/personal"
mkdir -p "$dir" "$HOME/work"
chmod 700 "$dir"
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
  echo "Направьте HTTPS на 127.0.0.1:$GATEWAY_PORT"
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
exec node server.mjs
