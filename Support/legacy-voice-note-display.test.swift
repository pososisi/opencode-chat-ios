import Foundation

@main struct LegacyVoiceNoteDisplayTests {
    static func main() {
        let valid = "voice-3e144a3f-bfcc-4889-9041-d869943a8b36.m4a"
        precondition(LegacyVoiceNoteDisplay.recorderFilename(valid))
        precondition(!LegacyVoiceNoteDisplay.recorderFilename("voice-hello.m4a"))
        precondition(!LegacyVoiceNoteDisplay.recorderFilename("../" + valid))
        precondition(!LegacyVoiceNoteDisplay.recorderFilename(valid + ".txt"))
        for caption in ["Голосовое сообщение\nРасшифровка: Привет, как дела у тебя?",
                        "Voice message\nTranscript: Hi there.",
                        "Голосове повідомлення\nРозшифрування: Як справи?",
                        "Voice message\nTranscript unavailable; the model may not support audio."] {
            precondition(LegacyVoiceNoteDisplay.isStandaloneCaption(caption))
            precondition(!LegacyVoiceNoteDisplay.isStandaloneCaption("Typed note\n\n" + caption))
            precondition(!LegacyVoiceNoteDisplay.isStandaloneCaption(caption + "\n📎 report.pdf"))
            precondition(!LegacyVoiceNoteDisplay.isStandaloneCaption(caption + "\nUser attached a file in the project: path"))
        }
        precondition(!LegacyVoiceNoteDisplay.isStandaloneCaption("Voice message"))
        precondition(!LegacyVoiceNoteDisplay.isStandaloneCaption("Voice message\nTranscript: "))
        print("Legacy voice caption recognition passed")
    }
}
