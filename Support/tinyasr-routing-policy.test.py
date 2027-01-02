"""Native language routing: same per-segment acoustic decisions in both paths."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
rec = (root / "Sources/Stores/VoiceMessageRecorder.swift").read_text()
detector = (root / "Sources/Models/TinyASRLocalLanguageDetector.swift").read_text()
router = (root / "Sources/Models/TinyASRAutomaticLanguage.swift").read_text()
settings = (root / "Sources/Views/VoiceSettingsView.swift").read_text()
assets = (root / "Support/fetch-tinyasr-models.sh").read_text()
assert 'case automatic = "auto", ru, uk, en' in rec
assert 'selection: $voiceLanguage' in settings
for language in ("ru", "uk", "en"):
    assert f'("{language}",' in settings
assert 'language: VoiceMessageLanguage.current.code' in rec
assert 'if language == VoiceMessageLanguage.automatic.rawValue' in rec
assert 'recognizer = try model.makeStreamingRecognizer(language: language)' in rec
assert 'try languageRouter.append(samples, detect: languageDetector.detect)' in rec
assert 'try languageRouter.finish(detect: languageDetector.detect)' in rec
assert 'try model.makeStreamingRecognizer(language: segment.language)' in rec
assert 'try model.makeFileRecognizer(language: segment.language)' in rec
assert 'var fileRecognizer = automatic ? nil : try model.makeFileRecognizer(language: language)' in rec
assert 'try feed(router.append(samples, detect: detector.detect))' in rec
assert 'try feed(router.finish(detect: detector.detect))' in rec
assert 'Set(TinyASRAutomaticLanguage.supported).isSubset(of: Set(model.languages.map' in rec
assert 'tinylid_speech(model' in detector and 'tinylid_predict_parallel(model' in detector
assert 'tinylid_detect(model' not in detector and 'tinylid_restrict(model' not in detector
assert 'runnerUpProbability' in detector and 'globalTopProbability' in detector and 'speechSamples' in detector
assert 'maxProbeSamples = 96_000' in router
assert 'let combined = first + samples' in router and 'try observe(combined)' in router
assert 'Locale' not in detector and 'Locale' not in router and 'URLSession' not in detector
assert '78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69' in assets
assert 'fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc' in assets
print("Identical native acoustic router for live/final; explicit RU/UK/EN bypass; exact model asset identity; no cloud transcription or locale bias.")
