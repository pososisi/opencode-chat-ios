import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        List {
            Section {
                providerRow(
                    .groq,
                    detail: store.groqKeyPresent
                        ? "Whisper · ключ подключён"
                        : "Whisper · ключ не добавлен"
                )
                providerRow(
                    .speechmatics,
                    detail: store.speechmaticsKeyPresent
                        ? "\(store.speechmaticsLanguageTitle) · ключ подключён"
                        : "Ключ не добавлен"
                )
            } header: {
                Text("Распознавание речи")
            } footer: {
                Text("Выбранный сервис расшифровывает вашу речь в голосовом диалоге. Ключ и настройки каждого сервиса — ниже.")
            }

            Section("Сервисы") {
                NavigationLink {
                    GroqSettingsView()
                } label: {
                    integrationRow(
                        title: "Groq",
                        subtitle: store.groqSubtitle,
                        icon: "bolt.fill",
                        color: Color(red: 0.95, green: 0.36, blue: 0.10)
                    )
                }

                NavigationLink {
                    SpeechmaticsSettingsView()
                } label: {
                    integrationRow(
                        title: "Speechmatics",
                        subtitle: store.speechmaticsSubtitle,
                        icon: "waveform",
                        color: Color(red: 0.16, green: 0.52, blue: 0.86)
                    )
                }
            }

            Section {
                LabeledContent("Ответы") {
                    Text(ttsSummary)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                NavigationLink {
                    GroqSettingsView()
                } label: {
                    Label("Настроить озвучку в Groq", systemImage: "speaker.wave.2.fill")
                }
            } header: {
                Text("Озвучка")
            } footer: {
                Text("Системный голос iOS хорошо читает по-русски. Groq Orpheus доступен для английского и арабского и требует ключ Groq.")
            }

            Section {
                Label("Ключи хранятся в Keychain на iPhone", systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold))
                Text("Groq дополнительно подключается к вашему серверу OpenCode — только чтобы текстовые модели появились в каталоге. Аудио и Speechmatics работают напрямую с телефона, сервер OpenCode его не получает.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Как это работает")
            }

            Section {
                Link(destination: URL(string: "https://docs.speechmatics.com/")!) {
                    Label("Документация Speechmatics", systemImage: "book")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Речь и голос")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var ttsSummary: String {
        if store.groqTTSMode == .groq, store.groqKeyPresent {
            return "Groq Orpheus · \(store.groqTTSVoice)"
        }
        return "Системный голос iOS"
    }

    private func providerRow(_ provider: SpeechProvider, detail: String) -> some View {
        Button {
            store.speechProvider = provider
            AppHaptics.light()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(providerColor(provider).opacity(0.16))
                    Image(systemName: provider.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(providerColor(provider))
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: store.speechProvider == provider
                        ? "checkmark.circle.fill"
                        : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(
                        store.speechProvider == provider
                            ? AppTheme.accent
                            : Color.secondary.opacity(0.35)
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Распознавание: \(provider.title)")
        .accessibilityValue(store.speechProvider == provider ? "выбрано" : "не выбрано")
    }

    private func integrationRow(
        title: String,
        subtitle: String,
        icon: String,
        color: Color
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color.opacity(0.16))
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func providerColor(_ provider: SpeechProvider) -> Color {
        switch provider {
        case .groq:
            return Color(red: 0.95, green: 0.36, blue: 0.10)
        case .speechmatics:
            return Color(red: 0.16, green: 0.52, blue: 0.86)
        }
    }
}
