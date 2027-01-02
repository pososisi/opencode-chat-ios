import Foundation

/// A CDP target is a browser tab, not a navigation URL. Selection must not
/// infer an active page from Target.getTargets array order.
struct SteelPageTarget: Identifiable, Equatable {
    let id: String
    var title: String
    var url: String
}

enum SteelPageSelection {
    static func select(_ pages: [SteelPageTarget], heldID: String? = nil,
                       preferredID: String? = nil, preferredURL: String = "") -> SteelPageTarget? {
        if let heldID, let page = pages.first(where: { $0.id == heldID }) { return page }
        if let preferredID, let page = pages.first(where: { $0.id == preferredID }) { return page }
        let meaningful = pages.filter { page in
            guard let components = URLComponents(string: page.url),
                  let scheme = components.scheme?.lowercased() else { return false }
            return ["http", "https"].contains(scheme) && !(components.host ?? "").isEmpty
        }
        if !preferredURL.isEmpty {
            // A cached about:blank URL is often a startup placeholder; choose
            // it only when there is no real website or its CDP ID was proven.
            let matches = (meaningful.isEmpty ? pages : meaningful).filter { $0.url == preferredURL }
            if matches.count == 1 { return matches[0] }
            if matches.count > 1 { return nil } // URL is not tab identity
        }
        if meaningful.count == 1 { return meaningful[0] }
        // Only one existing page is unambiguous; never prefer an incidental
        // about:blank placeholder over meaningful pages or create a new one.
        if meaningful.isEmpty && pages.count == 1 {
            // A previously known website or target disappeared: do not make
            // a startup blank look like the same page.
            if !(preferredID ?? "").isEmpty || (!preferredURL.isEmpty && preferredURL != "about:blank") { return nil }
            return pages[0]
        }
        return nil
    }
}
