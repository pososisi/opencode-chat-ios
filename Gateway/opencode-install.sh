#!/usr/bin/env bash
# Manage an existing OpenCode v2 installation. The v2 /api contract is required;
# installing an arbitrary upstream release would silently break this client.
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Run as a dedicated non-root user." >&2; exit 1; }
state="${OPENED_OPENCODE_STATE:-$HOME/.opened-chat/opencode}"
mkdir -p -- "$state"
chmod 700 -- "$state"
[[ ! -L "$state" ]] || exit 1
exec 9>"$state/lock"
flock -n 9 || { echo "Another OpenCode manager is running." >&2; exit 1; }
port="${OPENCODE_PORT:-4096}"
[[ $port =~ ^[0-9]{1,5}$ ]] && ((10#$port > 0 && 10#$port <= 65535)) || exit 1
workspace="${OPENED_PROJECTS_ROOT:-$HOME/work}"
[[ "$workspace" = /* ]] || { echo "Projects root must be absolute." >&2; exit 1; }
mkdir -p -- "$workspace"
workspace=$(realpath -e -- "$workspace")
[[ "$workspace" != "/" ]] || exit 1
starttime() { awk '{sub(/^.*\) /,""); print $20}' "/proc/$1/stat" 2>/dev/null; }
record_pid() { [[ -f "$state/process" ]] && read -r pid stamp < "$state/process" && [[ $pid =~ ^[0-9]+$ && $stamp =~ ^[0-9]+$ ]] && [[ $(starttime "$pid") == "$stamp" ]] && [[ $(awk '{sub(/^.*\) /,""); print $1}' "/proc/$pid/stat" 2>/dev/null) != Z ]] && kill -0 "$pid" 2>/dev/null; }
stop_server() {
  if record_pid; then
    kill -TERM "$pid"
    for _ in {1..50}; do
      record_pid || break
      sleep .1
    done
    if record_pid; then echo "OpenCode is still stopping; retry later." >&2; exit 1; fi
  fi
  rm -f -- "$state/process"
  echo "OpenCode stopped."
}
action="${1:-menu}"
if [[ "$action" == "menu" ]]; then
  if record_pid; then
    printf 'OpenCode running. [1] Keep running  [2] Stop: ' >/dev/tty
    read -r action </dev/tty
    case "$action" in 1) exit 0;; 2) action=stop;; *) exit 1;; esac
  else
    action=start
  fi
fi
case "$action" in
  stop) stop_server; exit 0;;
  status) if record_pid; then echo "OpenCode running."; else echo "OpenCode stopped."; exit 1; fi; exit;;
  start) ;;
  *) echo "Usage: opencode-install.sh [start|stop|status]" >&2; exit 1;;
esac
if record_pid; then echo "OpenCode already running."; exit 0; fi
first_project="$workspace/new-project"
if [[ ! -e "$first_project" && ! -L "$first_project" ]]; then mkdir -- "$first_project"; fi
[[ -d "$first_project" && ! -L "$first_project" && "$(realpath -e -- "$first_project")" == "$first_project" ]] || { echo "Invalid default project directory." >&2; exit 1; }
binary=$(command -v opencode) || { echo "Install the compatible OpenCode v2 executable (see Opened Chat docs) first." >&2; exit 1; }
command -v curl >/dev/null && command -v setsid >/dev/null && command -v python3 >/dev/null || { echo "curl, setsid and Python 3 are required." >&2; exit 1; }
address="${OPENCODE_PUBLIC_URL:-}"
if [[ -z "$address" ]]; then
  previous=""
  [[ ! -f "$state/address" ]] || read -r previous < "$state/address"
  if [[ -n "$previous" ]]; then
    printf 'Previous address: %s\nPress Enter to reuse it, or type a new HTTPS address: ' "$previous" >/dev/tty
  else
    printf 'Public HTTPS address (configure its proxy to 127.0.0.1:%s): ' "$port" >/dev/tty
  fi
  read -r address </dev/tty
  address="${address:-$previous}"
fi
[[ "$address" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?/?$ ]] || { echo "Use a public HTTPS origin, without credentials, paths or query strings." >&2; exit 1; }
address="${address%/}"
if [[ -z "${OPENCODE_PASSWORD:-}" && -f "$state/password" ]]; then
  read -r OPENCODE_PASSWORD < "$state/password"
fi
if [[ -z "${OPENCODE_PASSWORD:-}" ]]; then
  printf 'Set OPENCODE_PASSWORD (at least 16 characters, not echoed): ' >/dev/tty
  read -rs OPENCODE_PASSWORD </dev/tty
  printf '\n' >/dev/tty
fi
[[ ${#OPENCODE_PASSWORD} -ge 16 && "$OPENCODE_PASSWORD" != *$'\n'* && "$OPENCODE_PASSWORD" != *$'\r'* ]] || { echo "Use a password of at least 16 characters." >&2; exit 1; }
export OPENCODE_PASSWORD OPENED_PROJECTS_ROOT="$workspace"
# Avoid passing the secret as a curl process argument or writing it to logs.
auth=$(printf 'opencode:%s' "$OPENCODE_PASSWORD" | base64 -w0)
api() { printf 'header = "Authorization: Basic %s"\n' "$auth" | curl -fsS --max-time 2 --config - "http://127.0.0.1:$port$1"; }
# Never adopt or stop a process started outside this manager.
if curl -s --max-time 1 -o /dev/null "http://127.0.0.1:$port/api/info"; then
  echo "Port $port is already in use. Stop its existing service separately." >&2; exit 1
fi
(
  cd "$first_project"
  exec setsid "$binary" serve --hostname 127.0.0.1 --port "$port" 9>&-
) </dev/null >>"$state/server.log" 2>&1 &
pid=$!
stamp=$(starttime "$pid")
[[ -n "$stamp" ]] || { echo "OpenCode failed to launch." >&2; exit 1; }
printf '%s %s\n' "$pid" "$stamp" > "$state/process"
for _ in {1..40}; do
  if ! record_pid; then echo "OpenCode exited. Check private server.log." >&2; rm -f "$state/process"; exit 1; fi
  if api /api/info >"$state/info.json" 2>/dev/null && api /api/project >"$state/projects.json" 2>/dev/null; then
    # Verify these are actual JSON endpoints, not a fallback HTML page.
    if python3 - "$state/info.json" "$state/projects.json" <<'PY'
import json,sys
info=json.load(open(sys.argv[1]))
projects=json.load(open(sys.argv[2]))
assert isinstance(info,dict) and isinstance(info.get("version"),str)
assert isinstance(projects,list)
PY
    then
      rm -f "$state/info.json" "$state/projects.json"
      printf '%s\n' "$address" > "$state/address"
      printf '%s\n' "$OPENCODE_PASSWORD" > "$state/password"
      chmod 600 "$state/password" "$state/address"
      echo "OpenCode v2 is running. Address: $address"
      echo "Set your HTTPS proxy to 127.0.0.1:$port. Enter your existing OPENCODE_PASSWORD in Opened Chat."
      exit 0
    fi
  fi
  sleep .25
done
stop_server
echo "Compatible OpenCode v2 /api/info and /api/project did not respond. Verify installed server and password." >&2
exit 1
