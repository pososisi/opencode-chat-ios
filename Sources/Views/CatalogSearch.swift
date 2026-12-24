import SwiftUI

struct CatalogQuery {
    private let terms: [String]

    init(_ query: String) {
        terms = Self.words(query)
    }

    var isEmpty: Bool { terms.isEmpty }

    func matches(_ fields: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        let words = fields.flatMap(Self.words)
        return terms.allSatisfy { term in
            if term.allSatisfy(\.isNumber) {
                return words.contains { $0.hasPrefix(term) }
            }
            return words.contains { $0.contains(term) }
        }
    }

    private static func words(_ value: String) -> [String] {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}

struct CatalogSearchRow: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        Section {
            CatalogSearchField(text: $text, placeholder: placeholder)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }
}

/// Can also be placed directly inside a catalog section after its heading.
struct CatalogSearchField: View {
    @Binding var text: String
    let placeholder: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { focused = false }
                .foregroundStyle(AppTheme.primaryInk)
                .tint(AppTheme.accent)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.horizontal, 15)
        .frame(minHeight: 46)
        .background(AppTheme.controlFill, in: Capsule())
        .overlay { Capsule().strokeBorder(AppTheme.glassStroke, lineWidth: 0.6) }
    }
}
