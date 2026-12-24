import SwiftUI
import UIKit

enum ScreenshotBadgeStyle: String, CaseIterable, Identifiable {
    case adaptive, aurora, sunset, amethyst, midnight, gold, graphite, ice, ocean, ruby, matrix

    static let storageKey = "opened.screenshot.badge"
    static let enabledKey = "opened.screenshot.badge.enabled"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .adaptive: return CatalogLanguage.text("Акцент приложения", "App accent", "Акцент застосунку")
        case .aurora: return CatalogLanguage.text("Аврора", "Aurora", "Аврора")
        case .sunset: return CatalogLanguage.text("Закат", "Sunset", "Захід сонця")
        case .amethyst: return CatalogLanguage.text("Аметист", "Amethyst", "Аметист")
        case .midnight: return CatalogLanguage.text("Полночь", "Midnight", "Опівніч")
        case .gold: return CatalogLanguage.text("Золото", "Gold", "Золото")
        case .graphite: return CatalogLanguage.text("Графит", "Graphite", "Графіт")
        case .ice: return CatalogLanguage.text("Лёд", "Ice", "Лід")
        case .ocean: return CatalogLanguage.text("Океан", "Ocean", "Океан")
        case .ruby: return CatalogLanguage.text("Рубин", "Ruby", "Рубін")
        case .matrix: return CatalogLanguage.text("Матрица", "Matrix", "Матриця")
        }
    }

    var assetName: String? { self == .adaptive ? nil : "badge-" + rawValue }

    static func adaptiveColor(_ color: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return UIColor(red: 0.045 + r * 0.13, green: 0.045 + g * 0.13,
                           blue: 0.065 + b * 0.13, alpha: 1)
        }
        return UIColor(red: 0.06, green: 0.10, blue: 0.14, alpha: 1)
    }
}

struct ScreenshotBadgePreview: View {
    let style: ScreenshotBadgeStyle
    let width: CGFloat

    var body: some View {
        Group {
            if let assetName = style.assetName {
                Image(assetName)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(verbatim: "Opened Chat")
                    .font(.system(size: width * 0.12, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: ScreenshotBadgeStyle.adaptiveColor(UIColor(AppTheme.accent))), in: Capsule())
            }
        }
        .frame(width: width, height: width / 5)
        .accessibilityHidden(true)
    }
}

