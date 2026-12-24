import SwiftUI

struct CloudMemorySettings: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var mega = MegaCloudController.shared
    @ObservedObject private var autoBackup = AutomaticCloudBackup.shared
    @ObservedObject private var engines = EngineRegistry.shared
    let api: CodexGateway?
    @State private var login = false
    @State private var operation: Task<Void, Never>?
    @State private var status = ""
    @State private var failure: String?
    @State private var restoreEntry: MegaCloudController.BackupEntry?
    @State private var restoreSource: EngineProfile?
    @State private var confirmSaveKeys = false
    @State private var confirmRestoreKeys = false
    @State private var confirmBackup = false
    @State private var confirmRestore = false
    @State private var confirmProviderRestore = false

    private var busy: Bool { operation != nil || mega.isBusy || autoBackup.isRunning }
    private var current: EngineProfile? { engines.activeProfile }
    private var sourceProfiles: [EngineProfile] {
        engines.entries.profiles.filter { $0.kind == current?.kind }
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { autoBackup.enabled }, set: { value in autoBackup.setEnabled(value) })) {
                    Label(CatalogLanguage.text("Автосохранение", "Auto-save", "Автозбереження"), systemImage: "arrow.clockwise.icloud")
                }.tint(AppTheme.accent)
                if let id = current?.id, let receipt = autoBackup.receipts[id] {
                    if receipt.stage != .complete {
                        Text(verbatim: autoBackup.runningProfileID == id ? autoBackup.progress : receipt.stage.title)
                            .font(.footnote).foregroundStyle(receipt.stage == .failed ? Color.secondary : AppTheme.primaryInk)
                    }
                    if let date = receipt.keychainAt {
                        LabeledContent("Keychain") { Text(date, style: .relative).foregroundStyle(.secondary) }
                    }
                    if let date = receipt.megaAt {
                        LabeledContent("MEGA") { Text(date, style: .relative).foregroundStyle(.secondary) }
                    }
                    if let omitted = receipt.omitted, omitted > 0 {
                        LabeledContent(CatalogLanguage.text("Исключено", "Excluded", "Виключено"), value: String(omitted))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if autoBackup.enabled, !busy, [.failed, .cancelled, .needsLogin].contains(receipt.stage) {
                        Button {
                            if receipt.stage == .needsLogin && mega.account == nil { login = true }
                            else if let profile = current { autoBackup.schedule(profile: profile, store: store, api: api) }
                        } label: {
                            Label(CatalogLanguage.text("Повторить автосохранение", "Retry auto-save", "Повторити автозбереження"), systemImage: "arrow.clockwise")
                        }.disabled(engines.wakeStatus != .idle)
                    }
                }
            } footer: {
                Text(verbatim: CatalogLanguage.text("При каждом успешном подключении выбранного сервера сохраняет ключи в Keychain и зашифрованную копию файлов и чатов в MEGA. Другие серверы не включаются. Требуется вход в MEGA; копирование идёт, пока приложение открыто, и расходует место и трафик.", "After each successful connection, save keys in Keychain and encrypted files and chats in MEGA. Other servers are not awakened. Sign in to MEGA first; backups run while the app is open and use storage and data.", "Після кожного успішного підключення вибраного сервера зберігає ключі у В’язці ключів та зашифровану копію файлів і чатів у MEGA. Інші сервери не вмикаються. Потрібно увійти до MEGA; копіювання відбувається, доки застосунок відкритий, і витрачає місце та трафік."))
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                IntegrationDetailHeader(title: "iCloud Keychain", detail: CatalogLanguage.text("Ключи интеграций, провайдеров и подключения всех движков.", "Integration and provider credentials and all engine connections.", "Ключі інтеграцій, провайдерів і підключення всіх рушіїв."), symbol: "key.icloud", metadata: .service("icloud"))
                Button { confirmSaveKeys = true } label: {
                    Label(CatalogLanguage.text("Сохранить в Keychain", "Save to Keychain", "Зберегти в Keychain"), systemImage: "key.icloud")
                }.disabled(busy)
                Button { confirmRestoreKeys = true } label: {
                    Label(CatalogLanguage.text("Восстановить из Keychain", "Restore from Keychain", "Відновити з Keychain"), systemImage: "arrow.clockwise.icloud")
                }.disabled(busy)
                if !sourceProfiles.isEmpty {
                    Menu {
                        ForEach(sourceProfiles) { profile in
                            Button(profile.name) { restoreSource = profile; confirmProviderRestore = true }
                        }
                    } label: {
                        Label(CatalogLanguage.text("Перенести ключи на текущий сервер", "Restore keys to current server", "Перенести ключі на поточний сервер"), systemImage: "server.rack")
                    }.disabled(busy)
                }
            } header: { Text("Keychain") } footer: {
                Text(verbatim: CatalogLanguage.text("Хранит API-ключи, имена, адреса и данные подключения. Для восстановления после переустановки включите «Пароли и Связка ключей iCloud» и используйте тот же Apple ID и подпись приложения. App Attest и OAuth могут потребовать повторный вход. Секреты не отправляются в MEGA.", "Stores API keys, names, addresses and connection credentials. Enable iCloud Passwords & Keychain and use the same Apple ID and app signing identity. App Attest and OAuth may require reauthorization. Secrets are not uploaded to MEGA.", "Зберігає API-ключі, імена, адреси та дані підключення. Увімкніть Паролі та В’язку ключів iCloud і використовуйте той самий Apple ID та підпис застосунку. App Attest і OAuth можуть вимагати повторний вхід. Секрети не надсилаються до MEGA."))
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                IntegrationDetailHeader(title: "MEGA", detail: CatalogLanguage.text("Резервное копирование файлов, проектов и истории диалогов. Перенос на новый сервер.", "Back up project files and chat history. Migrate to a new server.", "Резервне копіювання файлів, проєктів та історії діалогів. Перенесення на новий сервер."), symbol: "cloud.fill", metadata: .service("mega"))
                if let account = mega.account {
                    LabeledContent("MEGA", value: account.email)
                    if account.spaceTotal > 0 {
                        LabeledContent(CatalogLanguage.text("Хранилище", "Storage", "Сховище"), value: ByteCountFormatter.string(fromByteCount: account.spaceUsed, countStyle: .file) + " / " + ByteCountFormatter.string(fromByteCount: account.spaceTotal, countStyle: .file))
                    }
                    Button { confirmBackup = true } label: {
                        Label(CatalogLanguage.text("Сохранить текущий сервер", "Back up current server", "Зберегти поточний сервер"), systemImage: "icloud.and.arrow.up")
                    }.disabled(busy || current == nil)
                    Button { Task { await mega.refreshBackups() } } label: {
                        Label(CatalogLanguage.text("Обновить копии", "Refresh backups", "Оновити копії"), systemImage: "arrow.clockwise")
                    }.disabled(busy)
                    if mega.backups.isEmpty {
                        Button { restoreEntry = nil; confirmRestore = true } label: {
                            Label(CatalogLanguage.text("Загрузить последнюю копию", "Restore latest backup", "Завантажити останню копію"), systemImage: "icloud.and.arrow.down")
                        }.disabled(busy)
                    }
                    Button(role: .destructive) { Task { await mega.logout() } } label: {
                        Label(CatalogLanguage.text("Выйти из MEGA", "Sign out of MEGA", "Вийти з MEGA"), systemImage: "person.crop.circle.badge.xmark")
                    }.disabled(busy)
                } else {
                    Button { login = true } label: {
                        Label(CatalogLanguage.text("Войти в MEGA", "Sign in to MEGA", "Увійти до MEGA"), systemImage: "cloud")
                    }.disabled(busy)
                }
            } header: { Text("MEGA") } footer: {
                Text(verbatim: CatalogLanguage.text("Сохраняет структуру рабочего пространства, файлы, историю диалогов и настройки без ключей. Копии шифруются AES-256-GCM. Для переноса подключите новый сервер того же движка, выберите копию и восстановите её. Файлы передаются частями независимо от размера; учитывается только свободное место. Секретные файлы и кэши исключаются. Восстановленные диалоги сохраняют историю; при необходимости движок создаёт новый сеанс с предыдущим контекстом. Смена пароля MEGA требует старого пароля для расшифровки прежних копий.", "Backs up the workspace structure, files, chat history and non-secret settings. AES-256-GCM encryption. To migrate, connect a new server of the same engine and select a backup. Files stream in chunks regardless of size, subject to available storage. Secret files and caches are excluded. Restored chats keep their history; when necessary, the engine starts a new session with the previous context. Old backups require the original MEGA password.", "Зберігає структуру робочого простору, файли, історію діалогів і налаштування без ключів. Шифрування AES-256-GCM. Для перенесення підключіть новий сервер того самого рушія й оберіть копію. Файли передаються частинами незалежно від розміру, з урахуванням вільного місця. Секретні файли та кеші виключаються. Відновлені діалоги зберігають історію; за потреби рушій створює новий сеанс із попереднім контекстом. Старі копії потребують початкового пароля MEGA."))
            }.listRowBackground(AppTheme.cardBackground)

            if mega.account != nil && !mega.backups.isEmpty {
                Section(CatalogLanguage.text("Резервные копии серверов", "Server backups", "Резервні копії серверів")) {
                    ForEach(mega.backups) { entry in
                        Button {
                            restoreEntry = entry; confirmRestore = true
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(engines.entries.profiles.first(where: { $0.id == entry.profileID })?.name ?? entry.kind.title).font(.headline)
                                Text(entry.createdAt, style: .date).foregroundStyle(.secondary)
                                Text(entry.createdAt, style: .time).font(.caption).foregroundStyle(.secondary)
                                Text("\(entry.projectCount) · \(entry.sessionCount)").font(.caption)
                            }
                        }.disabled(busy || entry.kind != current?.kind)
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }

            if busy || !status.isEmpty || failure != nil || mega.errorMessage != nil {
                Section {
                    if busy {
                        HStack {
                            ProgressView()
                            Text(verbatim: autoBackup.isRunning ? (mega.isBusy ? (mega.statusText ?? autoBackup.progress) : autoBackup.progress) : (mega.isBusy ? (mega.statusText ?? status) : status))
                            Spacer()
                            Button("Отменить") {
                                if autoBackup.isRunning { autoBackup.cancel() }
                                else { operation?.cancel(); mega.cancel() }
                            }.buttonStyle(.plain)
                        }
                    } else {
                        if !status.isEmpty { Text(verbatim: status).foregroundStyle(.secondary) }
                        if let error = failure ?? mega.errorMessage { Text(verbatim: error).foregroundStyle(.red) }
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
        }
        .settingsSurface()
        .navigationTitle(Text("Облачная память"))
        .sheet(isPresented: $login) { MegaLoginView(controller: mega) }
        .task { if !autoBackup.isRunning { await mega.refreshBackups() } }
        .onChange(of: mega.account?.email) { email in
            guard email != nil, let profile = current, autoBackup.enabled,
                  autoBackup.receipts[profile.id]?.stage == .needsLogin else { return }
            autoBackup.schedule(profile: profile, store: store, api: api)
        }
        .alert(CatalogLanguage.text("Сохранить ключи?", "Save credentials?", "Зберегти ключі?"), isPresented: $confirmSaveKeys) {
            Button("Сохранить") { run { let count = try await KeychainRecovery.save(store: store, api: api); status = "Keychain · \(count)" } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: CatalogLanguage.text("Считываем только API-ключи, настроенные для текущего сервера, и сохраняем их в вашу связку ключей. Ключи остальных движков остаются в общем хранилище.", "Capture configured API keys from this server into your Keychain. Other engine keys remain in the shared vault.", "Зчитуємо лише API-ключі поточного сервера й зберігаємо їх у вашій зв’язці ключів. Ключі інших рушіїв залишаються у спільному сховищі."))
        }
        .alert(CatalogLanguage.text("Восстановить Keychain?", "Restore Keychain?", "Відновити Keychain?"), isPresented: $confirmRestoreKeys) {
            Button("Восстановить") { run { let count = try engines.restoreKeychainBackup(); status = "Keychain · \(count)" } }
            Button("Отмена", role: .cancel) {}
        } message: { Text(verbatim: CatalogLanguage.text("Сохранённые подключения будут добавлены без перезаписи существующих.", "Saved connections are added without overwriting existing ones.", "Збережені підключення додаються без перезапису наявних.")) }
        .alert(CatalogLanguage.text("Перенести ключи?", "Restore keys?", "Перенести ключі?"), isPresented: $confirmProviderRestore) {
            Button("Восстановить") {
                if let source = restoreSource { run { let count = try await KeychainRecovery.restoreProviders(store: store, api: api, source: source); status = "Keychain · \(count)" } }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: (restoreSource?.name ?? "") + " → " + (current?.name ?? "") + "\n" + CatalogLanguage.text("Передаём сохранённые ключи на выбранный сервер. Уже настроенные подключения не перезаписываем.", "Send saved keys to the selected server. Existing credentials are not overwritten.", "Передаємо збережені ключі вибраному серверу. Наявні підключення не перезаписуємо."))
        }
        .alert(CatalogLanguage.text("Сохранить сервер в MEGA?", "Back up server to MEGA?", "Зберегти сервер у MEGA?"), isPresented: $confirmBackup) {
            Button("Сохранить") {
                guard let profile = current else { return }
                run {
                    // Capture keys separately before scanning files, so the
                    // redactor recognizes credentials already configured there.
                    _ = try await KeychainRecovery.save(store: store, api: api)
                    let bundle = try await PortableServerBackup.make(store: store, api: api, profile: profile, mega: mega) { status = $0 }
                    try Task.checkCancellation()
                    guard await mega.upload(bundle) else { throw GatewayError(mega.errorMessage ?? "MEGA backup failed") }
                    let info = try PortableServerBackup.info(bundle)
                    status = (mega.statusText ?? "MEGA") + "\n" + CatalogLanguage.text("Исключено:", "Excluded:", "Виключено:") + " \(info.omitted)"
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: CatalogLanguage.text("Сохранится рабочая папка и история текущего сервера. Не помещайте секреты в исходники: произвольные ключи внутри файлов распознаются не всегда.", "Back up the current workspace and history. Keep secrets out of source files: arbitrary embedded keys cannot always be recognized.", "Зберігається робоча папка й історія поточного сервера. Не розміщуйте секрети у вихідних файлах: довільні ключі всередині файлів не завжди розпізнаються."))
        }
        .alert(CatalogLanguage.text("Восстановить на этом сервере?", "Restore to this server?", "Відновити на цьому сервері?"), isPresented: $confirmRestore) {
            Button("Восстановить") {
                let selected = restoreEntry?.id
                guard let profile = current else { return }
                run {
                    guard let bundle = await mega.downloadBundle(backupID: selected) else { throw GatewayError(mega.errorMessage ?? "MEGA download failed") }
                    try Task.checkCancellation()
                    if bundle.files["portable.json"] == nil {
                        guard api == nil else { throw MemoryError.invalidFile }
                        let result = try await store.restoreMemory(bundle: bundle)
                        status = "MEGA · \(result.imported) chats · \(result.skipped) skipped"
                    } else {
                        let result = try await PortableServerBackup.restore(bundle, store: store, api: api, profile: profile, mega: mega) { status = $0 }
                        status = "MEGA · \(result.files) files · \(result.chats) chats · \(result.skipped) skipped"
                    }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: (current?.name ?? "") + "\n" + CatalogLanguage.text("Файлы и чаты будут добавлены на выбранный сервер без перезаписи существующих файлов. Ключи восстанавливаются отдельно.", "Add files and chats to the selected server without overwriting existing files. Restore keys separately.", "Файли й чати додаються на вибраний сервер без перезапису наявних файлів. Ключі відновлюються окремо."))
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        failure = nil; status = "MEGA / Keychain…"
        operation = Task { @MainActor in
            defer { operation = nil }
            do { try await work() }
            catch { failure = error.localizedDescription }
        }
    }
}
