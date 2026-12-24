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
            Section {
                IntegrationCredentialStatus(configured: store.openAIVoiceKeyPresent)
                IntegrationCredentialField(text: $key, saved: store.openAIVoiceKeyPresent)
                Button {
                    let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    KeychainStore.save(value, for: OpenAIVoiceClient.keyName)
                    key = ""
                    store.openAIVoiceKeyPresent = OpenAIVoiceClient.hasKey
                } label: {
                    IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.save)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
            } header: {
                Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
            } footer: {
                IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("С ключом аудио идёт напрямую OpenAI и может быть платным. Без ключа работает системный голос iOS. Голос синтезируется ИИ.", "With a key, audio goes directly to OpenAI and may be billed. Without a key, iOS system voice is used. Voice is AI synthesized.", "З ключем аудіо йде напряму OpenAI і може бути платним. Без ключа працює системний голос iOS. Голос синтезує ШІ."))
            }
            Section {
                IntegrationDocumentationLink(title: CatalogLanguage.text("Документация и ключи", "Documentation and keys", "Документація та ключі"), destination: URL(string: "https://platform.openai.com/docs")!)
            } header: {
                Text(verbatim: CatalogLanguage.text("Документация", "Documentation", "Документація"))
            }
        }
        .integrationSurface()
        .navigationTitle("OpenAI")
    }
}