struct ScreenshotBadgeSettings: View {
    @AppStorage(ScreenshotBadgeStyle.storageKey) private var selected = ScreenshotBadgeStyle.adaptive.rawValue
    @AppStorage(ScreenshotBadgeStyle.enabledKey) private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selectedStyle: ScreenshotBadgeStyle { ScreenshotBadgeStyle(rawValue: selected) ?? .adaptive }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    private func choose(_ style: ScreenshotBadgeStyle) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            selected = style.rawValue
        }
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $enabled) {
                    Label(CatalogLanguage.text("Показывать бейдж", "Show badge", "Показувати бейдж"), systemImage: "camera.viewfinder")
                }
                .tint(AppTheme.accent)
            } footer: {
                Text(verbatim: CatalogLanguage.text("Бейдж предназначен для скриншотов на iPhone с Dynamic Island и скрывается при сворачивании. Фактическое отображение зависит от iOS.", "The badge is intended for screenshots on Dynamic Island iPhones and hides when minimized. Actual visibility depends on iOS.", "Бейдж призначений для знімків екрана на iPhone з Dynamic Island і ховається під час згортання. Фактичне відображення залежить від iOS."))
            }
            Section {
                Button {
                    choose(.adaptive)
                } label: {
                    HStack(spacing: 10) {
                        Text(verbatim: ScreenshotBadgeStyle.adaptive.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 6)
                        ScreenshotBadgePreview(style: .adaptive, width: 112)
                        if selectedStyle == .adaptive {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedStyle == .adaptive ? [.isSelected] : [])
            }
            Section {
                LazyVGrid(columns: columns, alignment: .center, spacing: 10) {
                    ForEach(ScreenshotBadgeStyle.allCases.filter { $0 != .adaptive }) { style in
                        badgeTile(style)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            } header: {
                Text(verbatim: CatalogLanguage.text("Коллекция", "Collection", "Колекція"))
            }

        }
        .settingsSurface()
        .navigationTitle(Text(verbatim: CatalogLanguage.text("Бейджи", "Badges", "Бейджі")))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func badgeTile(_ style: ScreenshotBadgeStyle) -> some View {
        let isSelected = selectedStyle == style
        return Button {
            choose(style)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 3) {
                    Text(verbatim: style.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                    }
                }
                if let assetName = style.assetName {
                    Image(assetName)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppTheme.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isSelected ? AppTheme.accent : AppTheme.glassStroke, lineWidth: isSelected ? 1.7 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: style.title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

}

/// A tiny brand mark drawn *behind* the physical Dynamic Island. It is not a
/// Live Activity, status item, or screenshot notification handler: UIKit posts
/// the latter only after capture. The system may omit the cutout when capturing
/// a still image, which reveals this ordinary app-window content.
struct ScreenshotBrand: UIViewRepresentable {
    let accent: Color
    let style: ScreenshotBadgeStyle
    let enabled: Bool

    func makeUIView(context: Context) -> ScreenshotBrandProbe {
        let view = ScreenshotBrandProbe(frame: .zero)
        view.updateAppearance(UIColor(accent), style: style, enabled: enabled)
        return view
    }

    func updateUIView(_ view: ScreenshotBrandProbe, context: Context) {
        view.updateAppearance(UIColor(accent), style: style, enabled: enabled)
        view.updateVisibility()
    }

    static func dismantleUIView(_ view: ScreenshotBrandProbe, coordinator: ()) {
        view.detach()
    }
}

final class ScreenshotBrandProbe: UIView {
    private let badge = UILabel()
    private let badgeImage = UIImageView()
    private var enabled = true
    private var appliedStyle: ScreenshotBadgeStyle?
    private weak var installedWindow: UIWindow?
    private var suspended = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        badge.isUserInteractionEnabled = false
        badge.isAccessibilityElement = false
        badge.accessibilityElementsHidden = true
        badge.text = "Opened Chat"
        badge.textAlignment = .center
        badge.textColor = .white
        badge.font = .systemFont(ofSize: 12, weight: .heavy)
        badge.adjustsFontSizeToFitWidth = true
        badge.minimumScaleFactor = 0.8
        badge.layer.cornerRadius = 10
        badge.clipsToBounds = true
        badge.isHidden = true
        badgeImage.frame = badge.bounds
        badgeImage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        badgeImage.contentMode = .scaleAspectFit
        badgeImage.isUserInteractionEnabled = false
        badgeImage.accessibilityElementsHidden = true
        badge.addSubview(badgeImage)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(activate(_:)), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(activate(_:)), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(geometryOrCaptureChanged(_:)), name: UIScreen.capturedDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(geometryOrCaptureChanged(_:)), name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateAppearance(_ color: UIColor, style: ScreenshotBadgeStyle, enabled: Bool) {
        self.enabled = enabled
        if appliedStyle != style {
            appliedStyle = style
            badgeImage.image = style.assetName.flatMap { UIImage(named: $0) }
        }
        if badgeImage.image != nil {
            badge.text = nil
            badge.backgroundColor = .clear
            badgeImage.isHidden = false
        } else {
            badge.text = "Opened Chat"
            badge.backgroundColor = ScreenshotBadgeStyle.adaptiveColor(color)
            badgeImage.isHidden = true
        }
        if !enabled { badge.isHidden = true }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if installedWindow !== window {
            badge.removeFromSuperview()
            installedWindow = window
            if let window {
                // Use the scene's ordinary application window; don't create a
                // system-level overlay or change the status bar / Dynamic Island.
                window.addSubview(badge)
            }
            suspended = UIApplication.shared.applicationState != .active
                || window?.windowScene?.activationState != .foregroundActive
        }
        updateVisibility()
        // Safe-area metrics may not be available during initial attachment.
        DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateVisibility()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateVisibility()
    }

    private func belongsToScene(_ note: Notification) -> Bool {
        guard let scene = note.object as? UIScene else { return true }
        return scene === installedWindow?.windowScene
    }

    @objc private func suspend(_ note: Notification) {
        guard belongsToScene(note) else { return }
        suspended = true
        // Hide synchronously on deactivation, before the usual switcher snapshot.
        UIView.performWithoutAnimation { badge.isHidden = true }
    }

    @objc private func activate(_ note: Notification) {
        guard belongsToScene(note) else { return }
        suspended = false
        updateVisibility()
        DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
    }

    @objc private func geometryOrCaptureChanged(_ note: Notification) {
        updateVisibility()
        DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
    }

    func updateVisibility() {
        guard let window = installedWindow, let scene = window.windowScene,
              enabled, !suspended, UIApplication.shared.applicationState == .active,
              scene.activationState == .foregroundActive,
              UIDevice.current.userInterfaceIdiom == .phone,
              scene.interfaceOrientation == .portrait,
              window.bounds.width < window.bounds.height,
              !window.screen.isCaptured else {
            badge.isHidden = true
            return
        }
        // Public UIKit has no hardware cutout geometry API. Only use the
        // conservative tall-portrait safe-area range seen on Island iPhones;
        // skip conventional notches, landscape, tablets and unfamiliar layouts.
        let top = window.safeAreaInsets.top
        guard (59...66).contains(top), (350...460).contains(window.bounds.width) else {
            badge.isHidden = true
            return
        }
        // Smaller than the idle Island, so it remains behind the black
        // hardware/system region. No interaction, no accessible element.
        let size = CGSize(width: 100, height: 20)
        let center = CGPoint(x: window.bounds.midX, y: top * 0.51)
        badge.frame = CGRect(x: center.x - size.width / 2,
                             y: center.y - size.height / 2,
                             width: size.width, height: size.height)
        badge.isHidden = false
    }

    func detach() {
        suspended = true
        badge.isHidden = true
        badge.removeFromSuperview()
        installedWindow = nil
        NotificationCenter.default.removeObserver(self)
    }
}
