import Foundation

enum BrowserDevelopmentCLI: String, CaseIterable {
    case playwright = "playwright-cli", chrome = "chrome-devtools"
    var title: String { self == .playwright ? "Playwright CLI" : "Chrome DevTools" }
    var package: String { self == .playwright ? "@playwright/cli" : "chrome-devtools-mcp" }
    var version: String { self == .playwright ? "0.1.27" : "1.17.0" }
    var executable: String { self == .playwright ? "playwright-cli" : "chrome-devtools" }
    var entry: String { self == .playwright ? "playwright-cli.js" : "./out/Default/gen/src/bin/chrome-devtools.js" }
    var tarball: String { self == .playwright ? "https://registry.npmjs.org/@playwright/cli/-/cli-0.1.27.tgz" : "https://registry.npmjs.org/chrome-devtools-mcp/-/chrome-devtools-mcp-1.17.0.tgz" }
    var integrity: String {
        self == .playwright ? "sha512-DME+yOl1kdojXje+0sOSUUNaH+/tcRD2mfOCpvS1S0vgRf+UMuq4u8phMCUUNLcfEk/S1e+Ho47S8y4OUgFm5Q==" : "sha512-ak40ip3Q5hp9U45Dta4nKM1rmG1PhKO66JoQvR1jCdfqK8m/HWPxEhXC9LZT4VVenAUkNjkfnYCjrisX53rHPg=="
    }
    var nodeRequirement: String { self == .playwright ? "Node.js 20+" : "Node.js 20.19+ / 22.12+ / 23+" }
    var license: String { self == .playwright ? "Apache-2.0" : "BSD-3-Clause (npm)" }
    var source: String { self == .playwright ? "https://github.com/microsoft/playwright-cli" : "https://github.com/ChromeDevTools/chrome-devtools-mcp" }
    var relativeRoot: String { ".local/share/openedchat/browser-development/" + rawValue }
    var executablePath: String { "$HOME/.local/share/openedchat/integration-isolator.py" }
    private var profileKind: String { self == .playwright ? "playwright" : "chrome" }
    private var nodeCheck: String {
        self == .playwright ? "const [a]=process.versions.node.split('.').map(Number);process.exit(a>=20?0:1)" : "const [a,b]=process.versions.node.split('.').map(Number);process.exit((a===20&&b>=19)||(a===22&&b>=12)||a>=23?0:1)"
    }
    private var marker: String { package + "@" + version + " " + integrity }
    private func q(_ value: String) -> String { CLIHubCatalog.quote(value) }
    private var verify: String {
        // Read package metadata only; never invoke/import the installed CLI.
        let code = "const fs=require('node:fs'),p=require('node:path');const [root,n,v,b,e]=process.argv.slice(1);const pkg=p.join(root,'node_modules',n);const m=JSON.parse(fs.readFileSync(p.join(pkg,'package.json'),'utf8'));if(m.name!==n||m.version!==v||!m.bin||m.bin[b]!==e)process.exit(1);const target=p.join(pkg,e),normal=p.join(root,'node_modules','.bin',b),parked=normal+'.opened-disabled';const link=fs.existsSync(normal)?normal:parked;if(fs.existsSync(normal)&&fs.existsSync(parked))process.exit(1);if(fs.realpathSync(pkg)!==pkg||!fs.statSync(target).isFile()||fs.realpathSync(target)!==target||fs.realpathSync(link)!==target)process.exit(1);fs.accessSync(target,fs.constants.X_OK)"
        return "env -u NODE_OPTIONS -u NODE_PATH \"$node_path\" -e " + q(code) + " \"$target\" " + [package,version,executable,entry].map(q).joined(separator:" ")
    }
    func probeScript(engine: String) -> String {
        """
        profile="$HOME/.local/share/openedchat/host-profile.py"
        printf 'OPENED_BROWSER_CLI_OS=%s\\n' "$(/usr/bin/python3 -I "$profile" field os || echo unknown)"
        target="$HOME/\(relativeRoot)"
        node_path=""
        if [ -f "$target/.opened-node-path" ] && [ ! -L "$target/.opened-node-path" ]; then
          pair=$(/usr/bin/python3 -I "$profile" node \(profileKind) \(engine) --selected "$(cat "$target/.opened-node-path")") || pair=""
        else
          pair=$(/usr/bin/python3 -I "$profile" node \(profileKind) \(engine)) || pair=""
        fi
        if [ -n "$pair" ]; then
          node_path=$(printf '%s\\n' "$pair" | sed -n '1p')
          echo OPENED_BROWSER_CLI_NODE=1
          echo OPENED_BROWSER_CLI_NPM=1
        fi
        if command -v curl >/dev/null 2>&1; then echo OPENED_BROWSER_CLI_CURL=1; fi
        if [ -d "$target" ] && [ ! -L "$target" ] && [ -O "$target" ] && [ "$(realpath -e -- "$target")" = "$target" ] && [ -f "$target/.opened-ready" ] && [ ! -L "$target/.opened-ready" ] && [ "$(cat "$target/.opened-ready")" = \(q(marker)) ] && \(verify) >/dev/null 2>&1; then echo OPENED_BROWSER_CLI_INSTALLED=1; fi
        state=$(/usr/bin/python3 -I "$HOME/.local/share/openedchat/integration-isolator.py" status \(engine) \(rawValue)) || exit 1
        printf '%s\\n' "$state"
        echo OPENED_BROWSER_CLI_PROBE_OK
        """
    }
    func installScript(engine: String) -> String {
        let hashCheck = "const fs=require('node:fs'),c=require('node:crypto');const [file,expected]=process.argv.slice(1);const bytes=fs.readFileSync(file);if(bytes.length>50000000||'sha512-'+c.createHash('sha512').update(bytes).digest('base64')!==expected)process.exit(1)"
        return """
        set -eu
        profile="$HOME/.local/share/openedchat/host-profile.py"
        pair=$(/usr/bin/python3 -I "$profile" node \(profileKind) \(engine) --verify)
        node_path=$(printf '%s\\n' "$pair" | sed -n '1p')
        npm_path=$(printf '%s\\n' "$pair" | sed -n '2p')
        command -v curl >/dev/null
        umask 077
        manager="$HOME/.local/share/openedchat/integration-isolator.py"
        /usr/bin/python3 -I "$manager" status \(engine) \(rawValue) >/dev/null
        base="$HOME/.local/share/openedchat/browser-development"
        mkdir -p -- "$base"
        [ ! -L "$base" ] && [ -O "$base" ] && [ "$(realpath -e -- "$base")" = "$base" ] || exit 1
        target="$base/\(rawValue)"
        lock="$base/.\(rawValue).lock"
        mkdir -- "$lock" || { echo 'Installation already running; check status'; exit 1; }
        trap 'rmdir -- "$lock"' EXIT
        trap 'exit 130' INT TERM
        [ ! -L "$target" ] || exit 1
        if [ -e "$target" ]; then
          [ -d "$target" ] && [ -O "$target" ] && [ "$(realpath -e -- "$target")" = "$target" ] && [ -f "$target/.opened-managed" ] && [ ! -L "$target/.opened-managed" ] && [ "$(cat "$target/.opened-managed")" = \(q(marker)) ] || { echo 'Existing unmanaged folder; inspect manually'; exit 1; }
        else
          mkdir -- "$target"
          (set -C; printf '%s\\n' \(q(marker)) > "$target/.opened-managed")
        fi
        [ ! -L "$target/node_modules" ] || { echo 'Unexpected dependency link'; exit 1; }
        if [ -e "$target/node_modules" ]; then [ -d "$target/node_modules" ] && [ -O "$target/node_modules" ] || exit 1; fi
        stage=$(mktemp -d "$target/.download.XXXXXXXX")
        # Fresh scoped prefix and home; do not inherit project npm configuration, token, or global prefix.
        trap 'rm -rf -- "$stage"; rmdir -- "$lock"' EXIT
        mkdir -- "$stage/home" "$stage/install"
        : > "$stage/home/user.npmrc"; : > "$stage/home/global.npmrc"
        cd "$stage/install"
        printf '%s' '{"name":"opened-browser-dev","version":"1.0.0","private":true}' > package.json
        curl -q --fail --silent --show-error --proto '=https' --max-time 120 --max-filesize 50000000 --output "$stage/package.tgz" \(q(tarball))
        env -u NODE_OPTIONS -u NODE_PATH "$node_path" -e \(q(hashCheck)) "$stage/package.tgz" \(q(integrity))
        /usr/bin/python3 -I "$manager" stage \(engine) \(rawValue) --stage "$stage" -- "$node_path" "$npm_path" --userconfig "$stage/home/user.npmrc" --globalconfig "$stage/home/global.npmrc" --registry https://registry.npmjs.org --cache "$stage/home/.npm" --prefix "$stage/install" --ignore-scripts --no-audit --no-fund --no-update-notifier install --no-save --package-lock=false "$stage/package.tgz"
        (target="$stage/install"; \(verify))
        if [ -e "$target/node_modules" ]; then mv -- "$target/node_modules" "$stage/old-node_modules"; fi
        if ! mv -- "$stage/install/node_modules" "$target/node_modules"; then
          if [ -d "$stage/old-node_modules" ]; then mv -- "$stage/old-node_modules" "$target/node_modules"; fi
          exit 1
        fi
        \(verify)
        printf '%s\\n' \(q(marker)) > "$target/.opened-ready"
        printf '%s\\n' "$node_path" > "$stage/node-path"
        mv -Tf -- "$stage/node-path" "$target/.opened-node-path"
        echo OPENED_BROWSER_CLI_INSTALLED=1
        du -sk "$target/node_modules" 2>/dev/null | awk '{print "OPENED_BROWSER_CLI_KIB=" $1}' || true
        """
    }
    func command(_ script: String) -> String { CLIHubCatalog.shell(script) }
}
