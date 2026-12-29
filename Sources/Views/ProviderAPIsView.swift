import SwiftUI

struct ProviderAPIsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let provider: ProviderInfo
    var showsCloseButton = false

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var showAdd = false
    @State private var busyID: String?
    @State private var errorText: String?
    @State private var renameProfile: APIProfile?
    @State private var renameText = ""
    @State private var replacementKey = ""
    @State private var isRenaming = false
    @State private var deleteProfile: APIProfile?

    private var profiles: [APIProfile] {
        store.apiProfiles(for: provider)
    }

    var body: some View {
        let _ = paletteRevision
        let rows = profiles
        StableMenuContent(snapshot: MenuContentSnapshot(store.menuReceiptScope, provider, rows,
            store.credentialsAvailable, store.timeout(for: provider), busyID, errorText,
            AppLanguage.current.code, paletteRevision)) {
        List {
            Section {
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
                        Image(systemName: "key.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(provider.name)
                            .font(.headline)
                        Text("Можно хранить несколько ключей и переключаться между ними.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                if rows.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Для этого провайдера ещё нет API.")
                            .font(.subheadline.weight(.medium))
                        Text("Добавьте ключ, чтобы использовать его в чате.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(rows) { profile in
                        apiRow(profile)
                    }
                }
            } header: {
                Text("Сохранённые API")
            } footer: {
                Text(store.credentialsAvailable
                     ? "Ключи хранятся на сервере OpenCode. Активный API используется для новых запросов."
                     : "Ключи хранятся в защищённом хранилище iPhone и применяются к серверу OpenCode при выборе.")
            }

            Section {
                Button {
                    showAdd = true
                } label: {
                    Label("Добавить API", systemImage: "plus.circle.fill")
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.accent)
                }
            }

            if let errorText {
                Section {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        }.equatable()
        .navigationTitle(Text("Выбрать API"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                }
            }
        }
        .task {
            await store.reloadAPIProfiles()
        }
        .refreshable {
            await store.reloadAPIProfiles()
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                AddAPIKeyView(provider: provider)
                    .environmentObject(store)
            }
        }
        .sheet(isPresented: $isRenaming, onDismiss: {
            renameProfile = nil
            replacementKey = ""
        }) {
            NavigationStack {
                Form {
                    TextField("Название API", text: $renameText)
                    if renameProfile?.kind == "key" {
                        SecureField("Новый ключ (необязательно)", text: $replacementKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.password)
                    }
                    Text("Оставьте ключ пустым, чтобы сохранить текущий.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .navigationTitle(Text("Редактировать API"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { isRenaming = false } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") { saveRename() }.tint(AppTheme.accent)
                            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .alert(
            "Удалить API?",
            isPresented: Binding(
                get: { deleteProfile != nil },
                set: { if !$0 { deleteProfile = nil } }
            ),
            presenting: deleteProfile
        ) { profile in
            Button("Удалить «\(profile.displayLabel)»", role: .destructive) {
                deleteProfile = nil
                delete(profile)
            }
            Button("Отмена", role: .cancel) {
                deleteProfile = nil
            }
        } message: { profile in
            Text(profile.isActive
                 ? "Это активный API. OpenCode перестанет использовать его ключ."
                 : "Ключ будет удалён из списка API.")
        }
    }

    @ViewBuilder
    private func apiRow(_ profile: APIProfile) -> some View {
        HStack(spacing: 12) {
            Button {
                activate(profile)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: profile.isActive ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(profile.isActive ? AppTheme.accent : Color.secondary.opacity(0.35))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(profile.displayLabel)
                            .font(.body.weight(profile.isActive ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(profile.kindTitle)
                            if profile.isActive {
                                Text("активен")
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 6)

                    if profile.isActive, let timeout = store.timeout(for: profile.integrationID) {
                        APITimeoutBadge(until: timeout, compact: true)
                    }

                    if busyID == profile.id {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busyID != nil)
            apiMenu(profile)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                deleteProfile = profile
            } label: {
                Label("Удалить", systemImage: "trash")
            }

            Button {
                renameProfile = profile
                renameText = profile.displayLabel
                replacementKey = ""
                isRenaming = true
            } label: {
                Label("Редактировать API", systemImage: "pencil")
            }
            .tint(AppTheme.accent)
        }
    }

    private func apiMenu(_ profile: APIProfile) -> some View {
        let scope = store.menuReceiptScope + "|" + provider.id + "|" + profile.id
        func current() -> APIProfile? {
            guard store.menuReceiptScope + "|" + provider.id + "|" + profile.id == scope, busyID == nil else { return nil }
            return profiles.first { $0.id == profile.id && $0.source == profile.source && $0.integrationID == profile.integrationID }
        }
        var tree = NativeMenuTree()
        tree.item("api.edit", L10n.text("Редактировать API"), symbol: "pencil") {
            guard let fresh = current() else { return }
            renameProfile = fresh
            renameText = fresh.displayLabel
            replacementKey = ""
            isRenaming = true
        }
        tree.item("api.delete", L10n.text("Удалить"), symbol: "trash", destructive: true) {
            if let fresh = current() { deleteProfile = fresh }
        }
        return PersistentNativeMenu(scope: scope, tree: tree, accessibilityTitle: L10n.text("Редактировать API"), enabled: busyID == nil) {
            Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(AppTheme.accent)
                .frame(minWidth: 28, minHeight: 44)
        }
    }

    private func activate(_ profile: APIProfile) {
        guard busyID == nil, !profile.isActive else { return }
        busyID = profile.id
        errorText = nil

        Task { @MainActor in
            let success = await store.activateAPI(profile)
            busyID = nil
            if !success {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }

    private func saveRename() {
        guard let profile = renameProfile else { return }
        let label = renameText
        let key = replacementKey
        replacementKey = ""
        isRenaming = false

        Task { @MainActor in
            let success = await store.editAPI(profile, label: label, key: key)
            if !success {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }

    private func delete(_ profile: APIProfile) {
        errorText = nil
        Task { @MainActor in
            let success = await store.deleteAPI(profile)
            if !success {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }
}

struct AddAPIKeyView: View {
    let provider: ProviderInfo

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var label = ""
    @State private var key = ""
    @State private var isSaving = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section("Провайдер") {
                LabeledContent("Название", value: provider.name)
                LabeledContent("ID", value: provider.apiIntegrationID)
            }

            Section("API-ключ") {
                TextField("Название API", text: $label)
                    .textInputAutocapitalization(.sentences)
                    .autocorrectionDisabled()

                SecureField("Ключ", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
            }

            if let errorText {
                Section {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    save()
                } label: {
                    HStack {
                        if isSaving {
                            ProgressView()
                        }
                        Text(LocalizedStringKey(isSaving ? "Сохраняем…" : "Добавить API"))
                            .font(.body.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(!canSave)
            } footer: {
                Text("Новый API станет активным для этого провайдера. Старые ключи останутся в списке.")
            }
        }
        .navigationTitle(Text("Новый API"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    dismiss()
                } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }
                .disabled(isSaving)
            }
        }
        .onAppear {
            guard label.isEmpty else { return }
            let count = store.apiProfiles(for: provider).count
            label = count == 0 ? provider.name : "\(provider.name) · \(count + 1)"
        }
    }

    private var canSave: Bool {
        !isSaving
            && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        errorText = nil
        let labelValue = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyValue = key.trimmingCharacters(in: .whitespacesAndNewlines)

        Task { @MainActor in
            let success = await store.addProvider(
                integrationID: provider.apiIntegrationID,
                key: keyValue,
                label: labelValue
            )
            isSaving = false

            if success {
                dismiss()
            } else {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }
}
