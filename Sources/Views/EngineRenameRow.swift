import SwiftUI

struct EngineRenameRow: View {
    @ObservedObject private var engines = EngineRegistry.shared
    let profileID: UUID
    @State private var editing = false
    @State private var draft = ""

    private var profile: EngineProfile? {
        engines.entries.profiles.first { $0.id == profileID }
    }

    private var label: String {
        CatalogLanguage.text("Название сервера", "Server name", "Назва сервера")
    }

    private var title: String {
        CatalogLanguage.text("Переименовать сервер", "Rename server", "Перейменувати сервер")
    }

    var body: some View {
        if let profile {
            Button {
                draft = profile.name
                editing = true
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: label)
                            .foregroundStyle(AppTheme.primaryInk)
                        Text(verbatim: profile.name)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "pencil")
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.accent)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: profile.name))
            .alert(Text(verbatim: title), isPresented: $editing) {
                TextField(L10n.text("Название"), text: $draft)
                    .textInputAutocapitalization(.words)
                Button("Сохранить") { engines.rename(profileID, name: draft) }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Отмена", role: .cancel) {}
            }
        }
    }
}
