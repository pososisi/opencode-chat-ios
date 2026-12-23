import SwiftUI

struct ModelsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var showsCloseButton = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var showAddProvider = false
    @State private var showCustomProvider = false
    @State private var apiProvider: ProviderInfo?
    @State private var editingProvider: CustomProviderInput?
    @State private var showProviderEditor = false
    @State private var deleteProvider: ProviderInfo?
    @State private var editingBusy = false
    @State private var providerError: String?

    private struct ProviderGroup: Identifiable {
        let provider: ProviderInfo
        let models: [ModelInfo]

        var id: String { provider.id }
    }

    private var filteredModels: [ModelInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.models }

        return store.models.filter { model in
            model.name.localizedCaseInsensitiveContains(query)
                || model.id.localizedCaseInsensitiveContains(query)
                || model.providerID.localizedCaseInsensitiveContains(query)
                || store.providers.contains { $0.id == model.providerID && $0.name.localizedCaseInsensitiveContains(query) }
        }
    }

    private var groups: [ProviderGroup] {
        let providerByID = Dictionary(uniqueKeysWithValues: store.providers.map { ($0.id, $0) })
        var grouped = Dictionary(grouping: filteredModels, by: \.providerID)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        for provider in store.providers where query.isEmpty || provider.name.localizedCaseInsensitiveContains(query) || provider.id.localizedCaseInsensitiveContains(query) {
            if grouped[provider.id] == nil {
                grouped[provider.id] = store.models.filter { $0.providerID == provider.id }
            }
        }

        return grouped.compactMap { providerID, items in
            let provider = providerByID[providerID]
                ?? ProviderInfo(id: providerID, name: providerID)
            if !query.isEmpty,
               !items.contains(where: { model in
                   model.name.localizedCaseInsensitiveContains(query)
                       || model.id.localizedCaseInsensitiveContains(query)
                       || model.providerID.localizedCaseInsensitiveContains(query)
               }),
               !provider.name.localizedCaseInsensitiveContains(query),
               !provider.id.localizedCaseInsensitiveContains(query) {
                return nil
            }
            let sorted = items.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return ProviderGroup(provider: provider, models: sorted)
        }
        .sorted { $0.provider.name.localizedCaseInsensitiveCompare($1.provider.name) == .orderedAscending }
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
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
                } else if groups.isEmpty {
                    emptyState
                } else {
                    ForEach(groups) { group in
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
            .task {
                if store.models.isEmpty {
                    await store.refreshAll()
                }
            }
            .toolbar {
                if showsCloseButton {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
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
        Menu {
            Button { showAddProvider = true } label: {
                Label("Провайдер из каталога", systemImage: "list.bullet")
            }
            Button { showCustomProvider = true } label: {
                Label("Custom key", systemImage: "key.horizontal")
            }
        } label: {
            Image(systemName: "plus.circle")
        }
        .accessibilityLabel("Добавить провайдера")
    }

    private func providerHeader(_ group: ProviderGroup) -> some View {
        let enabledCount = group.models.filter { store.isModelEnabled($0) }.count
        let enabled = store.isProviderEnabled(group.provider.id)
        let count = "\(enabledCount) / \(group.models.count)"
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
        Menu {
            Button {
                editingBusy = true
                providerError = nil
                Task {
                    defer { editingBusy = false }
                    do {
                        if let custom = try await store.customProviderInput(group.provider.id) {
                            editingProvider = custom
                            showProviderEditor = true
                        } else { apiProvider = group.provider }
                    } catch {
                        providerError = L10n.text("Не удалось загрузить настройки провайдера.")
                    }
                }
            } label: {
                Label("Редактировать провайдера", systemImage: "pencil")
            }
            Button { apiProvider = group.provider } label: {
                Label("API-ключи", systemImage: "key.horizontal")
            }
            Button(role: .destructive) { deleteProvider = group.provider } label: {
                Label("Удалить провайдера", systemImage: "trash")
            }
        } label: {
            ModelProviderMenuIcon()
        }
        .buttonStyle(.borderless)
        .disabled(editingBusy)
        .accessibilityLabel("Редактировать провайдера")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: store.models.isEmpty ? "cpu" : "line.3.horizontal.decrease.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            Text(LocalizedStringKey(store.models.isEmpty ? "Моделей пока нет" : "Ничего не найдено"))
                .font(.headline)

            Text(store.models.isEmpty
                 ? "Подключите провайдера по API-ключу, создайте custom key или добавьте провайдера на сервере OpenCode."
                 : "Попробуйте другое название модели или провайдера.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if store.models.isEmpty {
                Button("Добавить провайдера") {
                    showAddProvider = true
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .padding(.top, 4)

                Button("Custom key") {
                    showCustomProvider = true
                }
                .buttonStyle(.bordered)
                .padding(.top, 0)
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
    let refresh: @MainActor () async -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        List { content() }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .navigationTitle(Text("Модели"))
            .searchable(text: $search, prompt: "Поиск модели или провайдера")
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
