import SwiftUI

/// The transcript owns this reference in @State without observing its
/// publications. Only the small overlay observes it; the actual source
/// button remains a stable view. A tap need not invalidate streaming history.
final class ComposerAttachmentPresentation: ObservableObject {
    @Published private(set) var presented = false
    @Published var commandsExpanded = false

    func toggle() {
        if !presented && commandsExpanded { commandsExpanded = false }
        presented.toggle()
    }
    func close() { if presented { presented = false } }
}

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
    let presentation: ComposerAttachmentPresentation
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button {
            withAnimation(attachmentMenuAnimation(reduceMotion: reduceMotion)) { presentation.toggle() }
        } label: {
            source
        }
        .buttonStyle(.plain)
        // Reserve and measure the actual button, never the available width
        // of the HStack or a transplanted overlay label.
        .frame(width: ComposerAttachmentGeometry.buttonDiameter, height: ComposerAttachmentGeometry.buttonDiameter)
        .fixedSize()
        .accessibilityLabel(Text(verbatim: attachmentMenuAccessibilityLabel))
        .anchorPreference(key: ComposerAttachmentAnchor.self, value: .bounds) {
            ComposerAttachmentAnchorValue(bounds: $0, enabled: enabled)
        }
    }

    private var glyph: some View {
        Image(systemName: "paperclip")
            .font(.system(size: 18, weight: .semibold))
            .accentActionForeground()
            .frame(width: ComposerAttachmentGeometry.buttonDiameter, height: ComposerAttachmentGeometry.buttonDiameter)
            .contentShape(Circle())
    }

    @ViewBuilder
    private var source: some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            if reduceMotion { glyph.glassEffect(.regular, in: Circle()) }
            else { glyph.glassEffect(.regular.interactive(), in: Circle()) }
        } else {
            glyph.background {
                if reduceTransparency {
                    Circle().fill(Color(uiColor: .secondarySystemBackground))
                } else {
                    Circle().fill(.regularMaterial)
                        .overlay { Circle().strokeBorder(AppTheme.glassStroke, lineWidth: 0.8) }
                }
            }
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
    func composerAttachmentPopup(presentation: ComposerAttachmentPresentation,
                                 attachments: @autoclosure @escaping () -> [ComposerAttachmentAction],
                                 commands: @autoclosure @escaping () -> [ComposerAttachmentAction]) -> some View {
        modifier(ComposerAttachmentPopupModifier(presentation: presentation, attachments: attachments, commands: commands))
    }
}

private struct ComposerAttachmentPopupModifier: ViewModifier {
    @ObservedObject var presentation: ComposerAttachmentPresentation
    // Lazy factories: camera checks, model/slot capabilities and localized
    // action closures are not evaluated on every closed-menu redraw.
    let attachments: () -> [ComposerAttachmentAction]
    let commands: () -> [ComposerAttachmentAction]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(ComposerAttachmentAnchor.self) { anchor in
                GeometryReader { geometry in
                    if let anchor, anchor.enabled {
                        let bounds = geometry[anchor.bounds]
                        let layout = ComposerAttachmentGeometry(viewport: geometry.size, source: bounds)
                        // The entire overlay scales around the real source
                        // center, not a corner of a potentially clamped menu.
                        let pivot = UnitPoint(x: layout.pivot.x, y: layout.pivot.y)
                        ZStack(alignment: .topLeading) {
                            if presentation.presented {
                                dismissSurface.transition(.identity)
                            }
                            if presentation.presented {
                                popupPlacement(width: layout.menuWidth, x: layout.menuX, height: layout.menuHeight) {
                                    menu
                                }
                                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                                .transition(reduceMotion ? .identity :
                                    .scale(scale: 0.04, anchor: pivot).combined(with: .opacity))
                            }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                    }
                }
                // No transplanted button or invisible hit target when closed.
                .allowsHitTesting(anchor?.enabled == true && presentation.presented)
                .onChange(of: anchor?.enabled == true) { available in
                    if !available { presentation.close() }
                }
                .animation(attachmentMenuAnimation(reduceMotion: reduceMotion), value: presentation.presented)
            }
            .onDisappear { presentation.close() }
    }

    @ViewBuilder
    private var menu: some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            nativeMenu
        } else {
            legacyMenu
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
        // Construct the action snapshot only once for both sizing choices.
        let rows = card
        return ViewThatFits(in: .vertical) {
            rows.fixedSize(horizontal: false, vertical: true)
            ScrollView { rows }.scrollIndicators(.hidden)
        }
        .clipShape(shape)
    }

    @available(iOS 26.0, *)
    private var nativeMenu: some View {
        menuContent
            .glassEffect(.regular, in: shape)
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
        ComposerAttachmentCard(attachments: attachments(), commands: presentation.commandsExpanded ? commands() : [],
                               choose: chooseCurrent, commandsExpanded: $presentation.commandsExpanded)
    }

    private func chooseCurrent(_ action: ComposerAttachmentAction) {
        guard presentation.presented, action.enabled else { return }
        // An upload, pending voice note or model change can happen while
        // the menu is open. Validate the actual current action factories
        // on tap; never execute the stale row closure after capability loss.
        let current = attachments().first { $0.id == action.id }
            ?? (presentation.commandsExpanded ? commands().first { $0.id == action.id } : nil)
        guard let current, current.enabled else { dismiss(); return }
        dismiss()
        current.perform()
    }

    private func dismiss() {
        withAnimation(attachmentMenuAnimation(reduceMotion: reduceMotion)) { presentation.close() }
    }
}

/// Scope animation to the composer panel and attachment IDs. Updating the
/// agent transcript or upload progress no longer animates the whole chat.
func composerAttachmentsAnimation(reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.88)
}

func composerAttachmentTransition(reduceMotion: Bool) -> AnyTransition {
    reduceMotion ? .identity : .scale(scale: 0.88, anchor: .bottomLeading).combined(with: .opacity)
}
