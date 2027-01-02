<p align="center">
  <img src="./Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-60@3x.png" width="104" alt="Opened Chat">
</p>

<h1 align="center">Opened Chat</h1>
<p align="center"><strong>Open vibe coding on iPhone</strong></p>
<p align="center"><strong>English</strong> · <a href="./README.ru.md">Русский</a> · <a href="./README.uk.md">Українська</a></p>
<p align="center"><code>0.9.77 · build 88 · Beta</code> · Native iOS · Self-hosted · SwiftUI · 3 languages</p>

**Your iPhone is the workspace. Your Linux server runs the agents.**

A native SwiftUI client for AI agents on your own server: chats, projects, files, terminal, browser, integrations and iOS builds in one interface.

**Beta status:** six engines in one client. Server compatibility and newly added integrations are still being tested; use a dedicated test environment.

## Engines

| Engine | Purpose |
| --- | --- |
| **OpenCode** | Popular engine for multiple AI model providers. |
| **OpenCode FREE** | Automatic model routing through OmniRoute; includes a free-only coding priority. |
| **Codex** | OpenAI agents with native tools and reasoning controls. |
| **Claude Code** | Anthropic agents and their native capabilities. |
| **Hermes Agent** | Universal agent engine. |
| **Ensemble** | Collective intelligence for complex projects (experimental). |

## What is inside

- **Chats** · Models and API providers (including custom endpoints where supported), reasoning depth where supported, chat history, attachments, process summaries, and voice messages with on-device TinyASR transcription (English, Russian and Ukrainian); send the audio recording or its text.
- **Workspace** · Remote projects under a dedicated work directory, file browser and editor, downloads, terminal and command history.
- **Web and design** · Steel live in-app viewer (one card per session), Exa, Brave, Tavily, Perplexity, Firecrawl, Open UI references and image generation.
- **Tools** · MCP, supported Codex plugins, reusable agent commands, integration requests and owner confirmations.
- **Builds** · GitHub Actions, Codemagic, xtool for unsigned iOS builds, IPA download and Feather signing workflow.
- **Cloud memory** · iCloud Keychain recovery for configured credentials and server profiles; encrypted MEGA backup and restore of supported workspace data and chat history.
- **Native interface** · SwiftUI, Chats / Workspace / Settings, themes, accents, app icons, English, Russian and Ukrainian.
- **Diagnostics** · Engine-specific HTTP status, request durations and shareable logs without credential values.
- **CLI** · 80 catalog entries; 40 installable CLI-Anything tools and Reverse API Engineer. Installation requires owner confirmation and suitable dependencies.
- **Accounts** · Telegram CLI with separate engine-local sessions and encrypted phone/code/2FA sign-in. Live account login still requires device/server verification.

## Run your own server

Linux x64/ARM64 (glibc), a dedicated non-root user, Bash, curl and OpenSSL. Install a compatible OpenCode v2 or the matching engine CLI; configure its account/model provider as needed. Review the setup script before running it.

```bash
# choose: opencode, opencode-free, codex, claude, hermes, ensemble
ENGINE=opencode
script=$(curl -fsS "https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/${ENGINE}-setup.sh") && bash -c "$script" -- start
```

Copy the private connection link into Opened Chat (OpenCode: server address and OPENCODE_PASSWORD). Open the engine port only through a trusted HTTPS proxy, VPN or private network. Do not expose the raw agent API.

Default ports: OpenCode 4096 · Codex 8787 · Claude Code 8788 · Hermes 8789 · Ensemble 8790.

Stop: pass -- stop to the same installer. For gateway updates pass -- restart after active tasks finish; for OpenCode, stop then start.

The Ensemble installer provisions and supervises its pinned upstream service; individual CLI accounts and native team approvals remain separate.

## Build the client

iOS deployment target: 16.0 · SwiftUI · XcodeGen · Codemagic. The CI workflow produces an unsigned IPA; signing is separate.

Voice models: run `bash Support/fetch-tinyasr-models.sh` and `bash Support/prepare-supertonic-package.sh` before generating the Xcode project. TinyASR is bundled; the optional Supertonic 3 voice model (~401 MB) is downloaded only from its integration settings. Apple voices need no API key. Azure Speech F0 has a limited free quota; cloud provider use may incur charges. Reply synthesis uses the last selected voice, falling back to enabled, language-compatible providers in priority order if unavailable or a request fails. Providers can be enabled independently; the chat Voice menu only shows enabled, configured voices.

[Server setup, TLS and troubleshooting](Gateway/README.md) · [CI workflow](codemagic.yaml) · [Xcode project spec](project.yml)

**Your server, your accounts.** Provider usage can incur charges. A direct shell runs with the server user’s permissions; use a dedicated account, protect pairing links and avoid storing secrets in project files.
