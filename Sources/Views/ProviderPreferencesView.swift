import SwiftUI

struct ProviderPreferencesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var expandedProviders: Set<String> = []

    private var sortedProviders: [ProviderInfo] {
        store.providers.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        List {
            if sortedProviders.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Провайдеры не загружены")
                            .font(.subheadline.weight(.medium))
                        Text("Проверьте соединение с OpenCode и обновите список.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                ForEach(sortedProviders) { provider in
                    providerSection(provider)
                }
            }

            Section {
                Text("Отключённые провайдеры и агенты остаются в этом списке серыми, но исчезают из выбора модели в чате. Настройки хранятся на устройстве.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Провайдеры и агенты")
        .refreshable {
            await store.refreshAll()
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
    }

    @ViewBuilder
    private func providerSection(_ provider: ProviderInfo) -> some View {
        let enabled = store.isProviderEnabled(provider.id)
        let providerModels = store.models
            .filter { $0.providerID == provider.id }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        Section {
            Toggle(isOn: providerBinding(provider)) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill((enabled ? AppTheme.accent : Color.secondary).opacity(0.12))
                        Image(systemName: "server.rack")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(enabled ? AppTheme.accent : Color.secondary)
                    }
                    .frame(width: 32, height: 32)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name)
                            .font(.body.weight(.medium))
                        Text(enabled ? "Показывается в чате" : "Скрыт в чате")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(enabled ? 1 : 0.5)
            }
            .tint(AppTheme.accent)

            NavigationLink {
                ProviderAPIsView(provider: provider)
                    .environmentObject(store)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(enabled ? AppTheme.accent : Color.secondary)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill((enabled ? AppTheme.accent : Color.secondary).opacity(0.1))
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.activeAPILabel(for: provider) ?? "API не выбран")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text("Выбрать API · \(store.apiProfiles(for: provider).count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let timeout = store.timeout(for: provider) {
                        APITimeoutBadge(until: timeout, compact: true)
                    }
                }
                .opacity(enabled ? 1 : 0.48)
            }

            if providerModels.isEmpty {
                Text("У провайдера нет доступных моделей.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                DisclosureGroup(
                    isExpanded: expandedBinding(provider.id)
                ) {
                    ForEach(providerModels) { model in
                        Toggle(isOn: modelBinding(model)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.name)
                                    .font(.subheadline)
                                Text(model.modelID)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .tint(AppTheme.accent)
                        .opacity(store.isModelEnabled(model) ? 1 : 0.45)
                    }
                } label: {
                    HStack {
                        Text("Агенты и модели")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(providerModels.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .opacity(enabled ? 1 : 0.5)
                }
            }
        } header: {
            HStack {
                Text(provider.name)
                if !enabled {
                    Text("скрыт")
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func providerBinding(_ provider: ProviderInfo) -> Binding<Bool> {
        Binding(
            get: { store.isProviderEnabled(provider.id) },
            set: { store.setProviderEnabled(provider.id, enabled: $0) }
        )
    }

    private func modelBinding(_ model: ModelInfo) -> Binding<Bool> {
        Binding(
            get: { store.isModelEnabled(model) },
            set: { store.setModelEnabled(model, enabled: $0) }
        )
    }

    private func expandedBinding(_ providerID: String) -> Binding<Bool> {
        Binding(
            get: { expandedProviders.contains(providerID) },
            set: { expanded in
                if expanded {
                    expandedProviders.insert(providerID)
                } else {
                    expandedProviders.remove(providerID)
                }
            }
        )
    }
}
