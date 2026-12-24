import SwiftUI

struct CodemagicSettingsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var confirmation: IntegrationConfirmation?
    @State private var tokenField = ""

    private let docsURL = URL(string: "https://codemagic.io/api/v3/schema")!
    private let appsURL = URL(string: "https://codemagic.io/apps")!


    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: "Codemagic", detail: CatalogLanguage.text("Сборка и артефакты", "Builds and artifacts", "Збірки та артефакти"), symbol: "hammer.fill", metadata: .service("codemagic"), confirmation: codemagic.isConnected && codemagic.integrationEnabled ? confirmation : nil)
            }
            if codemagic.isConnected {
                Section {
                    Toggle(CatalogLanguage.text("Использовать интеграцию", "Use integration", "Використовувати інтеграцію"), isOn: $codemagic.integrationEnabled)
                        .tint(AppTheme.accent)
                    NavigationLink { ServiceBuildLauncher(useActions: false) } label: {
                        Label(CatalogLanguage.text("Запустить сборку", "Run a build", "Запустити збірку"), systemImage: "hammer.fill")
                    }
                    .disabled(!codemagic.integrationEnabled)
                }
            }
            if !github.isConfigured {
                githubRequiredSection
            }

            tokenSection

            if codemagic.isConnected {
                accountSection
            }

            if !codemagic.connections.isEmpty {
                connectedProjectsSection
            }

            howItWorksSection
        }
        .integrationSurface()
        .navigationTitle("Codemagic")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var githubRequiredSection: some View {
        Section {
            NavigationLink {
                GitHubSettingsView()
            } label: {
                Label("Подключить GitHub для привязки проектов", systemImage: "arrow.triangle.branch")
            }
        } footer: {
            Text("Для запуска по ID приложения достаточно токена Codemagic. GitHub нужен для привязки проекта к репозиторию из чата.")
        }
    }

    private var tokenSection: some View {
        Section {
            IntegrationCredentialStatus(configured: codemagic.isConnected)
            IntegrationCredentialField(text: $tokenField, token: true, saved: codemagic.isConnected)


            Button {
                Task { @MainActor in
                    confirmation = nil
                    if await codemagic.connect(token: tokenField) {
                        confirmation = .init(kind: .verified)
                        tokenField = ""
                        await syncInstructions()
                    }
                }
            } label: {
                IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: codemagic.isConnected, token: true), busy: codemagic.isBusy)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .disabled(
                codemagic.isBusy
                    || tokenField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            if let error = codemagic.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("Создайте токен в Account settings → API token. Сборки запускаются после подтверждения.", "Create a token in Account settings → API token. Builds require confirmation.", "Створіть токен в Account settings → API token. Збірки потребують підтвердження."))
            }
        }
    }

    private var accountSection: some View {
        Section {
            LabeledContent("Codemagic") {
                Text("Подключён")
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Проектов подключено") {
                Text("\(codemagic.connections.count)")
                    .foregroundStyle(.secondary)
            }

            Button(role: .destructive) {
                codemagic.disconnect()
                Task { await syncInstructions() }
            } label: {
                Label("Отключить Codemagic", systemImage: "xmark.circle")
            }
        } header: {
            Text("Подключение")
        }
    }

    private var connectedProjectsSection: some View {
        Section {
            ForEach(codemagic.connections.values.sorted { $0.projectKey < $1.projectKey }) { connection in
                VStack(alignment: .leading, spacing: 3) {
                    Text(connection.appName.isEmpty ? connection.appID : connection.appName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)

                    Text(connection.repo)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(connection.workflows.map(\.id).joined(separator: ", "))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Подключённые проекты")
        } footer: {
            Text("Проект подключается из чата, когда агент предлагает сборки. При смене репозитория GitHub подключение сбрасывается.")
        }
    }

    private var howItWorksSection: some View {
        Section {
            IntegrationDocumentationLink(title: CatalogLanguage.text("Документация API", "API documentation", "Документація API"), destination: docsURL)
            IntegrationDocumentationLink(title: CatalogLanguage.text("Открыть приложения Codemagic", "Open Codemagic apps", "Відкрити застосунки Codemagic"), destination: appsURL)
        } header: {
            Text(verbatim: CatalogLanguage.text("Документация", "Documentation", "Документація"))
        } footer: {
            Text(verbatim: CatalogLanguage.text("Сборки выполняются в облаке Codemagic. Workflow берутся из codemagic.yaml выбранного репозитория.", "Builds run in Codemagic's cloud. Workflows come from the selected repository's codemagic.yaml.", "Збірки виконуються в хмарі Codemagic. Workflow беруться з codemagic.yaml вибраного репозиторію."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func syncInstructions() async {
        for project in store.projects {
            await store.syncProjectInstructions(project: project)
        }
    }
}
