import SwiftUI

/// A local, anchored menu: no full-screen material or dimming layer.
private struct ComposerAttachmentAnchorValue {
    let bounds: Anchor<CGRect>
    let enabled: Bool
}

private struct ComposerAttachmentAnchor: PreferenceKey {
    static var defaultValue: ComposerAttachmentAnchorValue? { nil }
    static func reduce(value: inout ComposerAttachmentAnchorValue?, nextValue: () -> ComposerAttachmentAnchorValue?) {
        value = nextValue() ?? value
    }
}

/// Only the owning popup replaces the original button with its glass source.
/// Leave standalone attachment buttons and accessibility fallbacks intact.
private struct ComposerAttachmentGlassAnchorKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var composerAttachmentGlassAnchor: Bool {
        get { self[ComposerAttachmentGlassAnchorKey.self] }
        set { self[ComposerAttachmentGlassAnchorKey.self] = newValue }
    }
}

private func attachmentMenuAnimation(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)
}

private var attachmentMenuAccessibilityLabel: String {
    CatalogLanguage.text("Прикрепить файл или команду", "Add attachment or command", "Прикріпити файл або команду")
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
    @Environment(\.composerAttachmentGlassAnchor) private var glassAnchor
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Group {
            if glassAnchor {
                // Reserve the original 40pt button geometry. The real,
                // accessible button is in the same GlassEffectContainer as
                // the popup, not nested inside the composer's own glass pill.
                Color.clear.frame(width: 40, height: 40)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                Button {
                    withAnimation(attachmentMenuAnimation(reduceMotion: reduceMotion)) { presented.toggle() }
                } label: {
                    ChatComposerGlyph(symbol: "plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: attachmentMenuAccessibilityLabel))
            }
        }
        .anchorPreference(key: ComposerAttachmentAnchor.self, value: .bounds) {
            ComposerAttachmentAnchorValue(bounds: $0, enabled: enabled)
        }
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var glassNamespace
    @State private var commandsExpanded = false

    private var usesGlassAnchor: Bool {
        if #available(iOS 26.0, *) { return !reduceTransparency }
        return false
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.composerAttachmentGlassAnchor, usesGlassAnchor)
            .overlayPreferenceValue(ComposerAttachmentAnchor.self) { anchor in
                GeometryReader { geometry in
                    if let anchor {
                        let bounds = geometry[anchor.bounds]
                        let width = min(268, max(1, geometry.size.width - 24))
                        let x = max(12, min(bounds.minX, geometry.size.width - width - 12))
                        let height = max(1, bounds.minY - 8)
                        if #available(iOS 26.0, *), usesGlassAnchor {
                            nativeOverlay(bounds: bounds, enabled: anchor.enabled,
                                          width: width, x: x, height: height)
                        } else {
                            ZStack(alignment: .topLeading) {
                                if presented {
                                    dismissSurface
                                    popupPlacement(width: width, x: x, height: height) {
                                        legacyMenu
                                    }
                                    .transition(reduceMotion ? .identity :
                                        .scale(scale: 0.08, anchor: .bottomLeading).combined(with: .opacity))
                                }
                            }
                        }
                    }
                }
                // A closed native overlay has only the actual attachment
                // button as a hit target. No invisible screen-wide overlay.
                .allowsHitTesting(anchor != nil && (usesGlassAnchor || presented))
                .animation(attachmentMenuAnimation(reduceMotion: reduceMotion), value: presented)
            }
            .onChange(of: presented) { value in if value { commandsExpanded = false } }
            .onDisappear { presented = false; commandsExpanded = false }
    }

    @available(iOS 26.0, *)
    private func nativeOverlay(bounds: CGRect, enabled: Bool,
                               width: CGFloat, x: CGFloat, height: CGFloat) -> some View {
        // The two nearby shapes live in their own container; other glass
        // controls and the composer's pill stay outside it. The 8pt gap is
        // below the container's spacing, so the new shape grows from the
        // actual attachment button and returns to it when dismissed.
        GlassEffectContainer(spacing: 12) {
            ZStack(alignment: .topLeading) {
                if presented {
                    dismissSurface
                    popupPlacement(width: width, x: x, height: height) {
                        nativeMenu
                    }
                }
                Button {
                    if !presented { commandsExpanded = false }
                    withAnimation(attachmentMenuAnimation(reduceMotion: reduceMotion)) { presented.toggle() }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .accentActionForeground()
                        .frame(width: bounds.width, height: bounds.height)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: Circle())
                        .glassEffectID("attachment-button", in: glassNamespace)
                        .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
                }
                .buttonStyle(.plain)
                .disabled(!enabled && !presented)
                .accessibilityLabel(Text(verbatim: attachmentMenuAccessibilityLabel))
                .position(x: bounds.midX, y: bounds.midY)
            }
        }
    }

    private var dismissSurface: some View {
        Color.clear.contentShape(Rectangle())
            .onTapGesture { dismiss() }.accessibilityHidden(true)
    }

    private func popupPlacement<Menu: View>(width: CGFloat, x: CGFloat, height: CGFloat,
                                             @ViewBuilder menu: () -> Menu) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            menu()
        }
        .frame(width: width, height: height, alignment: .bottom)
        .offset(x: x, y: 0)
    }

    // The glass wraps the visible, bounded scroll viewport rather than the
    // whole list, keeping the material and its corners stationary on scroll.
    private var menuContent: some View {
        ViewThatFits(in: .vertical) {
            card.fixedSize(horizontal: false, vertical: true)
            ScrollView { card }.scrollIndicators(.hidden)
        }
        .clipShape(shape)
    }

    @available(iOS 26.0, *)
    private var nativeMenu: some View {
        menuContent
            .glassEffect(.regular, in: shape)
            .glassEffectID("attachment-menu", in: glassNamespace)
            .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
            // The vignette follows the actual bounds, not the chat screen.
            .shadow(color: .black.opacity(0.32), radius: 16, x: 0, y: 5)
            .shadow(color: .black.opacity(0.16), radius: 32, x: 0, y: 0)
    }

    private var legacyMenu: some View {
        menuContent
            .background {
                if reduceTransparency {
                    shape.fill(Color(uiColor: .secondarySystemBackground))
                } else {
                    shape.fill(.regularMaterial)
                        .overlay { shape.fill(AppTheme.glassTint) }
                }
            }
            .overlay { shape.strokeBorder(AppTheme.glassStroke, lineWidth: 0.8) }
            .shadow(color: .black.opacity(0.32), radius: 16, x: 0, y: 5)
            .shadow(color: .black.opacity(0.16), radius: 32, x: 0, y: 0)
    }

    private var card: some View {
        ComposerAttachmentCard(attachments: attachments, commands: commands, choose: { action in
            guard action.enabled else { return }
            dismiss()
            action.perform()
        }, commandsExpanded: $commandsExpanded)
    }

    private func dismiss() {
        withAnimation(attachmentMenuAnimation(reduceMotion: reduceMotion)) { presented = false }
    }
}
