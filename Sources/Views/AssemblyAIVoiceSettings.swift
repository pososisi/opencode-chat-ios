import SwiftUI

struct AssemblyAIVoiceSettings: View {
    @AppStorage(ClientVoiceProvider.storageKey) private var selection = ClientVoiceProvider.tinyASR.rawValue
    @State private var saved = AssemblyAIClient.hasKey
    @State private var key = ""
    @State private var error: String?
    @State private var verified = false
    @State private var isChecking = false
    @State private var showSelect = false
    @State private var check: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "AssemblyAI", detail: tr(
                    "Финальная расшифровка голосовых клиента",
                    "Final transcription of client voice messages",
                    "Фінальна розшифровка голосових клієнта"),
                    symbol: "waveform", metadata: .service("assemblyai"))
            }
            Section {
                IntegrationCredentialStatus(configured: saved)
                IntegrationCredentialField(text: $key, saved: saved)
                Button {
                    save()
                } label: {
                    IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: saved))
                }
                .nativeStretchActionButton()
                .tint(AppTheme.accent)
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isChecking)

                if saved {
                    Button {
                        verify()
                    } label: {
                        IntegrationCredentialActionLabel(title: tr("Проверить ключ", "Verify key", "Перевірити ключ"), busy: isChecking)
                    }
                    .disabled(isChecking)
                    if verified {
                        Label(tr("Ключ проверен", "Key verified", "Ключ перевірено"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.accent)
                    }
                    Button(role: .destructive) {
                        KeychainStore.delete(AssemblyAIClient.keyName)
                        saved = AssemblyAIClient.hasKey
                        verified = false
                        if !saved, selection == ClientVoiceProvider.assemblyAI.rawValue {
                            selection = ClientVoiceProvider.tinyASR.rawValue
                        }
                    } label: {
                        Text(verbatim: tr("Удалить ключ", "Delete key", "Видалити ключ"))
                    }
                    .disabled(isChecking)
                }
                if let error {
                    Text(verbatim: error).font(.caption).foregroundStyle(AppTheme.warning)
                }
            } header: {
                Text(verbatim: tr("Подключение", "Connection", "Підключення"))
            } footer: {
                IntegrationCredentialHint(storage: .device, note: tr(
                    "Проверка ключа выполняет только чтение данных и не отправляет запись. У сервиса есть ограниченный пробный лимит; дальнейшее использование может быть платным.",
                    "Verification is read-only and sends no recording. The service has a limited trial; further use may be billed.",
                    "Перевірка ключа лише читає дані й не надсилає запис. Сервіс має обмежений пробний ліміт; подальше використання може бути платним."))
            }

            Section {
                LabeledContent(tr("Модель", "Model", "Модель"), value: "STT 3.7 / Universal-2")
                LabeledContent(tr("Язык", "Language", "Мова"), value: tr("Авто", "Auto", "Авто"))
                Button {
                    showSelect = true
                } label: {
                    Label(tr("Использовать для голосовых клиента", "Use for client voice messages", "Використовувати для голосових клієнта"),
                          systemImage: selection == ClientVoiceProvider.assemblyAI.rawValue ? "checkmark.circle.fill" : "circle")
                }
                .disabled(!saved || selection == ClientVoiceProvider.assemblyAI.rawValue)
                if selection == ClientVoiceProvider.assemblyAI.rawValue {
                    Button {
                        selection = ClientVoiceProvider.tinyASR.rawValue
                    } label: {
                        Text(verbatim: tr("Вернуться к TinyASR", "Return to TinyASR", "Повернутися до TinyASR"))
                    }
                }
            } header: {
                Text(verbatim: tr("Голосовые клиента", "Client voice messages", "Голосові клієнта"))
            } footer: {
                Text(verbatim: tr(
                    "TinyASR всегда расшифровывает запись на iPhone во время записи. При выборе AssemblyAI законченная запись отправляется этому сервису только при нажатии отправки; сервис может хранить аудио и текст согласно своей политике. При ошибке исходная запись остаётся в редакторе.",
                    "TinyASR always transcribes locally while recording. If AssemblyAI is selected, the completed recording is sent only when you press Send; the service may retain audio and text under its policy. On failure the original recording remains in the composer.",
                    "TinyASR завжди розшифровує запис на iPhone під час запису. Якщо вибрано AssemblyAI, завершений запис надсилається сервісу лише після натискання кнопки надсилання; сервіс може зберігати аудіо й текст згідно зі своєю політикою. У разі помилки початковий запис лишається в редакторі."))
            }

            Section {
                IntegrationDocumentationLink(title: tr("Документация", "Documentation", "Документація"),
                    destination: URL(string: "https://www.assemblyai.com/docs/pre-recorded-audio/getting-started/transcribe-an-audio-file")!)
                IntegrationDocumentationLink(title: tr("API-ключи", "API keys", "API-ключі"),
                    destination: URL(string: "https://www.assemblyai.com/dashboard")!)
                IntegrationDocumentationLink(title: tr("Тарифы", "Pricing", "Тарифи"),
                    destination: URL(string: "https://www.assemblyai.com/pricing")!)
            }
        }
        .integrationSurface()
        .navigationTitle("AssemblyAI")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(tr("Использовать облачное распознавание?", "Use cloud transcription?", "Використовувати хмарне розпізнавання?"),
                            isPresented: $showSelect, titleVisibility: .visible) {
            Button(tr("Использовать AssemblyAI", "Use AssemblyAI", "Використовувати AssemblyAI")) {
                if AssemblyAIClient.hasKey { selection = ClientVoiceProvider.assemblyAI.rawValue }
            }
            Button(tr("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: tr("При отправке голосового аудио будет передано в AssemblyAI. Запрос может быть платным.",
                              "Sending a voice message shares its audio with AssemblyAI. Requests may incur charges.",
                              "Під час надсилання голосового аудіо буде передано до AssemblyAI. Запит може бути платним."))
        }
        .onAppear { saved = AssemblyAIClient.hasKey }
        .onDisappear { check?.cancel(); check = nil; isChecking = false }
    }

    private func save() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AssemblyAIClient.validKey(value) else {
            error = ClientVoiceTranscriptionError.invalidKey.localizedDescription
            return
        }
        guard KeychainStore.save(value, for: AssemblyAIClient.keyName) else {
            error = tr("Не удалось сохранить ключ.", "Couldn't save the key.", "Не вдалося зберегти ключ.")
            return
        }
        key = ""
        saved = AssemblyAIClient.hasKey
        verified = false
        error = nil
    }

    private func verify() {
        guard !isChecking, let value = KeychainStore.read(AssemblyAIClient.keyName) else { return }
        error = nil
        verified = false
        isChecking = true
        check = Task { @MainActor in
            do {
                try await AssemblyAIClient.verifyKey(value)
                guard !Task.isCancelled else { return }
                verified = true
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? ClientVoiceTranscriptionError)?.localizedDescription ??
                    tr("Не удалось проверить ключ.", "Couldn't verify the key.", "Не вдалося перевірити ключ.")
            }
            guard !Task.isCancelled else { return }
            isChecking = false
            check = nil
        }
    }

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }
}
