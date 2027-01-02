import SwiftUI
import UIKit

func codexReasoningTitle(_ value: String) -> String {
    switch value.lowercased() {
    case "none": return L10n.text("Без рассуждения")
    case "minimal": return L10n.text("Минимальный")
    case "low": return L10n.text("Лёгкий")
    case "medium": return L10n.text("Средний")
    case "high": return L10n.text("Сложный")
    case "xhigh": return L10n.text("Очень сложный")
    case "max", "ultra": return ReasoningDepth.title(value)
    case "pro": return L10n.text("Профессиональный")
    default: return value
    }
}

struct CodexModelsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var api: CodexGateway
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""
    @State private var name = ""
    @State private var model = ""
    @State private var baseURL = ""
    @State private var key = ""
    @State private var edit = false
    @State private var claudeKeySheet = false
    @State private var showOAuthProvider = false
    @State private var oauthPresentationScope = ""
    @State private var pendingOAuthAccount = false
    private var oauthScope: String {
        guard let profile = EngineRegistry.shared.activeProfile, !profile.kind.usesOpenCode,
              profile.storageScope == api.profileScope, !api.nativeAuthScope.isEmpty else { return "" }
        return profile.id.uuidString + "|" + api.nativeAuthScope
    }
    @State private var confirmDelete = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var originalURL: String?
    @State private var keyOnly = false
    @State private var editingID: String?
    @State private var deletingID: String?
    @State private var hermesAPIMode = "chat_completions"
    @State private var hermesError: String?
    @State private var ensembleStates: [String: String] = [:]
    @State private var ensembleLoadedScope = ""
    @State private var ensembleStatusLoading = false
    @State private var ensembleStatusFailed = false
    @State private var ensembleStatusRequest = 0
    @State private var ensembleMemberConnection: EnsembleMemberConnectionTarget?
    @State private var ensembleConnectionScope = ""
    private enum EnsembleRoleTab: String { case main, reviewer }
    @State private var ensembleRoleTab: EnsembleRoleTab = .main
    @State private var ensembleMainSearch = ""
    @State private var ensembleReviewerSearch = ""
    private struct EnsembleModelEntry: Equatable, Identifiable {
        let id: String
        let title: String
        let providerID: String
        let providerTitle: String
        let providerEditable: Bool
    }
    @State private var ensembleRoleModels: [EnsembleModelEntry] = []
    @State private var ensembleRoleCache: [String: [EnsembleModelEntry]] = [:]
    @State private var ensembleRoleCatalogScope = ""
    @State private var ensembleRoleCatalogLoad = UUID()
    @State private var ensembleRoleCatalogAvailable = false
    @State private var ensembleRoleCatalogLoading = false
    @State private var ensembleRoleCatalogError = false

    private struct ProviderCard: Identifiable {
        let id: String
        let name: String
        let active: Bool
        let info: CodexJSON?
    }

    private var providerCards: [ProviderCard] {
        guard api.engineID == "codex" else {
            return [ProviderCard(id: api.engineID, name: api.engineName, active: true, info: nil)]
        }
        var cards = [
            ProviderCard(id: "chatgpt", name: "ChatGPT", active: api.multiProviderSupported ? !api.IDs(for: "chatgpt", visibleOnly: true).isEmpty : api.providerID == "chatgpt", info: nil)
        ]
        if api.providersSupported {
            for provider in api.customProviders {
                guard let id = provider["id"] as? String else { continue }
                cards.append(ProviderCard(
                    id: id,
                    name: provider["name"] as? String ?? "API",
                    active: api.multiProviderSupported ? !api.IDs(for: id, visibleOnly: true).isEmpty : api.providerID == id,
                    info: provider
                ))
            }
        }
        return cards
    }

    private var modelIDs: [String] {
        api.providerIDs.flatMap { api.IDs(for: $0) }
    }

    private struct ModelEntry: Identifiable {
        let id: String
        let title: String
    }

    private struct ProviderGroup: Identifiable {
        let card: ProviderCard
        let models: [ModelEntry]
        var groupID: String? = nil
        var allIDs: [String]? = nil
        var id: String { groupID ?? card.id }
    }

    private var filteredGroups: [ProviderGroup] {
        let query = CatalogQuery(search)
        if api.engineID == "hermes" {
            let modelsByProvider = Dictionary(grouping: api.hermesCatalogModels, by: \.providerID)
            return api.hermesCatalogProviders.sorted {
                menuNameOrder($0.name, $0.id, $1.name, $1.id)
            }.compactMap { provider in
                let all = modelsByProvider[provider.id] ?? []
                let matchesProvider = query.matches([provider.name, provider.id])
                let matching = matchesProvider ? all : all.filter { query.matches([provider.name, $0.name, $0.modelID]) }
                guard matchesProvider || !matching.isEmpty else { return nil }
                let native = api.hermesProviders.first { ($0["id"] as? String) == provider.id }
                let card = ProviderCard(id: api.engineID, name: provider.name,
                                        active: all.isEmpty ? native?["hasKey"] as? Bool == true : all.contains { $0.enabled == true },
                                        info: native)
                let entries = matching.sorted {
                    menuNameOrder($0.name, $0.uniqueKey, $1.name, $1.uniqueKey)
                }.map { ModelEntry(id: $0.id, title: $0.name) }
                return ProviderGroup(card: card, models: entries, groupID: provider.id, allIDs: all.map(\.id))
            }
        }
        return providerCards.compactMap { card -> ProviderGroup? in
            let providerFields = [card.name, card.id]
            let matchesProvider = query.matches(providerFields)
            let catalog = api.catalog(for: card.id)
            let titles = Dictionary(catalog.compactMap { item -> (String, String)? in
                guard let id = item["model"] as? String else { return nil }
                return (id, item["displayName"] as? String ?? item["name"] as? String ?? id)
            }, uniquingKeysWith: { first, _ in first })
            let models = api.IDs(for: card.id).compactMap { id -> ModelEntry? in
                let title = api.engineID == "hermes" ? api.modelTitle(id) : (titles[id] ?? id)
                guard matchesProvider || query.matches(providerFields + [id, title]) else { return nil }
                return ModelEntry(id: id, title: title)
            }
            guard matchesProvider || !models.isEmpty else { return nil }
            return ProviderGroup(card: card, models: models.sorted { menuNameOrder($0.title, $0.id, $1.title, $1.id) })
        }.sorted { menuNameOrder($0.card.name, $0.id, $1.card.name, $1.id) }
    }

    private struct EnsembleTeam: Identifiable {
        let id: String
        let title: String
        let members: [String]
    }

    private var ensembleScope: String { api.profileScope + "|" + api.menuReceiptScope }
    private var ensembleStatesCurrent: Bool {
        api.engineID == "ensemble" && api.isNetworkActive && scenePhase == .active && ensembleLoadedScope == ensembleScope
    }
    private var scopedEnsembleStates: [String: String] {
        ensembleStatesCurrent ? ensembleStates : [:]
    }

    private var ensembleTeams: [EnsembleTeam] {
        var seen = Set<String>()
        return api.catalog(for: api.engineID).compactMap { item -> EnsembleTeam? in
            guard let id = item["model"] as? String, !id.isEmpty,
                  let members = item["openedEnsembleMembers"] as? [String], members.count == 2,
                  members.allSatisfy({ !$0.isEmpty }), members[0] != members[1],
                  seen.insert(id).inserted else { return nil }
            return EnsembleTeam(id: id, title: item["displayName"] as? String ?? id, members: members)
        }.sorted { menuNameOrder($0.title, $0.id, $1.title, $1.id) }
    }

    private func ensembleMemberKind(_ program: String) -> EngineKind? {
        switch program {
        case "opencode": return .openCode
        case "claude": return .claude
        case "codex": return .codex
        case "hermes": return .hermes
        default: return nil
        }
    }

    private func ensembleMemberTitle(_ program: String) -> String {
        ensembleMemberKind(program)?.title ?? program
    }

    private var ensembleConfiguredMembers: [String] {
        let catalogMembers = Set(ensembleTeams.flatMap(\.members))
        let reported = ensembleStatesCurrent && !ensembleStatusFailed ? ensembleStates.filter { $0.value != "notConfigured" }.map(\.key) : []
        return Array(catalogMembers.union(reported)).sorted {
            menuNameOrder(ensembleMemberTitle($0), $0, ensembleMemberTitle($1), $1)
        }
    }

    private var selectedEnsembleTeam: EnsembleTeam? {
        ensembleTeams.first { $0.id == api.model }
    }
    private var ensembleRoleIndex: Int { ensembleRoleTab == .main ? 0 : 1 }
    private var ensembleSelectedMember: String? { selectedEnsembleTeam?.members[ensembleRoleIndex] }
    private var ensembleRoleScope: String {
        ensembleScope + "|" + api.model + "|" + ensembleRoleTab.rawValue
    }
    private var ensembleRoleModelsCurrent: Bool {
        ensembleRoleCatalogScope == ensembleRoleScope && ensembleRoleCatalogAvailable
    }
    private var ensembleSearchBinding: Binding<String> {
        ensembleRoleTab == .main ? $ensembleMainSearch : $ensembleReviewerSearch
    }
    private var ensembleRoleCandidates: [EnsembleTeam] {
        let opposite = selectedEnsembleTeam?.members[1 - ensembleRoleIndex]
        return ensembleTeams.filter { opposite == nil || $0.members[1 - ensembleRoleIndex] == opposite }
    }
    private func selectEnsembleRole(_ team: EnsembleTeam) {
        guard !api.busy, ensembleRoleCandidates.contains(where: { $0.id == team.id }) else { return }
        // Older versions could hide an entire team. The new tabs select an
        // actual pair; explicitly make only that selected pair visible.
        if !api.visibleIDs.contains(team.id) { api.setModelVisible(team.id, true) }
        api.select(team.id)
    }
    private var ensembleScopedModels: [EnsembleModelEntry] {
        ensembleRoleModelsCurrent ? ensembleRoleModels : []
    }
    private var reverseEnsembleTeam: EnsembleTeam? {
        guard let current = selectedEnsembleTeam else { return nil }
        return ensembleTeams.first { $0.members == Array(current.members.reversed()) }
    }
    private func swapEnsembleRoles(_ team: EnsembleTeam) {
        guard !api.busy, reverseEnsembleTeam?.id == team.id else { return }
        // A swap is a separate explicit action, never an implicit change to
        // the other role when selecting only the current role's engine.
        if !api.visibleIDs.contains(team.id) { api.setModelVisible(team.id, true) }
        api.select(team.id)
    }
    private func ensembleEngineMenuTree(_ candidates: [EnsembleTeam], scope: String) -> NativeMenuTree {
        var tree = NativeMenuTree()
        for pair in candidates {
            let program = pair.members[ensembleRoleIndex]
            let title = ensembleMemberTitle(program) + (selectedEnsembleTeam == nil
                ? " · " + ensembleMemberTitle(pair.members[1 - ensembleRoleIndex]) : "")
            tree.item("team." + pair.id, title, checked: selectedEnsembleTeam?.id == pair.id, enabled: !api.busy) {
                guard ensembleRoleScope == scope else { return }
                selectEnsembleRole(pair)
            }
        }
        if let reversed = reverseEnsembleTeam {
            tree.section {
                $0.item("swap." + reversed.id, CatalogLanguage.text("Поменять роли", "Swap roles", "Поміняти ролі") + " · "
                    + ensembleMemberTitle(reversed.members[0]) + " → " + ensembleMemberTitle(reversed.members[1]),
                    symbol: "arrow.left.arrow.right", enabled: !api.busy) {
                    guard ensembleRoleScope == scope else { return }
                    swapEnsembleRoles(reversed)
                }
            }
        }
        return tree
    }

    @ViewBuilder private func ensembleEngineCard(_ candidates: [EnsembleTeam]) -> some View {
        if !candidates.isEmpty {
            let scope = ensembleRoleScope
            let status = ensembleSelectedMember.map(ensembleMemberStatus) ?? ""
            let title = ensembleSelectedMember.map(ensembleMemberTitle)
                ?? CatalogLanguage.text("Движок не выбран", "No engine selected", "Рушій не вибрано")
            PersistentNativeMenu(scope: scope, tree: ensembleEngineMenuTree(candidates, scope: scope),
                                 accessibilityTitle: [title, status].filter { !$0.isEmpty }.joined(separator: ", "), enabled: !api.busy) {
                HStack(spacing: 12) {
                    Image(systemName: ensembleSelectedMember.flatMap(ensembleMemberKind)?.symbol ?? "cpu")
                        .font(.system(size: 19, weight: .semibold)).foregroundStyle(AppTheme.accent)
                        .frame(width: 42, height: 42)
                        .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: title).font(.headline).foregroundStyle(AppTheme.primaryInk)
                        if ensembleSelectedMember != nil {
                            Text(verbatim: status).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }
        } else {
            Text(verbatim: CatalogLanguage.text("Нет доступной пары движков", "No available engine pair", "Немає доступної пари рушіїв")).font(.footnote).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var ensembleCatalogContent: some View {
        let query = CatalogQuery(ensembleSearchBinding.wrappedValue)
        let candidates = ensembleRoleCandidates
        Section {
            ensembleEngineCard(candidates)
        }.listRowBackground(AppTheme.cardBackground)

        if let program = ensembleSelectedMember {
            let models = ensembleScopedModels.filter { model in
                query.matches([model.id, model.title, model.providerID, model.providerTitle])
            }
            if ensembleRoleCatalogLoading && !ensembleRoleModelsCurrent && ensembleRoleCatalogScope == ensembleRoleScope {
                ProgressView(CatalogLanguage.text("Загружаем модели…", "Loading models…", "Завантажуємо моделі…"))
                    .listRowBackground(AppTheme.cardBackground)
            } else if models.isEmpty {
                Text(verbatim: !ensembleRoleModelsCurrent
                     ? CatalogLanguage.text("Настройте подключение участника или обновите сервер.", "Configure this member or update the server.", "Налаштуйте підключення учасника або оновіть сервер.")
                     : query.isEmpty
                        ? CatalogLanguage.text("Нет доступных моделей", "No available models", "Немає доступних моделей")
                        : CatalogLanguage.text("Ничего не найдено", "No results", "Нічого не знайдено"))
                    .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
            } else {
                ensembleProviderGroups(models, program: program)
            }
        }
        if ensembleStatesCurrent && ensembleStatusFailed || ensembleRoleCatalogScope == ensembleRoleScope && ensembleRoleCatalogError {
            Text(verbatim: CatalogLanguage.text("Не удалось обновить данные. Потяните вниз для обновления.", "Could not refresh data. Pull down to refresh.", "Не вдалося оновити дані. Потягніть униз для оновлення."))
                .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
        }
    }

    private struct EnsembleProviderGroup: Identifiable {
        let id: String
        let title: String
        let entries: [EnsembleModelEntry]
        let allIDs: [String]
    }

    private func ensembleGroups(_ models: [EnsembleModelEntry]) -> [EnsembleProviderGroup] {
        let groups = Dictionary(grouping: models, by: \.providerID)
        let allGroups = Dictionary(grouping: ensembleScopedModels, by: \.providerID)
        return groups.map { id, entries in
            EnsembleProviderGroup(id: id, title: entries.first?.providerTitle ?? id,
                                  entries: entries, allIDs: (allGroups[id] ?? []).map(\.id))
        }.sorted { menuNameOrder($0.title, $0.id, $1.title, $1.id) }
    }

    @ViewBuilder private func ensembleProviderGroups(_ models: [EnsembleModelEntry], program: String) -> some View {
        let role = ensembleRoleTab.rawValue
        let actionScope = ensembleRoleScope
        ForEach(ensembleGroups(models)) { group in
            ensembleProviderSection(group, program: program, role: role, actionScope: actionScope)
        }
    }

    private func ensembleProviderSection(_ group: EnsembleProviderGroup, program: String, role: String, actionScope: String) -> some View {
        let allEntries = group.allIDs
        let enabled = allEntries.filter { api.ensembleRoleModelVisible($0, role: role, program: program) }.count
        return ModelProviderSection {
            ModelProviderHeader(title: group.title, subtitle: "\(enabled) / \(allEntries.count)", active: enabled > 0,
                onActivation: {
                    guard !api.busy, ensembleRoleScope == actionScope else { return }
                    api.setEnsembleRoleModelsVisible(allEntries, role: role, program: program, visible: enabled != allEntries.count)
                }) {
                if program != "opencode" || group.entries.first?.providerEditable == true {
                    ensembleProviderActions(program: program, scope: actionScope, group: group.id)
                }
            }
        } rows: {
            ForEach(group.entries) { model in
                let enabled = api.ensembleRoleModelVisible(model.id, role: role, program: program)
                ModelToggleRow(title: model.title, subtitle: model.title == model.id ? "" : model.id,
                    isEnabled: enabled, isAvailable: !api.busy, onToggle: {
                        guard ensembleRoleScope == actionScope else { return }
                        api.setEnsembleRoleModelVisible(model.id, role: role, program: program, visible: !enabled)
                    })
            }
        }
    }

    private func ensembleProviderActions(program: String, scope: String, group: String) -> some View {
        let title = program == "opencode"
            ? CatalogLanguage.text("Редактировать провайдера", "Edit provider", "Редагувати провайдера")
            : CatalogLanguage.text("Провайдеры и API-ключи", "Providers and API keys", "Провайдери та API-ключі")
        let enabled = !api.busy && api.isNetworkActive
        var tree = NativeMenuTree()
        tree.item("manage." + group, title, symbol: "key.horizontal", enabled: enabled) {
            openEnsembleMemberConnection(program, expectedScope: scope, providerID: program == "opencode" ? group : nil)
        }
        return PersistentNativeMenu(scope: scope + "|" + group, tree: tree, accessibilityTitle: title, enabled: enabled) {
            ModelProviderMenuIcon()
        }
    }

    private func openEnsembleMemberConnection(_ program: String, expectedScope: String? = nil, mode: EnsembleMemberConnectionMode = .manage, providerID: String? = nil) {
        guard api.engineID == "ensemble", !api.busy, api.isNetworkActive,
              ensembleSelectedMember == program,
              expectedScope == nil || expectedScope == ensembleRoleScope else { return }
        ensembleConnectionScope = ensembleRoleScope
        ensembleMemberConnection = EnsembleMemberConnectionTarget(program: program, scope: ensembleScope,
                                                                     team: api.model, role: ensembleRoleTab.rawValue, mode: mode, providerID: providerID)
    }

    private func providerSnapshot(_ card: ProviderCard) -> [AnyHashable] {
        let info = card.info
        return MenuContentSnapshot(card.id, card.name, card.active,
                                   info?["id"] as? String, info?["name"] as? String,
                                   info?["model"] as? String, info?["models"] as? [String],
                                   info?["baseURL"] as? String, info?["apiMode"] as? String,
                                   info?["editable"] as? Bool, info?["active"] as? Bool,
                                   info?["hasKey"] as? Bool).values
    }

    private func catalogSnapshot(_ groups: [ProviderGroup]) -> MenuContentSnapshot {
        if api.engineID == "ensemble" {
            let teams = ensembleTeams.map { MenuContentSnapshot($0.id, $0.title, $0.members).values }
            let models = ensembleScopedModels.map { MenuContentSnapshot($0.id, $0.title, $0.providerID, $0.providerTitle, $0.providerEditable).values }
            let states = scopedEnsembleStates.sorted { $0.key < $1.key }.map { [$0.key, $0.value] }
            return MenuContentSnapshot(api.menuReceiptScope, api.profileScope, api.engineID, ensembleSearchBinding.wrappedValue, api.isNetworkActive, ensembleRoleTab.rawValue, ensembleRoleCatalogScope, ensembleRoleCatalogAvailable, ensembleRoleCatalogLoading, ensembleRoleCatalogError, models, api.ensembleRoleVisibilityRevision,
                teams, ensembleConfiguredMembers, states,
                ensembleStatesCurrent && ensembleStatusLoading, ensembleStatesCurrent && ensembleStatusFailed,
                api.busy, api.visibleIDs.sorted(), api.model, AppLanguage.current.code, paletteRevision)
        }
        let rows = groups.map { group in
            let ids = group.allIDs ?? api.IDs(for: group.card.id)
            return MenuContentSnapshot(group.id, providerSnapshot(group.card),
                ids.sorted(), api.hiddenIDs(for: group.card.id),
                group.models.map { [$0.id, $0.title] }).values
        }
        let visibility = api.providerIDs.sorted().map { [$0] + api.IDs(for: $0, visibleOnly: true) }
        return MenuContentSnapshot(api.menuReceiptScope, api.engineID, search, rows,
            api.busy, modelIDs.isEmpty, api.hermesProvidersSupported, hermesError,
            api.multiProviderSupported, api.providersSupported, visibility,
            AppLanguage.current.code, paletteRevision)
    }

    @ViewBuilder
    private func regularCatalogContent(_ groups: [ProviderGroup]) -> some View {
        if api.engineID == "hermes" {
            if let hermesError { Text(verbatim: hermesError).font(.footnote).foregroundStyle(AppTheme.danger) }
            if !api.hermesProvidersSupported {
                Text(verbatim: CatalogLanguage.text("Для управления провайдерами обновите сервер Hermes.", "Update the Hermes server to manage providers.", "Для керування провайдерами оновіть сервер Hermes."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }

        if api.busy && modelIDs.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text("Загружаем модели…").foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
        }
        if groups.isEmpty && api.engineID == "hermes" && modelIDs.isEmpty {
            if api.hermesProvidersSupported {
                Button { openEditor(nil) } label: {
                    Label("Добавить провайдера", systemImage: "plus.circle")
                }.disabled(api.busy).listRowBackground(AppTheme.cardBackground)
            }
            Text(verbatim: CatalogLanguage.text("Подключите провайдера для выбора модели.", "Connect a provider to choose a model.", "Підключіть провайдера для вибору моделі."))
                .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
        } else if groups.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.largeTitle).foregroundStyle(.secondary)
                Text("Ничего не найдено").font(.headline)
                Text("Попробуйте другое название модели или провайдера.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 40)
            .listRowBackground(Color.clear)
        } else {
            ForEach(groups) { group in
                providerSection(group)
            }
            Section {
                Text("Отмеченные модели доступны в меню чата. Скрытые здесь можно включить обратно.")
                    .font(.footnote).foregroundStyle(.secondary)
                if api.providerIDs.allSatisfy({ api.IDs(for: $0, visibleOnly: true).isEmpty }) {
                    Text("Включите модель для отправки запросов.").foregroundStyle(.secondary)
                }
                if api.engineID == "codex" && api.providersSupported {
                    Text("Для собственного API нужна поддержка Responses API. Оплата происходит отдельно от подписки ChatGPT. Истории провайдеров разделены.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.listRowBackground(AppTheme.cardBackground)
        }
    }

    private var catalogSurface: some View {
        let groups: [ProviderGroup] = filteredGroups
        let searchBinding: Binding<String> = api.engineID == "ensemble" ? ensembleSearchBinding : $search
        return StableMenuContent(snapshot: catalogSnapshot(groups)) {
            ModelCatalogSurface(search: searchBinding, refresh: refreshModels) {
                if api.engineID == "ensemble" {
                    ensembleCatalogContent
                } else {
                    regularCatalogContent(groups)
                }
            }
        }.equatable()
    }

    private var ensembleAddMenu: some View {
        let program = ensembleSelectedMember ?? ""
        let scope = ensembleRoleScope
        let profile = EngineRegistry.shared.activeProfile?.id
        let enabled = !api.busy && api.isNetworkActive && !program.isEmpty
        var tree = NativeMenuTree()
        if program == "opencode" {
            tree.item("ensemble.catalog", CatalogLanguage.text("Провайдер из каталога", "Provider from catalog", "Провайдер із каталогу"), symbol: "list.bullet") {
                openEnsembleMemberConnection(program, expectedScope: scope, mode: .providers)
            }
        } else if program == "codex" || program == "claude" {
            tree.item("ensemble.account", program == "codex"
                      ? CatalogLanguage.text("Войти через ChatGPT", "Sign in with ChatGPT", "Увійти через ChatGPT")
                      : CatalogLanguage.text("Войти в аккаунт", "Sign in to account", "Увійти в акаунт"), symbol: "person.crop.circle") {
                openEnsembleMemberConnection(program, expectedScope: scope, mode: .account)
            }
        }
        tree.item("ensemble.custom", "Custom Key", symbol: "key.horizontal") {
            openEnsembleMemberConnection(program, expectedScope: scope, mode: .customAPI)
        }
        tree.item("ensemble.oauth", "OAuth", symbol: "person.crop.circle.badge.checkmark") {
            openEnsembleMemberConnection(program, expectedScope: scope, mode: .oauth)
        }
        return PersistentNativeMenu(scope: scope + "|add|" + program, tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && ensembleRoleScope == scope && ensembleSelectedMember == program && !api.busy && api.isNetworkActive
        }, accessibilityTitle: CatalogLanguage.text("Добавить провайдера или подключение", "Add provider or connection", "Додати провайдера або підключення"), enabled: enabled) {
            Image(systemName: "plus.circle").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    @ToolbarContentBuilder
    private var catalogToolbar: some ToolbarContent {
        if api.engineID == "ensemble" {
            ensembleCatalogToolbar
        } else {
            regularCatalogToolbar
        }
    }

    @ToolbarContentBuilder
    private var ensembleCatalogToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ensembleRolePicker
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            ensembleAddMenu
        }
    }

    private var ensembleRolePicker: some View {
        let title = CatalogLanguage.text("Роль", "Role", "Роль")
        let mainLabel = Text(verbatim: CatalogLanguage.text("Основной", "Main", "Основний"))
            .accessibilityLabel(Text(verbatim: CatalogLanguage.text("Основной агент", "Main agent", "Основний агент")))
            .tag(EnsembleRoleTab.main)
        let reviewerLabel = Text(verbatim: CatalogLanguage.text("Ревьюер", "Reviewer", "Рев’юер"))
            .tag(EnsembleRoleTab.reviewer)
        return Picker(title, selection: $ensembleRoleTab) {
            mainLabel
            reviewerLabel
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 270)
    }

    private var canAddRegularCatalogProvider: Bool {
        switch api.engineID {
        case "codex": return api.providersSupported && (api.multiProviderSupported || api.customProviders.isEmpty)
        case "hermes": return api.hermesProvidersSupported
        default: return false
        }
    }

    @ToolbarContentBuilder
    private var regularCatalogToolbar: some ToolbarContent {
        if ["codex", "claude", "hermes"].contains(api.engineID) {
            ToolbarItem(placement: .navigationBarTrailing) { regularProviderAddMenu }
        }
    }

    private var regularProviderAddMenu: some View {
        let scope = oauthScope
        let keyAvailable = api.engineID == "claude" ? api.claudeAPIKeySupported : canAddRegularCatalogProvider
        var tree = NativeMenuTree()
        if keyAvailable {
            tree.item("provider.custom", "Custom Key", symbol: "key.horizontal") {
                if api.engineID == "claude" { claudeKeySheet = true }
                else { openEditor(nil) }
            }
        }
        tree.item("provider.oauth", "OAuth", symbol: "person.crop.circle.badge.checkmark") {
            oauthPresentationScope = scope
            pendingOAuthAccount = false
            showOAuthProvider = true
        }
        return PersistentNativeMenu(scope: scope + "|provider-add", tree: tree.guarding {
            !scope.isEmpty && oauthScope == scope && !api.busy && api.isNetworkActive
        }, accessibilityTitle: CatalogLanguage.text("Добавить провайдера", "Add provider", "Додати провайдера"), enabled: !api.busy && api.isNetworkActive && !scope.isEmpty) {
            Image(systemName: "plus.circle").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    private var catalogLifecycle: some View {
        catalogSurface
        .toolbar { catalogToolbar }
        .task(id: api.engineID == "ensemble" ? ensembleScope + "|" + String(scenePhase == .active) + "|" + String(api.isNetworkActive) : "") {
            if api.engineID == "ensemble", scenePhase == .active {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                await refreshEnsembleStatus()
            }
        }
        .task(id: api.engineID == "ensemble" ? ensembleRoleScope + "|" + String(scenePhase == .active) + "|" + String(api.isNetworkActive) : "") {
            if api.engineID == "ensemble", scenePhase == .active { await refreshEnsembleRoleModels() }
        }
        .task {
            if api.hermesProvidersSupported {
                do { try await api.loadHermesProviders() }
                catch { hermesError = L10n.error(error) }
            }
        }
    }

    private var catalogSheets: some View {
        catalogLifecycle
        .sheet(item: $ensembleMemberConnection, onDismiss: {
            let scope = ensembleConnectionScope
            ensembleConnectionScope = ""
            if api.engineID == "ensemble", api.isNetworkActive, ensembleRoleScope == scope {
                Task {
                    guard ensembleRoleScope == scope else { return }
                    await refreshEnsembleRoleModels()
                    await refreshEnsembleStatus()
                }
            }
        }) { target in
            EnsembleMemberConnectionView(api: api, target: target, title: ensembleMemberTitle(target.program))
        }
        .sheet(isPresented: $edit, onDismiss: { key = ""; saveError = nil }) {
            editorSheet
        }
        .sheet(isPresented: $showOAuthProvider, onDismiss: {
            let login = pendingOAuthAccount
            pendingOAuthAccount = false
            if login, oauthScope == oauthPresentationScope, api.engineID == "claude", api.claudeAccountLoginSupported { api.presentClaudeAccountLogin() }
        }) {
            ProviderOAuthCatalogView(api: api, scope: oauthPresentationScope, currentScope: { oauthScope }, onAccount: {
                guard oauthScope == oauthPresentationScope, api.engineID == "claude", api.claudeAccountLoginSupported else { return }
                pendingOAuthAccount = true; showOAuthProvider = false
            }, onConnected: { if oauthScope == oauthPresentationScope { await refreshModels() } })
        }
        .sheet(isPresented: $claudeKeySheet) { ClaudeCustomKeyView(api: api) }
    }

    var body: some View {
        catalogSheets
        .alert("Удалить провайдера?", isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) {
                api.run {
                    if api.engineID == "hermes", let id = deletingID { try await api.deleteHermesProvider(id) }
                    else { try await api.deleteProvider(id: deletingID) }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
    }

    @MainActor
    private func refreshModels() async {
        guard !api.busy else { return }
        api.busy = true
        defer { api.busy = false }
        do { try await api.loadModels(); if api.hermesProvidersSupported { try await api.loadHermesProviders() } }
        catch { api.error = error.localizedDescription }
        if api.engineID == "ensemble" { await refreshEnsembleStatus(); await refreshEnsembleRoleModels() }
    }

    @MainActor
    private func refreshEnsembleRoleModels() async {
        let scope = ensembleRoleScope, operation = UUID()
        ensembleRoleCatalogLoad = operation
        if ensembleRoleCatalogScope != scope {
            ensembleRoleCatalogScope = scope
            ensembleRoleModels = ensembleRoleCache[scope] ?? []
            ensembleRoleCatalogAvailable = ensembleRoleCache[scope] != nil
            ensembleRoleCatalogError = false
            ensembleRoleCatalogLoading = false
        }
        guard api.engineID == "ensemble", api.isNetworkActive, scenePhase == .active,
              let program = ensembleSelectedMember else { return }
        let team = api.model, role = ensembleRoleTab.rawValue
        ensembleRoleCatalogLoading = !ensembleRoleModelsCurrent
        defer { if ensembleRoleCatalogLoad == operation, ensembleRoleScope == scope { ensembleRoleCatalogLoading = false } }
        do {
            let response = try await api.call("ensemble/roleModels", ["team": team, "role": role], allowWakeRetry: false)
            guard !Task.isCancelled, ensembleRoleScope == scope, ensembleRoleCatalogLoad == operation,
                  response["team"] as? String == team else { return }
            let available = response["available"] as? Bool == true
            if !available {
                ensembleRoleCache.removeValue(forKey: scope)
                if ensembleRoleCatalogAvailable { ensembleRoleCatalogAvailable = false }
                if !ensembleRoleModels.isEmpty { ensembleRoleModels = [] }
                if ensembleRoleCatalogError { ensembleRoleCatalogError = false }
                return
            }
            guard let row = (response["roles"] as? [CodexJSON])?.first(where: { ($0["role"] as? String) == role && ($0["program"] as? String) == program }) else {
                ensembleRoleCatalogError = true; return
            }
            var seen = Set<String>()
            let entries = (row["models"] as? [CodexJSON] ?? []).compactMap { model -> EnsembleModelEntry? in
                guard let id = model["id"] as? String, !id.isEmpty, seen.insert(id).inserted else { return nil }
                let fallbackProvider = program == "opencode" ? id.split(separator: "/", maxSplits: 1).first.map(String.init) ?? program : program
                let provider = model["providerID"] as? String ?? fallbackProvider
                let providerTitle = model["providerName"] as? String ?? (program == "opencode" ? provider : ensembleMemberTitle(program))
                return EnsembleModelEntry(id: id, title: model["name"] as? String ?? id, providerID: provider, providerTitle: providerTitle,
                                          providerEditable: model["providerEditable"] as? Bool == true)
            }.sorted { menuNameOrder($0.title, $0.id, $1.title, $1.id) }
            if ensembleRoleCache[scope] != entries { ensembleRoleCache[scope] = entries }
            if ensembleRoleModels != entries { ensembleRoleModels = entries }
            if !ensembleRoleCatalogAvailable { ensembleRoleCatalogAvailable = true }
            if ensembleRoleCatalogError { ensembleRoleCatalogError = false }
        } catch {
            if !Task.isCancelled, ensembleRoleScope == scope, ensembleRoleCatalogLoad == operation { ensembleRoleCatalogError = true }
        }
    }

    @MainActor
    private func refreshEnsembleStatus() async {
        guard api.engineID == "ensemble", api.isNetworkActive, !Task.isCancelled else { return }
        let scope = ensembleScope
        ensembleStatusRequest += 1
        let request = ensembleStatusRequest
        if ensembleLoadedScope != scope {
            ensembleStates = [:]; ensembleLoadedScope = scope; ensembleStatusFailed = false
        }
        ensembleStatusLoading = ensembleStates.isEmpty
        defer {
            if ensembleStatusRequest == request && ensembleLoadedScope == scope {
                if Task.isCancelled { ensembleStatusFailed = true }
                ensembleStatusLoading = false
            }
        }
        do {
            let result = try await api.call("ensemble/memberStatus")
            guard !Task.isCancelled, api.engineID == "ensemble", api.isNetworkActive,
                  ensembleScope == scope, ensembleStatusRequest == request else { return }
            guard let rows = result["members"] as? [CodexJSON] else {
                ensembleStatusFailed = true; return
            }
            let updatedStates = Dictionary(rows.compactMap { row -> (String, String)? in
                guard let program = row["program"] as? String, !program.isEmpty,
                      let state = row["state"] as? String else { return nil }
                return (program, state == "unverified" && row["apiConfigured"] as? Bool == true ? "apiConfigured" : state)
            }, uniquingKeysWith: { first, _ in first })
            if ensembleStates != updatedStates { ensembleStates = updatedStates }
            if ensembleStatusFailed { ensembleStatusFailed = false }
        } catch {
            guard !Task.isCancelled, api.engineID == "ensemble", api.isNetworkActive,
                  ensembleScope == scope, ensembleStatusRequest == request else { return }
            ensembleStatusFailed = true
        }
    }

    private func ensembleMemberStatus(_ program: String) -> String {
        if !api.isNetworkActive || scenePhase != .active {
            return CatalogLanguage.text("Вход не проверен", "Sign-in not verified", "Вхід не перевірено")
        }
        if !ensembleStatesCurrent || (ensembleStatusLoading && scopedEnsembleStates.isEmpty) {
            return CatalogLanguage.text("Проверяем вход…", "Checking sign-in…", "Перевіряємо вхід…")
        }
        if ensembleStatusFailed && scopedEnsembleStates[program] == nil {
            return CatalogLanguage.text("Вход не подтверждён", "Sign-in not verified", "Вхід не підтверджено")
        }
        switch scopedEnsembleStates[program] {
        case "authenticated": return CatalogLanguage.text("Вход подтверждён", "Signed in", "Вхід підтверджено")
        case "apiConfigured": return CatalogLanguage.text("API-ключ настроен", "API key configured", "API-ключ налаштовано")
        case "missingCLI": return CatalogLanguage.text("CLI не установлен", "CLI not installed", "CLI не встановлено")
        case "loginRequired": return CatalogLanguage.text("Требуется вход", "Sign-in required", "Потрібен вхід")
        case "notConfigured": return CatalogLanguage.text("Не настроен", "Not configured", "Не налаштовано")
        default: return CatalogLanguage.text("Вход не проверен", "Sign-in not verified", "Вхід не перевірено")
        }
    }

    private func providerSection(_ group: ProviderGroup) -> some View {
        let provider = group.card
        let ids = group.allIDs ?? api.IDs(for: provider.id)
        let enabledCount = ids.filter { !api.hiddenIDs(for: provider.id).contains($0) }.count
        return ModelProviderSection(footer: api.engineID == "hermes" && !provider.active && !ids.isEmpty
                                    ? L10n.text("Провайдер выключен — его модели скрыты в выборе модели в чате.") : nil) {
            ModelProviderHeader(
                title: provider.name,
                subtitle: api.engineID == "hermes" || api.multiProviderSupported || provider.active
                    ? "\(enabledCount) / \(ids.count)"
                    : L10n.text("Выберите провайдера, чтобы увидеть модели"),
                active: provider.active,
                onActivation: api.engineID == "hermes" && !ids.isEmpty ? {
                    if let groupID = group.groupID { api.setHermesProviderVisible(groupID, !provider.active) }
                } : (api.engineID == "codex" && api.providersSupported ? {
                    if api.multiProviderSupported { api.setProviderVisible(provider.id, !provider.active) }
                    else if !provider.active { api.run { try await api.chooseProvider(provider.id) } }
                } : nil)
            ) {
                if let info = provider.info, api.engineID != "hermes" || info["editable"] as? Bool == true {
                    managedProviderActions(group, info: info)
                }
            }
            .disabled(api.busy)
        } rows: {
            ForEach(group.models) { entry in
                let id = entry.id
                let enabled = !api.hiddenIDs(for: provider.id).contains(id)
                ModelToggleRow(
                    title: entry.title,
                    subtitle: id == entry.title || api.engineID == "hermes" ? "" : id,
                    isEnabled: enabled,
                    isAvailable: !api.busy && (api.engineID != "hermes" || provider.active),
                    onToggle: { api.setModelVisible(id, provider: provider.id, !enabled) }
                )
            }
        }
    }

    private var editorSheet: some View {
        NavigationStack {
            editorForm
                .navigationTitle(Text(verbatim: keyOnly ? L10n.text("API-ключи") : "Custom Key"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { edit = false } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }.disabled(saving) }

                }
                .interactiveDismissDisabled(saving)
        }
        .presentationDetents(keyOnly ? [.medium] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var configuredModels: [String] {
        ProviderModelDiscovery.ids(in: model)
    }

    private var modelSelectionLimit: Int {
        api.engineID == "hermes" && api.hermesMultipleModelsSupported ? 32 : 1
    }

    private var canSave: Bool {
        !saving
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !configuredModels.isEmpty && configuredModels.count <= modelSelectionLimit
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (api.engineID != "codex" || (ProviderModelDiscovery.isCodexAddress(baseURL) && configuredModels.allSatisfy(ProviderModelDiscovery.isCodexModel)))
            && (api.engineID != "hermes" || (configuredModels.count <= 32 && configuredModels.allSatisfy { $0.count <= 160 }))
            && (!key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!keyOnly && originalURL == baseURL))
    }

    private var editorForm: some View {
        List {
            CustomKeyFormSection {
                if keyOnly {
                    CustomKeyField(CatalogLanguage.text("HTTPS-адрес API", "HTTPS API address", "HTTPS-адреса API")) {
                        Text(verbatim: baseURL).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    CustomKeyField(CatalogLanguage.text("Название", "Name", "Назва")) {
                        TextField(CatalogLanguage.text("Мой сервер", "My server", "Мій сервер"), text: $name)
                            .textInputAutocapitalization(.words)
                    }
                    CustomKeyField(api.engineID == "codex" ? "HTTPS · Responses API" : CatalogLanguage.text("HTTPS-адрес API", "HTTPS API address", "HTTPS-адреса API")) {
                        TextField("https://…", text: $baseURL)
                            .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if api.engineID == "hermes" {
                        CustomKeyField(CatalogLanguage.text("Протокол API", "API protocol", "Протокол API")) {
                            hermesProtocolMenu
                        }
                    }
                }
                CustomKeyField(CatalogLanguage.text("API-ключ", "API key", "API-ключ")) {
                    SecureField(L10n.text(originalURL == nil || keyOnly ? "API-ключ" : "Новый ключ (необязательно)"), text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
                }
                if !keyOnly {
                    CustomKeyField(CatalogLanguage.text("Модели", "Models", "Моделі")) {
                        TextField("model-1.0", text: $model, axis: .vertical)
                            .lineLimit(1...5).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    ProviderModelSuggestions(baseURL: baseURL, key: key,
                        mode: api.engineID == "hermes" && hermesAPIMode == "anthropic_messages" ? .anthropic : .openAI,
                        models: $model, selectionLimit: modelSelectionLimit, codexRules: api.engineID == "codex")
                }
                CustomKeySaveButton(enabled: canSave, busy: saving, action: save)
            }
            if let saveError {
                Text(saveError).font(.footnote).foregroundStyle(AppTheme.danger)
                    .listRowBackground(Color.clear)
            }
        }
        .settingsSurface()
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var hermesProtocolMenu: some View {
        let server = api.nativeAuthScope
        let profile = EngineRegistry.shared.activeProfile?.id
        let target = editingID
        let protocols = [("chat_completions", "Chat Completions"), ("codex_responses", "Responses API"), ("anthropic_messages", "Anthropic Messages")]
        var tree = NativeMenuTree()
        for (id, title) in protocols {
            tree.item("protocol." + id, title, checked: hermesAPIMode == id) { hermesAPIMode = id }
        }
        return PersistentNativeMenu(scope: server + "|protocol|" + (target ?? ""), tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && api.nativeAuthScope == server && editingID == target && api.engineID == "hermes"
        }, accessibilityTitle: L10n.text("Протокол API")) {
            HStack(spacing: 4) {
                Text(verbatim: protocols.first(where: { $0.0 == hermesAPIMode })?.1 ?? hermesAPIMode)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }.foregroundStyle(AppTheme.accent)
        }
    }

    private func managedProviderActions(_ group: ProviderGroup, info: CodexJSON) -> some View {
        let server = api.nativeAuthScope
        let target = info["id"] as? String ?? group.id
        let profile = EngineRegistry.shared.activeProfile?.id
        let engine = api.engineID
        let scope = server + "|provider|" + target
        func current() -> CodexJSON? {
            guard api.nativeAuthScope == server, EngineRegistry.shared.activeProfile?.id == profile,
                  api.engineID == engine, api.isNetworkActive, !api.busy else { return nil }
            let rows = engine == "hermes" ? api.hermesProviders : api.customProviders
            return rows.first { ($0["id"] as? String) == target && (engine != "hermes" || $0["editable"] as? Bool == true) }
        }
        var tree = NativeMenuTree()
        if engine == "hermes", info["active"] as? Bool != true {
            tree.item("provider.default", CatalogLanguage.text("Использовать по умолчанию", "Use as default", "Використовувати за замовчуванням"), symbol: "checkmark.circle") {
                guard let current = current(), current["active"] as? Bool != true else { return }
                api.run { try await api.selectHermesProvider(target) }
            }
        }
        tree.item("provider.edit", L10n.text("Редактировать провайдера"), symbol: "pencil") {
            if let current = current() { openEditor(current) }
        }
        tree.item("provider.keys", L10n.text("API-ключи"), symbol: "key.horizontal") {
            if let current = current() { openEditor(current, keyOnly: true) }
        }
        tree.item("provider.delete", L10n.text("Удалить провайдера"), symbol: "trash", destructive: true) {
            if current() != nil { deletingID = target; confirmDelete = true }
        }
        return PersistentNativeMenu(scope: scope, tree: tree, accessibilityTitle: L10n.text("Редактировать провайдера"), enabled: !api.busy && api.isNetworkActive) {
            ModelProviderMenuIcon()
        }
    }

    private func openEditor(_ provider: CodexJSON?, keyOnly: Bool = false) {
        self.keyOnly = keyOnly
        editingID = provider?["id"] as? String
        name = provider?["name"] as? String ?? ""
        let primaryModel = provider?["model"] as? String ?? ""
        let extra = (provider?["models"] as? [String] ?? []).filter { $0 != primaryModel }
        model = ([primaryModel] + extra).filter { !$0.isEmpty }.joined(separator: ", ")
        originalURL = provider?["baseURL"] as? String
        baseURL = originalURL ?? ""
        hermesAPIMode = provider?["apiMode"] as? String ?? "chat_completions"
        key = ""
        saveError = nil
        edit = true
    }

    private func save() {
        guard canSave, let selectedModel = configuredModels.first else { return }
        let selectedModels = configuredModels
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        saving = true
        saveError = nil
        Task { @MainActor in
            defer { saving = false }
            do {
                if api.engineID == "hermes" {
                    try await api.saveHermesProvider(id: editingID,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        model: selectedModel,
                        models: selectedModels,
                        baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                        key: secret, apiMode: hermesAPIMode)
                } else {
                try await api.saveProvider(
                    id: editingID,
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    model: selectedModel,
                    baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    key: secret
                )
                }
                key = ""
                edit = false
            } catch {
                saveError = L10n.text("Не удалось сохранить провайдера. Проверьте настройки и подключение.")
            }
        }
    }


}

struct CodexModelMenu: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var api: CodexGateway
    @EnvironmentObject private var store: AppStore
    @State private var voiceConsent: ChatVoiceConsentRequest?
    @State private var reasoningRequest: ReasoningSliderRequest?
    @StateObject private var projectBookMenu = ChatProjectBookMenuState()
    private struct ReviewerOption: Equatable {
        let id: String
        let provider: String
        let model: String
        var identity: String { provider + "|" + model }
    }
    private struct ReviewSheet: Identifiable {
        let id = UUID()
        let directory: String
        let chat: String
        let reviewer: String?
        let team: String?
        let ensembleModel: String?
        let scope: String
    }
    @State private var reviewerOptions: [ReviewerOption] = []
    @State private var reviewerIdentity = ""
    @State private var reviewerLoadedScope = ""
    @State private var reviewerLoadID = UUID()
    @State private var reviewerInstalled = false
    private struct RoleOption: Equatable {
        let role: String
        let program: String
        let id: String
        let reviewerID: String?
    }
    @State private var roleOptions: [RoleOption] = []
    @State private var roleDefaults: [String: String] = [:]
    @State private var roleChoices: [String: String] = [:]
    @State private var roleCatalogueAvailable = false
    @State private var reviewSheet: ReviewSheet?
    var reviewDirectory = ""
    var reviewChat = ""
    var canChooseProvider = false
    var turnRunning = false
    var canManageChat = false
    @Binding var readOnly: Bool
    private func nativeAccessTitle(_ mode: NativeChatAccessMode) -> String {
        if ["hermes", "ensemble"].contains(api.engineID) && mode == .confirm {
            return CatalogLanguage.text("Работа", "Work", "Робота")
        }
        return mode.title
    }
    @Binding var nativeMode: NativeChatAccessMode
    var accessLocked = false
    var chatScope = ""
    var bookProject: String? = nil
    var actionScopeIsCurrent: () -> Bool = { false }
    var onRename: () -> Void = {}
    var onRemove: () -> Void = {}

    private var locked: Bool { api.busy || turnRunning }

    private var projectBookScope: ChatProjectBookScope? {
        guard api.ready, api.isNetworkActive, api.workspaceToolsSupported, !api.nativeAuthScope.isEmpty,
              let bookProject, ProjectLayout.path(bookProject) == bookProject,
              ProjectLayout.isDirectChild(bookProject, root: api.cwd), bookProject == reviewDirectory,
              actionScopeIsCurrent() else { return nil }
        return .init(auth: api.nativeAuthScope, project: bookProject, chat: chatScope + "|" + reviewChat)
    }
    private func currentProjectBook(_ expected: ChatProjectBookScope) -> Bool { projectBookScope == expected && actionScopeIsCurrent() }
    private func requestProjectBook(_ expected: ChatProjectBookScope, enable: Bool) async throws -> ProjectBookReceipt {
        guard currentProjectBook(expected), !Task.isCancelled, !enable || (!locked && !accessLocked) else { throw CancellationError() }
        var params: CodexJSON = ["project": expected.project, "action": enable ? "enable" : "status"]
        if enable { params["confirmed"] = true }
        let result = try await api.call("workspace/obsidianVault", params, allowWakeRetry: false)
        guard currentProjectBook(expected), !Task.isCancelled,
              let receipt = ProjectBookReceipt.parse(project: expected.project, response: result) else { throw WorkspaceError.unavailable }
        return receipt
    }
    private var levels: [String] { ReasoningDepth.ordered(api.levels) }
    private var readAccessTitle: String {
        api.engineID == "claude" ? CatalogLanguage.text("Планирование · Plan", "Planning · Plan", "Планування · Plan")
            : CatalogLanguage.text("Только чтение", "Read-only", "Лише читання")
    }
    private var writeAccessTitle: String {
        api.engineID == "claude" ? CatalogLanguage.text("Редактирование · acceptEdits", "Editing · acceptEdits", "Редагування · acceptEdits")
            : CatalogLanguage.text("Запись в проекте", "Workspace write", "Запис у проєкті")
    }

    private func openReasoningSlider() {
        guard !locked, !api.model.isEmpty else { return }
        let options = levels.map {
            ReasoningSliderOption(value: $0, title: codexReasoningTitle($0))
        }
        guard !options.isEmpty else { return }
        reasoningRequest = ReasoningSliderRequest(
            modelID: api.model, providerID: api.providerID, scope: api.menuReceiptScope,
            modelTitle: api.engineID == "hermes" ? api.modelTitle(api.model) : (api.selected["displayName"] as? String ?? api.model),
            options: options, selectedValue: api.effort
        )
    }

    private var menuProviderIDs: [String] {
        api.providerIDs.sorted {
            if ($0 == "chatgpt") != ($1 == "chatgpt") { return $0 == "chatgpt" }
            return menuNameOrder(api.providerTitle($0), $0, api.providerTitle($1), $1)
        }
    }

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var mainRole: String { tr("Основная модель", "Main model", "Основна модель") }
    private var reviewerRole: String { tr("Ревьюер", "Reviewer", "Рев’юер") }
    private var reviewerScope: String {
        api.nativeAuthScope + "|" + api.menuReceiptScope + "|" + chatScope + "|" + reviewChat + "|" + String(api.egmPluginRevision) + "|" + (api.engineID == "ensemble" ? api.model : "")
    }
    private var reviewerPreferenceKey: String {
        api.egmReviewerPreferenceKey(reviewChat)
    }
    private var scopedReviewerOptions: [ReviewerOption] {
        guard reviewerLoadedScope == reviewerScope, reviewerInstalled, api.egmNativeSupported,
              api.isNetworkActive, api.ready else { return [] }
        return reviewerOptions.filter { api.IDs(for: $0.provider, visibleOnly: true).contains($0.model) }
    }
    private var selectedReviewer: ReviewerOption? {
        scopedReviewerOptions.first { $0.identity == reviewerIdentity }
    }
    private var showNativeReviewer: Bool {
        reviewerLoadedScope == reviewerScope && reviewerInstalled && api.egmNativeSupported &&
        api.isNetworkActive && api.ready && ["codex", "claude"].contains(api.engineID)
    }
    private func chooseReviewer(_ provider: String, _ model: String) {
        guard !locked, let option = scopedReviewerOptions.first(where: { $0.provider == provider && $0.model == model }) else { return }
        reviewerIdentity = option.identity
        if !reviewChat.isEmpty { UserDefaults.standard.set(option.identity, forKey: reviewerPreferenceKey) }
    }
    private func loadReviewers() async {
        let scope = reviewerScope, operation = UUID()
        reviewerLoadID = operation
        // Only a different server/chat/team can discard its old selection
        // immediately. A same-scope refresh keeps rows and checkmarks until the
        // response is fully validated, including on transient transport errors.
        if reviewerLoadedScope != scope {
            reviewerInstalled = false; reviewerOptions = []; reviewerIdentity = ""
            roleOptions = []; roleDefaults = [:]; roleChoices = [:]; roleCatalogueAvailable = false
            reviewerLoadedScope = scope
        }
        if api.engineID == "ensemble" {
            guard api.ready, api.isNetworkActive, selectedTeam != nil, !reviewChat.isEmpty else { return }
            let team = api.model
            let preferences = api.ensembleRoleSelections(chat: reviewChat, team: team)
            if roleChoices != preferences { roleChoices = preferences }
            do {
                let response = try await api.call("ensemble/roleModels", ["team": team], allowWakeRetry: false)
                guard !Task.isCancelled, reviewerScope == scope, reviewerLoadID == operation,
                      response["team"] as? String == team, api.isNetworkActive,
                      let available = response["available"] as? Bool else { return }
                guard available else {
                    if roleCatalogueAvailable { roleCatalogueAvailable = false }
                    if !roleOptions.isEmpty { roleOptions = [] }
                    if !roleDefaults.isEmpty { roleDefaults = [:] }
                    return
                }
                guard let rows = response["roles"] as? [CodexJSON] else { return }
                var nextOptions: [RoleOption] = []
                var nextDefaults: [String: String] = [:]
                var seen = Set<String>()
                for row in rows {
                    guard let role = row["role"] as? String, let program = row["program"] as? String,
                          (role == "main" && program == selectedTeam?.lead) || (role == "reviewer" && program == selectedTeam?.reviewer) else { continue }
                    let models = (row["models"] as? [CodexJSON] ?? []).compactMap { model -> RoleOption? in
                        guard let id = model["id"] as? String, !id.isEmpty, seen.insert(role + "|" + program + "|" + id).inserted else { return nil }
                        return RoleOption(role: role, program: program, id: id, reviewerID: model["reviewerId"] as? String)
                    }
                    nextOptions += models
                    if let defaultModel = row["defaultModel"] as? String, models.contains(where: { $0.id == defaultModel }) {
                        nextDefaults[role] = defaultModel
                    }
                }
                nextOptions.sort { ($0.role, $0.program, $0.id) < ($1.role, $1.program, $1.id) }
                if roleOptions != nextOptions { roleOptions = nextOptions }
                if roleDefaults != nextDefaults { roleDefaults = nextDefaults }
                if !roleCatalogueAvailable { roleCatalogueAvailable = true }
                let currentChoices = api.ensembleRoleSelections(chat: reviewChat, team: team)
                if roleChoices != currentChoices { roleChoices = currentChoices }
            } catch {
                // A failed probe is not a catalogue result. Actual launches
                // still require current server preflight and exact role IDs.
                return
            }
            return
        }
        guard api.egmNativeSupported, api.isNetworkActive, api.ready,
              ["codex", "claude"].contains(api.engineID), !reviewDirectory.isEmpty, !reviewChat.isEmpty,
              reviewDirectory != api.cwd else { return }
        let preference = reviewerPreferenceKey
        do {
            let status = try await api.call("egm/pluginStatus", allowWakeRetry: false)
            guard !Task.isCancelled, reviewerScope == scope, reviewerLoadID == operation, api.isNetworkActive,
                  let state = status["state"] as? String else { return }
            guard state == "installed" else {
                if reviewerInstalled { reviewerInstalled = false }
                if !reviewerOptions.isEmpty { reviewerOptions = [] }
                return
            }
            let response = try await api.call("egm/options", ["cwd": reviewDirectory, "chat": reviewChat], allowWakeRetry: false)
            guard !Task.isCancelled, reviewerScope == scope, reviewerLoadID == operation, api.isNetworkActive,
                  let rows = response["routes"] as? [CodexJSON] else { return }
            var seen = Set<String>()
            let next = rows.compactMap { row -> ReviewerOption? in
                guard let id = row["id"] as? String, let provider = row["provider"] as? String,
                      let model = row["model"] as? String, !id.isEmpty, !model.isEmpty,
                      seen.insert(provider + "|" + model).inserted else { return nil }
                return ReviewerOption(id: id, provider: provider, model: model)
            }.sorted { ($0.provider, $0.model, $0.id) < ($1.provider, $1.model, $1.id) }
            let identity = UserDefaults.standard.string(forKey: preference) ?? ""
            if reviewerOptions != next { reviewerOptions = next }
            if reviewerIdentity != identity { reviewerIdentity = identity }
            if !reviewerInstalled { reviewerInstalled = true }
        } catch {
            return
        }
    }

    private func modelChoices(_ menu: inout NativeMenuTree, reviewer: Bool = false) {
        let role = reviewer ? "reviewer" : "main"
        if api.multiProviderSupported && (canChooseProvider || reviewer) {
            for provider in menuProviderIDs {
                let ids = api.IDs(for: provider, visibleOnly: true).filter { id in
                    !reviewer || scopedReviewerOptions.contains { $0.provider == provider && $0.model == id }
                }
                guard !ids.isEmpty else { continue }
                menu.submenu(api.providerTitle(provider)) { models in
                    for model in ids {
                        models.item(role + ".model." + provider + "|" + model, model,
                            checked: reviewer ? (selectedReviewer?.provider == provider && selectedReviewer?.model == model)
                                : (provider == api.providerID && model == api.model)) {
                            guard !locked else { return }
                            if reviewer { chooseReviewer(provider, model) }
                            else { api.selectProviderModel(provider: provider, model: model, allowRestoredChange: canChooseProvider) }
                        }
                    }
                }
            }
        } else {
            let provider = api.providerID
            let models = api.visibleIDs.sorted { menuNameOrder(api.modelTitle($0), $0, api.modelTitle($1), $1) }.filter { id in
                !reviewer || scopedReviewerOptions.contains { $0.provider == provider && $0.model == id }
            }
            for model in models {
                menu.item(role + ".model." + provider + "|" + model, api.modelTitle(model),
                          checked: reviewer ? selectedReviewer?.model == model : model == api.model) {
                    guard !locked, provider == api.providerID, api.IDs(for: provider, visibleOnly: true).contains(model) else { return }
                    if reviewer { chooseReviewer(provider, model) }
                    else { api.select(model) }
                }
            }
        }
    }
    private struct RoleTeam: Identifiable {
        let id: String
        let lead: String
        let reviewer: String
    }
    private var roleTeams: [RoleTeam] {
        api.catalog(for: api.engineID).compactMap { row in
            guard let id = row["model"] as? String, api.visibleIDs.contains(id),
                  let members = row["openedEnsembleMembers"] as? [String], members.count == 2,
                  members[0] != members[1] else { return nil }
            return RoleTeam(id: id, lead: members[0], reviewer: members[1])
        }.sorted { $0.id < $1.id }
    }
    private var selectedTeam: RoleTeam? { roleTeams.first { $0.id == api.model } }
    private func memberTitle(_ member: String) -> String {
        switch member {
        case "claude": return "Claude Code"
        case "codex": return "Codex"
        case "opencode": return "OpenCode"
        case "hermes": return "Hermes Agent"
        default: return member
        }
    }
    private var currentRoleOptions: [RoleOption] {
        guard reviewerLoadedScope == reviewerScope, roleCatalogueAvailable,
              api.ready, api.isNetworkActive else { return [] }
        return roleOptions
    }
    private func roleSelected(_ role: String) -> String? {
        roleChoices[role]
    }
    private func chooseRoleModel(_ option: RoleOption) {
        guard !locked, currentRoleOptions.contains(option), selectedTeam != nil,
              api.ensembleRoleModelVisible(option.id, role: option.role, program: option.program) else { return }
        api.setEnsembleRoleSelection(chat: reviewChat, team: api.model, role: option.role, model: option.id)
        roleChoices[option.role] = option.id
    }
    private func clearRoleModel(_ role: String) {
        guard !locked, selectedTeam != nil else { return }
        api.setEnsembleRoleSelection(chat: reviewChat, team: api.model, role: role, model: nil)
        roleChoices[role] = nil
    }
    private var selectedEnsembleReviewer: RoleOption? {
        currentRoleOptions.first { $0.role == "reviewer" && $0.id == roleSelected("reviewer") && $0.reviewerID != nil && api.ensembleRoleModelVisible($0.id, role: "reviewer", program: $0.program) }
    }
    private func launchReview(_ option: ReviewerOption? = nil, ensembleOption: RoleOption? = nil) {
        guard !locked, api.ready, api.isNetworkActive, !reviewDirectory.isEmpty, !reviewChat.isEmpty,
              reviewDirectory != api.cwd else { return }
        if api.engineID == "ensemble" {
            guard api.egmBundled, selectedTeam != nil, let ensembleOption,
                  selectedEnsembleReviewer == ensembleOption else { return }
        } else {
            guard showNativeReviewer, let option, scopedReviewerOptions.contains(option) else { return }
        }
        reviewSheet = ReviewSheet(directory: reviewDirectory, chat: reviewChat,
            reviewer: ensembleOption?.reviewerID ?? option?.id,
            team: api.engineID == "ensemble" ? api.model : nil, ensembleModel: ensembleOption?.id,
            scope: reviewerScope)
    }
    private func visibleRoleChoices(_ role: String) -> [RoleOption] {
        let visible: [RoleOption] = currentRoleOptions.filter { option in
            option.role == role && api.ensembleRoleModelVisible(option.id, role: role, program: option.program)
        }
        return visible.sorted { left, right in
            menuNameOrder(left.id, left.id, right.id, right.id)
        }
    }
    private func roleSelectionHidden(_ role: String, member: String?) -> Bool {
        guard let id = roleChoices[role], let member else { return false }
        return !api.ensembleRoleModelVisible(id, role: role, program: member)
    }
    private func roleMenuTitle(_ role: String, hiddenSelection: Bool) -> String {
        let title: String = role == "reviewer" ? reviewerRole : mainRole
        let selection: String = roleSelected(role) ?? (roleCatalogueAvailable && roleDefaults[role] == nil
            ? tr("Выберите модель", "Choose a model", "Оберіть модель")
            : tr("По умолчанию", "Default", "Типово"))
        let suffix: String = hiddenSelection ? " · " + tr("Скрыта", "Hidden", "Приховано") : ""
        return title + " · " + selection + suffix
    }
    private func roleModelChoices(_ menu: inout NativeMenuTree, role: String, choices: [RoleOption], member: String?) {
        if let member { menu.text(memberTitle(member)) }
        if choices.isEmpty {
            menu.text(roleCatalogueAvailable
                 ? tr("Нет доступных моделей", "No available models", "Немає доступних моделей")
                 : tr("Настройте участников или обновите сервер", "Configure members or update server", "Налаштуйте учасників або оновіть сервер"))
        }
        for choice in choices {
            menu.item(role + ".role." + choice.program + "|" + choice.id, choice.id,
                      checked: roleSelected(role) == choice.id) { chooseRoleModel(choice) }
        }
    }

    private func roleSelectionActions(_ menu: inout NativeMenuTree, role: String, hiddenSelection: Bool) {
        if hiddenSelection {
            menu.text(tr("Выбранная модель скрыта. Выберите другую или сбросьте выбор.", "Selected model is hidden. Choose another or clear selection.", "Вибрану модель приховано. Оберіть іншу або скиньте вибір."))
        }
        if roleChoices[role] != nil {
            menu.item(role + ".clear", tr("Сбросить выбор", "Clear selection", "Скинути вибір"),
                      symbol: "arrow.uturn.backward") { clearRoleModel(role) }
        }
    }

    private func roleIndependentReviewActions(_ menu: inout NativeMenuTree, hiddenSelection: Bool) {
        menu.section { actions in
            actions.item("ensemble.review.start", tr("Начать независимое ревью", "Start independent review", "Почати незалежне рев’ю"),
                         symbol: "checklist", enabled: selectedEnsembleReviewer != nil) {
                launchReview(ensembleOption: selectedEnsembleReviewer)
            }
            if roleSelected("reviewer") != nil && selectedEnsembleReviewer == nil && !hiddenSelection {
                actions.text(tr("Для независимого ревью нужен совместимый API участника", "Independent review requires a compatible member API", "Для незалежного рев’ю потрібен сумісний API учасника"))
            }
        }
    }

    private func roleMenu(_ role: String, tree: inout NativeMenuTree) {
        let isReviewer = role == "reviewer"
        let choices = visibleRoleChoices(role)
        let member = isReviewer ? selectedTeam?.reviewer : selectedTeam?.lead
        let hiddenSelection = roleSelectionHidden(role, member: member)
        let title = roleMenuTitle(role, hiddenSelection: hiddenSelection)
        tree.submenu(title, symbol: isReviewer ? "checkmark.shield" : "cpu", enabled: !locked && selectedTeam != nil) { menu in
            roleModelChoices(&menu, role: role, choices: choices, member: member)
            roleSelectionActions(&menu, role: role, hiddenSelection: hiddenSelection)
            if isReviewer && api.egmBundled { roleIndependentReviewActions(&menu, hiddenSelection: hiddenSelection) }
            menu.item(role + ".refresh", tr("Обновить", "Refresh", "Оновити"), symbol: "arrow.clockwise") {
                Task { await loadReviewers() }
            }
        }
    }

    private var chatMenuTree: NativeMenuTree {
        var tree = NativeMenuTree()
        let scope = reviewerScope
        tree.section { modelMenu in
            if api.engineID == "hermes" {
                let visible = api.hermesCatalogModels.filter { $0.enabled == true }
                let selected = visible.first { $0.id == api.model }
                OpenCodeInlineModelMenu(models: visible, providers: api.hermesCatalogProviders,
                    current: selected.map { ModelRef(id: $0.id, providerID: $0.providerID) },
                    title: [api.providerName, api.modelTitle(api.model)].filter { !$0.isEmpty }.joined(separator: " | "),
                    onPick: {
                        guard reviewerScope == scope, !locked else { return }
                        api.select($0.id)
                    },
                    refresh: {
                        guard reviewerScope == scope, !locked else { return }
                        api.run { try await api.loadModels(); try await api.loadHermesProviders() }
                    }).append(to: &modelMenu, enabled: !locked)
            } else if api.engineID == "ensemble" {
                roleMenu("main", tree: &modelMenu)
                roleMenu("reviewer", tree: &modelMenu)
            } else {
                modelMenu.submenu([api.providerName, api.modelTitle(api.model)].filter { !$0.isEmpty }.joined(separator: " | "),
                                  symbol: "cpu", enabled: !locked) { menu in modelChoices(&menu) }
            }
            if showNativeReviewer {
                modelMenu.submenu(reviewerRole + (selectedReviewer.map { " · " + $0.model } ?? ""),
                                  symbol: "checkmark.shield", enabled: !locked) { menu in
                    modelChoices(&menu, reviewer: true)
                    if scopedReviewerOptions.isEmpty {
                        menu.text(tr("Нет доступных моделей", "No available models", "Немає доступних моделей"))
                    }
                    menu.section { actions in
                        actions.item("native.review.start", tr("Начать независимое ревью", "Start independent review", "Почати незалежне рев’ю"),
                                     symbol: "checklist", enabled: selectedReviewer != nil) { launchReview(selectedReviewer) }
                        actions.item("native.review.refresh", tr("Обновить", "Refresh", "Оновити"), symbol: "arrow.clockwise") {
                            Task { await loadReviewers() }
                        }
                    }
                }
            }
            ChatVoiceModelMenu(store: store, scope: scope, currentScope: { reviewerScope }, canAct: { actionScopeIsCurrent() && !locked && !accessLocked }, onVoiceStudioConsent: { snapshot, model, voice in
                guard reviewerScope == scope, actionScopeIsCurrent(), !locked, !accessLocked else { return }
                voiceConsent = ChatVoiceConsentRequest(snapshot: snapshot, model: model, voice: voice, chatScope: scope, runtimeScope: store.voiceStudioRuntimeScope)
            }).append(to: &modelMenu, enabled: !locked && !accessLocked)
            if !levels.isEmpty {
                modelMenu.item("reasoning", ReasoningDepth.title, symbol: "slider.horizontal.3",
                               enabled: !locked, action: openReasoningSlider)
            }
            if api.supportsFast {
                let enabled = api.fast
                modelMenu.item("speed.toggle", L10n.text("Быстрый режим"), symbol: enabled ? "bolt.fill" : "bolt",
                               checked: enabled, enabled: !locked) {
                    if !locked && reviewerScope == scope && api.supportsFast { api.setFast(!enabled) }
                }
            }
        }
        tree.section { access in
            access.submenu(CatalogLanguage.text("Доступ агента", "Agent access", "Доступ агента") + " · " +
                 (api.nativeAccessRequired ? nativeAccessTitle(nativeMode) : (readOnly ? readAccessTitle : writeAccessTitle)),
                 symbol: "hand.raised", enabled: !locked && !accessLocked) { menu in
                if api.nativeAccessRequired {
                    for mode in NativeChatAccessMode.allCases {
                        menu.item("access." + mode.rawValue, nativeAccessTitle(mode), symbol: mode.symbol,
                                  checked: nativeMode == mode, enabled: !(mode == .plan && !api.supportsAdvisoryPlan)) {
                            guard !locked, !accessLocked, reviewerScope == scope,
                                  mode != .plan || api.supportsAdvisoryPlan else { return }
                            nativeMode = mode
                        }
                    }
                    if !api.supportsAdvisoryPlan {
                        menu.text(CatalogLanguage.text("Обновите сервер для Plan", "Update server for Plan", "Оновіть сервер для Plan"))
                    }
                    menu.text(CatalogLanguage.text("Plan не изолирует файлы", "Plan does not isolate files", "Plan не ізолює файли"))
                } else {
                    menu.item("access.read", readAccessTitle, symbol: "eye", checked: readOnly) {
                        if !locked && !accessLocked && reviewerScope == scope { readOnly = true }
                    }
                    menu.item("access.write", writeAccessTitle, symbol: "hammer", checked: !readOnly) {
                        if !locked && !accessLocked && reviewerScope == scope { readOnly = false }
                    }
                }
            }
        }
        tree.section { management in
            projectBookMenu.append(to: &management, scope: projectBookScope, enabled: !locked && !accessLocked, current: currentProjectBook)
            management.item("chat.rename", L10n.text("Переименовать чат"), symbol: "pencil", enabled: canManageChat && !locked) {
                guard canManageChat, !locked, reviewerScope == scope else { return }
                onRename()
            }
            management.item("chat.remove", api.engineID == "codex" ? L10n.text("Удалить чат") :
                CatalogLanguage.text("Архивировать чат", "Archive chat", "Архівувати чат"),
                symbol: api.engineID == "codex" ? "trash" : "archivebox", enabled: canManageChat && !locked, destructive: true) {
                guard canManageChat, !locked, reviewerScope == scope else { return }
                onRemove()
            }
        }
        return tree.guarding { reviewerScope == scope && actionScopeIsCurrent() }
    }

    // Keep the UIKit menu, task and sheet result builders in separate
    // expressions. Xcode 26.2 otherwise exhausts its type-check budget on
    // the combined modifier chain.
    private var headerMenu: some View {
        PersistentNativeMenu(scope: reviewerScope, tree: chatMenuTree,
                             accessibilityTitle: L10n.text("Модель и режим"),
                             onOpen: refreshProjectBookForMenu) {
            ChatHeaderButtonGlyph(symbol: "ellipsis")
        }
    }

    private func refreshProjectBookForMenu() {
        let scope = projectBookScope
        Task { await projectBookMenu.refresh(scope: scope, current: currentProjectBook, request: requestProjectBook, menu: true) }
    }

    private var menuWithControls: some View {
        let bookControls = ChatProjectBookMenuControls(state: projectBookMenu, scope: projectBookScope,
            current: currentProjectBook, request: requestProjectBook)
        let voiceControls = ChatVoiceConsentControls(request: $voiceConsent, store: store,
            currentScope: { reviewerScope }, available: { actionScopeIsCurrent() && !locked && !accessLocked })
        return headerMenu.modifier(bookControls).modifier(voiceControls)
    }

    private var reviewerTaskID: String {
        [reviewerScope, String(api.egmNativeSupported), String(api.isNetworkActive), String(api.ready)].joined(separator: "|")
    }

    private func reviewContent(_ request: ReviewSheet) -> some View {
        NavigationStack {
            if request.scope == reviewerScope {
                EGMReviewSettings(api: api, directory: request.directory, chat: request.chat,
                    preferredReviewer: request.reviewer, teamSelection: request.team,
                    ensembleReviewerModel: request.ensembleModel)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { reviewSheet = nil } label: {
                                Text("Закрыть").accentActionForeground(minimumContrast: 4.5)
                            }
                        }
                    }
            }
        }
    }

    private func reasoningContent(_ request: ReasoningSliderRequest) -> some View {
        ReasoningSliderSheet(request: request) { value in
            guard request.scope == api.menuReceiptScope,
                  request.providerID == api.providerID, request.modelID == api.model,
                  !locked, let value, api.levels.contains(value) else { return }
            if value != api.effort { api.setEffort(value) }
        }
    }

    var body: some View {
        menuWithControls
            .task(id: reviewerTaskID) { await loadReviewers() }
            .sheet(item: $reviewSheet, content: reviewContent)
            .sheet(item: $reasoningRequest, content: reasoningContent)
    }
}
