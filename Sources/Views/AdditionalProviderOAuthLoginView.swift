import SwiftUI

/// Direct, provider-owned OAuth. Nothing is sent to an external login broker.
/// The browser grants a scoped key; only the selected engine receives that key.
@MainActor
struct AdditionalProviderOAuthLoginView: View {
    let provider: DirectOAuthProvider
    let scope: String
    let currentScope: () -> String
    let canContinue: () -> Bool
    let save: @MainActor (String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var bazaar: BazaarLinkOAuth.Attempt?
    @State private var nano: NanoGPTOAuth.Attempt?
    @State private var thai: ThaiRouterOAuth.Attempt?
    @State private var pollinations: PollinationsOAuth.DeviceChallenge?
    @State private var any: AnyRouterOAuth.DeviceChallenge?
    @State private var callback = ""
    @State private var key = ""
    @State private var model = ""
    @State private var keyExpiry: Date?
    @State private var busy = false
    @State private var issue: String?
    @State private var generation = UUID()
    @State private var work: Task<Void, Never>?

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var current: Bool { DirectOAuthSheetPolicy.current(scope: scope, activeScope: currentScope()) }
    // RootView pauses engine networking when Safari is foregrounded. Keep the
    // local attempt alive across that transition; require connectivity only
    // for initial authorization and the explicit engine write.
    private var available: Bool { current && canContinue() }
    private var browserURL: URL? { bazaar?.authorizationURL ?? nano?.authorizationURL ?? thai?.authorizationURL ?? pollinations?.verificationURL ?? any?.verificationURL }
    private var deviceCode: String? { pollinations?.userCode ?? any?.userCode }
    private var selected: String? {
        guard !key.isEmpty, keyExpiry.map({ $0 > Date() }) ?? true else { return nil }
        let ids = ProviderModelDiscovery.ids(in: model)
        guard ids.count == 1, let id = ids.first, ProviderModelDiscovery.isCodexModel(id), !id.contains(key) else { return nil }
        return id
    }
    private var managementURL: URL {
        switch provider {
        case .nanoGPT: return URL(string: "https://nano-gpt.com/api")!
        case .pollinations: return PollinationsOAuth.revokeWebsite
        case .thaiRouter: return URL(string: "https://thairouter.ai/")!
        case .anyRouter: return AnyRouterOAuth.revokeWebsite
        case .bazaarLink: return BazaarLinkOAuth.revokeWebsite
        case .openRouter: return URL(string: "https://openrouter.ai/settings/keys")!
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: t("Вход на официальном сайте \(provider.displayName). Запросы расходуют ваш баланс провайдера. Проверьте разрешения и лимит перед подтверждением.", "Sign in at \(provider.displayName)'s official site. Requests use your provider balance. Review permissions and spending limits before approving.", "Вхід на офіційному сайті \(provider.displayName). Запити витрачають ваш баланс провайдера. Перевірте дозволи та ліміти перед підтвердженням."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if provider == .pollinations {
                        Text(verbatim: t("Запрашивается ключ только для текста: 7 дней, лимит 5 Pollen. Условия подтверждаются на сайте; после истечения срока понадобится новый вход.", "Requests a text-only key for 7 days with a 5 Pollen budget. Confirm terms on the site; sign in again when it expires.", "Запитується ключ лише для тексту: 7 днів, ліміт 5 Pollen. Підтвердьте умови на сайті; після завершення строку потрібен новий вхід."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if provider == .anyRouter || provider == .thaiRouter {
                        Text(verbatim: t("Ключ ограничен запросами к моделям. После истечения срока потребуется новый вход.", "The key is scoped to inference. Sign in again when it expires.", "Ключ обмежено запитами до моделей. Після завершення строку потрібен новий вхід."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if key.isEmpty {
                        if let browserURL {
                            if let deviceCode {
                                Text(verbatim: deviceCode).font(.title2.monospaced().weight(.semibold)).textSelection(.enabled)
                                Text(verbatim: t("Введите этот код на сайте и разрешите доступ.", "Enter this code on the site and approve access.", "Введіть цей код на сайті й дозвольте доступ."))
                                    .font(.footnote).foregroundStyle(.secondary)
                                WelcomeAction(title: t("Открыть страницу входа", "Open sign-in page", "Відкрити сторінку входу")) { if current { openURL(browserURL) } }
                                    .disabled(!current)
                            } else {
                                WelcomeAction(title: t("Открыть страницу входа", "Open sign-in page", "Відкрити сторінку входу")) { if current { openURL(browserURL) } }
                                    .disabled(busy || !current)
                                if provider == .bazaarLink {
                                    Text(verbatim: t("После разрешения сайт покажет одноразовый код. Скопируйте его сюда.", "After approval the site shows a one-time code. Copy it here.", "Після дозволу сайт покаже одноразовий код. Скопіюйте його сюди."))
                                        .font(.footnote).foregroundStyle(.secondary)
                                } else {
                                Text(verbatim: t("После разрешения сайт перенаправит вас на локальный адрес. Даже если Safari покажет ошибку соединения, скопируйте полный адрес из адресной строки и вставьте сюда.", "After approval the site redirects to a local address. Even if Safari shows a connection error, copy the complete address from the address bar and paste it here.", "Після дозволу сайт перенаправить вас на локальну адресу. Навіть якщо Safari покаже помилку з'єднання, скопіюйте повну адресу з адресного рядка та вставте сюди."))
                                    .font(.footnote).foregroundStyle(.secondary)
                                }
                                CustomKeyField(provider == .bazaarLink ? t("Одноразовый код", "One-time code", "Одноразовий код") : t("Адрес возврата", "Callback URL", "Адреса повернення")) {
                                    SecureField(provider == .bazaarLink ? t("Вставьте код", "Paste code", "Вставте код") : "http://127.0.0.1/…", text: $callback)
                                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                                }
                                WelcomeAction(title: t("Подтвердить", "Confirm", "Підтвердити"), action: exchangeCallback)
                                    .disabled(busy || !current || callback.isEmpty)
                            }
                            Button(t("Отменить и начать заново", "Cancel and start again", "Скасувати й почати знову")) { clear(); begin() }.disabled(!available)
                        } else {
                            WelcomeAction(title: t("Войти через \(provider.displayName)", "Sign in with \(provider.displayName)", "Увійти через \(provider.displayName)"), action: begin)
                                .disabled(busy || !available)
                        }
                    } else {
                        Label(t("Ключ получен. Выберите модель.", "Key received. Select a model.", "Ключ отримано. Виберіть модель."), systemImage: "checkmark.circle")
                            .foregroundStyle(AppTheme.accent)
                        if let keyExpiry {
                            Text(t("Действует до", "Expires", "Діє до") + " " + keyExpiry.formatted(.dateTime.day().month().year().hour().minute()))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        CustomKeyField(t("Модель", "Model", "Модель")) {
                            TextField("provider/model", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        ProviderModelSuggestions(baseURL: provider.baseURL, key: key, mode: .openAI, models: $model, selectionLimit: 1, codexRules: true)
                        CustomKeySaveButton(enabled: !busy && available && selected != nil, busy: busy, action: finish)
                    }
                    if busy { ProgressView() }
                    if let issue { Text(verbatim: issue).font(.footnote).foregroundStyle(AppTheme.danger) }
                    Link(t("Управление ключами провайдера", "Manage provider keys", "Керування ключами провайдера"), destination: managementURL).font(.footnote)
                }.listRowBackground(AppTheme.cardBackground)
            }
            .settingsSurface()
            .navigationTitle(provider.providerName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Отмена", "Cancel", "Скасувати")) { clear(); dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
        .onChange(of: currentScope()) { _ in if !current { clear(); dismiss() } }
        .onDisappear { clear() }
    }

    private func clear() {
        generation = UUID(); work?.cancel(); work = nil
        if let pollinations { Task { await pollinations.cancel() } }
        if let any { Task { await any.cancel() } }
        bazaar = nil; nano = nil; thai = nil; pollinations = nil; any = nil; callback = ""; key = ""; model = ""; keyExpiry = nil; busy = false; issue = nil
    }
    private func alive(_ receipt: UUID) -> Bool { DirectOAuthSheetPolicy.accepts(receipt: receipt, generation: generation, current: current, cancelled: Task.isCancelled) }
    private func setKey(_ value: String, expiry: Date? = nil, receipt: UUID) {
        guard alive(receipt) else { return }
        guard DirectOAuthSheetPolicy.usableKey(value, provider: provider, expiresAt: expiry) else { failed(receipt); return }
        bazaar = nil; nano = nil; thai = nil; pollinations = nil; any = nil; callback = ""; key = value; keyExpiry = expiry; issue = nil
    }
    private func failed(_ receipt: UUID) {
        guard alive(receipt) else { return }
        bazaar = nil; nano = nil; thai = nil; pollinations = nil; any = nil; callback = ""
        issue = t("Вход не подтверждён. Проверьте ключи на сайте провайдера и начните заново.", "Sign-in was not confirmed. Check keys on the provider site and start again.", "Вхід не підтверджено. Перевірте ключі на сайті провайдера й почніть заново.")
    }
    private func begin() {
        guard available, !busy, key.isEmpty, provider != .openRouter else { return }
        let receipt = UUID(); generation = receipt; busy = true; issue = nil
        work = Task { @MainActor in
            defer { if generation == receipt { busy = false; work = nil } }
            do {
                switch provider {
                case .bazaarLink:
                    let attempt = try BazaarLinkOAuth.Attempt.fresh()
                    guard alive(receipt) else { return }; bazaar = attempt; openURL(attempt.authorizationURL)
                case .nanoGPT:
                    let attempt = try NanoGPTOAuth.Attempt.fresh()
                    guard alive(receipt) else { return }; nano = attempt; openURL(attempt.authorizationURL)
                case .thaiRouter:
                    let attempt = try await ThaiRouterOAuth.start()
                    guard alive(receipt) else { return }; thai = attempt; openURL(attempt.authorizationURL)
                case .pollinations:
                    let challenge = try await PollinationsOAuth.start()
                    guard alive(receipt) else { await challenge.cancel(); return }; pollinations = challenge
                    var interval = challenge.interval
                    while alive(receipt), Date() < challenge.expiresAt {
                        try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                        guard alive(receipt) else { return }
                        switch try await PollinationsOAuth.poll(challenge) {
                        case .pending: continue
                        case .slowDown: interval += 5
                        case .authorized(let credential): setKey(credential.key, expiry: credential.expiresAt, receipt: receipt); return
                        case .denied, .expired: failed(receipt); return
                        }
                    }
                    failed(receipt)
                case .anyRouter:
                    let challenge = try await AnyRouterOAuth.start()
                    guard alive(receipt) else { await challenge.cancel(); return }; any = challenge
                    var interval = challenge.interval
                    while alive(receipt), Date() < challenge.expiresAt {
                        try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                        guard alive(receipt) else { return }
                        switch try await AnyRouterOAuth.poll(challenge) {
                        case .pending: continue
                        case .slowDown: interval += 5
                        case .authorized(let credential): setKey(credential.key, expiry: credential.expiresAt, receipt: receipt); return
                        case .denied, .expired: failed(receipt); return
                        }
                    }
                    failed(receipt)
                case .openRouter: return
                }
            } catch { failed(receipt) }
        }
    }
    private func exchangeCallback() {
        guard current, !busy, bazaar != nil || nano != nil || thai != nil else { return }
        let a = nano; let b = thai; let c = bazaar; nano = nil; thai = nil; bazaar = nil
        let value = callback; callback = ""; let receipt = UUID(); generation = receipt; busy = true; issue = nil
        work = Task { @MainActor in
            defer { if generation == receipt { busy = false; work = nil } }
            do {
                if let c { setKey(try await BazaarLinkOAuth.exchange(c, code: value), receipt: receipt) }
                else if let a { setKey(try await NanoGPTOAuth.exchange(a, callback: value), receipt: receipt) }
                else if let b {
                    let credential = try await ThaiRouterOAuth.exchangeCredential(b, callback: value)
                    setKey(credential.key, expiry: credential.expiresAt, receipt: receipt)
                }
            } catch { failed(receipt) }
        }
    }
    private func finish() {
        guard available, !busy, provider.validKey(key), let selected else { return }
        let issued = key; let receipt = UUID(); generation = receipt; busy = true; issue = nil
        work = Task { @MainActor in
            let saved = await save(selected, issued)
            guard alive(receipt) else { return }
            key = ""; keyExpiry = nil; busy = false; work = nil
            if saved { dismiss() }
            else { issue = t("Сохранение не подтверждено. Проверьте список провайдеров и выданные ключи перед повтором.", "Save was not confirmed. Check configured providers and issued keys before retrying.", "Збереження не підтверджено. Перевірте список провайдерів та видані ключі перед повтором.") }
        }
    }
}
