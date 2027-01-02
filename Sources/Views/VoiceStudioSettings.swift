import SwiftUI

@MainActor
struct VoiceStudioSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var saved = VoiceStudioPreferences.snapshot
    @State private var endpoint = ""
    @State private var draftKey = ""
    @State private var useNoKey = false
    @State private var busy = false
    @State private var operation: Task<Void, Never>?
    @State private var problem: String?
    private struct VerifyIntent {
        let endpoint: String
        let key: String
        let anonymous: Bool
        let expected: VoiceStudioPreferences.Snapshot?
    }
    private enum Confirmation {
        case verify(VerifyIntent)
        case disconnect(VoiceStudioPreferences.Snapshot)
        case agent(VoiceStudioPreferences.Snapshot)
    }
    @State private var confirmation: Confirmation?
    @State private var operationID = UUID()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    private var normalizedEndpoint: String? { VoiceStudioClient.normalizedEndpoint(endpoint) }
    private var sameEndpoint: Bool {
        normalizedEndpoint != nil && normalizedEndpoint == saved?.configuration.endpoint
    }
    private var draftChanged: Bool {
        !sameEndpoint || !draftKey.isEmpty || useNoKey != (saved?.hasKey == false)
    }
    private var canVerify: Bool {
        normalizedEndpoint != nil && !busy && (useNoKey || !draftKey.isEmpty || sameEndpoint)
            && (draftKey.isEmpty || VoiceStudioPreferences.validKey(draftKey.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    private var agentSelected: Bool { store.speechProvider == .voiceStudio && saved?.ttsAuthorized == true }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "VoiceStudio",
                    detail: t("Синтез речи через ваш сервер", "Speech synthesis through your own server", "Синтез мовлення через ваш сервер"),
                    symbol: "waveform.circle", metadata: .service("voicestudio"),
                    status: saved == nil ? t("Не подключено", "Not connected", "Не підключено") : t("Настройки сохранены", "Settings saved", "Налаштування збережено"))
            }
            connectionSection
            if let saved {
                ttsSection(saved)
            }
        }
        .integrationSurface()
        .navigationTitle(Text(verbatim: "VoiceStudio"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reloadDraft() }
        .onDisappear { operationID = UUID(); operation?.cancel(); operation = nil; draftKey = ""; confirmation = nil; busy = false }
        .confirmationDialog(confirmationTitle, isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { action in
            switch action {
            case .verify(let intent):
                Button(t("Проверить", "Verify", "Перевірити")) { verify(intent) }
            case .disconnect(let target):
                Button(t("Отключить", "Disconnect", "Відключити"), role: .destructive) { disconnect(target) }
            case .agent(let target):
                Button(t("Выбрать", "Select", "Вибрати")) {
                    guard target.ttsReady, VoiceStudioPreferences.isCurrent(target) else { return }
                    authorize(target)
                }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: { action in
            Text(verbatim: confirmationMessage(action))
        }
    }

    private var confirmationTitle: String {
        switch confirmation {
        case .verify: return t("Проверить этот сервер?", "Verify this server?", "Перевірити цей сервер?")
        case .disconnect: return t("Отключить VoiceStudio?", "Disconnect VoiceStudio?", "Відключити VoiceStudio?")
        case .agent: return t("Использовать VoiceStudio для голоса агента?", "Use VoiceStudio for agent speech?", "Використовувати VoiceStudio для голосу агента?")
        case nil: return "VoiceStudio"
        }
    }

    private func confirmationMessage(_ action: Confirmation) -> String {
        switch action {
        case .verify(let intent):
            return intent.endpoint + "\n\n" + t("Проверка запросит списки моделей и голосов только у этого HTTPS-сервера. Ключ используется только при необходимости. Запись и текст не передаются.",
                "Verification reads model and voice lists only from this HTTPS server. The key is used only when required. No audio or text is sent.",
                "Перевірка прочитає списки моделей і голосів лише на цьому HTTPS-сервері. Ключ використовується лише за потреби. Запис і текст не передаються.")
        case .disconnect:
            return t("Сохранённый адрес, ключ и выбор моделей будут удалены. Сам сервер не изменится.",
                "The saved address, key and selected models will be removed. The server itself is unchanged.",
                "Збережені адреса, ключ і вибір моделей будуть видалені. Сам сервер не зміниться.")
        case .agent(let target):
            return target.configuration.endpoint + "\n\n" + t("Текст ответов будет отправляться на выбранный сервер для озвучивания. Сервер может сохранять его или передавать своим провайдерам.",
                "Reply text will be sent to the chosen server for synthesis. That server may retain it or forward it to its providers.",
                "Текст відповідей надсилатиметься на вибраний сервер для озвучення. Сервер може зберігати його або передавати своїм провайдерам.")

        }
    }

    private var connectionSection: some View {
        Section {
            if let saved {
                Label(t("Параметры в Keychain этого iPhone", "Settings in this iPhone’s Keychain", "Параметри в Keychain цього iPhone"), systemImage: "checkmark.shield")
                    .foregroundStyle(AppTheme.success)
                LabeledContent(t("Сохранённый адрес", "Saved address", "Збережена адреса")) {
                    Text(verbatim: saved.configuration.endpoint).lineLimit(2).truncationMode(.middle)
                }
                LabeledContent(t("Последняя проверка каталогов", "Last catalogue check", "Остання перевірка каталогів")) {
                    Text(saved.verifiedAt, format: .dateTime.month().day().hour().minute())
                }
                Text(verbatim: saved.authenticationRequired
                    ? t("Ключ принят для чтения каталогов. Аудио не проверялось.", "Key accepted for catalogue reads. Audio was not tested.", "Ключ прийнято для читання каталогів. Аудіо не перевірялося.")
                    : t("Каталоги доступны без авторизации; доступ к аудио не проверялся.", "Catalogues are available without authentication; audio access was not tested.", "Каталоги доступні без авторизації; доступ до аудіо не перевірявся."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            CustomKeyField(t("Адрес VoiceStudio", "VoiceStudio address", "Адреса VoiceStudio")) {
                TextField("https://voice.example.com", text: $endpoint)
                    .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().disabled(busy)
            }
            Toggle(t("Подключение без API-ключа", "Connect without an API key", "Підключення без API-ключа"), isOn: $useNoKey)
                .disabled(busy)
                .onChange(of: useNoKey) { value in if value { draftKey = "" } }
            if !useNoKey {
                IntegrationCredentialField(text: $draftKey, saved: sameEndpoint && saved?.hasKey == true)
                    .disabled(busy)
            }
            Button {
                // A changed address cannot carry the previous key implicitly.
                guard canVerify, let target = normalizedEndpoint else { return }
                confirmation = .verify(.init(endpoint: target, key: draftKey.trimmingCharacters(in: .whitespacesAndNewlines),
                                             anonymous: useNoKey, expected: saved))
            } label: {
                IntegrationCredentialActionLabel(title: busy ? t("Проверяем…", "Checking…", "Перевіряємо…") :
                    draftChanged || saved == nil ? t("Проверить и сохранить", "Verify and save", "Перевірити й зберегти") :
                    t("Обновить модели и голоса", "Refresh models and voices", "Оновити моделі й голоси"), busy: busy)
            }
            .nativeStretchActionButton().tint(AppTheme.accent).disabled(!canVerify)
            if busy {
                Button(t("Отменить проверку", "Cancel verification", "Скасувати перевірку")) {
                    operationID = UUID()
                    operation?.cancel(); operation = nil; busy = false; draftKey = ""
                }
            }
            if let saved {
                Button(t("Отключить", "Disconnect", "Відключити"), role: .destructive) { confirmation = .disconnect(saved) }
                    .disabled(busy)
            }
            if let problem { Text(verbatim: problem).font(.footnote).foregroundStyle(AppTheme.danger) }
        } header: {
            Text(verbatim: t("Подключение", "Connection", "Підключення"))
        } footer: {
            Text(verbatim: t("Только доверенный HTTPS-адрес и, по возможности, отдельный ключ с правами речи, не администратора. Без ключа можно подключиться, если сам VoiceStudio допускает это. Проверка не генерирует речь и не отправляет аудио. Изменение адреса или ключа требует заново выбрать VoiceStudio. При ошибке сохраняются прежние настройки. Адрес и ключ не переносятся автоматически на другой iPhone.",
                            "Use a trusted HTTPS address and, if possible, a dedicated speech-only key, not an admin key. Keyless access is allowed only when VoiceStudio permits it. Verification generates no speech and uploads no audio. Changing the address or key requires choosing VoiceStudio again. Failed edits keep the previous settings. The address and key are not automatically transferred to another iPhone.",
                            "Лише довірена HTTPS-адреса та, за можливості, окремий ключ із правами мовлення, не адміністратора. Без ключа можна підключитися, якщо сам VoiceStudio це дозволяє. Перевірка не генерує мовлення й не надсилає аудіо. Зміна адреси або ключа потребує повторного вибору VoiceStudio. Невдала зміна зберігає попередні налаштування. Адреса й ключ не переносяться автоматично на інший iPhone."))
        }
    }

    private func ttsSection(_ value: VoiceStudioPreferences.Snapshot) -> some View {
        let scope = value.revision.uuidString
        let config = value.configuration
        return Section {
            if value.ttsModels.isEmpty {
                Label(t("Нет подтверждённых моделей", "No verified models", "Немає підтверджених моделей"), systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                persistentValuePicker(scope: scope + "|tts", currentScope: { (saved?.revision.uuidString ?? "") + "|tts" },
                    title: t("Модель", "Model", "Модель"), choices: [("", t("Выбрать", "Choose", "Вибрати"))] + value.ttsModels.map { ($0.id, $0.name + VoiceLanguageTags.suffix(for: $0.languages ?? []) + ($0.supportsCloning == true ? " · #clone" : "")) },
                    selection: Binding(get: { saved?.configuration.ttsModel ?? "" }, set: {
                        let model: String? = $0.isEmpty ? nil : $0
                        let voice = model.flatMap { selected in config.voiceID.flatMap { id in value.voices(for: selected).contains { $0.id == id } ? id : nil } }
                        change(value, tts: model, voice: voice, stt: config.sttModel)
                    }), enabled: !busy)
                persistentValuePicker(scope: scope + "|voice", currentScope: { (saved?.revision.uuidString ?? "") + "|voice" },
                    title: t("Голос", "Voice", "Голос"), choices: [("", t("Выбрать", "Choose", "Вибрати"))] + value.voices.map { ($0.id, $0.name) },
                    selection: Binding(get: { saved?.configuration.voiceID ?? "" }, set: {
                        change(value, tts: config.ttsModel, voice: $0.isEmpty ? nil : $0, stt: config.sttModel)
                    }), enabled: !busy && !value.voices.isEmpty)
                if config.ttsModel != nil && value.voices.isEmpty {
                    Text(verbatim: t("Нет подходящих сохранённых голосов для этой модели.", "No compatible saved voices for this model.", "Немає відповідних збережених голосів для цієї моделі."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Label(value.ttsReady ? t("Синтез настроен", "Synthesis configured", "Синтез налаштовано") :
                    t("Выберите модель и голос", "Choose a model and voice", "Виберіть модель і голос"),
                    systemImage: value.ttsReady ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(value.ttsReady ? AppTheme.success : Color.secondary)
            }
            Button {
                confirmation = .agent(value)
            } label: {
                Label(t("Использовать для голосовых агента", "Use for agent voice messages", "Використовувати для голосових агента"),
                    systemImage: agentSelected && value.ttsReady ? "checkmark.circle.fill" : "speaker.wave.2")
            }.disabled(busy || !value.ttsReady || agentSelected)
            if agentSelected {
                Button(t("Вернуться к голосу iPhone", "Use iPhone voice instead", "Повернутися до голосу iPhone")) {
                    store.selectAgentVoice(.system)
                }.disabled(busy)
            }
        } header: {
            Text(verbatim: t("Голосовые агента", "Agent voice messages", "Голосові агента"))
        } footer: {
            Text(verbatim: t("Здесь только проверенные модели и голоса. Для образца выберите модель #clone и ключ с правами управления профилями. Запись (1–20 секунд) отправляется только по команде агента и после вашего подтверждения. VoiceStudio хранит образец до удаления; удалить его можно в карточке запроса или на самом сервере.",
                            "Only verified models and voices are shown. For references choose a #clone model and a key with profile-management rights. A 1–20 second recording is sent only on an agent proposal and your confirmation. VoiceStudio retains the sample until you delete it from the request card or server.",
                            "Тут лише перевірені моделі й голоси. Для зразка виберіть модель #clone і ключ із правами керування профілями. Запис (1–20 секунд) надсилається лише за командою агента й після вашого підтвердження. VoiceStudio зберігає зразок до видалення в картці запиту або на сервері."))
        }
    }

    private func reloadDraft() {
        saved = VoiceStudioPreferences.snapshot
        endpoint = saved?.configuration.endpoint ?? ""
        useNoKey = saved != nil && saved?.hasKey == false
        draftKey = ""
    }

    private func resetSelections() {
        if store.speechProvider == .voiceStudio { store.selectAgentVoice(.system) }
    }

    private func verify(_ intent: VerifyIntent) {
        guard canVerify, normalizedEndpoint == intent.endpoint,
              draftKey.trimmingCharacters(in: .whitespacesAndNewlines) == intent.key,
              useNoKey == intent.anonymous, saved == intent.expected,
              VoiceStudioPreferences.snapshot == intent.expected else { return }
        let target = intent.endpoint
        let old = intent.expected
        let key = intent.key
        let anonymous = intent.anonymous
        let id = UUID(); operationID = id
        draftKey = ""; busy = true; problem = nil
        operation = Task { @MainActor in
            defer { if id == operationID { busy = false; operation = nil } }
            do {
                _ = try await VoiceStudioPreferences.verify(endpoint: target,
                    replacementKey: anonymous || key.isEmpty ? nil : key, useNoKey: anonymous, expected: old,
                    onTrustBoundaryChanged: { resetSelections() })
                guard id == operationID, !Task.isCancelled else { return }
                reloadDraft()
            } catch {
                guard id == operationID, !Task.isCancelled else { return }
                if let failure = error as? VoiceStudioPreferences.Failure, case .storage = failure {
                    reloadDraft()
                    problem = t("Сохранение не подтверждено. Проверьте сохранённый адрес и повторите проверку.", "Save was not confirmed. Check the saved address and verify again.", "Збереження не підтверджено. Перевірте збережену адресу й повторіть перевірку.")
                } else {
                    problem = t("Не удалось подтвердить подключение. Проверьте HTTPS-адрес, ключ и состояние сервера. Прежние настройки не изменены.",
                                "Could not verify the connection. Check the HTTPS address, key and server status. Previous settings are unchanged.",
                                "Не вдалося підтвердити підключення. Перевірте HTTPS-адресу, ключ і стан сервера. Попередні налаштування не змінені.")
                }
            }
        }
    }

    private func change(_ value: VoiceStudioPreferences.Snapshot, tts: String?, voice: String?, stt: String?) {
        guard !busy else { return }
        do {
            saved = try VoiceStudioPreferences.select(ttsModel: tts, voiceID: voice, sttModel: stt, expected: value)
            problem = nil
        } catch {
            problem = t("Не удалось сохранить выбор. Обновите подключение.", "Could not save the selection. Refresh the connection.", "Не вдалося зберегти вибір. Оновіть підключення.")
            saved = VoiceStudioPreferences.snapshot
        }
    }

    private func authorize(_ target: VoiceStudioPreferences.Snapshot) {
        do {
            saved = try VoiceStudioPreferences.authorize(tts: true, expected: target)
            store.selectAgentVoice(.voiceStudio)
            problem = nil
        } catch {
            saved = VoiceStudioPreferences.snapshot
            problem = t("Не удалось подтвердить выбор. Проверьте настройки.", "Could not confirm the selection. Check settings.", "Не вдалося підтвердити вибір. Перевірте налаштування.")
        }
    }

    private func disconnect(_ expected: VoiceStudioPreferences.Snapshot) {
        guard !busy, saved == expected else { return }
        do {
            try VoiceStudioPreferences.disconnect(expected: expected)
            resetSelections()
            reloadDraft()
            problem = nil
        } catch {
            problem = t("Не удалось отключить VoiceStudio. Обновите состояние.", "Could not disconnect VoiceStudio. Refresh its status.", "Не вдалося відключити VoiceStudio. Оновіть стан.")
        }
    }
}
