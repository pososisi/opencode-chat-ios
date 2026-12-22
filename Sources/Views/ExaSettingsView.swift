import SwiftUI

struct ExaSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var key = ""
    @State private var showKey = false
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
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Веб-поиск Exa"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.reloadAPIProfiles()
        }
        .confirmationDialog(
            "Удалить ключ Exa?",
            isPresented: Binding(
                get: { profileToDelete != nil },
                set: { if !$0 { profileToDelete = nil } }
            ),
            titleVisibility: .visible,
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
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [AppTheme.accent, AppTheme.accentSecondary],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "globe.americas.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text("Exa")
                    .font(.headline)
                Text("Веб-поиск для агента OpenCode")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private var keySection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "key")
                    .foregroundStyle(.secondary)

                if showKey {
                    TextField("exa_…", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("exa_…", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button {
                    showKey.toggle()
                } label: {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showKey ? "Скрыть ключ" : "Показать ключ")
            }

            Button {
                connect()
            } label: {
                HStack {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(LocalizedStringKey(isSaving ? "Подключаем…" : "Подключить Exa"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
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
            Text(LocalizedStringKey(isConnected ? "Новый ключ" : "API-ключ Exa"))
        } footer: {
            Text("Ключ отправляется на сервер OpenCode: он сохраняется в credential интеграции и в глобальном opencode.json, чтобы агент мог пользоваться Exa. На iPhone ключ не сохраняется.")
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
            VStack(alignment: .leading, spacing: 8) {
                Label("Ключ остаётся на сервере", systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold))

                Text("Приложение отправляет ключ только на ваш сервер OpenCode. Там он хранится в credential интеграции Exa и в глобальном opencode.json как MCP-сервер Exa, чтобы агент мог искать и читать страницы. На iPhone ключ не сохраняется.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            Link(destination: keysURL) {
                Label("Получить ключ на dashboard.exa.ai", systemImage: "arrow.up.right.square")
            }

            Link(destination: docsURL) {
                Label("Документация Exa", systemImage: "book")
            }
        } header: {
            Text("Как это работает")
        }
    }

    private func connect() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !isSaving else { return }

        isSaving = true
        errorText = nil

        Task { @MainActor in
            let success = await store.connectExa(key: value)
            isSaving = false

            if success {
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
