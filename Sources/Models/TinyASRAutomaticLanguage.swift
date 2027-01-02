import Foundation

/// TinyASR accepts one language per native recognition session. This router
/// uses local spoken-language observations to divide a continuous PCM stream
/// into bounded windows and sends each sample once to the selected session.
/// A high-confidence change can switch immediately; weaker changes require
/// confirmation on the next window. Silence never changes the active language.
struct TinyASRAutomaticLanguage {
    static let supported = ["en", "ru", "uk"]
    static let windowSamples = 32_000 // 2 seconds at the native 16kHz rate
    struct Observation: Equatable {
        let language: String
        let probability: Float
        var valid: Bool {
            TinyASRAutomaticLanguage.supported.contains(language) && probability.isFinite && probability > 0 && probability <= 1
        }
    }
    struct Segment {
        let language: String
        let samples: [Float]
    }
    private(set) var activeLanguage: String?
    private var window: [Float] = []
    private var first: [Float] = []
    private var firstObservation: Observation?
    private var proposed: Observation?
    private var proposedSamples: [Float] = []

    mutating func append(_ samples: [Float], detect: ([Float]) throws -> Observation?) rethrows -> [Segment] {
        var result: [Segment] = []
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + Self.windowSamples - window.count)
            window.append(contentsOf: samples[offset..<end])
            offset = end
            if window.count == Self.windowSamples {
                let boundary = Self.preferredBoundary(window)
                let audio = Array(window[..<boundary])
                window = Array(window[boundary...])
                let observation = try detect(audio)
                result += route(audio, observation: observation, final: false)
            }
        }
        return result
    }

    /// Prefer a quiet gap near the end of the window instead of splitting
    /// a spoken word. This is only a boundary heuristic; acoustic language
    /// selection itself is always the native TinyASR/tinylid detector.
    private static func preferredBoundary(_ audio: [Float]) -> Int {
        guard audio.count == windowSamples else { return audio.count }
        let frame = 160, quietRun = 1_920 // 120 ms
        let start = windowSamples - 6_400
        var candidate: Int?
        var quietStart: Int?
        for index in stride(from: start, to: windowSamples, by: frame) {
            let mean = audio[index..<(index + frame)].reduce(Float(0)) { $0 + abs($1) } / Float(frame)
            if mean < 0.006 {
                if quietStart == nil { quietStart = index }
            } else if let begin = quietStart {
                // A gap followed by speech means the next phrase can start
                // a separate window; all trailing samples are retained.
                if index - begin >= quietRun { candidate = (begin + index) / 2 }
                quietStart = nil
            }
        }
        return candidate ?? windowSamples
    }

    mutating func finish(detect: ([Float]) throws -> Observation?) rethrows -> [Segment] {
        let audio = window
        window.removeAll()
        let observation = audio.isEmpty ? nil : try detect(audio)
        return route(audio, observation: observation, final: true)
    }

    private mutating func route(_ samples: [Float], observation raw: Observation?, final: Bool) -> [Segment] {
        let observation = raw.flatMap { $0.valid ? $0 : nil }
        if let activeLanguage {
            var segments: [Segment] = []
            if let proposal = proposed {
                if let observation, observation.language == proposal.language, observation.probability >= 0.55 {
                    self.activeLanguage = proposal.language
                    if !proposedSamples.isEmpty { segments.append(.init(language: proposal.language, samples: proposedSamples)) }
                    if !samples.isEmpty { segments.append(.init(language: proposal.language, samples: samples)) }
                    proposed = nil; proposedSamples = []
                    return segments
                }
                if !proposedSamples.isEmpty { segments.append(.init(language: activeLanguage, samples: proposedSamples)) }
                proposed = nil; proposedSamples = []
            }
            if let observation, observation.language != activeLanguage {
                // A clear change can be acted on within one window. A less
                // certain change waits one window rather than oscillating.
                if observation.probability >= 0.85 {
                    self.activeLanguage = observation.language
                    if !samples.isEmpty { segments.append(.init(language: observation.language, samples: samples)) }
                    return segments
                } else if observation.probability >= 0.55 && !final {
                    proposed = observation; proposedSamples = samples
                    return segments
                }
            }
            if !samples.isEmpty { segments.append(.init(language: activeLanguage, samples: samples)) }
            return segments
        }

        // No language yet: never replace acoustic language identification
        // with the app locale. Keep one previous window until a candidate is
        // detected; discard only leading windows with no speech observation.
        if let observation {
            if firstObservation == nil || observation.probability > firstObservation!.probability { firstObservation = observation }
        }
        let combined = first + samples
        if let best = firstObservation, best.probability >= 0.55 || !first.isEmpty || final {
            activeLanguage = best.language
            first = []; firstObservation = nil
            return combined.isEmpty ? [] : [.init(language: best.language, samples: combined)]
        }
        if final { first = []; firstObservation = nil; return [] }
        first = samples
        return []
    }
}
