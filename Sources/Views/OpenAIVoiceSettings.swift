import SwiftUI

struct OpenAIVoiceSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var key = ""

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "OpenAI", detail: CatalogLanguage.text("Распознавание и синтез речи", "Transcription and speech synthesis", "Розпізнавання та синтез мовлення"),
                                        symbol: "waveform", metadata: .service("openai-voice"))
            }
            Section("OpenAI") {
                SecureField("API-ключ OpenAI", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Сохранить ключ") {
                    let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    KeychainStore.save(value, for: OpenAIVoiceClient.keyName)
                    key = ""
                    store.openAIVoiceKeyPresent = OpenAIVoiceClient.hasKey
                }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if store.openAIVoiceKeyPresent {
                    Button("Удалить ключ", role: .destructive) {
                        KeychainStore.delete(OpenAIVoiceClient.keyName)
                        store.openAIVoiceKeyPresent = false
                    }
                    Picker("Голос", selection: $store.openAIVoice) {
                        ForEach(OpenAIVoiceClient.voices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
                Button {
                    store.speechProvider = .openAI
                } label: {
                    Label("Использовать в диалоге", systemImage: store.speechProvider == .openAI ? "checkmark.circle.fill" : "circle")
                }
            }
            Section {
                Text("С отдельным API-ключом аудио отправляется OpenAI напрямую с iPhone. Запросы оплачиваются отдельно. Без ключа используются локальное распознавание и системный голос iOS.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Голос создаётся искусственным интеллектом, а не человеком.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .integrationSurface()
        .navigationTitle("OpenAI")
    }
}
