import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, uk, ru

    static let storageKey = "opened.language"
    var id: String { rawValue }

    var code: String {
        if self != .system { return rawValue }
        let preferred = Locale.preferredLanguages.first ?? "en"
        return Self.code(for: Locale(identifier: preferred))
    }

    static func code(for locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier ?? "en"
        return ["en", "uk", "ru"].contains(language) ? language : "en"
    }

    var locale: Locale { Locale(identifier: code) }
    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "system") ?? .system
    }

    var title: String {
        switch self {
        case .system: return L10n.text("Как в системе")
        case .en: return "English"
        case .uk: return "Українська"
        case .ru: return "Русский"
        }
    }
}

enum L10n {
    static var locale: Locale { AppLanguage.current.locale }

    private static let catalog: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "AppLocalization", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let translations = try? JSONDecoder().decode([String: [String: String]].self, from: data)
        else { return [:] }
        return translations
    }()

    static func text(_ key: String, locale: Locale = L10n.locale) -> String {
        let code = AppLanguage.code(for: locale)
        if let value = catalog[code]?[key] { return value }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("\(code).lproj", isDirectory: true),
              let bundle = Bundle(url: url) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func error(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return text("Время ожидания ответа истекло.")
            case NSURLErrorNotConnectedToInternet: return text("Нет подключения к интернету.")
            case NSURLErrorNetworkConnectionLost: return text("Сетевое соединение потеряно.")
            case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost:
                return text("Не удалось подключиться к серверу.")
            case NSURLErrorCancelled: return text("Запрос отменён.")
            default: break
            }
        }
        return diagnostic(error.localizedDescription)
    }

    static func diagnostic(_ message: String) -> String {
        // Foundation's errors may follow the device language rather than the
        // language selected in Opened Chat. Normalize exact known phrases.
        let normalized = message.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Responses API upstream returned HTTP ", "Configured HTTPS proxy refused pinned public destination: HTTP "] {
            if normalized.hasPrefix(prefix),
               let code = Int64(normalized.dropFirst(prefix.count)), (100...599).contains(code) {
                return format(prefix + "%lld", code)
            }
        }
        switch normalized {
        case "Превышен лимит времени на запрос.", "The request timed out.", "Перевищено час очікування запиту.":
            return text("Время ожидания ответа истекло.")
        default: break
        }
        let whole = text(message)
        if whole != message { return whole }
        return message.components(separatedBy: "\n").map { text($0) }.joined(separator: "\n")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(locale))
    }
}

struct LanguageSettingsRow: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.locale) private var locale
    @AppStorage(AppLanguage.storageKey) private var selection = AppLanguage.system.rawValue

    var body: some View {
        let _ = paletteRevision
        NavigationLink {
            List {
                ForEach(AppLanguage.allCases) { language in
                    Button {
                        selection = language.rawValue
                    } label: {
                        HStack {
                            Text(verbatim: language == .system ? L10n.text("Как в системе", locale: locale) : language.title).foregroundStyle(.primary)
                            Spacer()
                            if selection == language.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(AppTheme.accent)
                            }
                        }
                    }
                    .accessibilityAddTraits(selection == language.rawValue ? .isSelected : [])
                    .listRowBackground(AppTheme.cardBackground)
                }
            }
            .settingsSurface()
            .navigationTitle(Text("Язык"))
        } label: {
            SettingsRow(title: "Язык", subtitle: selection == AppLanguage.system.rawValue ? L10n.text("Как в системе", locale: locale) : (AppLanguage(rawValue: selection) ?? .system).title, symbol: "globe")
        }
    }
}
