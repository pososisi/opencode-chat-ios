import Foundation

@main
enum TinyASRAutomaticLanguageTests {
    static func main() throws {
        let size = TinyASRAutomaticLanguage.windowSamples
        typealias Observation = TinyASRAutomaticLanguage.Observation
        func pcm(_ value: Float, _ count: Int = size) -> [Float] { Array(repeating: value, count: count) }
        func detect(_ samples: [Float]) -> Observation? {
            switch samples.first {
            case 1: return .init(language: "en", probability: 0.95)
            case 2: return .init(language: "ru", probability: 0.95)
            case 3: return .init(language: "uk", probability: 0.70)
            case 4: return .init(language: "en", probability: 0.35)
            case 5: return .init(language: "de", probability: 0.99) // unsupported
            default: return nil
            }
        }
        var state = TinyASRAutomaticLanguage()
        var segments: [TinyASRAutomaticLanguage.Segment] = []
        // Chunk fragmentation must not alter language identification windows.
        segments += state.append(pcm(1, size / 4), detect: detect)
        precondition(segments.isEmpty)
        segments += state.append(pcm(1, size * 3 / 4), detect: detect)
        precondition(segments.map(\.language) == ["en"])
        segments += state.append(pcm(2), detect: detect)
        precondition(segments.map(\.language) == ["en", "ru"])
        segments += state.append(pcm(3), detect: detect)
        precondition(segments.count == 2) // moderate candidate waits one window
        segments += state.append(pcm(3), detect: detect)
        precondition(segments.map(\.language) == ["en", "ru", "uk", "uk"])
        segments += state.append(pcm(0), detect: detect)
        segments += state.append(pcm(5), detect: detect)
        precondition(segments.suffix(2).map(\.language) == ["uk", "uk"]) // no fake unsupported change
        segments += state.append(pcm(1, size / 2), detect: detect)
        segments += state.finish(detect: detect)
        precondition(segments.last?.language == "en")
        precondition(segments.flatMap(\.samples) == pcm(1) + pcm(2) + pcm(3) + pcm(3) + pcm(0) + pcm(5) + pcm(1, size / 2))

        var short = TinyASRAutomaticLanguage()
        precondition(short.append(pcm(4, size / 4), detect: detect).isEmpty)
        precondition(short.finish(detect: detect).map(\.language) == ["en"]) // acoustic short utterance, even low confidence
        var silent = TinyASRAutomaticLanguage()
        precondition(silent.append(pcm(0, size * 5), detect: detect).isEmpty)
        precondition(silent.finish(detect: detect).isEmpty && silent.activeLanguage == nil)
        var unstable = TinyASRAutomaticLanguage()
        let a = unstable.append(pcm(1), detect: detect)
        let b = unstable.append(pcm(3), detect: detect)
        let c = unstable.append(pcm(2), detect: detect)
        precondition((a + b + c).map(\.language) == ["en","en","ru"])
        precondition((a + b + c).flatMap(\.samples) == pcm(1) + pcm(3) + pcm(2))
        var forced = TinyASRAutomaticLanguage()
        precondition(forced.append(pcm(5), detect: detect).isEmpty)
        precondition(forced.finish(detect: detect).isEmpty)
        var gap = TinyASRAutomaticLanguage()
        let between = pcm(1, 26_000) + pcm(0, 2_000) + pcm(2, 4_000)
        let beforeGap = gap.append(between, detect: detect)
        let afterGap = gap.append(pcm(2, size), detect: { _ in .init(language: "ru", probability: 0.95) })
        let remaining = gap.finish(detect: { _ in .init(language: "ru", probability: 0.95) })
        precondition(beforeGap.count == 1 && beforeGap[0].samples.count < size)
        precondition((beforeGap + afterGap + remaining).map(\.language).first == "en")
        precondition((beforeGap + afterGap + remaining).map(\.language).last == "ru")
        precondition((beforeGap + afterGap + remaining).flatMap(\.samples) == between + pcm(2, size))
        print("TinyASR automatic language: EN/RU/UK switching, bounded windows, hysteresis, exact ordered PCM routing, no locale fallback")
    }
}
