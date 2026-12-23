import Foundation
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
    static let defaultID = "indigo-teal"

    static let presets: [AccentPreset] = [
        AccentPreset(
            id: defaultID,
            name: "Индиго и морская волна",
            base: Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.64, green: 0.66, blue: 0.96, alpha: 1)
                    : UIColor(red: 0.33, green: 0.34, blue: 0.69, alpha: 1)
            }),
            bright: Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.39, green: 0.72, blue: 0.69, alpha: 1)
                    : UIColor(red: 0.18, green: 0.53, blue: 0.50, alpha: 1)
            })
        ),
        AccentPreset(
            id: "amber",
            name: "Янтарь",
            base: Color(red: 1.00, green: 0.478, blue: 0.094),
            bright: Color(red: 1.00, green: 0.635, blue: 0.227)
        ),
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
            id: "lavender-rose",
            name: "Лаванда и пыльная роза",
            base: Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.76, green: 0.68, blue: 0.91, alpha: 1)
                    : UIColor(red: 0.50, green: 0.41, blue: 0.67, alpha: 1)
            }),
            bright: Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.81, green: 0.55, blue: 0.62, alpha: 1)
                    : UIColor(red: 0.68, green: 0.40, blue: 0.48, alpha: 1)
            })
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
    @Published private(set) var secondaryHex: String?
    @Published private(set) var secondaryEnabled: Bool
    /// Changes only after a short pause, so dragging a colour picker does not
    /// rebuild every tab on each frame.
    @Published private(set) var revision = 0

    private let storageKey = "opencode.accent.preset"
    private let customKey = "opencode.accent.custom"
    private let secondaryKey = "opencode.accent.secondary"
    private let secondaryEnabledKey = "opencode.accent.secondary.enabled"
    private var revisionGeneration = 0

    private init() {
        let savedCustom = UserDefaults.standard.string(forKey: customKey)
        let stored = UserDefaults.standard.string(forKey: storageKey) ?? Self.defaultID
        customHex = savedCustom
        secondaryHex = UserDefaults.standard.string(forKey: secondaryKey)
        if UserDefaults.standard.object(forKey: secondaryEnabledKey) == nil {
            secondaryEnabled = true
        } else {
            secondaryEnabled = UserDefaults.standard.bool(forKey: secondaryEnabledKey)
        }
        if stored == Self.customID && savedCustom == nil {
            accentID = Self.defaultID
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
    /// Second colour of the pair: the far end of the bubble and action
    /// gradients. Falls back to the preset's bright tone. When the user turns
    /// the second colour off, the gradient becomes a solid accent.
    var secondary: Color {
        guard secondaryEnabled else { return accent }
        return secondaryHex.flatMap(Self.color(hex:)) ?? preset.bright
    }
    var isCustom: Bool { accentID == Self.customID && customHex != nil }
    var isCustomSecondary: Bool {
        guard secondaryEnabled, secondaryHex != nil else { return false }
        return secondaryPresetID == nil
    }
    /// Preset whose bright tone matches the resolved second colour, if any.
    var secondaryPresetID: String? {
        guard secondaryEnabled, let resolved = Self.hex(from: secondary) else { return nil }
        return Self.presets.first { Self.hex(from: $0.bright) == resolved }?.id
    }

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
        if secondaryHex != nil {
            secondaryHex = nil
            UserDefaults.standard.removeObject(forKey: secondaryKey)
        }
        scheduleRevision()
    }

    func applyCustom(_ color: Color) {
        guard let hex = Self.hex(from: color) else { return }
        customHex = hex
        UserDefaults.standard.set(hex, forKey: customKey)
        accentID = Self.customID
        UserDefaults.standard.set(Self.customID, forKey: storageKey)
        scheduleRevision()
    }

    func setSecondary(_ color: Color) {
        guard let hex = Self.hex(from: color) else { return }
        secondaryHex = hex
        UserDefaults.standard.set(hex, forKey: secondaryKey)
        if !secondaryEnabled {
            secondaryEnabled = true
            UserDefaults.standard.set(true, forKey: secondaryEnabledKey)
        }
        scheduleRevision()
    }

    func setSecondaryEnabled(_ enabled: Bool) {
        guard secondaryEnabled != enabled else { return }
        secondaryEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: secondaryEnabledKey)
        scheduleRevision()
    }

    func resetSecondary() {
        guard secondaryHex != nil else { return }
        secondaryHex = nil
        UserDefaults.standard.removeObject(forKey: secondaryKey)
        scheduleRevision()
    }

    func restore(
        accentID: String,
        customHex: String?,
        secondaryHex: String? = nil,
        secondaryEnabled: Bool? = nil
    ) {
        if let customHex, Self.color(hex: customHex) != nil {
            self.customHex = customHex
            UserDefaults.standard.set(customHex, forKey: customKey)
        }
        if let secondaryHex, Self.color(hex: secondaryHex) != nil {
            self.secondaryHex = secondaryHex
            UserDefaults.standard.set(secondaryHex, forKey: secondaryKey)
        } else if secondaryHex == nil {
            self.secondaryHex = nil
            UserDefaults.standard.removeObject(forKey: secondaryKey)
        }
        let resolvedEnabled = secondaryEnabled ?? true
        self.secondaryEnabled = resolvedEnabled
        UserDefaults.standard.set(resolvedEnabled, forKey: secondaryEnabledKey)
        let resolved = (accentID == Self.customID && self.customHex == nil) ? Self.defaultID : accentID
        if resolved == Self.customID || Self.presets.contains(where: { $0.id == resolved }) {
            self.accentID = resolved
            UserDefaults.standard.set(resolved, forKey: storageKey)
        }
        scheduleRevision()
    }

    func resetCustom() {
        customHex = nil
        UserDefaults.standard.removeObject(forKey: customKey)
        if accentID == Self.customID {
            accentID = Self.defaultID
            UserDefaults.standard.set(Self.defaultID, forKey: storageKey)
            secondaryHex = nil
            UserDefaults.standard.removeObject(forKey: secondaryKey)
        }
        scheduleRevision()
    }

    private func scheduleRevision() {
        revisionGeneration += 1
        let generation = revisionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            guard let self, self.revisionGeneration == generation else { return }
            self.revision += 1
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
    static var accentSecondary: Color { ThemeStore.shared.secondary }
    // Choose the higher contrast label for the user's action color.
    static var actionInk: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(accent).getRed(&r, green: &g, blue: &b, alpha: &a) else { return .primary }
        func linear(_ component: CGFloat) -> Double {
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return luminance > 0.179 ? .black : .white
    }

    static var bubbleUser: Color { ThemeStore.shared.accent }
    static var userBubbleGradient: LinearGradient {
        LinearGradient(
            colors: [accentSecondary, accent],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    // MARK: Juice design direction
    // Deep ink in the dark, warm paper in the light, with a two-colour
    // gradient carrying every action. Everything else is glass and hairline.
    static let ink = Color(red: 0.039, green: 0.039, blue: 0.043)
    static let inkDeep = Color(red: 0.020, green: 0.020, blue: 0.024)
    static let paper = Color(red: 0.902, green: 0.889, blue: 0.865)
    static let paperDeep = Color(red: 0.865, green: 0.851, blue: 0.825)
    static let amberStart = Color(red: 1.00, green: 0.635, blue: 0.227)
    static let amberEnd = Color(red: 1.00, green: 0.478, blue: 0.094)
    static let mint = Color(red: 0.349, green: 0.878, blue: 0.659)
    static let coral = Color(red: 1.00, green: 0.420, blue: 0.420)
    static let terminalInk = Color(red: 0.024, green: 0.024, blue: 0.031)

    static var chatBackground: Color {
        adaptive(light: paper, dark: ink)
    }

    static var groupedBackground: Color {
        adaptive(light: paperDeep, dark: ink)
    }

    static let paperCard = Color(red: 0.945, green: 0.933, blue: 0.910)
    static var primaryInk: Color {
        Color(uiColor: UIColor { traits in
            if traits.accessibilityContrast == .high || traits.userInterfaceStyle == .dark { return .label }
            return UIColor(red: 0.20, green: 0.20, blue: 0.22, alpha: 1)
        })
    }
    static var inactiveTab: Color {
        Color(uiColor: UIColor { traits in
            if traits.accessibilityContrast == .high || traits.userInterfaceStyle == .dark { return .secondaryLabel }
            return UIColor(red: 0.34, green: 0.34, blue: 0.36, alpha: 1)
        })
    }
    static var bubbleAssistant: Color { adaptive(light: paperCard, dark: Color.white.opacity(0.055)) }
    static var cardBackground: Color { adaptive(light: paperCard, dark: Color.white.opacity(0.055)) }
    static var glassTint: Color { adaptive(light: paperCard.opacity(0.65), dark: Color.white.opacity(0.06)) }
    static var glassStroke: Color { adaptive(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.11)) }
    static var glassHighlight: Color { Color.white.opacity(0.18) }
    static var controlFill: Color { adaptive(light: Color.black.opacity(0.05), dark: Color.white.opacity(0.085)) }
    static var controlFillDark: Color { adaptive(light: Color.black.opacity(0.09), dark: Color.white.opacity(0.13)) }
    static var working: Color { accent }
    static var workingWarm: Color { accentSecondary }
    static let warning = Color(red: 0.98, green: 0.62, blue: 0.22)
    static let danger = Color(red: 1.00, green: 0.42, blue: 0.42)
    static let success = Color(red: 0.18, green: 0.72, blue: 0.46)
    static let toggleOn = Color(red: 0.17, green: 0.71, blue: 0.39)
    static let corner: CGFloat = 22

    /// Two-colour pair used by the send button, the brand mark and user bubbles.
    static var actionGradient: LinearGradient {
        LinearGradient(
            colors: [accentSecondary, accent],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func adaptive(light: Color, dark: Color) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }
}

/// Typography for the Juice direction: tight UI sizes and a monospace micro
/// layer for ids, paths and commands.
enum AppFont {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Small uppercase mono label: "shell · dotnet test", "готово 2.4s".
    static func micro(_ size: CGFloat = 10.5) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }
}

private struct PaletteRevisionKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var paletteRevision: Int {
        get { self[PaletteRevisionKey.self] }
        set { self[PaletteRevisionKey.self] = newValue }
    }
}
