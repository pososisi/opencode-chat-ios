import SwiftUI

struct ProjectPickerPanel<Content: View>: View {
    var canCreate: Bool = true
    let create: () -> Void
    private let content: Content

    init(canCreate: Bool = true, create: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.canCreate = canCreate
        self.create = create
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: create) {
                Label("Новый проект", systemImage: "folder.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }.buttonStyle(.plain).disabled(!canCreate)
            Divider().padding(.horizontal, 12)
            ScrollView {
                VStack(spacing: 0) { content }
            }
            .frame(maxHeight: 244)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .background(JuiceCardBackground(cornerRadius: 18))
    }
}

struct ProjectPickerRow: View {
    let name: String
    let path: String
    let selected: Bool
    var symbol = "folder"

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(AppTheme.accent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(path).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if selected {
                Image(systemName: "checkmark").foregroundStyle(AppTheme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
