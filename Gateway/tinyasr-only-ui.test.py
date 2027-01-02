"""Voice settings expose only local recognition and independent synthesis."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(name): return (root / "Sources" / "Views" / name).read_text()
settings = read("VoiceSettingsView.swift")
assert '.pickerStyle(.segmented)' not in settings
assert "clientRow(" not in settings and "clientProvider" not in settings
assert "tinyASRSection" in settings and "private var agentSection" in settings
assert "showTinyASR = true" in settings and "TinyASRVoiceSettings()" in settings
assert '("auto", t("Авто · RU / UK / EN", "Auto · RU / UK / EN", "Авто · RU / UK / EN"))' in settings
assert "Язык приложения" not in settings
for name in ["system","supertonic","voiceStudio","azureSpeech","elevenLabs","openAI","groq","speechmatics","deepgram"]:
    assert f"agentRow(.{name}," in settings
assert "AssemblyAI" not in settings
for name in ("VoiceSettingsView", "OpenAIVoiceSettings", "GroqSettingsView", "SpeechmaticsSettingsView",
             "DeepgramSettingsView", "VoiceStudioSettings", "AssemblyAIVoiceSettings"):
    text = read(name + ".swift")
    for blocked in ("ClientVoiceServiceChoice", "clientProvider =", "clientRow(", "recognitionSection", "groqTranscriptionModel", "deepgramLanguage", "speechmaticsLanguage", "sttSection", "VoiceStudioPreferences.authorize(tts: false"):
        assert blocked not in text, (name, blocked)
legacy = read("AssemblyAIVoiceSettings.swift")
assert "KeychainStore" not in legacy and "AssemblyAIClient" not in legacy
studio = read("VoiceStudioSettings.swift")
assert "VoiceStudioPreferences.authorize(tts: true" in studio
assert "VoiceStudioPreferences.select(ttsModel: tts, voiceID: voice, sttModel: stt" in studio # preserve old settings, not a new STT UI
print("TinyASR-only voice UI: single TTS section, language-only TinyASR, no remote STT selectors, preserved keys")
