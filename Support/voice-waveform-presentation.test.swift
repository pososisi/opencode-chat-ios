import Foundation

@main
struct VoiceWaveformPresentationTests {
    static func main() {
        precondition(VoiceWaveformPresentation.barCount(width: 160, sampleCount: 64) == 40)
        precondition(VoiceWaveformPresentation.barCount(width: 9, sampleCount: 64) == 2)
        precondition(VoiceWaveformPresentation.barCount(width: 1, sampleCount: 64) == 1)
        precondition(VoiceWaveformPresentation.barCount(width: 600, sampleCount: 8) == 8)
        precondition(VoiceWaveformPresentation.barCount(width: .nan, sampleCount: 64) == 0)
        precondition(VoiceWaveformPresentation.barCount(width: 100, sampleCount: 0) == 0)
        precondition(VoiceWaveformPresentation.barHeight(level: 0, available: 28) == 2)
        precondition(VoiceWaveformPresentation.barHeight(level: 0.5, available: 28) == 13)
        precondition(VoiceWaveformPresentation.barHeight(level: 2, available: 28) == 26)
        precondition(VoiceWaveformPresentation.barHeight(level: 0.5, available: 1) == 1)
        precondition(!VoiceWaveformPresentation.isPlayed(index: 0, count: 4, progress: 0))
        precondition(VoiceWaveformPresentation.isPlayed(index: 0, count: 4, progress: 0.25))
        precondition(!VoiceWaveformPresentation.isPlayed(index: 3, count: 4, progress: 0.75))
        precondition(VoiceWaveformPresentation.isPlayed(index: 3, count: 4, progress: 1))
        precondition(!VoiceWaveformPresentation.isPlayed(index: -1, count: 4, progress: 1))
        let peaks: [CGFloat] = [0.1, 0.7, 0.25, 0.4, 0.9, 0.1, 0.5, 0.3]
        precondition(VoiceComposerGeometry.waveformBins(peaks, count: 4) == [0.7, 0.4, 0.9, 0.5])
        precondition(VoiceComposerGeometry.seekFraction(x: 110, width: 100) == 1)
        precondition(VoiceComposerGeometry.seekFraction(x: -15, width: 100) == 0)
        precondition(VoiceComposerGeometry.seekFraction(x: 30, width: 120) == 0.25)
        print("Voice message waveform presentation: adaptive real peaks, heights, played colour, seek clamping passed")
    }
}
