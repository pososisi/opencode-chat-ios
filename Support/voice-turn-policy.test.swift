import Foundation

@main
struct VoiceTurnPolicyTests {
    static func main() {
        // An indefinitely quiet user never incurs an upstream call, never
        // reaches pause, and never accumulates more than a short local file.
        var detector = VoiceTurnDetector()
        var rotations = 0
        for _ in 0..<1500 {
            let action = detector.sample(level: 0.02, automatic: true)
            if action == .recycleSilence {
                rotations += 1
                detector = VoiceTurnDetector()
            } else {
                assert(action == .keepListening)
            }
        }
        assert(rotations == 4)
        var short = VoiceTurnDetector()
        for _ in 0..<50 { assert(short.sample(level: 0.02, automatic: true) == .keepListening) }
        for _ in 0..<3 { assert(short.sample(level: 0.14, automatic: true) == .keepListening) }
        assert(short.sample(level: 0.02, automatic: true) == .keepListening)
        assert(short.heardSpeech)
        for _ in 0..<10 { assert(short.sample(level: 0.02, automatic: true) == .keepListening) }
        assert(short.sample(level: 0.02, automatic: true) == .finish)
        var manual = VoiceTurnDetector()
        for _ in 0..<6 { assert(manual.sample(level: 0.2, automatic: false) == .keepListening) }
        for _ in 0..<500 { assert(manual.sample(level: 0.01, automatic: false) == .keepListening) }
        assert(manual.heardSpeech)
        assert(manual.sample(level: 0.01, automatic: true) == .finish)
        var boundary = VoiceTurnDetector()
        for _ in 0..<374 { assert(boundary.sample(level: 0.02, automatic: true) == .keepListening) }
        assert(boundary.sample(level: 0.2, automatic: true) == .keepListening)
        assert(boundary.sample(level: 0.26, automatic: true) == .keepListening)
        assert(boundary.sample(level: 0.2, automatic: true) == .keepListening)
        assert(boundary.heardSpeech)
        var noise = VoiceTurnDetector()
        for _ in 0..<374 { assert(noise.sample(level: 0.12, automatic: true) == .keepListening) }
        assert(noise.sample(level: 0.12, automatic: true) == .recycleSilence)
        assert(!noise.heardSpeech)
        let text = "." + String(repeating: "a", count: 1000)
        let chunks = VoiceSpeechText.chunks(text)
        assert(chunks.joined() == text)
        assert(chunks.allSatisfy { !$0.isEmpty && $0.count <= 260 })
        let sentences = String(repeating: "Это короткое предложение, которое читается естественно. ", count: 12).trimmingCharacters(in: .whitespaces)
        let natural = VoiceSpeechText.chunks(sentences)
        assert(natural.joined(separator: " ") == sentences)
        assert(natural.dropLast().allSatisfy { $0.hasSuffix(".") })
        assert(VoiceSpeechText.clean("**Привет** ```code```").contains("Код в чате."))
        print("Voice: idle rollover, short utterance, manual mode, boundary speech, and progressing TTS chunks")
    }
}
