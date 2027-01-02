import SwiftUI

struct OpenAIVoiceSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var key = ""

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "OpenAI", detail: CatalogLanguage.text("Синтез речи", "Speech synthesis", "Синтез мовлення"),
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
                }.nativeStretchActionButton().tint(AppTheme.accent)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if store.openAIVoiceKeyPresent {
                    Button("Удалить ключ", role: .destructive) {
                        KeychainStore.delete(OpenAIVoiceClient.keyName)
                        store.openAIVoiceKeyPresent = false
                        if store.speechProvider == .openAI { store.selectAgentVoice(.system) }
                    }
                    persistentValuePicker(scope: store.menuReceiptScope + "|openai-voice",
                        currentScope: { store.menuReceiptScope + "|openai-voice" }, title: L10n.text("Голос"),
                        choices: OpenAIVoiceClient.voices.map { ($0, $0.capitalized) }, selection: $store.openAIVoice)
                }
                Button {
                    store.selectAgentVoice(.openAI)
                } label: {
                    Label(CatalogLanguage.text("Использовать для озвучивания", "Use for response speech", "Використовувати для озвучування"), systemImage: store.speechProvider == .openAI && store.voiceTTSEnabled ? "checkmark.circle.fill" : "circle")
                }
                .disabled(!store.openAIVoiceKeyPresent)
            } header: {
                Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
            } footer: {
                IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("Текст ответов отправляется в OpenAI для синтеза речи и может расходовать лимит API. Расшифровка голосовых всегда остаётся на iPhone.", "Reply text goes directly to OpenAI for speech synthesis and may use API credits. Voice transcription always stays on iPhone.", "Текст відповідей надсилається до OpenAI для синтезу мовлення й може витрачати ліміт API. Розшифрування голосових завжди лишається на iPhone."))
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
