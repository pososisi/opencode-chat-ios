import SwiftUI

/// A native anchored picker keeps the chat list's row height, navigation title
/// and scroll position unchanged. The popover uses the width of its source card
/// on compact devices too, rather than expanding an animated row inside List.
struct ProjectPickerAnchor<Label: View, Content: View>: View {
    @Binding var expanded: Bool
    let label: Label
    let content: Content
    let onDismiss: () -> Void
    let scope: String
    @State private var cardWidth: CGFloat = 0
    @State private var presentedContent: Content?
    @State private var presentedWidth: CGFloat = 300

    init(expanded: Binding<Bool>, scope: String, onDismiss: @escaping () -> Void = {},
         @ViewBuilder label: () -> Label, @ViewBuilder content: () -> Content) {
        _expanded = expanded
        self.label = label()
        self.content = content()
        self.onDismiss = onDismiss
        self.scope = scope
    }

    var body: some View {
        Button {
            if expanded { expanded = false }
            else {
                // Preserve native popover identity and scroll position while
                // project inventory, status and chat list updates continue.
                presentedContent = content
                presentedWidth = cardWidth > 0 ? min(cardWidth, 420) : 300
                expanded = true
            }
        } label: { label }
            .buttonStyle(.plain)
            .accessibilityLabel("Выбрать проект")
            .accessibilityAddTraits(expanded ? .isSelected : [])
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: ProjectPickerWidth.self, value: geometry.size.width)
                }
            }
            .onPreferenceChange(ProjectPickerWidth.self) { if cardWidth != $0 { cardWidth = $0 } }
            .onChange(of: scope) { _ in expanded = false }
            .popover(isPresented: $expanded, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                if #available(iOS 16.4, *) {
                    presentedContent
                        .frame(width: presentedWidth)
                        .presentationCompactAdaptation(.popover)
                        .onDisappear { presentedContent = nil; onDismiss() }
                } else {
                    presentedContent.presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .onDisappear { presentedContent = nil; onDismiss() }
                }
            }
    }
}

/// Shared project card geometry for OpenCode and the other engines. Keep the
/// visual surface and tap target on the same continuous rounded outline.
extension View {
    func projectPickerCard() -> some View {
        self
            .padding(.horizontal, 12).padding(.vertical, 9)
            .projectPickerCardSurface()
    }

    func projectPickerCardSurface() -> some View {
        let radius: CGFloat = 24
        return self
            .background(JuiceCardBackground(cornerRadius: radius))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct ProjectPickerWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ProjectPickerPanel<Content: View>: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var canCreate: Bool = true
    let create: () -> Void
    private let rowCount: Int
    private let sectionCount: Int
    private let content: Content
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 56

    init(canCreate: Bool = true, rowCount: Int, sectionCount: Int = 0,
         create: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.canCreate = canCreate
        self.rowCount = rowCount
        self.sectionCount = sectionCount
        self.create = create
        self.content = content()
    }

    var body: some View {
        let _ = paletteRevision
        VStack(spacing: 0) {
            Button(action: create) {
                Label("Новый проект", systemImage: "folder.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }.buttonStyle(.plain).disabled(!canCreate)
            Divider().padding(.horizontal, 12)
            if rowCount <= 3 && sectionCount == 0 {
                VStack(spacing: 0) { content }
            } else {
                ScrollView {
                    VStack(spacing: 0) { content }
                }
                .scrollIndicators(.hidden)
                .frame(height: min(260, CGFloat(max(rowCount, 1)) * rowHeight + CGFloat(sectionCount) * 34))
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }
}

struct ProjectPickerRow: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let name: String
    let path: String
    let selected: Bool
    var symbol = "folder"

    var body: some View {
        let _ = paletteRevision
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(selected ? AppTheme.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
