import SwiftUI

struct AccentColorView: View {
    @ObservedObject private var theme = ThemeStore.shared

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            Section {
                preview
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
            }

            Section {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ThemeStore.presets) { preset in
                        presetButton(preset)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Готовая палитра")
            } footer: {
                Text("Первый цвет — акценты, выделение и иконки. Второй задаёт вторую точку градиента.")
            }

            Section {
                ColorPicker(
                    "Второй цвет",
                    selection: Binding(
                        get: { theme.secondary },
                        set: { theme.setSecondary($0) }
                    ),
                    supportsOpacity: false
                )

                if theme.isCustomSecondary, let hex = theme.secondaryHex {
                    HStack {
                        Text("Текущий оттенок")
                        Spacer()
                        Text(hex)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    theme.resetSecondary()
                } label: {
                    Label("Вернуть цвет из палитры", systemImage: "arrow.counterclockwise")
                }
                .disabled(!theme.isCustomSecondary)
            } header: {
                Text("Второй цвет")
            } footer: {
                Text("Отвечает за градиент сообщений клиента, кнопки отправки и голосового диалога, бренд-знака и тёплого свечения фона.")
            }

            Section {
                ColorPicker(
                    "Свой цвет",
                    selection: Binding(
                        get: { theme.accent },
                        set: { theme.applyCustom($0) }
                    ),
                    supportsOpacity: false
                )

                if theme.isCustom, let hex = theme.customHex {
                    HStack {
                        Text("Текущий оттенок")
                        Spacer()
                        Text(hex)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Button(role: .destructive) {
                    theme.select("iris")
                    theme.resetCustom()
                } label: {
                    Label("Вернуть палитру по умолчанию", systemImage: "arrow.counterclockwise")
                }
                .disabled(!theme.isCustom)
            } header: {
                Text("Свой оттенок")
            } footer: {
                Text("Потяните за круг, чтобы выбрать точный цвет. Он сохранится только на этом устройстве.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Акцентный цвет")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Circle()
                        .fill(AppTheme.accent)
                        .frame(width: 9, height: 9)
                    Circle()
                        .fill(AppTheme.accentSecondary)
                        .frame(width: 9, height: 9)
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
                    .foregroundStyle(.white)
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
                    .foregroundStyle(Color(red: 0.08, green: 0.04, blue: 0.01))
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

    private func presetButton(_ preset: AccentPreset) -> some View {
        let selected = theme.accentID == preset.id
        return Button {
            theme.select(preset.id)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [preset.bright, preset.base],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)
                    .shadow(color: preset.base.opacity(0.30), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("Акцент")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(preset.base)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? preset.base.opacity(0.10) : Color(uiColor: .tertiarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? preset.base.opacity(0.35) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Палитра \(preset.name)")
    }
}
