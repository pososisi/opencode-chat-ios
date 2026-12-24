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

@MainActor
struct AppIconGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var phase
    @State private var activeName: String?
    @State private var supported = false
    @State private var changingName: String?
    @State private var error: String?

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12),
              count: dynamicTypeSize.isAccessibilitySize ? 2 : 3)
    }

    var body: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
                ForEach(AppIconVariant.allCases) { variant in
                    iconTile(variant)
                }
            }
            .padding(.vertical, 6)

            if !supported {
                Text(verbatim: CatalogLanguage.text("Эта сборка или устройство не поддерживает смену иконки.", "This build or device does not support changing the icon.", "Ця збірка або пристрій не підтримує зміну іконки."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: sync)
        .onChange(of: phase) { state in if state == .active { sync() } }
        .alert(CatalogLanguage.text("Не удалось изменить иконку", "Could not change icon", "Не вдалося змінити іконку"),
               isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(verbatim: error ?? "")
        }
    }

    private func iconTile(_ variant: AppIconVariant) -> some View {
        let selected = activeName == variant.alternateName
        return Button {
            choose(variant)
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
                        if changingName == variant.id {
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
        .disabled(!supported || changingName != nil)
        .accessibilityLabel(Text(verbatim: variant.title))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func sync() {
        supported = UIApplication.shared.supportsAlternateIcons
        activeName = UIApplication.shared.alternateIconName
    }

    private func choose(_ variant: AppIconVariant) {
        guard supported, changingName == nil, activeName != variant.alternateName else { return }
        changingName = variant.id
        UIApplication.shared.setAlternateIconName(variant.alternateName) { failure in
            DispatchQueue.main.async {
                changingName = nil
                sync()
                if let failure { error = failure.localizedDescription }
            }
        }
    }
}
