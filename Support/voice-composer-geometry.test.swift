import Foundation
@main
struct VoiceComposerGeometryTest {
    static func main() {
        typealias G = VoiceComposerGeometry
        assert(G.textHeight(10) == 22)
        assert(G.textHeight(41) == 41)
        assert(G.textHeight(10_000) == 72)
        assert(G.textHeight(.nan) == 22)
        assert(G.fieldMinimum == 40 && G.transportHeight == 44)
        assert(G.heldOrb > 2 * G.sendOrb && G.heldInset > G.sendInset)
        assert(G.waveformBins([0.2, 0.8, 0.4, 0.1], count: 2) == [0.8, 0.4])
        assert(G.waveformBins([], count: 4) == [0, 0, 0, 0])
        assert(G.waveformBins([0.5], count: 3) == [0.5, 0.5, 0.5])
        assert(G.waveformBins([.nan, 2, -1], count: 3) == [0, 1, 0])
        assert(G.seekFraction(x: -50, width: 100) == 0)
        assert(G.seekFraction(x: 50, width: 100) == 0.5)
        assert(G.seekFraction(x: 150, width: 100) == 1)
        assert(G.seekFraction(x: .nan, width: 100) == nil)
        assert(G.seekFraction(x: 5, width: 0) == nil)
        print("voice composer layout, waveform bins and seek mapping passed")
    }
}
