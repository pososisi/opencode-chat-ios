import SwiftUI

struct ModelsView: View {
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
        NavigationStack {
            List {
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
                        Section {
                            providerHeader(group)

                            ForEach(group.models, id: \.uniqueKey) { model in
                                ModelToggleRow(
                                    title: model.name,
                                    subtitle: model.name == model.id ? "" : model.id,
                                    isEnabled: store.isModelEnabled(model),
                                    isAvailable: store.isProviderEnabled(group.provider.id),
                                    onToggle: { store.setModelEnabled(model, enabled: !store.isModelEnabled(model)) }
                                )
                            }
                        } footer: {
                            if !store.isProviderEnabled(group.provider.id) {
                                Text("Провайдер выключен — его модели скрыты в выборе модели в чате.")
                            }
                        }.listRowBackground(AppTheme.cardBackground)
                    }

                    Section {
                        Text("Отмеченные модели доступны в меню чата. Скрытые здесь можно включить обратно.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }.listRowBackground(AppTheme.cardBackground)
                }
            }
            .settingsSurface()
            .navigationTitle(Text("Модели"))
            .searchable(text: $search, prompt: "Поиск модели или провайдера")
            .refreshable {
                await store.refreshAll()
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
            .confirmationDialog("Удалить провайдера?", isPresented: Binding(
                get: { deleteProvider != nil }, set: { if !$0 { deleteProvider = nil } }
            ), titleVisibility: .visible, presenting: deleteProvider) { provider in
                Button("Удалить", role: .destructive) {
                    deleteProvider = nil
                    editingBusy = true
                    Task {
                        let success = await store.removeProvider(provider)
                        if !success { providerError = store.errorMessage; store.clearError() }
                        editingBusy = false
                    }
                }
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
    let title: String
    let subtitle: String
    let active: Bool
    let onActivation: (() -> Void)?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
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
    var body: some View {
        Image(systemName: "ellipsis.circle")
            .font(.title3)
            .foregroundStyle(AppTheme.accent)
            .frame(minWidth: 28, minHeight: 44)
    }
}

struct ModelVisibilityMark: View {
    let active: Bool

    var body: some View {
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
