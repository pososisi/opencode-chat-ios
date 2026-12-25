import Foundation

/// Local-only bootstrap for the pinned upstream CLI. No secret is passed on
/// the command line, printed to the shell, or sent to third-party providers.
enum OmniRouteBootstrap {
    static let endpoint = "http://127.0.0.1:20128/v1"
    static let script = #"""
    const fs = require("node:fs"), path = require("node:path"), crypto = require("node:crypto");
    const net = require("node:net"), { spawnSync } = require("node:child_process");
    const home = process.env.HOME, root = path.join(home, ".opened-chat");
    const state = path.join(root, "omniroute-data"), cli = path.join(root, "omniroute/node_modules/.bin/omniroute");
    const origin = "http://127.0.0.1:20128", port = 20128;
    const uid = process.getuid();
    function privateDir(p) {
      if (!fs.existsSync(p)) fs.mkdirSync(p, { mode: 0o700 });
      const s = fs.lstatSync(p);
      if (!s.isDirectory() || s.uid !== uid || fs.realpathSync(p) !== p || (s.mode & 0o077)) throw Error("Unsafe OmniRoute directory");
    }
    function privateRead(p) {
      const s = fs.lstatSync(p);
      if (!s.isFile() || s.uid !== uid || (s.mode & 0o077)) throw Error("Unsafe OmniRoute state");
      return fs.readFileSync(p, "utf8");
    }
    function privateWrite(p, value) {
      const tmp = p + "." + crypto.randomBytes(12).toString("hex");
      fs.writeFileSync(tmp, value, { mode: 0o600, flag: "wx" });
      try { fs.renameSync(tmp, p); } finally { if (fs.existsSync(tmp)) fs.unlinkSync(tmp); }
    }
    function secret(name) {
      const p = path.join(state, name);
      if (!fs.existsSync(p)) privateWrite(p, crypto.randomBytes(32).toString("hex"));
      const v = privateRead(p).trim();
      if (!/^[a-f0-9]{64}$/.test(v)) throw Error("Invalid OmniRoute state");
      return v;
    }
    const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
    function portOpen() {
      return new Promise(resolve => {
        const conn = net.connect({ host: "127.0.0.1", port });
        conn.setTimeout(1000);
        const finish = result => { conn.destroy(); resolve(result); };
        conn.once("connect", () => finish(true));
        conn.once("error", () => finish(false)); conn.once("timeout", () => finish(false));
      });
    }
    // Never send the generated credentials to an unrelated listener, even on
    // localhost. Check the actual Linux socket owner and the instance marker.
    function ownsListener(marker) {
      const suffix = ":" + port.toString(16).toUpperCase().padStart(4, "0");
      const rows = fs.readFileSync("/proc/net/tcp", "utf8").trim().split("\n").slice(1)
        .map(l => l.trim().split(/\s+/)).filter(a => a[1].endsWith(suffix) && a[3] === "0A");
      if (!rows.length || rows.some(a => a[1] !== "0100007F" + suffix)) return false;
      const sockets = new Set(rows.map(a => "socket:[" + a[9] + "]"));
      for (const id of fs.readdirSync("/proc").filter(x => /^\d+$/.test(x))) {
        try {
          const env = fs.readFileSync("/proc/" + id + "/environ", "utf8").split("\0");
          if (!env.includes("OPENED_OMNIROUTE_INSTANCE=" + marker)) continue;
          for (const fd of fs.readdirSync("/proc/" + id + "/fd")) {
            try { sockets.delete(fs.readlinkSync("/proc/" + id + "/fd/" + fd)); } catch {}
          }
        } catch {}
      }
      return sockets.size === 0;
    }
    async function request(route, options = {}) {
      return fetch(origin + route, { ...options, redirect: "error", signal: AbortSignal.timeout(12000) });
    }
    async function catalog(key) {
      const response = await request("/v1/models", { headers: { Authorization: "Bearer " + key } });
      if (response.status === 401 || response.status === 403) return null;
      if (!response.ok) throw Error("OmniRoute catalog unavailable");
      const body = await response.json();
      if (!Array.isArray(body.data)) throw Error("Invalid OmniRoute catalog");
      return body.data.map(m => m.id);
    }
    async function managementCookie(password) {
      const login = await request("/api/auth/login", { method: "POST",
        headers: { "Content-Type": "application/json" }, body: JSON.stringify({ password }) });
      if (!login.ok || !(await login.json()).success) throw Error("OmniRoute management login failed");
      const cookie = login.headers.getSetCookie().map(x => x.split(";")[0]).find(x => x.startsWith("auth_token="));
      if (!cookie) throw Error("OmniRoute login has no session");
      return cookie;
    }
    function connection(item) {
      if (!item || typeof item.id !== "string" || typeof item.provider !== "string") throw Error("Invalid provider receipt");
      return { id: item.id, provider: item.provider, name: item.name || item.provider,
        active: item.isActive === true, status: item.testStatus || null };
    }
    async function manage(password, mode, arg, more) {
      const cookie = await managementCookie(password);
      const headers = { "Content-Type": "application/json", Cookie: cookie };
      if (mode === "list") {
        const r = await request("/api/providers", { headers });
        if (!r.ok) throw Error("OmniRoute provider list unavailable");
        const body = await r.json();
        if (!Array.isArray(body.connections)) throw Error("Invalid provider list");
        process.stdout.write(JSON.stringify(body.connections.map(connection)));
      } else if (mode === "add") {
        if (!/^[a-z0-9-]{1,90}$/.test(arg) || !/^[a-f0-9-]{36}$/.test(more)) throw Error("Invalid provider input");
        const staging = path.join(state, "opened-input-" + more);
        let key;
        try { key = privateRead(staging); } finally { try { fs.unlinkSync(staging); } catch {} }
        if (!key || key.length > 16384 || /\s/.test(key)) throw Error("Invalid provider key");
        // The official create route validates the connection asynchronously.
        // The user explicitly authorizes that upstream check when saving.
        const r = await request("/api/providers", { method:"POST", headers,
          body: JSON.stringify({ provider: arg, apiKey: key, name: "Opened Chat " + more.slice(0, 8), allowOverwrite:false }) });
        if (r.status !== 201) throw Error("OmniRoute could not add the provider");
        process.stdout.write(JSON.stringify(connection((await r.json()).connection)));
      } else if (mode === "fill") {
        const connections = await request("/api/providers", { headers });
        if (!connections.ok) throw Error("OmniRoute provider list unavailable");
        const active = new Set((await connections.json()).connections.filter(c => c.isActive === true).map(c => c.provider));
        const key = JSON.parse(privateRead(path.join(state,"opened-client.json"))).key;
        const available = await request("/v1/models?prefix=canonical&kind=chat&capability=tool_calling",
          { headers: { Authorization: "Bearer " + key } });
        if (!available.ok) throw Error("OmniRoute catalog unavailable");
        const data = (await available.json()).data;
        if (!Array.isArray(data)) throw Error("Invalid OmniRoute catalog");
        const models = [...new Set(data.filter(m => typeof m.id === "string" && m.id.includes("/") &&
          active.has(m.id.split("/")[0]) && m.pricing && m.pricing.prompt === "0" && m.pricing.completion === "0")
          .map(m => m.id))].slice(0, 30);
        if (!models.length) throw Error("No confirmed free tool-capable models");
        const combos = await request("/api/combos", { headers });
        if (!combos.ok) throw Error("OmniRoute combo list unavailable");
        const existing = (await combos.json()).combos.find(c => c.name === "opened-free-fill");
        const description = "Managed by Opened Chat FREE";
        if (existing && existing.description !== description) throw Error("Existing fill-first combo belongs to the owner");
        const payload = { name:"opened-free-fill", description, strategy:"fill-first", models };
        const target = "/api/combos" + (existing ? "/" + encodeURIComponent(existing.id) : "");
        const saved = await request(target, { method: existing ? "PUT" : "POST", headers, body:JSON.stringify(payload) });
        if (!saved.ok) throw Error("OmniRoute could not configure fill-first");
        process.stdout.write("OK");
      } else if (mode === "delete") {
        if (!/^[a-zA-Z0-9_-]{1,160}$/.test(arg)) throw Error("Invalid provider ID");
        const r = await request("/api/providers/" + encodeURIComponent(arg), { method:"DELETE", headers });
        if (!r.ok) throw Error("OmniRoute could not disconnect the provider");
        process.stdout.write("OK");
      } else throw Error("Invalid management request");
    }
    (async () => {
      try {
        process.umask(0o077);
        privateDir(root); privateDir(state);
        const marker = secret("opened-instance"), password = secret("opened-admin");
        const [mode, arg, more] = process.argv.slice(1);
        if (mode) {
          if (!(await portOpen()) || !ownsListener(marker)) throw Error("OmniRoute is not running");
          await manage(password, mode, arg, more);
          return;
        }
        const jwt = secret("opened-jwt"), apiSecret = secret("opened-api-secret");
        if (await portOpen()) {
          if (!ownsListener(marker)) throw Error("Port 20128 is occupied by a different service");
        } else {
          const env = { HOME: home, PATH: path.dirname(process.execPath) + ":" + process.env.PATH, LANG: process.env.LANG || "C.UTF-8",
            NODE_ENV: "production", DATA_DIR: state, OMNIROUTE_SERVER_HOST: "127.0.0.1",
            API_PORT: String(port), DASHBOARD_PORT: String(port), PORT: String(port),
            REQUIRE_API_KEY: "true", INITIAL_PASSWORD: password, JWT_SECRET: jwt, API_KEY_SECRET: apiSecret,
            OPENED_OMNIROUTE_INSTANCE: marker, AUTH_COOKIE_SECURE: "false", OMNIROUTE_AUTO_FREE_FALLBACK_TO_FULL_POOL: "false" };
          const run = spawnSync(cli, ["serve", "--port", String(port), "--daemon", "--no-open", "--no-tray"],
            { cwd: state, env, stdio: "ignore", timeout: 90000 });
          if (run.status !== 0) throw Error("OmniRoute daemon failed to start");
          let running = false;
          for (let i = 0; i < 120; i++) {
            if (await portOpen() && ownsListener(marker)) {
              try { const r = await request("/api/settings/require-login"); if (r.ok) { running = true; break; } } catch {}
            }
            await sleep(500);
          }
          if (!running) throw Error("OmniRoute did not become ready");
        }
        const file = path.join(state, "opened-client.json");
        let key = null, ids = null;
        if (fs.existsSync(file)) {
          const entry = JSON.parse(privateRead(file));
          if (typeof entry.key !== "string" || !entry.key) throw Error("Invalid OmniRoute client state");
          key = entry.key;
          ids = await catalog(key);
          // Do not silently replace an owner-revoked key.
          if (ids === null) throw Error("OmniRoute client key was revoked");
        } else {
          // Bootstrap management session via the documented password route.
          const cookie = await managementCookie(password);
          const created = await request("/api/keys", { method: "POST", headers: { "Content-Type": "application/json", Cookie: cookie },
            body: JSON.stringify({ name: "Opened Chat FREE", noLog: true }) });
          if (created.status !== 201) throw Error("OmniRoute client key creation failed");
          const entry = await created.json();
          if (typeof entry.key !== "string" || !entry.key || /\s/.test(entry.key)) throw Error("Invalid generated key");
          key = entry.key;
          // Save the one-time returned key before probing, to avoid duplicate keys on a retry.
          privateWrite(file, JSON.stringify({ key }));
          ids = await catalog(key);
          if (ids === null) throw Error("Generated OmniRoute key did not authenticate");
        }
        // Output only a path, never credentials. No inference request is made.
        process.stdout.write(file);
      } catch (e) {
        const safe = ["Port 20128 is occupied by a different service", "OmniRoute daemon failed to start",
          "OmniRoute did not become ready", "OmniRoute management login failed", "OmniRoute client key creation failed",
          "OmniRoute client key was revoked", "Generated OmniRoute key did not authenticate",
          "OmniRoute is not running", "OmniRoute provider list unavailable", "OmniRoute could not add the provider", "OmniRoute could not disconnect the provider", "No confirmed free tool-capable models", "Existing fill-first combo belongs to the owner", "OmniRoute could not configure fill-first"];
        process.stderr.write(safe.includes(e.message) ? e.message : "OmniRoute bootstrap failed");
        process.exitCode = 1;
      }
    })();
    """#
}
