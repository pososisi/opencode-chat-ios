#!/usr/bin/env bash
# Sourced only by the Opened Chat installer/supervisor for Ensemble.
# The private managed service uses the audited upstream commit, never an
# arbitrary executable or an externally bound API.
ENSEMBLE_PIN=8865e43b9f9126fa15d244a95aa86cf7f7a61c80

ensemble_health() {
  node --input-type=module -e '
    try {
      const r=await fetch("http://127.0.0.1:23000/api/v1/health",{redirect:"error",signal:AbortSignal.timeout(1200)});
      process.exit(r.ok&&(await r.json()).status==="healthy"?0:1)
    }catch{process.exit(1)}' >/dev/null 2>&1
}

# 0 = free, 1 = an IPv4 loopback-only listener, 2 = unsafe/unknown bind.
ensemble_port_state() {
  node --input-type=module -e '
    import fs from "node:fs";
    try {
      const rows=["/proc/net/tcp","/proc/net/tcp6"].flatMap(f=>{try{return fs.readFileSync(f,"utf8").trim().split("\n").slice(1).map(l=>l.trim().split(/\s+/))}catch(e){if(e.code==="ENOENT")return [];throw e}})
        .filter(r=>r[3]==="0A"&&r[1].endsWith(":59D8"));
      if(!rows.length)process.exit(0);
      process.exit(rows.every(r=>r[1]==="0100007F:59D8")?1:2)
    }catch{process.exit(2)}'
}

ensemble_owned_listener() {
  node --input-type=module -e '
    import fs from "node:fs";
    const pid=process.argv[1];
    if(!/^\d+$/.test(pid))process.exit(1);
    try{
      if(fs.statSync("/proc/"+pid).uid!==process.getuid())process.exit(1);
      const rows=fs.readFileSync("/proc/net/tcp","utf8").trim().split("\n").slice(1).map(l=>l.trim().split(/\s+/)).filter(r=>r[1]==="0100007F:59D8"&&r[3]==="0A");
      const fd=fs.readdirSync("/proc/"+pid+"/fd").flatMap(f=>{try{return [fs.readlinkSync("/proc/"+pid+"/fd/"+f)]}catch{return []}});
      process.exit(rows.length&&rows.every(r=>fd.includes("socket:["+r[9]+"]"))?0:1)
    }catch{process.exit(1)}' "$1" >/dev/null 2>&1
}

ensemble_private_dir() {
  mkdir -p -- "$1" && [[ -d "$1" && ! -L "$1" && -O "$1" && "$(realpath -e -- "$1")" = "$1" ]] && chmod 700 -- "$1"
}

ensemble_prepare_tmux() {
  local base="$1" tmux_root="$1/ensemble-tmux-runtime" stage
  if command -v tmux >/dev/null && tmux -V >/dev/null 2>&1; then return 0; fi
  # A previously extracted distribution package belongs only to this user.
  if [[ -x "$tmux_root/usr/bin/tmux" && -O "$tmux_root" && ! -L "$tmux_root" ]]; then
    export PATH="$tmux_root/usr/bin:$PATH"
    tmux -V >/dev/null 2>&1 && return 0
  fi
  # Rootless extraction from reviewed, signed native distro repositories.
  # Explicit engine install verifies live identity; no system package changes.
  local profile="$HOME/.local/share/openedchat/host-profile.py"
  if [[ ! -e "$tmux_root" && ! -L "$tmux_root" ]]; then
    stage=$(mktemp -d "$base/tmux-stage.XXXXXXXX") || return 1
    mkdir -m 700 "$stage/runtime"
    if /usr/bin/python3 -I "$profile" extract-deb tmux "$stage/runtime" &&
       [[ -f "$stage/runtime/usr/bin/tmux" && ! -L "$stage/runtime/usr/bin/tmux" ]] &&
       "$stage/runtime/usr/bin/tmux" -V >/dev/null 2>&1; then
      mv -T --no-clobber "$stage/runtime" "$tmux_root" || { rm -rf "$stage"; return 1; }
      rm -rf -- "$stage"
      export PATH="$tmux_root/usr/bin:$PATH"
      tmux -V >/dev/null 2>&1 && return 0
    fi
    rm -rf -- "$stage"
  fi
  /usr/bin/python3 -I "$profile" hint tmux >&2 || true
  echo "Ensemble requires tmux. Install tmux using your server's package manager and rerun the same command." >&2
  return 1
}

