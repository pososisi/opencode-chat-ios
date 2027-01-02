import Foundation

private struct Entry: Equatable {
    var id: String
    var title: String
    var created: Date?
    var updated: Date?
    var folder: Int
}

@main struct Tests {
    static func main() throws {
        let values = (0..<2000).map { i in
            Entry(id: String(i), title: "Chat \(2000-i)", created: i % 11 == 0 ? nil : Date(timeIntervalSince1970: Double(i * 17 % 600)),
                  updated: i % 13 == 0 ? nil : Date(timeIntervalSince1970: Double(i * 23 % 700)), folder: i % 2)
        }
        let pins: Set<String> = ["0", "11", "141", "1024"]
        for sort in WorkspaceChatSort.allCases {
            for pinnedOnly in [false, true] {
                let expected = values.filter { !pinnedOnly || pins.contains($0.id) }.sorted { lhs, rhs in
                    let l = pins.contains(lhs.id), r = pins.contains(rhs.id)
                    if l != r { return l }
                    if sort == .alphabetical {
                        let result = lhs.title.localizedStandardCompare(rhs.title)
                        if result != .orderedSame { return result == .orderedAscending }
                    } else {
                        let left = sort == .activity ? lhs.updated ?? lhs.created : lhs.created ?? lhs.updated
                        let right = sort == .activity ? rhs.updated ?? rhs.created : rhs.created ?? rhs.updated
                        if let left, let right, left != right { return sort == .oldest ? left < right : left > right }
                        if (left == nil) != (right == nil) { return left != nil }
                    }
                    return lhs.id < rhs.id
                }
                let actual = sort.ordered(values, id: { $0.id }, title: { $0.title }, created: { $0.created },
                                          updated: { $0.updated }, pinned: pins, pinnedOnly: pinnedOnly)
                precondition(actual == expected)
            }
        }
        let cache = WorkspaceChatListOrderCache<Entry>()
        var titleReads = 0
        func read(_ entries: [Entry] = values, scope: String = "a", language: String = "en", pinned: Set<String> = pins,
                  pinnedOnly: Bool = false, sort: WorkspaceChatSort = .alphabetical, folder: Int = 0) -> [Entry] {
            cache.ordered(entries, scope: scope, language: language, sort: sort, pinned: pinned, pinnedOnly: pinnedOnly,
                          include: { $0.folder == folder }, id: { $0.id }, title: { titleReads += 1; return $0.title },
                          created: { $0.created }, updated: { $0.updated })
        }
        let baseline = read()
        precondition(baseline.count == 1000 && titleReads == 1000)
        let start = Date()
        for _ in 0..<100 { precondition(read() == baseline) }
        let duration = Date().timeIntervalSince(start)
        precondition(titleReads == 1000)
        precondition(read(scope:"b", folder:1).allSatisfy { $0.folder == 1 } && titleReads == 2000)
        _ = read(scope:"b", language:"ru", folder:1)
        precondition(titleReads == 3000)
        precondition(read(pinnedOnly:true).allSatisfy { pins.contains($0.id) })
        var changed = values; changed[2].title = "New title"
        precondition(read(changed).contains(where: { $0.title == "New title" }))
        let pinData = try JSONEncoder().encode(pins)
        precondition(cache.pins(from: pinData) == pins)
        precondition(cache.pins(from: Data()) == [])
        print("Chat list sorting parity: all four sorts, pin filtering, nil dates; 100 cached redraws used zero new title computations (\(Int(duration * 1000))ms total on this host).")
    }
}
