import Foundation

/// A measured percentage for the current installer phase, never a percentage
/// of the entire toolchain/SDK installation.
struct XtoolInstallProgress: Equatable {
    enum Stage: String {
        case swiftDownload, xtoolDownload, extractingXIP
    }
    let stage: Stage
    let percent: Int

    init?(stage: Stage, percent: Int) {
        guard (0...100).contains(percent) else { return nil }
        self.stage = stage
        self.percent = percent
    }

    /// Managed gateways expose the measured phase and percentage in setupStatus.
    static func gateway(stage: String?, percent: Int?) -> Self? {
        guard let stage, let percent else { return nil }
        guard let measuredStage = Stage(rawValue: stage) ?? (stage == "import" ? .extractingXIP : nil) else { return nil }
        return Self(stage: measuredStage, percent: percent)
    }

    /// OpenCode shell output arrives in pages and contains carriage-return
    /// terminal meters. Retain the phase and an unfinished line between pages;
    /// parsing only the visible log tail would lose its phase marker.
    struct LogParser {
        private static let ansiPattern = "\u{001B}\\[[0-?]*[ -/]*[@-~]"
        private static let markerPattern = "^@[A-Za-z]+$"
        private static let xipPattern = try! NSRegularExpression(pattern: #"^\[Extracting XIP\] +([0-9]{1,3}(?:[.][0-9]+)?)%$"#)
        private static let downloadPattern = try! NSRegularExpression(pattern: #"^[# =-]*([0-9]{1,3}(?:[.][0-9]+)?)%$"#)
        private var installerMarker: String?
        private var partial = ""
        private var overlongLine = false
        private(set) var progress: XtoolInstallProgress?

        mutating func append(_ chunk: String) {
            for character in chunk {
                if character.isNewline {
                    if !overlongLine { consume(partial) }
                    partial = ""
                    overlongLine = false
                } else if !overlongLine {
                    if partial.utf8.count < 4096 { partial.append(character) }
                    else { partial = ""; overlongLine = true }
                }
            }
        }

        private mutating func consume(_ raw: String) {
            guard !raw.isEmpty else { return }
            let line = raw.replacingOccurrences(of: Self.ansiPattern, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if line.range(of: Self.markerPattern, options: .regularExpression) != nil {
                installerMarker = String(line.dropFirst())
                progress = nil
                return
            }
            if installerMarker == "import" || installerMarker == nil {
                if let percent = Self.parsePercent(line, pattern: Self.xipPattern) {
                    progress = XtoolInstallProgress(stage: .extractingXIP, percent: percent)
                } else if line.hasPrefix("["), !line.hasPrefix("[Extracting XIP]") {
                    // xtool has moved to another named phase: no stale 100%.
                    progress = nil
                }
            } else if let installerMarker,
                      let stage = Stage(rawValue: installerMarker), stage != .extractingXIP,
                      let percent = Self.parsePercent(line, pattern: Self.downloadPattern) {
                progress = XtoolInstallProgress(stage: stage, percent: percent)
            }
        }

        private static func parsePercent(_ line: String, pattern: NSRegularExpression) -> Int? {
            guard let match = pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range(at: 1), in: line),
                  let value = Double(line[range]), value.isFinite, (0...100).contains(value) else { return nil }
            return Int(value.rounded(.down))
        }
    }
}
