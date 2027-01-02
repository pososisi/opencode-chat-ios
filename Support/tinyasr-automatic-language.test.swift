import Foundation

@main
enum TinyASRAutomaticLanguageTests {
    static func main() throws {
        let size = TinyASRAutomaticLanguage.windowSamples
        typealias Observation = TinyASRAutomaticLanguage.Observation
        typealias Segment = TinyASRAutomaticLanguage.Segment
        func pcm(_ value: Float, _ count: Int = size) -> [Float] { Array(repeating: value, count: count) }
        func detect(_ samples: [Float]) -> Observation? {
            let speech = min(samples.count, 32_000)
            switch samples.first {
            case 1: return .init(language: "en", probability: 0.95, speechSamples: speech)
            case 2: return .init(language: "ru", probability: 0.95, speechSamples: speech)
            case 3: return .init(language: "uk", probability: 0.70, speechSamples: speech)
            case 4: return .init(language: "en", probability: 0.35, speechSamples: speech)
            case 5: return .init(language: "de", probability: 0.99, speechSamples: speech) // unsupported
            default: return nil
            }
        }
        var state = TinyASRAutomaticLanguage()
        var segments: [Segment] = []
        // Chunk fragmentation must not alter language identification windows.
        segments += state.append(pcm(1, size / 4), detect: detect)
        precondition(segments.isEmpty)
        segments += state.append(pcm(1, size * 3 / 4), detect: detect)
        precondition(segments.map(\.language) == ["en"])
        segments += state.append(pcm(2), detect: detect)
        precondition(segments.map(\.language) == ["en", "ru"])
        segments += state.append(pcm(3), detect: detect)
        precondition(segments.count == 2) // Cyrillic change waits for full context
        segments += state.append(pcm(3), detect: detect)
        precondition(segments.map(\.language) == ["en", "ru", "uk"])
        segments += state.append(pcm(0), detect: detect)
        segments += state.append(pcm(5), detect: detect)
        precondition(segments.suffix(2).map(\.language) == ["uk", "uk"]) // no unsupported change
        segments += state.append(pcm(1, size * 3 / 4), detect: detect)
        segments += state.finish(detect: detect)
        precondition(segments.last?.language == "en")
        precondition(segments.flatMap(\.samples) == pcm(1) + pcm(2) + pcm(3) + pcm(3) + pcm(0) + pcm(5) + pcm(1, size * 3 / 4))

        // Real pinned native LID measurements from two locally synthesized
        // Russian colloquial samples ("Шо ты, братик, как ты вообще? ...").
        // F2: first two seconds uk=.562/ru=.214; accumulated four seconds
        // ru=.844/uk=.010. Old >=.55 rule prematurely chose Ukrainian.
        // M4: first two seconds uk=.475/ru=.229; four seconds ru=.872/uk=.003.
        for (firstUK, firstRU, fullRU, fullUK, speech2, speech4) in [
            (Float(0.562), Float(0.214), Float(0.844), Float(0.010), 25_440, 57_440),
            (Float(0.475), Float(0.229), Float(0.872), Float(0.003), 26_560, 58_560)
        ] {
            func measured(_ samples: [Float]) -> Observation? {
                if samples.count <= size && samples.first == 0.3 {
                    return .init(language: "uk", probability: firstUK, runnerUpProbability: firstRU,
                                 speechSamples: min(speech2, samples.count))
                }
                return .init(language: "ru", probability: fullRU, runnerUpProbability: fullUK,
                             speechSamples: min(speech4, samples.count))
            }
            let recording = pcm(0.3) + pcm(0.7) + pcm(0.7, size / 4)
            func routed(chunk: Int) -> [Segment] {
                var router = TinyASRAutomaticLanguage(), result: [Segment] = []
                for offset in stride(from: 0, to: recording.count, by: chunk) {
                    result += router.append(Array(recording[offset..<min(recording.count, offset + chunk)]), detect: measured)
                    if offset + chunk <= size { precondition(result.isEmpty) }
                }
                result += router.finish(detect: measured)
                return result
            }
            let live = routed(chunk: 1_600), recovery = routed(chunk: 4_096)
            precondition(live.first?.samples.count == size * 2)
            precondition(live.allSatisfy { $0.language == "ru" })
            precondition(live.flatMap(\.samples) == recording)
            precondition(recovery.map(\.language) == live.map(\.language))
            precondition(recovery.flatMap(\.samples) == recording)
        }

        // Clear native RU/UK/EN recordings are still routed immediately.
        for (language, chance, alternate) in [
            ("ru", Float(0.845), Float(0.003)),
            ("uk", Float(0.98), Float(0.0001)),
            ("en", Float(0.778), Float(0.001))
        ] {
            var fast = TinyASRAutomaticLanguage()
            let a = fast.append(pcm(1), detect: { _ in .init(language: language, probability: chance,
                runnerUpProbability: alternate, speechSamples: 26_000) })
            precondition(a.count == 1 && a[0].language == language && a[0].samples == pcm(1))
        }

        // Low absolute confidence but clear relative RU lead gets the longer
        // probe, never a locale-based substitution.
        var weakRussian = TinyASRAutomaticLanguage()
        func weak(_ samples: [Float]) -> Observation {
            .init(language: "ru", probability: 0.40, runnerUpProbability: 0.009,
                  speechSamples: min(samples.count, samples.count/2 + 1000))
        }
        precondition(weakRussian.append(pcm(1), detect: weak).isEmpty)
        precondition(weakRussian.append(pcm(1), detect: weak).first?.language == "ru")

        // A single strong but short RU/UK misclassification is not enough to
        // reset the recognizer; aggregate context still indicates Russian.
        var noisy = TinyASRAutomaticLanguage()
        _ = noisy.append(pcm(2), detect: detect)
        let b = noisy.append(pcm(3), detect: { _ in .init(language: "uk", probability: 0.96) })
        precondition(b.isEmpty)
        let c = noisy.append(pcm(2), detect: { _ in .init(language: "ru", probability: 0.95) })
        precondition(c.map(\.language) == ["ru","ru"])
        precondition(c.flatMap(\.samples) == pcm(3) + pcm(2))

        var short = TinyASRAutomaticLanguage()
        precondition(short.append(pcm(4, size / 4), detect: detect).isEmpty)
        precondition(short.finish(detect: detect).map(\.language) == ["en"]) // actual final acoustic candidate
        var silent = TinyASRAutomaticLanguage()
        precondition(silent.append(pcm(0, size * 5), detect: detect).isEmpty)
        precondition(silent.finish(detect: detect).isEmpty && silent.activeLanguage == nil)
        var unsupported = TinyASRAutomaticLanguage()
        precondition(unsupported.append(pcm(5), detect: detect).isEmpty)
        precondition(unsupported.finish(detect: detect).isEmpty)

        // Bounded ambiguity: buffer at most three windows, then use the
        // acoustic best candidate, preserving all voiced PCM even at a tie.
        var bounded = TinyASRAutomaticLanguage()
        let bufferedAudio = pcm(1, size * 4)
        var maxProbe = 0
        let boundedParts = bounded.append(bufferedAudio, detect: { samples in
            maxProbe = max(maxProbe, samples.count)
            return .init(language: "uk", probability: 0.31, runnerUpProbability: 0.30,
                         speechSamples: samples.count)
        })
        precondition(maxProbe <= TinyASRAutomaticLanguage.maxProbeSamples)
        precondition(boundedParts.flatMap(\.samples) == bufferedAudio)

        var gap = TinyASRAutomaticLanguage()
        let between = pcm(1, 26_000) + pcm(0, 2_000) + pcm(2, 4_000)
        let beforeGap = gap.append(between, detect: detect)
        let afterGap = gap.append(pcm(2, size), detect: { _ in .init(language: "ru", probability: 0.95) })
        let remaining = gap.finish(detect: { _ in .init(language: "ru", probability: 0.95) })
        precondition(beforeGap.count == 1 && beforeGap[0].samples.count < size)
        precondition((beforeGap + afterGap + remaining).map(\.language).first == "en")
        precondition((beforeGap + afterGap + remaining).map(\.language).last == "ru")
        precondition((beforeGap + afterGap + remaining).flatMap(\.samples) == between + pcm(2, size))

        print("TinyASR: measured Russian colloquial regression (UK->RU), genuine RU/UK/EN immediate, longer bounded probe, mixed switches, short final, silence, exact PCM live/recovery.")
    }
}
