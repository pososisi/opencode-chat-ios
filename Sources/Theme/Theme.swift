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
    static let customID = "custom"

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
    @Published private(set) var customHex: String?

    private let storageKey = "opencode.accent.preset"
    private let customKey = "opencode.accent.custom"

    private init() {
        let savedCustom = UserDefaults.standard.string(forKey: customKey)
        let stored = UserDefaults.standard.string(forKey: storageKey) ?? "iris"
        customHex = savedCustom
        if stored == Self.customID && savedCustom == nil {
            accentID = "iris"
        } else {
            accentID = stored
        }
    }

    var preset: AccentPreset {
        if accentID == Self.customID, let color = customColor {
            return AccentPreset(
                id: Self.customID,
                name: "Свой цвет",
                base: color,
                bright: Self.lighten(color, by: 0.22)
            )
        }
        return Self.presets.first { $0.id == accentID } ?? Self.presets[0]
    }

    var accent: Color { preset.base }
    var accentBright: Color { preset.bright }
    var isCustom: Bool { accentID == Self.customID && customHex != nil }

    private var customColor: Color? {
        customHex.flatMap(Self.color(hex:))
    }

    func select(_ id: String) {
        if id == Self.customID {
            guard customHex != nil else { return }
        } else {
            guard Self.presets.contains(where: { $0.id == id }) else { return }
        }
        guard accentID != id else { return }
        accentID = id
        UserDefaults.standard.set(id, forKey: storageKey)
    }

    func applyCustom(_ color: Color) {
        guard let hex = Self.hex(from: color) else { return }
        customHex = hex
        UserDefaults.standard.set(hex, forKey: customKey)
        accentID = Self.customID
        UserDefaults.standard.set(Self.customID, forKey: storageKey)
    }

    func restore(accentID: String, customHex: String?) {
        if let customHex, Self.color(hex: customHex) != nil {
            self.customHex = customHex
            UserDefaults.standard.set(customHex, forKey: customKey)
        }
        let resolved = (accentID == Self.customID && self.customHex == nil) ? "iris" : accentID
        if resolved == Self.customID || Self.presets.contains(where: { $0.id == resolved }) {
            self.accentID = resolved
            UserDefaults.standard.set(resolved, forKey: storageKey)
        }
    }

    func resetCustom() {
        customHex = nil
        UserDefaults.standard.removeObject(forKey: customKey)
        if accentID == Self.customID {
            accentID = "iris"
            UserDefaults.standard.set("iris", forKey: storageKey)
        }
    }

    static func color(hex: String) -> Color? {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            value.removeFirst()
        }
        guard value.count == 6, let number = UInt64(value, radix: 16) else { return nil }
        return Color(
            red: Double((number >> 16) & 0xFF) / 255,
            green: Double((number >> 8) & 0xFF) / 255,
            blue: Double(number & 0xFF) / 255
        )
    }

    static func hex(from color: Color) -> String? {
        let uiColor = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }

    private static func lighten(_ color: Color, by amount: CGFloat) -> Color {
        let uiColor = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return color
        }
        return Color(
            red: Double(red + (1 - red) * amount),
            green: Double(green + (1 - green) * amount),
            blue: Double(blue + (1 - blue) * amount)
        )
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
    static let controlFill = Color(uiColor: .systemGray4).opacity(0.72)
    static let controlFillDark = Color(uiColor: .systemGray3).opacity(0.52)
    static let working = Color(red: 0.42, green: 0.55, blue: 0.95)
    static let workingWarm = Color(red: 0.76, green: 0.48, blue: 0.94)
    static let warning = Color.orange
    static let danger = Color.red
    static let success = Color(red: 0.18, green: 0.72, blue: 0.40)
    static let toggleOn = Color(red: 0.17, green: 0.71, blue: 0.39)
    static let corner: CGFloat = 22
}
