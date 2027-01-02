import Foundation

enum WorkspaceChatSort: String, CaseIterable, Identifiable {
    case activity, newest, oldest, alphabetical
    var id: String { rawValue }

    func ordered<T>(_ entries: [T], id: (T) -> String, title: (T) -> String,
                    created: (T) -> Date?, updated: (T) -> Date?, pinned: Set<String>, pinnedOnly: Bool) -> [T] {
        // Resolve titles and timestamps once, outside the sort comparator.
        let keys = entries.compactMap { entry -> (entry: T, id: String, pinned: Bool, title: String, date: Date?)? in
            let key = id(entry), isPinned = pinned.contains(key)
            guard !pinnedOnly || isPinned else { return nil }
            let date: Date? = self == .alphabetical ? nil : (self == .activity ? updated(entry) ?? created(entry) : created(entry) ?? updated(entry))
            return (entry, key, isPinned, self == .alphabetical ? title(entry) : "", date)
        }
        return keys.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            if self == .alphabetical {
                let result = lhs.title.localizedStandardCompare(rhs.title)
                if result != .orderedSame { return result == .orderedAscending }
            } else {
                if let l = lhs.date, let r = rhs.date, l != r { return self == .oldest ? l < r : l > r }
                if (lhs.date == nil) != (rhs.date == nil) { return lhs.date != nil }
            }
            return lhs.id < rhs.id
        }.map { $0.entry }
    }
}

/// View-local, bounded memoization. No publications or global cache.
final class WorkspaceChatListOrderCache<Entry: Equatable> {
    private var cachedPinData: Data?
    private var cachedPins: Set<String> = []
    private var previous: (scope: String, language: String, locale: String, sort: WorkspaceChatSort,
                           pinned: Set<String>, pinnedOnly: Bool, entries: [Entry], result: [Entry])?

    func pins(from data: Data) -> Set<String> {
        if let cachedPinData, data == cachedPinData { return cachedPins }
        cachedPinData = data
        cachedPins = (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
        return cachedPins
    }

    func ordered(_ entries: [Entry], scope: String, language: String, sort: WorkspaceChatSort,
                 pinned: Set<String>, pinnedOnly: Bool, include: (Entry) -> Bool = { _ in true },
                 id: (Entry) -> String, title: (Entry) -> String,
                 created: (Entry) -> Date?, updated: (Entry) -> Date?) -> [Entry] {
        let locale = Locale.current.identifier
        if let previous, previous.scope == scope, previous.language == language, previous.locale == locale,
           previous.sort == sort, previous.pinned == pinned, previous.pinnedOnly == pinnedOnly,
           previous.entries == entries { return previous.result }
        let result = sort.ordered(entries.filter(include), id: id, title: title, created: created, updated: updated,
                                  pinned: pinned, pinnedOnly: pinnedOnly)
        previous = (scope, language, locale, sort, pinned, pinnedOnly, entries, result)
        return result
    }
}
