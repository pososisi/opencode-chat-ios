import SwiftUI
import UIKit

enum AppTheme {
    static let accent = Color(red: 0.35, green: 0.34, blue: 0.84)
    static let accentBright = Color(red: 0.47, green: 0.46, blue: 0.98)
    static let bubbleUser = accent
    static let bubbleAssistant = Color(uiColor: .secondarySystemBackground)
    static let chatBackground = Color(uiColor: .systemBackground)
    static let cardBackground = Color(uiColor: .secondarySystemBackground)
    static let glassTint = Color(uiColor: .systemGray5).opacity(0.72)
    static let glassStroke = Color.primary.opacity(0.09)
    static let glassHighlight = Color.white.opacity(0.22)
    static let working = Color(red: 0.42, green: 0.55, blue: 0.95)
    static let workingWarm = Color(red: 0.76, green: 0.48, blue: 0.94)
    static let warning = Color.orange
    static let danger = Color.red
    static let success = Color.green
    static let corner: CGFloat = 22
}
