import SwiftUI
import UIKit

struct AccentPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let base: Color
    let bright: Color
}

final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    static let presets: [AccentPreset] = [
        AccentPreset(
            id: "iris",
            name: "Ирис",
            base: Color(red: 0.35, green: 0.34, blue: 0.84),
            bright: Color(red: 0.47, green: 0.46, blue: 0.98)
        ),
        AccentPreset(
            id: "ocean",
            name: "Океан",
            base: Color(red: 0.10, green: 0.48, blue: 0.86),
            bright: Color(red: 0.24, green: 0.62, blue: 0.98)
        ),
        AccentPreset(
            id: "mint",
            name: "Мята",
            base: Color(red: 0.10, green: 0.62, blue: 0.46),
            bright: Color(red: 0.18, green: 0.76, blue: 0.56)
        ),
        AccentPreset(
            id: "sunset",
            name: "Закат",
            base: Color(red: 0.91, green: 0.40, blue: 0.16),
            bright: Color(red: 0.98, green: 0.56, blue: 0.24)
        ),
        AccentPreset(
            id: "rose",
            name: "Роза",
            base: Color(red: 0.85, green: 0.24, blue: 0.45),
            bright: Color(red: 0.96, green: 0.38, blue: 0.58)
        ),
        AccentPreset(
            id: "graphite",
            name: "Графит",
            base: Color(red: 0.32, green: 0.36, blue: 0.44),
            bright: Color(red: 0.46, green: 0.50, blue: 0.58)
        )
    ]

    @Published private(set) var accentID: String

    private let storageKey = "opencode.accent.preset"

    private init() {
        accentID = UserDefaults.standard.string(forKey: storageKey) ?? "iris"
    }

    var preset: AccentPreset {
        Self.presets.first { $0.id == accentID } ?? Self.presets[0]
    }

    var accent: Color { preset.base }
    var accentBright: Color { preset.bright }

    func select(_ id: String) {
        guard accentID != id,
              Self.presets.contains(where: { $0.id == id })
        else { return }
        accentID = id
        UserDefaults.standard.set(id, forKey: storageKey)
    }
}

enum AppTheme {
    static var accent: Color { ThemeStore.shared.accent }
    static var accentBright: Color { ThemeStore.shared.accentBright }
    static var bubbleUser: Color { ThemeStore.shared.accent }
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
    static let success = Color(red: 0.18, green: 0.72, blue: 0.40)
    static let toggleOn = Color(red: 0.17, green: 0.71, blue: 0.39)
    static let corner: CGFloat = 22
}
