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
    @State private var confirmSaveKeys = false
    @State private var confirmRestoreKeys = false
    @State private var confirmBackup = false
    @State private var confirmRestore = false

    private var busy: Bool { operation != nil || mega.isBusy || autoBackup.isRunning }
    private var current: EngineProfile? { engines.activeProfile }
    private var connected: Bool {
        current.map { KeychainRecovery.connected(store: store, api: api, profile: $0) } ?? false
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
                    if receipt.stage == .failed, let stage = receipt.failedStage {
                        Text(verbatim: stage.title).font(.caption).foregroundStyle(.secondary)
                    }
                    if receipt.keychainRestoreIncomplete == true {
                        Text(verbatim: CatalogLanguage.text("Не все ключи восстановлены", "Not all keys were restored", "Не всі ключі відновлено"))
                            .font(.footnote).foregroundStyle(.secondary)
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
                Text(verbatim: CatalogLanguage.text("Копирует файлы и чаты в MEGA при подключении. Спящие серверы не включаются.", "Backs up files and chats to MEGA on connection. Sleeping servers stay off.", "Копіює файли й чати в MEGA під час підключення. Сплячі сервери не вмикаються."))
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                IntegrationDetailHeader(title: "iCloud Keychain", detail: CatalogLanguage.text("Ключи интеграций, провайдеров и подключения всех движков.", "Integration and provider credentials and all engine connections.", "Ключі інтеграцій, провайдерів і підключення всіх рушіїв."), symbol: "key.icloud", metadata: .service("icloud"), embeddedInSection: true)
                Button { confirmSaveKeys = true } label: {
                    Label(CatalogLanguage.text("Сохранить все ключи в Keychain", "Save all keys to Keychain", "Зберегти всі ключі в Keychain"), systemImage: "key.icloud")
                }.disabled(busy)
                Button { confirmRestoreKeys = true } label: {
                    Label(CatalogLanguage.text("Восстановить из Keychain", "Restore from Keychain", "Відновити з Keychain"), systemImage: "arrow.clockwise.icloud")
                }.disabled(busy)
            } header: { Text("Keychain") } footer: {
                Text(verbatim: CatalogLanguage.text("Ключи всех движков синхронизируются при подключении. Для восстановления нужны тот же Apple ID, подпись приложения и iCloud Keychain. OAuth может потребовать вход.", "Keys sync on connection. Restore with the same Apple ID, app signing identity and iCloud Keychain. OAuth may require sign-in.", "Ключі синхронізуються під час підключення. Для відновлення потрібні той самий Apple ID, підпис застосунку й iCloud Keychain. OAuth може потребувати входу."))
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                IntegrationDetailHeader(title: "MEGA", detail: CatalogLanguage.text("Резервное копирование файлов, проектов и истории диалогов. Перенос на новый сервер.", "Back up project files and chat history. Migrate to a new server.", "Резервне копіювання файлів, проєктів та історії діалогів. Перенесення на новий сервер."), symbol: "cloud.fill", metadata: .service("mega"), embeddedInSection: true)
                if let account = mega.account {
                    LabeledContent("MEGA", value: account.email)
                    if account.spaceTotal > 0 {
                        LabeledContent(CatalogLanguage.text("Хранилище", "Storage", "Сховище"), value: ByteCountFormatter.string(fromByteCount: account.spaceUsed, countStyle: .file) + " / " + ByteCountFormatter.string(fromByteCount: account.spaceTotal, countStyle: .file))
                    }
                    Button { confirmBackup = true } label: {
                        Label(CatalogLanguage.text("Сохранить текущий сервер", "Back up current server", "Зберегти поточний сервер"), systemImage: "icloud.and.arrow.up")
                    }.disabled(busy || !connected)
                    Button { Task { await mega.refreshBackups() } } label: {
                        Label(CatalogLanguage.text("Обновить копии", "Refresh backups", "Оновити копії"), systemImage: "arrow.clockwise")
                    }.disabled(busy)
                    if mega.hasLoadedBackupIndex && mega.backups.isEmpty {
                        Button { confirmRestore = true } label: {
                            Label(CatalogLanguage.text("Загрузить последнюю копию", "Restore latest backup", "Завантажити останню копію"), systemImage: "icloud.and.arrow.down")
                        }.disabled(busy || !connected)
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
                Text(verbatim: CatalogLanguage.text("Чаты и файлы из MEGA, сохранённые ключи из Keychain. Восстановление на сервере того же движка без перезаписи. Для старых копий нужен прежний пароль MEGA.", "Chats and files from MEGA, saved keys from Keychain. Restore to the same engine without overwriting. Older backups need the original MEGA password.", "Чати й файли з MEGA, збережені ключі з Keychain. Відновлення на сервері того ж рушія без перезапису. Для старих копій потрібен попередній пароль MEGA."))
            }.listRowBackground(AppTheme.cardBackground)

            if mega.account != nil {
                Section(CatalogLanguage.text("Резервные копии серверов", "Server backups", "Резервні копії серверів")) {
                    if let profile = current {
                        Text(verbatim: CatalogLanguage.text("Восстановление на:", "Restore to:", "Відновлення на:") + " " + profile.name)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    // The archive's engine is authoritative, not the active
                    // connection or a saved profile's user-editable name.
                    if mega.hasLoadedBackupIndex, let profile = current,
                       !mega.backups.contains(where: { $0.profileID == profile.id && $0.kind == profile.kind }) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.kind.title).font(.headline)
                            Text(verbatim: CatalogLanguage.text("Нет копии текущего сервера", "No backup of the current server", "Немає копії поточного сервера"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(EngineKind.allCases, id: \.self) { kind in
                        let entries = mega.backups.filter { $0.kind == kind }
                        if !entries.isEmpty {
                            Text(kind.title).font(.headline)
                                .foregroundStyle(AppTheme.primaryInk)
                            ForEach(entries) { entry in
                                let profileName = engines.entries.profiles.first(where: {
                                    $0.id == entry.profileID && $0.kind == entry.kind
                                })?.name
                                VStack(alignment: .leading, spacing: 8) {
                                    if let profileName, profileName != entry.kind.title {
                                        Text(verbatim: profileName).font(.subheadline.weight(.semibold))
                                    }
                                    Text(entry.createdAt, style: .date)
                                    Text(entry.createdAt, style: .time).font(.caption).foregroundStyle(.secondary)
                                    Text("\(entry.projectCount) · \(entry.sessionCount)").font(.caption)
                                    if entry.kind == current?.kind {
                                        Button {
                                            restore(entry)
                                        } label: {
                                            Label(CatalogLanguage.text("Восстановить", "Restore", "Відновити"), systemImage: "icloud.and.arrow.down")
                                        }
                                        .buttonStyle(.borderless)
                                        .disabled(busy || !connected)
                                    }
                                }
                            }
                        }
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
                            }.buttonStyle(.plain).accentActionForeground(minimumContrast: 4.5)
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
        .alert(CatalogLanguage.text("Сохранить все ключи?", "Save all credentials?", "Зберегти всі ключі?"), isPresented: $confirmSaveKeys) {
            Button("Сохранить") {
                run {
                    let count = try await KeychainRecovery.saveAll(store: store, api: api)
                    status = "Keychain · " + String(count) + " " + CatalogLanguage.text("записей", "items", "записів")
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: CatalogLanguage.text("Сохраним все ключи и подключения в Keychain. Обновим данные только подключённого сервера.", "Save all keys and connections in Keychain. Refresh only the connected server.", "Збережемо всі ключі та підключення в Keychain. Оновимо лише підключений сервер."))
        }
        .alert(CatalogLanguage.text("Восстановить Keychain?", "Restore Keychain?", "Відновити Keychain?"), isPresented: $confirmRestoreKeys) {
            Button("Восстановить") {
                run {
                    let count = try engines.restoreKeychainBackup()
                    if let profile = current, connected { _ = try await KeychainRecovery.synchronize(store: store, api: api, profile: profile) }
                    status = "Keychain · \(count)"
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text(verbatim: CatalogLanguage.text("Сохранённые подключения будут добавлены без перезаписи существующих.", "Saved connections are added without overwriting existing ones.", "Збережені підключення додаються без перезапису наявних.")) }
        .alert(CatalogLanguage.text("Сохранить сервер в MEGA?", "Back up server to MEGA?", "Зберегти сервер у MEGA?"), isPresented: $confirmBackup) {
            Button("Сохранить") {
                guard let profile = current else { return }
                run {
                    // Capture keys separately before scanning files, so the
                    // redactor recognizes credentials already configured there.
                    _ = try await KeychainRecovery.save(store: store, api: api)
                    guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
                    let bundle = try await PortableServerBackup.make(store: store, api: api, profile: profile, mega: mega) { status = $0 }
                    try Task.checkCancellation()
                    guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
                    guard await mega.upload(bundle) else { throw GatewayError(mega.errorMessage ?? "MEGA backup failed") }
                    let info = try PortableServerBackup.info(bundle)
                    status = (mega.statusText ?? "MEGA") + "\n" + CatalogLanguage.text("Исключено:", "Excluded:", "Виключено:") + " \(info.omitted)"
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: CatalogLanguage.text("Файлы и чаты текущего сервера. Не храните секреты в исходниках.", "Files and chats of the current server. Keep secrets out of source files.", "Файли й чати поточного сервера. Не зберігайте секрети у вихідних файлах."))
        }
        .alert(CatalogLanguage.text("Восстановить на этом сервере?", "Restore to this server?", "Відновити на цьому сервері?"), isPresented: $confirmRestore) {
            Button("Восстановить") { restore(nil) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: (current?.name ?? "") + "\n" + CatalogLanguage.text("Файлы и чаты добавятся без перезаписи.", "Add files and chats without overwriting.", "Файли й чати додадуться без перезапису."))
        }
    }

    /// The visible card itself authorizes the migration to the selected
    /// compatible server. No second confirmation is needed for that card.
    private func restore(_ entry: MegaCloudController.BackupEntry?) {
        guard let profile = current, connected, !busy,
              entry == nil || entry?.kind == profile.kind else { return }
        run {
            guard let bundle = await mega.downloadBundle(backupID: entry?.id) else { throw GatewayError(mega.errorMessage ?? "MEGA download failed") }
            try Task.checkCancellation()
            guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
            if bundle.files["portable.json"] == nil {
                guard entry == nil, api == nil else { throw MemoryError.invalidFile }
                let result = try await store.restoreMemory(bundle: bundle)
                status = "MEGA · \(result.imported) chats · \(result.skipped) skipped"
                return
            }
            let info = try PortableServerBackup.info(bundle)
            guard info.kind == profile.kind else { throw MemoryError.invalidFile }
            if let entry {
                guard info.kind == entry.kind, info.profileID == entry.profileID else { throw MemoryError.invalidFile }
            }
            // Bring across saved provider configurations first, so restored
            // histories can resolve their original model/provider references.
            var keyStatus: String
            do {
                status = "Keychain…"
                if let count = try await KeychainRecovery.restoreArchiveCredentials(backupID: bundle.id, meta: info, store: store, api: api, target: profile) {
                    keyStatus = "Keychain · \(count) " + CatalogLanguage.text("добавлено", "added", "додано")
                } else {
                    keyStatus = CatalogLanguage.text("Ключи этой копии недоступны в Keychain", "This backup’s keys are unavailable in Keychain", "Ключі цієї копії недоступні в Keychain")
                }
            } catch {
                try Task.checkCancellation()
                guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
                keyStatus = CatalogLanguage.text("Не все ключи удалось восстановить", "Some keys could not be restored", "Не всі ключі вдалося відновити")
            }
            try Task.checkCancellation()
            guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
            let result = try await PortableServerBackup.restore(bundle, store: store, api: api, profile: profile, mega: mega) { status = $0 }
            status = "MEGA · \(result.files) files · \(result.chats) chats · \(result.skipped) skipped\n" + keyStatus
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