# Only this exact pinned file may receive the fail-closed alias adaptation.
# Unknown reserved aliases never resolve by substring to an ordinary engine.
ensemble_role_alias_patch() {
  local source="$1/lib/agent-config.ts"
  OPENED_ENSEMBLE_ROLE_MODELS=0
  if [[ -f "$source" && ! -L "$source" && -O "$source" ]] && python3 - "$source" <<'PYROLE'
import hashlib,os,sys,tempfile
p=sys.argv[1]
oldhash='f6cef318e80c095f826c4ab163dccb58ba729620c5b5ca8e5a0139c73112a511'
newhash='7396ec937c9e756bc955a8d5adaafdd6516aefadac6b66c8e3237523f770fb93'
with open(p,'rb') as f: original=f.read()
digest=lambda b:hashlib.sha256(b).hexdigest()
if digest(original)==newhash: sys.exit(0)
if digest(original)!=oldhash: sys.exit(1)
old=b"  if (config[p]) return { agent: config[p], how: 'exact', requested: program }\n"
# Keep native program substrings for upstream Codex cwd and Claude delivery.
new=old+'''  // Opened Chat run-specific aliases must never fall back to another model.
  if (/^(codex|claude|opencode)-opened-role-[a-f0-9]{32}$/.test(p)) {
    return { agent: { name: program, command: '/bin/false', flags: [],
      readyMarker: 'opened-role-unavailable', inputMethod: 'sendKeys', color: 'white', icon: '○' },
      how: 'fallback', requested: program }
  }
'''.encode()
if original.count(old)!=1: sys.exit(1)
updated=original.replace(old,new)
if digest(updated)!=newhash: sys.exit(1)
fd,temp=tempfile.mkstemp(prefix='.opened-role-',dir=os.path.dirname(p))
try:
    with os.fdopen(fd,'wb') as f: f.write(updated)
    os.chmod(temp,os.stat(p,follow_symlinks=False).st_mode & 0o777)
    os.replace(temp,p)
finally:
    if os.path.exists(temp): os.unlink(temp)
PYROLE
  then OPENED_ENSEMBLE_ROLE_MODELS=1
  else echo "Ensemble role-model overrides unavailable for this runtime; ordinary teams remain available."; fi
  export OPENED_ENSEMBLE_ROLE_MODELS
}

