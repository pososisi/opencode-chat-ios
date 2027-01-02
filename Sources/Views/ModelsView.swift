import SwiftUI

struct ModelsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var showsCloseButton = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var showAddProvider = false
    @State private var showCustomProvider = false
    @State private var oauthPresentation: OAuthCatalogPresentation?
    private var oauthScope: String {
        guard !store.isOpenCodeFree, let profile = EngineRegistry.shared.activeProfile, profile.kind == .openCode, !store.menuReceiptScope.isEmpty else { return "" }
        return profile.id.uuidString + "|" + store.menuReceiptScope
    }
    private func openOAuthCatalog() {
        oauthPresentation = OAuthCatalogPresentation(scope: oauthScope)
    }
    @State private var apiProvider: ProviderInfo?
    @State private var editingProvider: CustomProviderInput?
    @State private var showProviderEditor = false
    @State private var deleteProvider: ProviderInfo?
    @State private var editingBusy = false
    @State private var providerError: String?

    private struct ProviderGroup: Identifiable {
        let provider: ProviderInfo
        let models: [ModelInfo]
        let totalCount: Int
        let enabledCount: Int

        var id: String { provider.id }
    }

    private var groups: [ProviderGroup] {
        let query = CatalogQuery(search)
        let providerByID = Dictionary(store.providers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let modelsByProvider = Dictionary(grouping: store.models, by: \.providerID)
        let providerIDs = Set(providerByID.keys).union(modelsByProvider.keys)

        return providerIDs.compactMap { id -> ProviderGroup? in
            let provider = providerByID[id] ?? ProviderInfo(id: id, name: id)
            let all = modelsByProvider[id] ?? []
            let providerFields = [provider.name, provider.id]
            let matchesProvider = query.matches(providerFields)
            let matching = matchesProvider ? all : all.filter {
                query.matches(providerFields + [$0.name, $0.id, $0.modelID])
            }
            guard matchesProvider || !matching.isEmpty else { return nil }
            return ProviderGroup(
                provider: provider,
                models: matching.sorted {
                    menuNameOrder($0.name, $0.uniqueKey, $1.name, $1.uniqueKey)
                },
                totalCount: all.count,
                enabledCount: all.filter { store.isModelEnabled($0) }.count
            )
        }
        .sorted { menuNameOrder($0.provider.name, $0.provider.id, $1.provider.name, $1.provider.id) }
    }

    private func catalogSnapshot(_ groups: [ProviderGroup]) -> MenuContentSnapshot {
        let rows = groups.map { group in
            MenuContentSnapshot(group.provider, group.totalCount, group.enabledCount,
                store.isProviderEnabled(group.provider.id), store.activeAPILabel(for: group.provider),
                store.timeout(for: group.provider),
                group.models.map { MenuContentSnapshot($0.uniqueKey, $0.name, $0.id, store.isModelEnabled($0)).values }
            ).values
        }
        return MenuContentSnapshot(store.menuReceiptScope, search, rows,
            store.models.isEmpty, store.isLoading && store.providers.isEmpty,
            editingBusy, providerError, AppLanguage.current.code, paletteRevision)
    }

    var body: some View {
        let _ = paletteRevision
        let visibleGroups = groups
        NavigationStack {
            StableMenuContent(snapshot: catalogSnapshot(visibleGroups)) {
            ModelCatalogSurface(search: $search, refresh: { await store.refreshAll() }) {
                if let providerError {
                    Text(providerError).foregroundStyle(AppTheme.danger).font(.footnote)
                }
                if store.isLoading && store.providers.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Загружаем модели…")
                            .foregroundStyle(.secondary)
                    }
                } else if visibleGroups.isEmpty {
                    emptyState
                } else {
                    ForEach(visibleGroups) { group in
                        ModelProviderSection(
                            footer: store.isProviderEnabled(group.provider.id)
                                ? nil : L10n.text("Провайдер выключен — его модели скрыты в выборе модели в чате.")
                        ) {
                            providerHeader(group)
                        } rows: {
                            ForEach(group.models, id: \.uniqueKey) { model in
                                ModelToggleRow(
                                    title: model.name,
                                    subtitle: model.name == model.id ? "" : model.id,
                                    isEnabled: store.isModelEnabled(model),
                                    isAvailable: store.isProviderEnabled(group.provider.id),
                                    onToggle: { store.setModelEnabled(model, enabled: !store.isModelEnabled(model)) }
                                )
                            }
                        }
                    }

                    Section {
                        Text("Отмеченные модели доступны в меню чата. Скрытые здесь можно включить обратно.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }.listRowBackground(AppTheme.cardBackground)
                }
            }
            }.equatable()
            .task {
                if store.models.isEmpty {
                    await store.refreshAll()
                }
            }
            .toolbar {
                if showsCloseButton {
                    ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) } }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    addProviderMenu
                }
            }
            .sheet(isPresented: $showAddProvider) {
                AddProviderView()
            }
            .sheet(isPresented: $showProviderEditor, onDismiss: { editingProvider = nil }) {
                if let editingProvider { CustomProviderView(existing: editingProvider) }
            }
            .alert("Удалить провайдера?", isPresented: Binding(
                get: { deleteProvider != nil }, set: { if !$0 { deleteProvider = nil } }
            ), presenting: deleteProvider) { provider in
                Button("Удалить", role: .destructive) {
                    deleteProvider = nil
                    editingBusy = true
                    Task {
                        let success = await store.removeProvider(provider)
                        if !success { providerError = store.errorMessage; store.clearError() }
                        editingBusy = false
                    }
                }
                Button("Отмена", role: .cancel) { deleteProvider = nil }
            } message: { _ in
                Text("Ключи будут удалены. Провайдер из встроенного каталога будет отключён, но его можно подключить заново.")
            }
            .sheet(item: $oauthPresentation) { presentation in
                ProviderOAuthCatalogView(scope: presentation.scope, currentScope: { oauthScope }, onConnected: {
                    if oauthScope == presentation.scope { await store.refreshCatalog() }
                })
                    .environmentObject(store)
            }
            .sheet(isPresented: $showCustomProvider) {
                CustomProviderView()
            }
            .sheet(item: $apiProvider, onDismiss: {
                Task { await store.refreshCatalog() }
            }) { provider in
                NavigationStack {
                    ProviderAPIsView(provider: provider, showsCloseButton: true)
                        .environmentObject(store)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private var addProviderMenu: some View {
        let scope = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        tree.item("provider.catalog", L10n.text("Провайдер из каталога"), symbol: "list.bullet") { showAddProvider = true }
        tree.item("provider.custom", "Custom Key", symbol: "key.horizontal") { showCustomProvider = true }
        if !store.isOpenCodeFree { tree.item("provider.oauth", "OAuth", symbol: "person.crop.circle.badge.checkmark") { openOAuthCatalog() } }
        return PersistentNativeMenu(scope: scope + "|provider-add", tree: tree.guarding {
            store.menuReceiptScope == scope && EngineRegistry.shared.activeProfile?.id == profile
        }, accessibilityTitle: L10n.text("Добавить провайдера")) {
            Image(systemName: "plus.circle").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    private func providerHeader(_ group: ProviderGroup) -> some View {
        let enabled = store.isProviderEnabled(group.provider.id)
        let count = "\(group.enabledCount) / \(group.totalCount)"
        let subtitle = store.activeAPILabel(for: group.provider).map { count + " · " + $0 } ?? count
        return ModelProviderHeader(
            title: group.provider.name,
            subtitle: subtitle,
            active: enabled,
            onActivation: { store.setProviderEnabled(group.provider.id, enabled: !enabled) }
        ) {
            if let timeout = store.timeout(for: group.provider) {
                APITimeoutBadge(until: timeout, compact: true)
            }
            if CustomProviderInput.isBuiltin(group.provider.id) {
                Button { apiProvider = group.provider } label: {
                    Image(systemName: "key.horizontal")
                        .font(.title3)
                        .foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 28, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("API-ключи")
            } else {
                providerActions(group)
            }
        }
    }

    private func providerActions(_ group: ProviderGroup) -> some View {
        let scope = store.menuReceiptScope + "|" + group.provider.id
        let id = group.provider.id
        func current() -> ProviderInfo? {
            guard store.menuReceiptScope + "|" + id == scope, !editingBusy else { return nil }
            return store.providers.first(where: { $0.id == id })
                ?? (store.models.contains(where: { $0.providerID == id }) ? group.provider : nil)
        }
        var tree = NativeMenuTree()
        tree.item("provider.edit", L10n.text("Редактировать провайдера"), symbol: "pencil") {
            guard let provider = current() else { return }
            editingBusy = true
            providerError = nil
            Task {
                defer { editingBusy = false }
                do {
                    let custom = try await store.customProviderInput(provider.id)
                    guard store.menuReceiptScope + "|" + id == scope, !Task.isCancelled else { return }
                    if let custom { editingProvider = custom; showProviderEditor = true }
                    else { apiProvider = provider }
                } catch {
                    guard store.menuReceiptScope + "|" + id == scope, !Task.isCancelled else { return }
                    providerError = L10n.text("Не удалось загрузить настройки провайдера.")
                }
            }
        }
        tree.item("provider.keys", L10n.text("API-ключи"), symbol: "key.horizontal") {
            if let provider = current() { apiProvider = provider }
        }
        tree.item("provider.delete", L10n.text("Удалить провайдера"), symbol: "trash", destructive: true) {
            if let provider = current() { deleteProvider = provider }
        }
        return PersistentNativeMenu(scope: scope, tree: tree, accessibilityTitle: L10n.text("Редактировать провайдера"), enabled: !editingBusy) {
            ModelProviderMenuIcon()
        }
    }

    private var emptyState: some View {
        let noModels = store.models.isEmpty && CatalogQuery(search).isEmpty
        return VStack(spacing: 12) {
            Image(systemName: noModels ? "cpu" : "line.3.horizontal.decrease.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            Text(LocalizedStringKey(noModels ? "Моделей пока нет" : "Ничего не найдено"))
                .font(.headline)

            Text(noModels
                 ? "Подключите провайдера по API-ключу, создайте custom key или добавьте провайдера на сервере OpenCode."
                 : "Попробуйте другое название модели или провайдера.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if noModels {
                Button("Добавить провайдера") {
                    showAddProvider = true
                }
                .nativeStretchActionButton()
                .tint(AppTheme.accent)
                .padding(.top, 4)

                Button("Custom Key") {
                    showCustomProvider = true
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .padding(.top, 0)
                if !store.isOpenCodeFree {
                    Button("OAuth") { openOAuthCatalog() }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
    }

}

/// One provider card heading for every engine. Activation is supplied by the backend:
/// OpenCode toggles an independent provider; Codex selects its active account.
struct ModelProviderHeader<Actions: View>: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let subtitle: String
    let active: Bool
    let onActivation: (() -> Void)?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 12) {
            Image(systemName: "cpu")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 42, height: 42)
                .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(AppTheme.primaryInk)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            actions()
            if let onActivation {
                Button(action: onActivation) { ModelVisibilityMark(active: active) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Провайдер"))
                    .accessibilityValue(Text(verbatim: L10n.text(active ? "Подключён" : "Выключен")))
            } else {
                ModelVisibilityMark(active: active)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }
}

struct ModelProviderMenuIcon: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var body: some View {
        let _ = paletteRevision
        Image(systemName: "ellipsis.circle")
            .font(.title3)
            .foregroundStyle(AppTheme.accent)
            .frame(minWidth: 28, minHeight: 44)
    }
}

struct ModelVisibilityMark: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let active: Bool

    var body: some View {
        let _ = paletteRevision
        Image(systemName: active ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(active ? AppTheme.accent : Color.secondary)
            .frame(minWidth: 28, minHeight: 44)
    }
}

struct ModelToggleRow: View {
    let title: String
    let subtitle: String
    let isEnabled: Bool
    var isAvailable: Bool = true
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isEnabled ? AppTheme.primaryInk : Color.secondary)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                ModelVisibilityMark(active: isEnabled)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .accessibilityValue(Text(verbatim: L10n.text(isEnabled ? "Показана" : "Скрыта")))
        .opacity(isAvailable ? (isEnabled ? 1 : 0.55) : 0.4)
    }
}

/// A single catalog surface (including scrolling, refresh, search and backdrop)
/// is used for OpenCode and the signed gateway's engines.
struct ModelCatalogSurface<Content: View>: View {
    @Binding var search: String
    var showsSearch = true
    let refresh: @MainActor () async -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        List {
            if showsSearch {
                CatalogSearchRow(text: $search, placeholder: L10n.text("Поиск модели или провайдера"))
            }
            content()
        }
        .settingsSurface()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(Text("Модели"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await refresh() }
    }
}

struct ModelProviderSection<Heading: View, Rows: View>: View {
    var footer: String? = nil
    @ViewBuilder let heading: () -> Heading
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        Section {
            heading()
            rows()
        } footer: {
            if let footer, !footer.isEmpty {
                Text(verbatim: footer)
            }
        }
        .listRowBackground(AppTheme.cardBackground)
    }
}

struct ModelProviderEditorHeading: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let detail: String

    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 12) {
            Image(systemName: "key.horizontal.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppTheme.actionInk)
                .frame(width: 44, height: 44)
                .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.headline)
                Text(verbatim: detail).font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}
