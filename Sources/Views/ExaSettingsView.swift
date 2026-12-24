import SwiftUI

struct ExaSettingsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore

    @State private var confirmation: IntegrationConfirmation?
    @State private var key = ""
    @State private var isSaving = false
    @State private var showKeyForm = false
    @State private var errorText: String?
    @State private var testQuery = ""
    @State private var isSearching = false
    @State private var results: [WebSearchResult] = []
    @State private var searchStatus: String?
    @State private var profileToDelete: APIProfile?
    @State private var isRefreshingTools = false

    private let keysURL = URL(string: "https://dashboard.exa.ai/api-keys")!
    private let docsURL = URL(string: "https://exa.ai/docs")!

    private var profiles: [APIProfile] {
        store.apiProfiles(for: "exa")
    }

    private var activeProfile: APIProfile? {
        profiles.first(where: \.isActive) ?? profiles.first
    }

    private var serverConnections: [IntegrationConnection] {
        store.exaIntegration?.connections ?? []
    }

    private var environmentConnection: IntegrationConnection? {
        serverConnections.first(where: \.isEnvironment)
    }

    private var isConnected: Bool {
        !profiles.isEmpty || !serverConnections.isEmpty
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                header
            }

            if !isConnected || showKeyForm {
                keySection
            }

            if isConnected {
                connectedSection
                agentToolsSection
                searchSection
                if activeProfile != nil {
                    deleteSection
                }
            }

            infoSection
        }
        .integrationSurface()
        .navigationTitle(Text("Веб-поиск Exa"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.reloadAPIProfiles()
        }
        .alert(
            "Удалить ключ Exa?",
            isPresented: Binding(
                get: { profileToDelete != nil },
                set: { if !$0 { profileToDelete = nil } }
            ),
            presenting: profileToDelete
        ) { profile in
            Button("Удалить «\(profile.displayLabel)»", role: .destructive) {
                profileToDelete = nil
                remove(profile)
            }
            Button("Отмена", role: .cancel) {
                profileToDelete = nil
            }
        } message: { _ in
            Text("Веб-поиск Exa перестанет работать, пока вы не подключите ключ снова.")
        }
    }

    private var header: some View {
        IntegrationDetailHeader(title: "Exa", detail: CatalogLanguage.text("Веб-поиск для агента OpenCode", "Web search for the OpenCode agent", "Вебпошук для агента OpenCode"),
                                symbol: "globe", metadata: .service("exa"), confirmation: store.exaMCPConnected ? confirmation : nil)
    }

    private var keySection: some View {
        Section {
            IntegrationCredentialStatus(configured: isConnected)
            IntegrationCredentialField(text: $key, saved: isConnected)
            if !isConnected, let saved = SharedIntegrationCredentials.key("exa") {
                Button { key = saved } label: { Label(CatalogLanguage.text("Использовать ключ из Keychain", "Use key from Keychain", "Використати ключ із Keychain"), systemImage: "key.icloud") }
            }

            Button {
                connect()
            } label: {
                IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: isConnected, token: false), busy: isSaving)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .disabled(isSaving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if isConnected {
                Button("Отмена") {
                    key = ""
                    errorText = nil
                    showKeyForm = false
                }
                .foregroundStyle(.secondary)
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
        } footer: {
            IntegrationCredentialHint(storage: .server, note: CatalogLanguage.text("Ключ сохраняется в настройках MCP Exa на OpenCode; поиск может быть платным.", "The key is stored in Exa MCP settings on OpenCode; searches may be billed.", "Ключ зберігається в налаштуваннях MCP Exa на OpenCode; пошук може бути платним."))
        }
    }

    private var connectedSection: some View {
        Section {
            LabeledContent("Статус") {
                Label("Подключено", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(AppTheme.success)
            }

            if let activeProfile {
                LabeledContent("Ключ") {
                    Text(activeProfile.displayLabel)
                        .foregroundStyle(.secondary)
                }
            } else if let environmentConnection {
                LabeledContent("Источник") {
                    Text(environmentConnection.displayLabel)
                        .foregroundStyle(.secondary)
                }
            }

            if profiles.count > 1 {
                LabeledContent("Ключей") {
                    Text("\(profiles.count)")
                        .foregroundStyle(.secondary)
                }
            }

            if !showKeyForm {
                Button {
                    showKeyForm = true
                } label: {
                    Label("Заменить ключ", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } header: {
            Text("Подключение")
        } footer: {
            Text(
                activeProfile != nil
                    ? "Агент использует активный ключ Exa для веб-поиска."
                    : "Ключ задан переменной окружения на сервере OpenCode (EXA_API_KEY)."
            )
        }
    }

    private var agentToolsSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: store.exaMCPConnected ? "checkmark.seal.fill" : "wrench.and.screwdriver")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(store.exaMCPConnected ? AppTheme.success : AppTheme.warning)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(store.exaMCPConnected ? "Инструменты Exa доступны" : "Инструменты Exa не подключены"))
                        .font(.subheadline.weight(.medium))

                    Text(
                        store.exaMCPConnected
                            ? "web_search_exa · web_fetch_exa"
                            : (store.exaMCPError ?? "Проверяем подключение…")
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    refreshTools()
                } label: {
                    if isRefreshingTools {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isRefreshingTools)
                .accessibilityLabel("Проверить инструменты Exa")
            }
        } header: {
            Text("Для агента")
        } footer: {
            Text("Агент получает прямой доступ к Exa — поиск и чтение страниц, а не только встроенный websearch. Начните новый чат, чтобы инструменты появились в сессии.")
        }
    }

    private var searchSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Например: SwiftUI Liquid Glass iOS 26", text: $testQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { search() }

                Button {
                    search()
                } label: {
                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Искать")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isSearching || testQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let searchStatus {
                Text(searchStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(results.prefix(6)) { result in
                resultRow(result)
            }
        } header: {
            Text("Проверить поиск")
        } footer: {
            Text("Запрос идёт через ваш сервер OpenCode и подключённый ключ Exa. Это проверка интеграции, а не отдельный чат.")
        }
    }

    private func resultRow(_ result: WebSearchResult) -> some View {
        Link(destination: URL(string: result.url) ?? docsURL) {
            VStack(alignment: .leading, spacing: 3) {
                Text(result.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(result.url)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.accent)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let content = result.content,
                   !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(content)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                profileToDelete = activeProfile
            } label: {
                Label("Удалить ключ Exa", systemImage: "trash")
            }
            .disabled(activeProfile == nil)
        }
    }

    private var infoSection: some View {
        Section {
            IntegrationDocumentationLink(title: CatalogLanguage.text("Получить API-ключ", "Get API key", "Отримати API-ключ"), destination: keysURL)
            IntegrationDocumentationLink(title: CatalogLanguage.text("Документация", "Documentation", "Документація"), destination: docsURL)
        } header: {
            Text(verbatim: CatalogLanguage.text("Документация", "Documentation", "Документація"))
        }
    }

    private func connect() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !isSaving else { return }

        confirmation = nil
        isSaving = true
        errorText = nil

        Task { @MainActor in
            let success = await store.connectExa(key: value)
            isSaving = false

            if success {
                if store.exaMCPConnected { confirmation = .init(kind: .connected) }
                key = ""
                errorText = nil
                showKeyForm = false
                searchStatus = nil
                results = []
            } else {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }

    private func refreshTools() {
        guard !isRefreshingTools else { return }
        isRefreshingTools = true
        Task { @MainActor in
            await store.reloadAPIProfiles()
            isRefreshingTools = false
        }
    }

    private func search() {
        let query = testQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isSearching else { return }

        isSearching = true
        searchStatus = nil
        results = []

        Task { @MainActor in
            let found = await store.searchWithExa(query)
            isSearching = false
            results = found

            if let message = store.errorMessage {
                searchStatus = message
                store.clearError()
            } else if found.isEmpty {
                searchStatus = "Ничего не найдено."
            } else {
                searchStatus = "Найдено: \(found.count)"
            }
        }
    }

    private func remove(_ profile: APIProfile) {
        errorText = nil

        Task { @MainActor in
            let success = await store.deleteAPI(profile)

            if success {
                results = []
                searchStatus = nil
                await store.reloadAPIProfiles()
            } else {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }
}
