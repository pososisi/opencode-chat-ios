import SwiftUI

/// A local, anchored menu: no full-screen material or dimming layer.
private struct ComposerAttachmentAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct ComposerAttachmentAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var enabled = true
    let perform: () -> Void
}

struct ComposerAttachmentButton: View {
    @Binding var presented: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) { presented.toggle() }
        } label: {
            ChatComposerGlyph(symbol: "plus")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: CatalogLanguage.text("Прикрепить файл или команду", "Add attachment or command", "Прикріпити файл або команду")))
        .anchorPreference(key: ComposerAttachmentAnchor.self, value: .bounds) { $0 }
    }
}

private struct ComposerAttachmentCard: View {
    let attachments: [ComposerAttachmentAction]
    let commands: [ComposerAttachmentAction]
    let choose: (ComposerAttachmentAction) -> Void
    @Binding var commandsExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func row(_ action: ComposerAttachmentAction) -> some View {
        Button { choose(action) } label: {
            HStack(spacing: 13) {
                Image(systemName: action.symbol).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(AppTheme.accent).frame(width: 26)
                Text(verbatim: action.title).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 17).padding(.vertical, 12)
            .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!action.enabled).opacity(action.enabled ? 1 : 0.48)
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(attachments) { row($0) }
            Divider().padding(.horizontal, 15).padding(.vertical, 4)
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { commandsExpanded.toggle() }
            } label: {
                HStack(spacing: 13) {
                    Image(systemName: "command").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(AppTheme.accent).frame(width: 26)
                    Text(verbatim: CatalogLanguage.text("Команды", "Commands", "Команди"))
                        .font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                    Spacer(minLength: 0)
                    Image(systemName: commandsExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 17).padding(.vertical, 12).frame(minHeight: 44)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if commandsExpanded { ForEach(commands) { row($0) } }
        }
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(AppTheme.chatBackground)
                .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(AppTheme.cardBackground) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(AppTheme.glassStroke, lineWidth: 0.8)
        }
        // The vignette follows the actual bounds, not the chat screen.
        .shadow(color: .black.opacity(0.48), radius: 16, x: 0, y: 5)
        .shadow(color: .black.opacity(0.23), radius: 32, x: 0, y: 0)
    }
}

extension View {
    func composerAttachmentPopup(presented: Binding<Bool>,
                                 attachments: [ComposerAttachmentAction],
                                 commands: [ComposerAttachmentAction]) -> some View {
        modifier(ComposerAttachmentPopupModifier(presented: presented, attachments: attachments, commands: commands))
    }
}

private struct ComposerAttachmentPopupModifier: ViewModifier {
    @Binding var presented: Bool
    let attachments: [ComposerAttachmentAction]
    let commands: [ComposerAttachmentAction]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var commandsExpanded = false

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ComposerAttachmentAnchor.self) { anchor in
            GeometryReader { geometry in
                if presented, let anchor {
                    let bounds = geometry[anchor]
                    let width = min(268, max(1, geometry.size.width - 24))
                    let x = max(12, min(bounds.minX, geometry.size.width - width - 12))
                    let height = max(1, bounds.minY - 8)
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { dismiss() }.accessibilityHidden(true)
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            ViewThatFits(in: .vertical) {
                                card.fixedSize(horizontal: false, vertical: true)
                                ScrollView { card }.scrollIndicators(.hidden)
                            }
                        }
                        .frame(width: width, height: height, alignment: .bottom)
                        .offset(x: x, y: 0)
                        .transition(reduceMotion ? .opacity : .offset(y: 12).combined(with: .opacity))
                    }
                }
            }
            .allowsHitTesting(presented && anchor != nil)
        }
        .onChange(of: presented) { value in if !value { commandsExpanded = false } }
        .onDisappear { presented = false; commandsExpanded = false }
    }

    private var card: some View {
        ComposerAttachmentCard(attachments: attachments, commands: commands, choose: { action in
            guard action.enabled else { return }
            dismiss()
            action.perform()
        }, commandsExpanded: $commandsExpanded)
    }

    private func dismiss() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { presented = false }
    }
}
