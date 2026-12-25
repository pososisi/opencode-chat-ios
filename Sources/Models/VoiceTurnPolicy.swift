import Foundation

/// Shared local endpoint detector for a half-duplex conversation.
/// Listening for silence is free and never sends a recording by itself.
struct VoiceTurnDetector {
    enum Action: Equatable {
        case keepListening, finish, recycleSilence, manualLimit
    }

    static let intervalNanoseconds: UInt64 = 80_000_000
    private(set) var heardSpeech = false
    private var noiseFloor = 0.025
    private var onset = 0
    private var onsetMin = 1.0
    private var onsetMax = 0.0
    private var quiet = 0
    private var samples = 0
    private var afterOnset = 0

    mutating func sample(level: Double, automatic: Bool) -> Action {
        let volume = level.isFinite ? min(1, max(0, level)) : 0
        samples += 1
        let threshold = max(0.085, noiseFloor + 0.055)
        let audible = volume >= (heardSpeech ? max(0.06, noiseFloor + 0.035) : threshold)
        if audible {
            quiet = 0
            onset += 1
            onsetMin = min(onsetMin, volume)
            onsetMax = max(onsetMax, volume)
            if onset >= 3 && onsetMax - onsetMin >= 0.025 { heardSpeech = true }
            if !heardSpeech && onset >= 15 {
                // A nearly constant tone (fan/engine/hum) is a new ambient
                // floor, not permission to submit a minute of noise.
                noiseFloor = max(noiseFloor, onsetMax)
                onset = 0
                onsetMin = 1
                onsetMax = 0
            }
        } else {
            // A bounded short utterance can be quiet and almost flat; its
            // return to silence is the evidence, rather than loudness alone.
            if !heardSpeech && onset >= 3 { heardSpeech = true }
            onset = 0
            onsetMin = 1
            onsetMax = 0
            if !heardSpeech { noiseFloor = noiseFloor * 0.92 + volume * 0.08 }
            else { quiet += 1 }
        }

        if heardSpeech { afterOnset += 1 }

        if automatic {
            // About one second of quiet, even for short replies like “да”.
            if heardSpeech && (quiet >= 12 || afterOnset >= 750) { return .finish }
            // Keep auto listening indefinitely by rotating silent local
            // files. Never stop at a waiting screen or transmit silence.
            if !heardSpeech && samples >= 375 && onset == 0 { return .recycleSilence }
        } else if samples >= 7500 {
            // Ten-minute bounded manual capture; don't auto-submit.
            return .manualLimit
        }
        return .keepListening
    }
}

enum VoiceSpeechText {
    static func chunks(_ text: String) -> [String] {
        var result: [String] = []
        var remaining = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while !remaining.isEmpty {
            // Start speaking quickly; subsequent chunks are longer and
            // end at punctuation where possible, preserving natural cadence.
            let maxLength = result.isEmpty ? 145 : 260
            if remaining.count <= maxLength {
                result.append(remaining)
                break
            }
            let limit = remaining.index(remaining.startIndex, offsetBy: maxLength)
            let prefix = remaining[..<limit]
            let minimum = remaining.index(remaining.startIndex, offsetBy: min(35, maxLength - 1))
            let boundaries = remaining[minimum..<limit]
            let punctuation = boundaries.lastIndex(where: { ".!?;:…".contains($0) })
            let cut = punctuation.map { remaining.index(after: $0) }
                ?? prefix.lastIndex(where: { $0.isWhitespace }) ?? limit
            let advancing = cut == remaining.startIndex ? limit : cut
            let chunk = remaining[..<advancing].trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { result.append(chunk) }
            remaining = String(remaining[advancing...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    static func clean(_ rawText: String, fallback: String = "Готово. Подробности в чате.") -> String {
        var text = rawText
        for (pattern, replacement) in [
            ("(?s)```.*?```", " Код в чате. "),
            ("\\[\\[[^\\]]*\\]\\]", " "),
            ("\\[([^\\]]+)\\]\\([^)]+\\)", "$1"),
            ("https?://\\S+", " ссылка "),
            ("(?m)^\\s{0,3}#{1,6}\\s*", ""),
            ("\\s+", " ")
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for mark in ["`", "*", "_", ">"] { text = text.replacingOccurrences(of: mark, with: "") }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = fallback }
        if text.count > 6000 { text = String(text.prefix(6000)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" }
        return text
    }
}
