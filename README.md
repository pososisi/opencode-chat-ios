<p align="center">
  <img src="./Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-60@3x.png" width="88" alt="Opened Chat">
</p>

<h1 align="center">Opened Chat</h1>
<p align="center"><strong>Open vibe coding on iPhone</strong></p>
<p align="center">
  <strong>English</strong> · <a href="./README.ru.md">Русский</a> · <a href="./README.uk.md">Українська</a>
</p>

---

**Describe the change on your iPhone. Let your server do the work.**

Ask your agent to fix a layout, inspect the edits in the project files, then run the tests from the same phone. Your project stays on the machine you connect to.

## Choose your workspace

| Mode | What you can do |
| --- | --- |
| **OpenCode** | Connect by address and password or a pairing link. Switch projects, providers and models. |
| **Codex** | Resume chats, choose a GPT model and reasoning effort, inspect files and use the terminal. |

The same three tabs work across engines: Chats, Workspace (Files / Terminal), and Settings. Models are available from Chats. Projects start in the server workspace.

## Connect your own Codex server

1. Use a dedicated **non-root Linux account**. Allow TCP **8787** only from your device or VPN.
2. Review the [installer](codex-setup.sh), then run this in the server terminal.

```bash
bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/codex-setup.sh)"
```

3. Enter the server IP or domain. The server runs in the background. Copy the entire private link including `#oc1.…` into **Codex**. Complete ChatGPT sign-in if prompted.

**Updating an existing gateway.** Run the same installer with `-- restart` from the server terminal (same Linux user), after finishing any active tasks. Without this argument, a running gateway may remain on the old version. No new pairing is needed if the address and keys stay the same.

```bash
bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/codex-setup.sh)" -- restart
```

**Other engines.** After installing and configuring the official Claude Code or Hermes Agent CLI, use its [one-command launcher and instructions](Gateway/README.md#одной-командой-для-каждого-движка).

**Build for iPhone.** Open Settings → Integrations → Development & builds → xtool to check or confirm installation, or ask the agent in a chat. Confirm each build on the project-scoped chat card. Place [Xcode 27.1](https://developer.apple.com/download/all/?q=Xcode) in `~/Downloads/Xcode_27.1.xip` on the server and repeat installation to import the SDK.

**Build results.** The chat card shows build status, logs and downloads. Export the downloaded IPA to Feather for signing; with trusted HTTPS, Codex also offers a direct Feather button.

In Codex, open **Models** to add custom public HTTPS Responses API endpoints, model ID and API key. The key stays on the server outside the project workspace; requests are billed by that provider. ChatGPT sign-in is still required to connect to the gateway. Custom-provider history is separate. Model reasoning and fast options are shown when the server catalogue advertises them.

> [!IMPORTANT]
> Keep the link private. The paired phone can run commands as the server user. Give each person a separate Linux account and port. Set `GATEWAY_PORT` before starting if needed.

## Inside the app

- **Chats** · Pin recent Codex conversations, dictate a prompt and check remaining usage when reported by the server.
- **Projects** · Pick a working directory, review files and run tests in the terminal.
- **Integrations** · Browse plugins and configure GitHub Actions or Codemagic. Check and install xtool directly in settings; builds are confirmed in the chat.
- **Appearance** · Choose system, light or dark mode and customize both accent colors across OpenCode and Codex.

**Diagnostics.** Settings → Logs includes request status, HTTP codes and timings for all four engines. Local history is limited to 125 entries per engine with filtering, clearing and sharing. Updated Codex, Claude and Hermes gateways expose up to 200 recent server request summaries to a paired device. The logs exclude URLs, keys, prompts, paths and raw error contents. Re-run the engine installer to enable the new gateway summary and menu receipts.

**Agent menus.** The agent can propose supported integration settings and existing Codex/OpenCode plugin settings. Opening settings and subsequent actions require owner consent. Closing a settings screen records observed connectivity status in that chat, not credentials or proof of API health; Codex/Claude/Hermes receive it on the next turn.

**Workspace and voice.** Both modes share light/dark appearance, language (English, Ukrainian, Russian), model visibility and per-chat model settings. Codex includes project file editing, downloads and a project terminal; direct owner-shell mode requires explicit confirmation. Voice recording and spoken replies are turn-based, with OpenAI, existing speech integrations or local iOS fallback.

**Agent integrations.** On an updated Codex gateway, connect Exa, OpenAI images, Cloudflare or Juice in Settings → Integrations. Start a new chat to register tools. Image tools save new assets in the current project; `hide` suppresses preview, not status or cost. For OpenCode, connect its OpenAI image tool separately. Keys are separate from ChatGPT and provider usage may incur charges.

---

[Linux prerequisites and TLS](Gateway/README.md) · Linux x64 / ARM64 (glibc) · Bash · curl · OpenSSL · flock · tar · gzip · sha256sum · awk · grep


**Experimental Ensemble.** Use an already configured, loopback-only Ensemble server on a dedicated non-root Linux account. Then run the integrity-checked [Ensemble installer](ensemble-setup.sh). Team presets reflect the explicitly configured server roster; a native run requires server opt-in and separate confirmation in the app. Individual model authentication and tool permissions remain server-side; Hermes as an Ensemble participant is not verified.
