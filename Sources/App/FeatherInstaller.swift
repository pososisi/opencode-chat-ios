import Foundation

enum FeatherInstaller {
    static func importURL(for remote: URL) -> URL? {
        URL(string: "feather://install/" + remote.absoluteString)
    }
}
