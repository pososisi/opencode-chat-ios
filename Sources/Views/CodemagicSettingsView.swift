import SwiftUI

struct CodemagicSettingsView: View {
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var tokenField = ""
    @State private var appIDField = ""
    @State private var workflowField = ""
    @State private var branchField = "main"
    @State private var showToken = false
    @State private var buildURL: URL?
    @State private var buildError: String?

    private let docsURL = URL(string: "https://codemagic.io/api/v3/schema")!

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "key")
                        .foregroundStyle(.secondary)
                    if showToken {
                        TextField("Codemagic API token", text: $tokenField)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField(codemagic.isConnected ? "Токен сохранён — вставьте новый, чтобы заменить" : "Codemagic API token", text: $tokenField)
                    }
                    Button {
                        showToken.toggle()
                    } label: {
                        Image(systemName: showToken ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                LabeledContent("App ID") {
                    TextField("60a0b1c2…", text: $appIDField)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                LabeledContent("Workflow ID") {
                    TextField("ios-unsigned", text: $workflowField)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                LabeledContent("Ветка") {
                    TextField("main", text: $branchField)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button {
                    Task { @MainActor in
                        let ok = await codemagic.connect(
                            token: tokenField.isEmpty ? (codemagic.token ?? "") : tokenField,
                            appID: appIDField,
                            workflowID: workflowField,
                            branch: branchField
                        )
                        if ok {
                            tokenField = ""
                        }
                    }
                } label: {
                    HStack {
                        if codemagic.isBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(codemagic.isBusy ? "Проверяем…" : "Сохранить подключение")
                            .font(.body.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .disabled(codemagic.isBusy)

                if let error = codemagic.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(AppTheme.danger)
                }
            } header: {
                Text("Codemagic")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("API token: Codemagic → Account settings → API token. App ID и workflow ID видны в настройках приложения и в codemagic.yaml.")
                    Link("Документация Codemagic API v3", destination: docsURL)
                }
                .font(.caption2)
            }

            if codemagic.isConnected {
                Section {
                    LabeledContent("Приложение") {
                        Text(codemagic.displayName)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    LabeledContent("Workflow") {
                        Text(codemagic.workflowID)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Ветка") {
                        Text(codemagic.branch)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task { @MainActor in
                            buildError = nil
                            buildURL = nil
                            do {
                                let link = try await codemagic.startBuild()
                                buildURL = link.url
                                AppHaptics.medium()
                            } catch {
                                buildError = error.localizedDescription
                            }
                        }
                    } label: {
                        Label("Запустить сборку сейчас", systemImage: "hammer")
                    }
                    .disabled(codemagic.isBusy)

                    if let buildURL {
                        Link(destination: buildURL) {
                            Label("Открыть сборку", systemImage: "arrow.up.right.square")
                        }
                    }

                    if let buildError {
                        Text(buildError)
                            .font(.caption)
                            .foregroundStyle(AppTheme.danger)
                    }

                    Button(role: .destructive) {
                        codemagic.disconnect()
                        tokenField = ""
                        appIDField = ""
                        workflowField = ""
                        branchField = "main"
                    } label: {
                        Label("Отключить Codemagic", systemImage: "xmark.circle")
                    }
                } header: {
                    Text("Сборки")
                } footer: {
                    Text("Кнопка «Собрать в Codemagic» появится в меню «…» чата. Ссылка на сборку останется в диалоге.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Connect Codemagic")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            appIDField = codemagic.appID
            workflowField = codemagic.workflowID
            branchField = codemagic.branch
        }
    }
}