# Adapt only the audited upstream service. Unmanaged/external Ensemble is
# untouched; unknown bytes never receive a partially matching patch.
ensemble_chat_mode_patch() {
  local source="$1/services/ensemble-service.ts"
  OPENED_ENSEMBLE_CHAT_MODE=0
  if [[ -f "$source" && ! -L "$source" && -O "$source" ]] && python3 - "$source" <<'PYCHAT'
import hashlib, json, os, sys, tempfile
p=sys.argv[1]
oldhash='07f8a289c8fb02d41d5310a935117b952b84899f1cd8fba0bfe06c6dd317c151'
newhash='7a6f7872032df846b9e5d9877cfa203ecfc77efe36499a0285b3ebcfbf6cb661'
with open(p,'rb') as f: original=f.read()
digest=lambda b:hashlib.sha256(b).hexdigest()
if digest(original)==newhash: sys.exit(0)
if digest(original)!=oldhash: sys.exit(1)
ops=json.loads('[["class EnsembleService {","// Opened Chat owns only these UUID-scoped team names. Keep ordinary\\n// upstream copy, completion heuristics, and CLI workflows unchanged.\\nfunction isOpenedChatTeam(name: string): boolean {\\n  return /^opened-chat-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(name)\\n}\\n\\nclass EnsembleService {"],["          await writeDisbandSummary(team.id)\\n          await disbandTeam(team.id, undefined, \'ok\')","          if (!isOpenedChatTeam(team.name)) await writeDisbandSummary(team.id)\\n          await disbandTeam(team.id, undefined, \'ok\')"],["  private shouldAutoDisband(team: EnsembleTeam): boolean {\\n    const messages = getMessages(team.id)","  // The client polls a complete message snapshot. Start cleanup as soon as\\n  // we observe every participant\'s explicit marker instead of waiting for\\n  // the unrelated 15-second idle timer. The snapshot stays authoritative:\\n  // it reports active until the single-flight disband actually finishes.\\n  finishOpenedChatTeamIfDone(team: EnsembleTeam, messages: EnsembleMessage[]): void {\\n    if (!isOpenedChatTeam(team.name) || team.status !== \'active\' ||\\n        this.disbandingTeams.has(team.id) || !this.shouldAutoDisband(team, messages)) return\\n    this.disbandingTeams.add(team.id)\\n    void disbandTeam(team.id, undefined, \'ok\').catch(err => {\\n      console.error(\'[Ensemble] Opened Chat completion cleanup failed:\', err)\\n    }).finally(() => {\\n      this.disbandingTeams.delete(team.id)\\n      this.deadlineWarnings.delete(team.id)\\n    })\\n  }\\n\\n  private shouldAutoDisband(team: EnsembleTeam, messages: EnsembleMessage[] = getMessages(team.id)): boolean {\\n    const opened = isOpenedChatTeam(team.name)"],["        if (!activeNames.has(message.from)) continue\\n        const content = isExplicitDone(message.content)","        if (!activeNames.has(message.from)) continue\\n        // A final addressed to the user is not outstanding teammate work.\\n        // A private message requires only its intended active recipient;\\n        // a team broadcast still requires every other participant.\\n        if (opened && (message.to === \'user\' ||\\n            (knownNames.has(message.to) && message.to !== name))) continue\\n        const content = isExplicitDone(message.content)"],["    // All agents may have finished while one of them has not yet answered\\n","    // Opened Chat never declares a team successful by conversational\\n    // wording alone or while a private follow-up remains outstanding.\\n    // The normal watchdog/deadline/cancel mechanisms still stop failures.\\n    if (opened) return false\\n\\n    // All agents may have finished while one of them has not yet answered\\n"],["  if (params.teammateNames.length === 0) {\\n","  if (isOpenedChatTeam(params.teamName)) {\\n    const answer = `${scriptsDir}/team-say.sh ${params.teamId} ${params.agentName} user`\\n    const lead = params.agentIndex === 0\\n    return [\\n      `You are ${params.agentName} in Opened Chat.`,\\n      ...(taskPreamble ? [`Task preamble: ${taskPreamble}`] : []),\\n      `User request and project context: ${params.description}`,\\n      lead\\n        ? `You are the primary assistant. Answer greetings, small talk, and simple questions directly and concisely in the user\'s language. Do not invent tasks, greet the worker, write a plan, request review or delegate unless the actual user request benefits from collaboration. For real multi-agent work, coordinate only necessary concrete findings and tasks with ${params.teammateNames.join(\', \') || \'yourself\'}.`\\n        : `You are the second participant. For greetings, small talk and simple questions that the primary assistant can answer, do not greet or ask the lead for a plan, do not create work, send only your own completion marker. For real complex or explicitly collaborative requests, contribute concrete relevant work and respond to directed follow-ups. Do not invent tasks or force a review loop.`,\\n      `Private team coordination when necessary: ${teamSayCmd} \\"specific task or finding\\". Read actual teammate messages via ${teamReadCmd}; do not send repetitive status messages or mandatory planning chatter.`,\\n      `The primary assistant posts the complete actual user-facing answer with ${answer} \\"your answer\\". If the user asks for your separate answer, also address it to user. A private team finding is not a final answer. Never only print the final answer in the terminal.`,\\n      `When your own work is complete and you have no unresolved task addressed to you, send ${answer} \\"<<COLLAB_DONE>>\\". The exact separate marker records your own completion. If a new private task/broadcast for you arrives later, respond to it and then send your own marker again. A user-directed answer by a teammate never needs a repeat marker or acknowledgment from you.`,\\n      `Use tools only for the actual request; no compulsory tool calls for small talk. Start by addressing the user request, not by greeting the other agent.`,\\n    ].join(\' \')\\n  }\\n\\n  if (params.teammateNames.length === 0) {\\n"],["  return { data: { team, messages: getMessages(teamId) }, status: 200 }\\n}\\n\\nexport function listEnsembleTeams","  const messages = getMessages(teamId)\\n  ensembleService.finishOpenedChatTeamIfDone(team, messages)\\n  return { data: { team, messages }, status: 200 }\\n}\\n\\nexport function listEnsembleTeams"],["export async function disbandTeam(teamId: string, failureReason?: string, finishStatus?: \'ok\' | \'failed\' | \'stopped\'): Promise<ServiceResult<{ team: EnsembleTeam }>> {\\n","const disbandFlights = new Map<string, Promise<ServiceResult<{ team: EnsembleTeam }>>>()\\n\\nexport async function disbandTeam(teamId: string, failureReason?: string, finishStatus?: \'ok\' | \'failed\' | \'stopped\'): Promise<ServiceResult<{ team: EnsembleTeam }>> {\\n  const current = disbandFlights.get(teamId)\\n  if (current) return current\\n  const flight = disbandTeamOnce(teamId, failureReason, finishStatus)\\n  disbandFlights.set(teamId, flight)\\n  try { return await flight }\\n  finally { if (disbandFlights.get(teamId) === flight) disbandFlights.delete(teamId) }\\n}\\n\\nasync function disbandTeamOnce(teamId: string, failureReason?: string, finishStatus?: \'ok\' | \'failed\' | \'stopped\'): Promise<ServiceResult<{ team: EnsembleTeam }>> {\\n"]]')
updated=original
for before,after in ops:
    old,new=before.encode(),after.encode()
    if updated.count(old)!=1: sys.exit(1)
    updated=updated.replace(old,new,1)
if digest(updated)!=newhash: sys.exit(1)
fd,temp=tempfile.mkstemp(prefix='.opened-chat-',dir=os.path.dirname(p))
try:
    with os.fdopen(fd,'wb') as f: f.write(updated)
    os.chmod(temp,os.stat(p,follow_symlinks=False).st_mode & 0o777)
    os.replace(temp,p)
finally:
    if os.path.exists(temp): os.unlink(temp)
PYCHAT
  then OPENED_ENSEMBLE_CHAT_MODE=1
  else echo "Ensemble direct chat adaptation unavailable for this runtime; ordinary team execution remains available."; fi
  export OPENED_ENSEMBLE_CHAT_MODE
}

