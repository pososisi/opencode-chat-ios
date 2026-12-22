import ActivityKit
import Foundation

/// Only status metadata appears outside the app. Never include prompts,
/// project paths, filenames, account names, model credentials or server URLs.
@available(iOS 16.2, *)
struct OpenedWorkAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var kind: String
        var title: String
        var staleTitle: String
        var count: Int
        var accentHex: String
        var startedAt: Date
    }
    var identity: String
}
