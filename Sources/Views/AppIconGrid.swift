import SwiftUI
import UIKit

enum AppIconVariant: String, CaseIterable, Identifiable {
    case standard, ink, graphite, pearl, ocean, sky, mint, lime, coral, sunset, midnight, gold

    var id: String { rawValue }
    var alternateName: String? { self == .standard ? nil : "AppIcon" + rawValue.capitalized }
    var previewName: String { "icon-preview-" + rawValue }

    var title: String {
        switch self {
        case .standard: return CatalogLanguage.text("Основная", "Default", "Основна")
        case .ink: return CatalogLanguage.text("Чернила", "Ink", "Чорнило")
        case .graphite: return CatalogLanguage.text("Призма", "Prism", "Призма")
        case .pearl: return CatalogLanguage.text("Фуксия", "Fuchsia", "Фуксія")
        case .ocean: return CatalogLanguage.text("Кобальт", "Cobalt", "Кобальт")
        case .sky: return CatalogLanguage.text("Лазурь", "Azure", "Лазур")
        case .mint: return CatalogLanguage.text("Изумруд", "Emerald", "Смарагд")
        case .lime: return CatalogLanguage.text("Лайм", "Lime", "Лайм")
        case .coral: return CatalogLanguage.text("Рубин", "Ruby", "Рубін")
        case .sunset: return CatalogLanguage.text("Закат", "Sunset", "Захід сонця")
        case .midnight: return CatalogLanguage.text("Космос", "Cosmos", "Космос")
        case .gold: return CatalogLanguage.text("Золото", "Gold", "Золото")
        }
    }
}

/// UIKit can report nil or a stale alternateIconName after a successful
/// alternate-icon change (particularly in sideloaded builds). The success
/// callback is the authoritative receipt. Never replace it with a later
/// nil/stale read; on first migration use a recognized system alternate name.
@MainActor
final class AppIconSelection: ObservableObject {
    static let shared = AppIconSelection()
    private static let confirmedKey = "opened.app-icon.confirmed.v1"
    @Published private(set) var selected: AppIconVariant = .standard
    @Published private(set) var supported = false
    @Published private(set) var changing: AppIconVariant?
    @Published private(set) var error: String?

    private init() { sync() }

    func sync() {
        supported = UIApplication.shared.supportsAlternateIcons
        guard changing == nil else { return }
        if let saved = UserDefaults.standard.string(forKey: Self.confirmedKey),
           let variant = AppIconVariant(rawValue: saved) {
            selected = variant
        } else if let name = UIApplication.shared.alternateIconName,
                  let variant = AppIconVariant.allCases.first(where: { $0.alternateName == name }) {
            remember(variant)
        }
    }

    func choose(_ variant: AppIconVariant) {
        guard supported, changing == nil else { return }
        // Permit re-selecting the standard icon if no reliable selection
        // receipt exists yet, e.g. following an update from an older build.
        if variant == selected, UserDefaults.standard.string(forKey: Self.confirmedKey) != nil { return }
        changing = variant
        UIApplication.shared.setAlternateIconName(variant.alternateName) { failure in
            DispatchQueue.main.async {
                if let failure {
                    self.error = failure.localizedDescription
                } else {
                    self.remember(variant)
                }
                self.changing = nil
            }
        }
    }

    func clearError() { error = nil }

    private func remember(_ variant: AppIconVariant) {
        UserDefaults.standard.set(variant.rawValue, forKey: Self.confirmedKey)
        selected = variant
    }
}

@MainActor
struct AppIconSettings: View {
    var body: some View {
        List {
            Section {
                AppIconGrid()
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }
        }
        .settingsSurface()
        .navigationTitle(Text(verbatim: CatalogLanguage.text("Иконки", "Icons", "Іконки")))
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct AppIconGrid: View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var selection = AppIconSelection.shared

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: 3)
    }

    var body: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
                ForEach(AppIconVariant.allCases) { variant in
                    iconTile(variant)
                }
            }
            .padding(.vertical, 6)

            if !selection.supported {
                Text(verbatim: CatalogLanguage.text("Эта сборка или устройство не поддерживает смену иконки.", "This build or device does not support changing the icon.", "Ця збірка або пристрій не підтримує зміну іконки."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: selection.sync)
        .onChange(of: phase) { state in if state == .active { selection.sync() } }
        .alert(CatalogLanguage.text("Не удалось изменить иконку", "Could not change icon", "Не вдалося змінити іконку"),
               isPresented: Binding(get: { selection.error != nil }, set: { if !$0 { selection.clearError() } })) {
            Button("OK") { selection.clearError() }
        } message: {
            Text(verbatim: selection.error ?? "")
        }
    }

    private func iconTile(_ variant: AppIconVariant) -> some View {
        let selected = selection.selected == variant
        return Button {
            selection.choose(variant)
        } label: {
            VStack(spacing: 7) {
                Image(variant.previewName)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFit()
                    .frame(maxWidth: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 21, style: .continuous)
                            .strokeBorder(selected ? AppTheme.accent : AppTheme.glassStroke,
                                          lineWidth: selected ? 2.5 : 0.8)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if selection.changing == variant {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                                .padding(6)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(4)
                        } else if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.black, AppTheme.accent)
                                .padding(4)
                        }
                    }
                Text(verbatim: variant.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!selection.supported || selection.changing != nil)
        .accessibilityLabel(Text(verbatim: variant.title))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

}
