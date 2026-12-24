import SwiftUI

/// Identical secret input across integration settings and agent-issued key cards.
/// Never initialise binding with a stored secret; reveal only the current draft.
struct IntegrationCredentialField: View {
    @Binding var text: String
    var token = false
    var saved = false
    @State private var revealed = false
    @Environment(\.scenePhase) private var phase

    private var placeholder: String {
        if saved {
            return token ? CatalogLanguage.text("Вставьте новый токен", "Enter a new token", "Вставте новий токен")
                         : CatalogLanguage.text("Вставьте новый ключ", "Enter a new key", "Вставте новий ключ")
        }
        return token ? CatalogLanguage.text("API-токен", "API token", "API-токен")
                     : CatalogLanguage.text("API-ключ", "API key", "API-ключ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "key")
                .foregroundStyle(AppTheme.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Group {
                if revealed {
                    TextField("", text: $text, prompt: Text(verbatim: placeholder))
                } else {
                    SecureField("", text: $text, prompt: Text(verbatim: placeholder))
                }
            }
            .font(.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .privacySensitive()
            .accessibilityLabel(Text(verbatim: placeholder))
            Button { revealed.toggle() } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(text.isEmpty)
            .accessibilityLabel(revealed
                ? CatalogLanguage.text("Скрыть ключ", "Hide key", "Приховати ключ")
                : CatalogLanguage.text("Показать ключ", "Show key", "Показати ключ"))
        }
        .frame(minHeight: 44)
        .onChange(of: text) { next in if next.isEmpty { revealed = false } }
        .onChange(of: phase) { next in if next != .active { revealed = false } }
        .onDisappear { revealed = false }
    }
}

struct IntegrationCredentialTextField: View {
    let title: String
    let symbol: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(AppTheme.accent)
                .frame(width: 24).accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(verbatim: title))
                .font(.body).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel(Text(verbatim: title))
        }.frame(minHeight: 44)
    }
}

struct IntegrationCredentialActionLabel: View {
    let title: String
    var busy = false
    var body: some View {
        HStack(spacing: 8) {
            if busy { ProgressView().controlSize(.small) }
            Text(verbatim: busy ? CatalogLanguage.text("Подождите…", "Please wait…", "Зачекайте…") : title)
                .font(.body.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 32)
    }
    static func connect(saved: Bool = false, token: Bool = false) -> String {
        if saved {
            return token ? CatalogLanguage.text("Обновить токен", "Update token", "Оновити токен")
                         : CatalogLanguage.text("Обновить ключ", "Update key", "Оновити ключ")
        }
        return CatalogLanguage.text("Подключить", "Connect", "Підключити")
    }
    static var save: String { CatalogLanguage.text("Сохранить ключ", "Save key", "Зберегти ключ") }
}

struct IntegrationCredentialHint: View {
    enum Storage: Equatable {
        case device, server, deviceAndServer, noKey
        var text: String {
            switch self {
            case .device:
                return CatalogLanguage.text("Хранение: Keychain на iPhone.", "Storage: iPhone Keychain.", "Зберігання: Keychain на iPhone.")
            case .server:
                return CatalogLanguage.text("Хранение: ваш сервер.", "Storage: your server.", "Зберігання: ваш сервер.")
            case .deviceAndServer:
                return CatalogLanguage.text("Хранение: Keychain и сервер OpenCode для текстовых моделей при подключении.", "Storage: Keychain and the OpenCode server for text models when connected.", "Зберігання: Keychain і сервер OpenCode для текстових моделей при підключенні.")
            case .noKey:
                return CatalogLanguage.text("API-ключ не требуется.", "No API key required.", "API-ключ не потрібен.")
            }
        }
    }
    let storage: Storage
    var note: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(storage.text, systemImage: storage == .noKey ? "info.circle" : "lock.shield")
                .font(.caption.weight(.semibold))
            if !note.isEmpty { Text(verbatim: note).font(.caption).fixedSize(horizontal: false, vertical: true) }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct IntegrationCredentialStatus: View {
    let configured: Bool
    var body: some View {
        Label(configured ? CatalogLanguage.text("Ключ сохранён", "Credential saved", "Ключ збережено")
                         : CatalogLanguage.text("Не настроено", "Not configured", "Не налаштовано"),
              systemImage: configured ? "checkmark.circle.fill" : "key")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(configured ? AppTheme.accentBright : .secondary)
    }
}

struct IntegrationDocumentationLink: View {
    let title: String
    let destination: URL
    var body: some View {
        Link(destination: destination) {
            Label(title, systemImage: "arrow.up.right.square")
                .foregroundStyle(AppTheme.accent)
        }
    }
}
