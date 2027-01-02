#!/usr/bin/env python3
from pathlib import Path
r = Path(__file__).resolve().parents[1]
def read(name): return (r / name).read_text()
settings = read('Sources/Views/VoiceSettingsView.swift')
ui = read('Sources/Views/VoiceStudioSettings.swift')
store = read('Sources/Stores/VoiceStudioPreferences.swift')
transport = read('Sources/Network/VoiceStudioClient.swift')
keychain = read('Sources/Network/KeychainStore.swift')
menu = read('Sources/Views/OpenedMenuEvidence.swift')
assert 'clientRow(.voiceStudio,' not in settings and 'agentRow(.voiceStudio,' in settings
assert 'VoiceStudioPreferences.authorize(tts: false' not in settings + ui and 'VoiceStudioPreferences.authorize(tts: true' in settings and 'VoiceStudioPreferences.authorize(tts: true' in ui
assert 'store.selectAgentVoice(.voiceStudio)' not in ui and 'value.ttsReady && !value.ttsAuthorized' in ui
assert 'target.configuration.endpoint' in ui and 'Разрешить передачу текста серверу' in ui
assert 'VoiceStudioPreferences.isCurrent(target)' in ui and 'sttSection' not in ui
assert 'case "voicestudio": VoiceStudioSettings()' in read('Sources/Views/CodexIntegrations.swift')
assert 'store.agentVoiceReady(.voiceStudio)' in menu and 'sttAuthorized' not in menu and '.credentialFingerprint' not in menu
assert 'opened.voicestudio.credentials.configuration' in keychain.split('static func save(',1)[0]
assert 'name == "opened.voicestudio.credentials.configuration"' in keychain
shared = keychain.split('enum SharedIntegrationCredentials',1)[1].split('static func suppressionSlot',1)[0]
assert 'voicestudio' not in shared
assert 'KeychainStore.save(' in store and 'static func authorize(tts:' in store and 'read()?.snapshot == expected' in store
assert 'sameCredentials && original?.ttsAuthorized == true' in store and 'sameCredentials && original?.sttAuthorized == true' in store
assert 'original.configuration.endpoint == endpoint' in store
assert 'https' in transport and 'completionHandler(nil)' in transport
assert 'https://voice.example.com' in ui and 'onTrustBoundaryChanged:' in ui
assert 'VoiceStudioPreferences.verify(' in ui and 'VoiceStudioPreferences.disconnect(expected:' in ui
assert 'voicestudio' in read('Sources/Models/OpenedMenuRequest.swift') and 'voicestudio' in read('Gateway/agent-instructions.mjs')
assert '/v1/audio/speech' not in read('Gateway/agent-instructions.mjs')
print('VoiceStudio integration: shared UI, explicit synthesis + origin consent, atomic device-bound key, authenticated discovery, coarse status; no voice endpoint or credentials in agent tools')
