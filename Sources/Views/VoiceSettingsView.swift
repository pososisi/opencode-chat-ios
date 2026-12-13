import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        List {
            Section {
                NavigationLink {
                    GroqSettingsView()
                } label: {
                    serviceRow(
                        provider: .groq,
                        subtitle: store.groqKeyPresent
                            ? "Whisper · ключ подключён"
                            : "Whisper · ключ не добавлен"
                    )
                }

                NavigationLink {
                    SpeechmaticsSettingsView()
                } label: {
                    serviceRow(
                        provider: .speechmatics,
                        subtitle: store.speechmaticsKeyPresent
                            ? "\(store.speechmaticsLanguageTitle) · ключ подключён"
                            : "Ключ не добавлен"
                    )
                }
            } header: {
                Text("Распознавание речи")
            } footer: {
                Text("Откройте сервис и включите «Использовать в диалоге», чтобы он расшифровывал вашу речь. Галочка отмечает активный сервис, второй остаётся подключённым и готовым к переключению.")
            }

            Section {
                Label("Ключи хранятся в Keychain на iPhone", systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold))
                Text("Groq дополнительно подключается к вашему серверу OpenCode — только чтобы текстовые модели появились в каталоге. Аудио и Speechmatics работают напрямую с телефона, сервер OpenCode его не получает.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Link(destination: URL(string: "https://docs.speechmatics.com/")!) {
                    Label("Документация Speechmatics", systemImage: "book")
                }
                .font(.footnote)
            } header: {
                Text("Как это работает")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Речь и голос")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func serviceRow(provider: SpeechProvider, subtitle: String) -> some View {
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
                HStack(spacing: 6) {
                    Text(provider.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)

                    if store.speechProvider == provider {
                        Text("в диалоге")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(AppTheme.accent.opacity(0.12))
                            )
                    }
                }

                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
