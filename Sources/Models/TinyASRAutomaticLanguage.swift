import Foundation

/// TinyASR's recognizer deliberately accepts one language per native session.
/// Auto routes each PCM sample exactly once, delaying ambiguous initial speech
/// rather than committing a language based on one short Slavic utterance.
struct TinyASRAutomaticLanguage {
    static let supported = ["en", "ru", "uk"]
    static let windowSamples = 32_000 // 2 seconds at the native 16kHz rate
    static let maxProbeSamples = 96_000 // bounded initial/combined probes, <=6 seconds
    struct Observation: Equatable {
        let language: String
        /// Raw (unrestricted) class probability, not a redistributed posterior.
        let probability: Float
        let runnerUpProbability: Float
        let globalTopProbability: Float
        let speechSamples: Int
        init(language: String, probability: Float, runnerUpProbability: Float = 0,
             globalTopProbability: Float? = nil, speechSamples: Int = 32_000) {
            self.language = language
            self.probability = probability
            self.runnerUpProbability = runnerUpProbability
            self.globalTopProbability = globalTopProbability ?? probability
            self.speechSamples = speechSamples
        }
        var valid: Bool {
            TinyASRAutomaticLanguage.supported.contains(language) &&
            probability.isFinite && probability > 0 && probability <= 1 &&
            runnerUpProbability.isFinite && runnerUpProbability >= 0 && runnerUpProbability <= probability &&
            globalTopProbability.isFinite && globalTopProbability >= probability && globalTopProbability <= 1 &&
            speechSamples > 0 && speechSamples <= TinyASRAutomaticLanguage.maxProbeSamples
        }
        private var margin: Float { probability - runnerUpProbability }
        /// Fast path: enough actual speech and a clear lead. A Russian
        /// colloquial opener can look Ukrainian at 0.56 in a two-second clip.
        var clear: Bool {
            speechSamples >= 19_200 && probability >= 0.75 && margin >= 0.30
        }
        /// After re-probing a longer utterance, avoid requiring an arbitrary
        /// high absolute posterior; Russian audio can correctly score ~0.4
        /// against 79 classes while strongly beating English/Ukrainian.
        var credible: Bool {
            probability >= 0.18 && margin >= 0.08 && probability >= globalTopProbability * 0.55
        }
        var switchClear: Bool {
            speechSamples >= 19_200 && probability >= 0.85 && margin >= 0.35
        }
        var switchCandidate: Bool {
            speechSamples >= 12_800 && probability >= 0.40 && margin >= 0.12 && probability >= globalTopProbability * 0.65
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
                result += try route(audio, detect: detect, final: false)
            }
        }
        return result
    }

    /// Prefer a quiet gap near the end of the window instead of splitting a
    /// spoken word; this guides boundaries, never acoustic language selection.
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
                if index - begin >= quietRun { candidate = (begin + index) / 2 }
                quietStart = nil
            }
        }
        return candidate ?? windowSamples
    }

    mutating func finish(detect: ([Float]) throws -> Observation?) rethrows -> [Segment] {
        let audio = window
        window.removeAll()
        return try route(audio, detect: detect, final: true)
    }

    private mutating func route(_ samples: [Float], detect: ([Float]) throws -> Observation?, final: Bool) rethrows -> [Segment] {
        func observe(_ audio: [Float]) throws -> Observation? {
            guard !audio.isEmpty else { return nil }
            return try detect(audio).flatMap { $0.valid ? $0 : nil }
        }

        if let activeLanguage {
            var segments: [Segment] = []
            if let proposal = proposed {
                // Confirm a possible language switch on both windows, not
                // two isolated short guesses. RU/UK always require confirmation.
                let combined = proposedSamples + samples
                if !samples.isEmpty, let observation = try observe(combined),
                   observation.language == proposal.language, observation.switchCandidate,
                   observation.speechSamples >= 25_600 {
                    self.activeLanguage = proposal.language
                    if !combined.isEmpty { segments.append(.init(language: proposal.language, samples: combined)) }
                    proposed = nil; proposedSamples = []
                    return segments
                }
                if !proposedSamples.isEmpty { segments.append(.init(language: activeLanguage, samples: proposedSamples)) }
                proposed = nil; proposedSamples = []
            }
            if let observation = try observe(samples), observation.language != activeLanguage {
                let cyrillicPair = activeLanguage != "en" && observation.language != "en"
                // Clear English <-> Cyrillic changes can still be responsive.
                // Never let one short ambiguous Cyrillic window reset a stream.
                if observation.switchClear && !cyrillicPair {
                    self.activeLanguage = observation.language
                    segments.append(.init(language: observation.language, samples: samples))
                    return segments
                } else if observation.switchCandidate && !final {
                    proposed = observation; proposedSamples = samples
                    return segments
                }
            }
            if !samples.isEmpty { segments.append(.init(language: activeLanguage, samples: samples)) }
            return segments
        }

        // Re-probe all buffered speech together. In particular, do not retain
        // the highest-confidence first isolated word ("шо", "ага") when the
        // rest of the phrase provides different, stronger linguistic evidence.
        let combined = first + samples
        guard !combined.isEmpty else { return [] }
        let observation = try observe(combined)
        if let observation { firstObservation = observation }
        let cap = combined.count >= Self.maxProbeSamples - Self.windowSamples
        if let best = observation ?? firstObservation,
           (observation?.clear == true ||
            (!first.isEmpty && observation?.credible == true && best.speechSamples >= 32_000) ||
            cap || final) {
            activeLanguage = best.language
            first = []; firstObservation = nil
            return [.init(language: best.language, samples: combined)]
        }
        if final { first = []; firstObservation = nil; return [] }
        // Discard only leading windows where the detector heard no speech.
        // Ambiguous voiced audio is retained up to the fixed probe cap.
        first = firstObservation == nil ? samples : combined
        return []
    }
}
