import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, uk, ru

    static let storageKey = "opened.language"
    var id: String { rawValue }

    var code: String {
        if self != .system { return rawValue }
        let preferred = Locale.preferredLanguages.first ?? "en"
        return ["ru", "uk", "en"].first { preferred == $0 || preferred.hasPrefix($0 + "-") } ?? "en"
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

    // Dynamic UI strings use the same resource catalogue as SwiftUI literals.
    // User content, model IDs, project paths and server commands are not translated.
    static func text(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: AppLanguage.current.code, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(locale))
    }
}

struct LanguageSettingsRow: View {
    @AppStorage(AppLanguage.storageKey) private var selection = AppLanguage.system.rawValue

    var body: some View {
        NavigationLink {
            List {
                ForEach(AppLanguage.allCases) { language in
                    Button {
                        selection = language.rawValue
                    } label: {
                        HStack {
                            Text(verbatim: language.title).foregroundStyle(.primary)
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
            .navigationTitle("Язык")
        } label: {
            SettingsRow(title: "Язык", subtitle: (AppLanguage(rawValue: selection) ?? .system).title, symbol: "globe")
        }
    }
}