ensemble_prepare() {
  local base="$1" state=0 runtime="$1/ensemble-runtime" stage
  ensemble_port_state || state=$?
  case "$state" in
    1)
      ensemble_health || { echo "Port 23000 is occupied by a different local service." >&2; return 1; }
      export OPENED_ENSEMBLE_MANAGED=0 OPENED_ENSEMBLE_ROLE_MODELS=0 OPENED_ENSEMBLE_CHAT_MODE=0
      echo "Existing loopback Ensemble detected; Opened Chat will not stop it."
      return 0 ;;
    2) echo "Port 23000 is not loopback-only. Refusing to connect." >&2; return 1 ;;
  esac
  command -v git >/dev/null && command -v python3 >/dev/null || { echo "Ensemble requires git and Python 3." >&2; return 1; }
  ensemble_prepare_tmux "$base" || return 1
  if [[ -d "$runtime" && ! -L "$runtime" && -O "$runtime" ]]; then
    [[ "$(git -C "$runtime" rev-parse HEAD 2>/dev/null)" = "$ENSEMBLE_PIN" && -x "$runtime/node_modules/.bin/tsx" && -f "$runtime/server.ts" ]] ||
      { echo "Managed Ensemble installation is invalid; existing files were not overwritten." >&2; return 1; }
  else
    [[ ! -e "$runtime" && ! -L "$runtime" ]] || return 1
    stage=$(mktemp -d "$base/ensemble-stage.XXXXXXXX") || return 1
    echo "Downloading verified Ensemble revision $ENSEMBLE_PIN…"
    if ! (cd "$stage" &&
      git init -q &&
      git remote add origin https://github.com/michelhelsdingen/ensemble.git &&
      git fetch --depth=1 origin "$ENSEMBLE_PIN" &&
      git checkout -q --detach FETCH_HEAD &&
      [[ "$(git rev-parse HEAD)" = "$ENSEMBLE_PIN" ]] &&
      npm ci --omit=dev --ignore-scripts --no-audit --no-fund --fetch-retries=1 --fetch-timeout=60000 &&
      node --import tsx -e 'console.log("Ensemble runtime ready")'); then
      rm -rf -- "$stage"
      echo "Ensemble installation failed." >&2
      return 1
    fi
    mv -T "$stage" "$runtime" || return 1
  fi
  ensemble_private_dir "$base/ensemble-data" &&
  ensemble_private_dir "$base/ensemble-data/runtime" &&
  ensemble_private_dir "$base/ensemble-tmux" || return 1
  export OPENED_ENSEMBLE_MANAGED=1
  ensemble_role_alias_patch "$runtime"
  ensemble_chat_mode_patch "$runtime"
  # The actual upstream agent CLIs still require the user's own authorization.
  # Reuse a separately installed, user-owned Codex CLI when available.
  local codex_bin="$HOME/.opened-chat/personal/node_modules/.bin"
  if [[ -d "$codex_bin" && -O "$codex_bin" ]]; then export PATH="$PATH:$codex_bin"; fi
  for program in ${OPENED_ENSEMBLE_PROGRAMS//,/ }; do
    command -v "$program" >/dev/null || echo "Configure the $program CLI before launching an Ensemble team." >&2
  done
}

