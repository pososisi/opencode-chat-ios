import SwiftUI

struct AccentColorView: View {
    @ObservedObject private var theme = ThemeStore.shared

    @State private var showCustomColor = false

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
                HStack(alignment: .top, spacing: 10) {
                    colorTile(
                        title: "Первый цвет",
                        subtitle: "Акценты",
                        selection: Binding(
                            get: { theme.accent },
                            set: { theme.applyCustom($0) }
                        )
                    )

                    colorTile(
                        title: "Второй цвет",
                        subtitle: "Градиент",
                        selection: Binding(
                            get: { theme.secondary },
                            set: { theme.setSecondary($0) }
                        )
                    )
                }
                .padding(.vertical, 4)
            }

            Section {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ThemeStore.presets) { preset in
                        presetButton(preset)
                    }

                    customButton
                }
                .padding(.vertical, 4)
            } header: {
                Text("Готовая палитра")
            } footer: {
                Text("Первый цвет — акценты, выделение и иконки. Второй задаёт вторую точку градиента сообщений, кнопки отправки и свечения фона.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Акцентный цвет")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showCustomColor) {
            CustomColorSheet()
        }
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

    private func colorTile(
        title: String,
        subtitle: String,
        selection: Binding<Color>
    ) -> some View {
        VStack(spacing: 7) {
            ColorPicker(title, selection: selection, supportsOpacity: false)
                .labelsHidden()
                .accessibilityLabel(title)

            VStack(spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemBackground))
        )
    }

    private var customButton: some View {
        let selected = theme.isCustom

        return Button {
            showCustomColor = true
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(
                        selected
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
                            ))
                    )
                    .frame(width: 32, height: 32)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: theme.accent.opacity(selected ? 0.30 : 0), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Свой цвет")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(selected ? (theme.customHex ?? "Акцент") : "Выбрать")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? theme.accent.opacity(0.10) : Color(uiColor: .tertiarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? theme.accent.opacity(0.35) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Свой цвет")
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
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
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

private struct CustomColorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeStore.shared

    @State private var draft = Color.orange
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ColorPicker("Первый цвет", selection: $draft, supportsOpacity: false)

                    HStack {
                        Text("HEX")
                        Spacer()
                        Text(ThemeStore.hex(from: draft) ?? "—")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Цвет сохранится только на этом устройстве. Второй цвет пары настраивается на предыдущем экране.")
                }

                if theme.isCustom {
                    Section {
                        Button(role: .destructive) {
                            theme.resetCustom()
                            dismiss()
                        } label: {
                            Label("Убрать свой цвет", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("Свой цвет")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        theme.applyCustom(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                guard !loaded else { return }
                draft = theme.accent
                loaded = true
            }
        }
        .presentationDetents([.medium])
    }
}
