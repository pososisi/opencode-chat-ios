#!/usr/bin/env bash
# Pinned to the Apache-2.0 model revision documented by TinyASRSwift v0.3.0.
# Only model data is fetched; no remote script is executed.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
DEST="$ROOT/ThirdParty/TinyASRModels"
BASE="https://huggingface.co/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models"
mkdir -p "$DEST"
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT
check_sha() {
    local expected="$1" file="$2"
    printf '%s  %s\n' "$expected" "$file" | shasum -a 256 -c - >/dev/null
}
fetch_model() {
    local name="$1" compressed_sha="$2" decompressed_sha="$3"
    if [ -f "$DEST/$name" ] && check_sha "$decompressed_sha" "$DEST/$name"; then
        echo "Verified existing $name"
        return 0
    fi
    echo "Downloading pinned TinyASR $name"
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --connect-timeout 20 --max-time 300 --retry 3 \
        "$BASE/$name.gz" -o "$TEMP/$name.gz"
    check_sha "$compressed_sha" "$TEMP/$name.gz"
    gzip -dc "$TEMP/$name.gz" > "$TEMP/$name"
    check_sha "$decompressed_sha" "$TEMP/$name"
    mv "$TEMP/$name" "$DEST/$name"
    echo "Verified $name"
}
fetch_model en-ru-uk.tzf \
  5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53 \
  78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69
fetch_model silero_vad.onnx \
  4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13 \
  f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31
fetch_model tinylid.bin \
  40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876 \
  fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc
