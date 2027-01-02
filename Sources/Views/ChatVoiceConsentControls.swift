import SwiftUI

/// A native menu can choose a connected voice without leaving the chat. The
/// first use of a self-hosted VoiceStudio endpoint still requires affirmative,
/// endpoint-bound consent before we select it as the active agent voice.
struct ChatVoiceConsentRequest {
    let snapshot: VoiceStudioPreferences.Snapshot
    let model: String
    let voice: String
    let chatScope: String
    let runtimeScope: String
}

@MainActor
struct ChatVoiceConsentControls: ViewModifier {
    @Binding var request: ChatVoiceConsentRequest?
    let store: AppStore
    let currentScope: () -> String
    let available: () -> Bool
    @State private var issue = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    func body(content: Content) -> some View {
        content.confirmationDialog(t("Использовать VoiceStudio для голоса агента?", "Use VoiceStudio for agent speech?", "Використовувати VoiceStudio для голосу агента?"),
            isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }),
            titleVisibility: .visible, presenting: request) { requested in
            Button(t("Выбрать", "Select", "Вибрати")) {
                request = nil
                guard available(), requested.chatScope == currentScope(), requested.runtimeScope == store.voiceStudioRuntimeScope,
                      VoiceStudioPreferences.isCurrent(requested.snapshot) else { issue = true; return }
                do {
                    let selected = try VoiceStudioPreferences.select(ttsModel: requested.model, voiceID: requested.voice,
                        sttModel: requested.snapshot.configuration.sttModel, expected: requested.snapshot)
                    guard available(), requested.chatScope == currentScope(), requested.runtimeScope == store.voiceStudioRuntimeScope else { issue = true; return }
                    let authorized = try VoiceStudioPreferences.authorize(tts: true, expected: selected)
                    guard authorized.ttsReady, authorized.ttsAuthorized else { issue = true; return }
                    store.selectAgentVoice(.voiceStudio)
                } catch { issue = true }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { request = nil }
        } message: { requested in
            Text(verbatim: requested.snapshot.configuration.endpoint + "\n" + t("Текст ответов будет отправляться на этот сервер для озвучивания.", "Reply text will go to this server for synthesis.", "Текст відповідей надсилатиметься на цей сервер для озвучування."))
        }
        .alert(t("Настройки голоса изменились", "Voice settings changed", "Налаштування голосу змінилися"), isPresented: $issue) {
            Button("OK", role: .cancel) {}
        } message: { Text(t("Откройте меню голоса и повторите выбор.", "Open the voice menu and select again.", "Відкрийте меню голосу й повторіть вибір.")) }
    }
}
