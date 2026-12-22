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

Use the same five tabs in both modes: Chats, Models, Files, Terminal and Settings. Codex projects are directories inside the server workspace.

## Connect your own Codex server

1. Use a dedicated **non-root Linux account**. Allow TCP **8787** only from your device or VPN.
2. Review the [installer](setup.sh), then run this in the server terminal.

```bash
OPENED_IOS=0 bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/setup.sh)"
```

3. Enter the server IP or domain. Keep the terminal open. Copy the entire private link including `#oc1.…` into **Codex**. Complete ChatGPT sign-in if prompted.

**Build for iPhone.** In Codex, open **App builds → xtool** and enable it once. The server downloads Swift and xtool. Place [Xcode 27.1](https://developer.apple.com/download/all/?q=Xcode) in `~/Downloads/Xcode_27.1.xip` for automatic SDK import. Ask Codex to build an unsigned IPA. With trusted HTTPS, Opened Chat opens the result in Feather for signing.

**OpenCode builds.** Enable xtool in **Settings → Integrations → App builds** on the connected Linux server. The app shows setup progress. Ask the OpenCode agent for an unsigned IPA or start a build from the settings screen. Export the downloaded file to Feather from the share sheet.

In Codex, open **Models** to add one custom public HTTPS Responses API endpoint, model ID and API key. The key stays on the server outside the project workspace; requests are billed by that provider. ChatGPT sign-in is still required to connect to the gateway. Custom-provider history is separate. Model reasoning and fast options are shown when the server catalogue advertises them.

> [!IMPORTANT]
> Keep the link private. The paired phone can run commands as the server user. Give each person a separate Linux account and port. Set `GATEWAY_PORT` before starting if needed.

## Inside the app

- **Chats** · Pin recent Codex conversations, dictate a prompt and check remaining usage when reported by the server.
- **Projects** · Pick a working directory, review files and run tests in the terminal.
- **Integrations** · Browse installed plugins and choose GitHub Actions, Codemagic or xtool for builds. Each requires its own setup.
- **Appearance** · Choose system, light or dark mode and customize both accent colors across OpenCode and Codex.

**Workspace and voice.** Both modes share light/dark appearance, language (English, Ukrainian, Russian), model visibility and per-chat model settings. Codex includes project file editing, downloads and a project terminal; direct owner-shell mode requires explicit confirmation. Voice recording and spoken replies are turn-based, with OpenAI, existing speech integrations or local iOS fallback.

**Agent integrations.** On an updated Codex gateway, connect Exa, OpenAI images, Cloudflare or Juice in Settings → Integrations. Start a new chat to register tools. Image tools save new assets in the current project; `hide` suppresses preview, not status or cost. For OpenCode, connect its OpenAI image tool separately. Keys are separate from ChatGPT and provider usage may incur charges.

---

[Linux prerequisites and TLS](Gateway/README.md) · Linux x64 / ARM64 (glibc) · Bash · curl · OpenSSL · flock · tar · gzip · sha256sum · awk · grep