ensemble_run() {
  local base="$1" state=0
  ensemble_port_state || state=$?
  [[ "$state" = 0 ]] || { echo "Ensemble port occupied before managed launch." >&2; return 1; }
  umask 077
  cd "$base/ensemble-runtime" || return 1
  # Dedicated state/socket; no background export of team contents, external
  # alert hubs or Telegram. Never pass pairing secrets into agent processes.
  unset PAIR_SECRET DEVICE_FILE OPENED_TLS OPENED_URL OPENED_HERMES_API_KEY TMUX ENSEMBLE_AGENT_FLAGS
  unset ENSEMBLE_TELEGRAM_BOT_TOKEN ENSEMBLE_TELEGRAM_CHAT_ID ALERT_HUB_SECRET
  unset ENSEMBLE_HEALTH_CMD ENSEMBLE_ROSTER_CMD ENSEMBLE_PLAN_CMD ENSEMBLE_EVENTS_CMD
  export ENSEMBLE_HOST=127.0.0.1 ENSEMBLE_PORT=23000 NODE_ENV=production
  export ENSEMBLE_DATA_DIR="$base/ensemble-data"
  export COLLAB_RUNTIME_ROOT="$base/ensemble-data/runtime"
  export TMUX_TMPDIR="$base/ensemble-tmux"
  export ENSEMBLE_CONFIG="$base/ensemble-data/config.json"
  export ENSEMBLE_AGENTS_CONFIG="$base/ensemble-runtime/agents.json"
  export ENSEMBLE_AGENTS_EXTRA="$base/ensemble-data/agents-extra.json"
  export ENSEMBLE_ALERT_HUB_URL="" ENSEMBLE_MEMORY_URL="disabled-by-opened-chat"
  exec node --import tsx server.ts
}

ensemble_stop() {
  local base="$1" pid="$2"
  # Only called with the supervisor's own child PID, never a PID from the port.
  if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
    if ensemble_owned_listener "$pid" && ensemble_health; then
      # Stop owned teams via the official API before ending the service.
      # Bounded so an upstream hang does not prevent shutting down.
      timeout 8 node --input-type=module -e '
        const base="http://127.0.0.1:23000";
        try {
          const r=await fetch(base+"/api/ensemble/teams",{redirect:"error",signal:AbortSignal.timeout(1500)});
          const data=await r.json();
          const teams=Array.isArray(data.teams)?data.teams:Array.isArray(data)?data:[];
          await Promise.allSettled(teams.filter(t=>t.status==="active"&&typeof t.name==="string"&&t.name.startsWith("opened-chat-")&&/^[A-Za-z0-9_-]{1,100}$/.test(t.id))
            .slice(0,30).map(t=>fetch(base+"/api/ensemble/teams/"+encodeURIComponent(t.id)+"/disband",{method:"POST",redirect:"error",signal:AbortSignal.timeout(5000),headers:{"Content-Type":"application/json"},body:"{}"})))
        }catch{}' >/dev/null 2>&1 || true
    fi
    kill -TERM "$pid" 2>/dev/null || true
    for _ in {1..20}; do kill -0 "$pid" 2>/dev/null || break; sleep .1; done
    # Upstream SIGTERM handlers stop timers but may leave the HTTP server open.
    if kill -0 "$pid" 2>/dev/null; then kill -KILL "$pid" 2>/dev/null || true; fi
    wait "$pid" 2>/dev/null || true
  fi
  # Kill only the dedicated tmux server, not any other user's or owner's sessions.
  if [[ -d "$base/ensemble-tmux" && ! -L "$base/ensemble-tmux" && -O "$base/ensemble-tmux" ]]; then
    (unset TMUX; export TMUX_TMPDIR="$base/ensemble-tmux"; timeout 3 tmux kill-server) >/dev/null 2>&1 || true
  fi
}
