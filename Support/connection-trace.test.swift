import Foundation

@main
struct ConnectionTraceTests {
    static func main() {
        assert(ConnectionTrace.points(history: [40, 50], latest: 50, reachable: false).isEmpty)
        assert(ConnectionTrace.points(history: [40, 50], latest: nil, reachable: true).isEmpty)
        assert(ConnectionTrace.points(history: [40, 50], latest: -1, reachable: true).isEmpty)

        let first = ConnectionTrace.points(history: [], latest: 42, reachable: true)
        assert(first.count == 1 && first[0].x == 1)
        let identical = ConnectionTrace.points(history: [42, 42, 42], latest: 42, reachable: true)
        assert(identical.count == 3)
        assert(identical.allSatisfy { $0.y == first[0].y }, "Equal real pings must not turn into oscillations.")
        assert(identical.map(\.x).last == 1)

        let measured = ConnectionTrace.points(history: [42, 1800, 100, 0], latest: 0, reachable: true)
        assert(measured.count == 4)
        assert(measured[1].y < measured[0].y)
        assert(measured[2].y > measured[1].y)
        assert(measured[3].y == 1)
        assert(measured.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })

        let bounded = ConnectionTrace.points(history: Array(0...60), latest: 90, reachable: true)
        assert(bounded.count == ConnectionTrace.capacity && bounded.first?.x == 0 && bounded.last?.x == 1)
        let high = ConnectionTrace.points(history: [6000], latest: Int.max, reachable: true)
        assert(high.count == 2 && high[0].y == high[1].y && abs(high[1].y) < 1e-10)
        print("Measured connection trace: equal pings, changed RTTs, bounded history, no offline or unknown signal.")
    }
}
