import Foundation

/// Recognition for recordings sent before explicit local VoiceNote records.
/// A caption is never hidden just because it contains "Voice message": callers
/// must independently prove the attachment identity and actual playback source.
enum LegacyVoiceNoteDisplay {
    static func recorderFilename(_ filename: String) -> Bool {
        guard filename.hasPrefix("voice-"), filename.hasSuffix(".m4a") else { return false }
        let id = String(filename.dropFirst("voice-".count).dropLast(".m4a".count))
        return UUID(uuidString: id) != nil && id.count == 36
    }

    /// Only an exact system-generated caption spanning the entire message is
    /// suppressed. Older mixed messages retain their text rather than guessing
    /// which parts were typed and which were transcribed.
    static func isStandaloneCaption(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs = [
            ("Голосовое сообщение", "Расшифровка:", "Расшифровка недоступна; модель может не поддерживать аудио."),
            ("Voice message", "Transcript:", "Transcript unavailable; the model may not support audio."),
            ("Голосове повідомлення", "Розшифрування:", "Розшифрування недоступне; модель може не підтримувати аудіо.")
        ]
        for (label, prefix, unavailable) in pairs {
            if normalized == label + "\n" + unavailable { return true }
            let start = label + "\n" + prefix + " "
            guard normalized.hasPrefix(start) else { continue }
            let remainder = normalized.dropFirst(start.count)
            guard !remainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !remainder.contains("\nUser attached a file in the project:"),
                  !remainder.contains("\n📎 "),
                  !remainder.contains("\n📷 "),
                  !remainder.contains("\n[Opened Chat") else { continue }
            return true
        }
        return false
    }
}
