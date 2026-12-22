import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        List {
            Section {
                NavigationLink { OpenAIVoiceSettings() } label: {
                    serviceRow(provider: .openAI, subtitle: store.openAIVoiceKeyPresent ? "Ключ подключён" : "Локальная речь iOS · без ключа")
                }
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

                NavigationLink {
                    DeepgramSettingsView()
                } label: {
                    serviceRow(
                        provider: .deepgram,
                        subtitle: store.deepgramSubtitle
                    )
                }
            } header: {
                Text("Сервисы")
            } footer: {
                Text("Откройте сервис и включите «Использовать в диалоге», чтобы он расшифровывал вашу речь и озвучивал ответы. Галочка отмечает активный сервис, остальные остаются подключёнными и готовыми к переключению.")
            }

            Section {
                Label("Ключи хранятся в Keychain на iPhone", systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold))
                Text("Groq дополнительно подключается к вашему серверу OpenCode — только чтобы текстовые модели появились в каталоге. Аудио, Speechmatics и Deepgram работают напрямую с телефона, сервер OpenCode его не получает.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Link(destination: URL(string: "https://developers.deepgram.com/")!) {
                    Label("Документация Deepgram", systemImage: "book")
                }
                .font(.footnote)

                Link(destination: URL(string: "https://docs.speechmatics.com/")!) {
                    Label("Документация Speechmatics", systemImage: "book")
                }
                .font(.footnote)
            } header: {
                Text("Как это работает")
            }
        }
        .settingsSurface()
        .navigationTitle(Text("Речь и голос"))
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
        case .openAI: return AppTheme.accent
        case .groq:
            return Color(red: 0.95, green: 0.36, blue: 0.10)
        case .speechmatics:
            return Color(red: 0.16, green: 0.52, blue: 0.86)
        case .deepgram:
            return Color(red: 0.13, green: 0.72, blue: 0.52)
        }
    }
}
