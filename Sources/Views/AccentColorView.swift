import SwiftUI

private enum AccentColorTarget: Hashable {
    case primary
    case secondary
}

@MainActor
struct AccentColorView: View {
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var iconSelection = AppIconSelection.shared
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("opened.appearance.mode") private var appearanceMode = "system"
    @AppStorage(ScreenshotBadgeStyle.storageKey) private var screenshotBadgeStyle = ScreenshotBadgeStyle.adaptive.rawValue
    @AppStorage(ScreenshotBadgeStyle.enabledKey) private var screenshotBadgeEnabled = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var target: AccentColorTarget = .primary
    @State private var showCustomColor = false

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        List {
            Section {
                preview
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
            }

            Section("Тема") {
                Picker("Оформление", selection: $appearanceMode) {
                    Text("Как в системе").tag("system")
                    Text("Светлая").tag("light")
                    Text("Тёмная").tag("dark")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            Section {
                NavigationLink { ScreenshotBadgeSettings() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: CatalogLanguage.text("Бейджи", "Badges", "Бейджі"))
                                .font(.body.weight(.semibold))
                            Text(verbatim: screenshotBadgeEnabled
                                 ? (ScreenshotBadgeStyle(rawValue: screenshotBadgeStyle) ?? .adaptive).title
                                 : CatalogLanguage.text("Выключено", "Off", "Вимкнено"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if screenshotBadgeEnabled {
                            ScreenshotBadgePreview(style: ScreenshotBadgeStyle(rawValue: screenshotBadgeStyle) ?? .adaptive, width: 100)
                        }
                    }
                }
                NavigationLink { AppIconSettings() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "app")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: CatalogLanguage.text("Иконки", "Icons", "Іконки"))
                                .font(.body.weight(.semibold))
                            Text(verbatim: iconSelection.selected.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(iconSelection.selected.previewName)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                    }
                }
            }

            Section("Акцентные цвета") {
                VStack(spacing: 0) {
                    roleRow(
                        .primary,
                        title: "Основной",
                        subtitle: "Акценты и иконки",
                        color: theme.accent
                    )

                    Divider()
                        .padding(.leading, 50)

                    roleRow(
                        .secondary,
                        title: "Дополнительный",
                        subtitle: theme.secondaryEnabled ? "Градиент и свечение" : "Выключен",
                        color: theme.secondaryEnabled
                            ? theme.secondary
                            : Color.secondary.opacity(0.35)
                    )
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }

            if target == .secondary {
                Section {
                    Toggle(isOn: Binding(
                        get: { theme.secondaryEnabled },
                        set: { theme.setSecondaryEnabled($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Использовать дополнительный цвет")
                                .font(.subheadline.weight(.medium))
                            Text(theme.secondaryEnabled
                                 ? "Вторая точка градиента"
                                 : "Только основной цвет")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(theme.accent)
                }
            }

            if target == .primary || theme.secondaryEnabled {
                Section {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(ThemeStore.presets) { preset in
                            paletteButton(
                                title: preset.name,
                                subtitle: target == .primary ? "Акцент" : "Градиент",
                                swatch: AnyShapeStyle(LinearGradient(
                                    colors: [preset.bright, preset.base],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )),
                                selected: isPresetSelected(preset),
                                tint: target == .primary ? preset.base : preset.bright
                            ) {
                                selectPreset(preset)
                            }
                        }

                        customButton
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.clear)
                } header: {
                    Text("Готовая палитра")
                } footer: {
                    Text(LocalizedStringKey(paletteFooter))
                }
            }
        }
        .settingsSurface()
        .navigationTitle(Text("Внешний вид"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: iconSelection.sync)
        .onChange(of: scenePhase) { phase in if phase == .active { iconSelection.sync() } }
        .sheet(isPresented: $showCustomColor) {
            CustomColorSheet(target: target)
        }
    }

    private var paletteFooter: String {
        switch target {
        case .primary:
            return "Основной цвет задаёт акценты, выделение, иконки и кнопки."
        case .secondary:
            return "Дополнительный цвет — вторая точка градиента сообщений, кнопки отправки и свечения фона."
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Circle()
                        .fill(AppTheme.accent)
                        .frame(width: 9, height: 9)
                    if theme.secondaryEnabled {
                        Circle()
                            .fill(AppTheme.accentSecondary)
                            .frame(width: 9, height: 9)
                    }
                }
                Text("Предпросмотр")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(AppTheme.accent)
            }

            HStack {
                Spacer(minLength: 40)
                Text("Как выглядит акцент")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.actionInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        Capsule(style: .continuous)
                            .fill(AppTheme.userBubbleGradient)
                    )
            }

            HStack(spacing: 8) {
                Image(systemName: "paperclip")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(AppTheme.controlFill))

                Text("Сообщение")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Spacer()

                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppTheme.actionInk)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(AppTheme.actionGradient))
                    .shadow(color: AppTheme.accent.opacity(0.36), radius: 6, y: 3)
            }
            .padding(7)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.8)
            )
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(AppTheme.glassStroke, lineWidth: 1)
        )
        .padding(.vertical, 2)
    }

    private func roleRow(
        _ value: AccentColorTarget,
        title: String,
        subtitle: String,
        color: Color
    ) -> some View {
        let selected = target == value

        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                target = value
            }
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(color)
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                    )
                    .overlay {
                        if value == .secondary && !theme.secondaryEnabled {
                            Image(systemName: "minus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }

                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: L10n.text(title))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(LocalizedStringKey(subtitle))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) цвет")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func isPresetSelected(_ preset: AccentPreset) -> Bool {
        switch target {
        case .primary:
            return theme.accentID == preset.id
        case .secondary:
            return theme.secondaryPresetID == preset.id
        }
    }

    private func selectPreset(_ preset: AccentPreset) {
        switch target {
        case .primary:
            theme.select(preset.id)
        case .secondary:
            theme.setSecondary(preset.bright)
        }
    }

    private var customButton: some View {
        let selected: Bool
        let subtitle: String
        let tint: Color

        switch target {
        case .primary:
            selected = theme.isCustom
            subtitle = selected ? (theme.customHex ?? "Акцент") : "Выбрать"
            tint = theme.accent
        case .secondary:
            selected = theme.isCustomSecondary
            subtitle = selected ? (theme.secondaryHex ?? "Цвет") : "Выбрать"
            tint = theme.secondary
        }

        return paletteButton(
            title: "Свой цвет",
            subtitle: subtitle,
            swatch: selected
                ? AnyShapeStyle(LinearGradient(
                    colors: [theme.secondary, theme.accent],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                : AnyShapeStyle(AngularGradient(
                    colors: [
                        .red, .orange, .yellow, .green,
                        .cyan, .blue, .purple, .red
                    ],
                    center: .center
                )),
            selected: selected,
            tint: tint
        ) {
            showCustomColor = true
        }
        .accessibilityLabel("Свой цвет")
    }

    private func paletteButton(
        title: String,
        subtitle: String,
        swatch: AnyShapeStyle,
        selected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(swatch)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: tint.opacity(selected ? 0.28 : 0), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: L10n.text(title))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Text(LocalizedStringKey(subtitle))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }

                Spacer(minLength: 2)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected
                          ? tint.opacity(0.10)
                          : Color(uiColor: .tertiarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? tint.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

private struct CustomColorSheet: View {
    let target: AccentColorTarget

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeStore.shared

    @State private var draft = Color.orange
    @State private var loaded = false

    private var title: String {
        switch target {
        case .primary:
            return "Основной цвет"
        case .secondary:
            return "Дополнительный цвет"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ColorPicker(L10n.text(title), selection: $draft, supportsOpacity: false)

                    HStack {
                        Text("HEX")
                        Spacer()
                        Text(ThemeStore.hex(from: draft) ?? "—")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Цвет сохранится только на этом устройстве и попадёт в облачную копию MEGA.")
                }

                if target == .primary, theme.isCustom {
                    Section {
                        Button(role: .destructive) {
                            theme.resetCustom()
                            dismiss()
                        } label: {
                            Label("Убрать свой цвет", systemImage: "trash")
                        }
                    }
                }

                if target == .secondary, theme.secondaryHex != nil {
                    Section {
                        Button(role: .destructive) {
                            theme.resetSecondary()
                            dismiss()
                        } label: {
                            Label("Сбросить дополнительный цвет", systemImage: "trash")
                        }
                    }
                }
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .navigationTitle(Text("Свой цвет"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        switch target {
                        case .primary:
                            theme.applyCustom(draft)
                        case .secondary:
                            theme.setSecondary(draft)
                        }
                        dismiss()
                    }.tint(AppTheme.accent)
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                guard !loaded else { return }
                switch target {
                case .primary:
                    draft = theme.accent
                case .secondary:
                    draft = theme.secondary
                }
                loaded = true
            }
        }
        .presentationDetents([.medium])
    }
}
