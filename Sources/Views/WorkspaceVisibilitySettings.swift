import SwiftUI

/// One device-wide preference, intentionally independent of engine profiles.
enum WorkspaceVisibilityPreference {
    static let disabledKey = "opened.workspace.disabled"

    /// The remaining tabs keep their original route IDs. A hidden Workspace
    /// can never be selected by a stale binding or a programmatic route.
    static func visibleSelection(_ selection: Int, disabled: Bool) -> Int {
        disabled && selection == 2 ? 0 : selection
    }
}

struct WorkspaceSettingsRow: View {
    var body: some View {
        NavigationLink {
            WorkspaceVisibilitySettings()
        } label: {
            SettingsRow(title: CatalogLanguage.text("Интерфейс", "Interface", "Інтерфейс"), subtitle: "", symbol: "folder.badge.gearshape")
        }
    }
}

struct WorkspaceVisibilitySettings: View {
    @AppStorage(WorkspaceVisibilityPreference.disabledKey) private var workspaceDisabled = false

    var body: some View {
        List {
            Section {
                Toggle(isOn: $workspaceDisabled) {
                    Text(verbatim: CatalogLanguage.text("Отключить Workspace", "Disable Workspace", "Вимкнути Workspace"))
                }
                .tint(AppTheme.accent)
            }.listRowBackground(AppTheme.cardBackground)
        }
        .settingsSurface()
        .navigationTitle(Text(verbatim: CatalogLanguage.text("Интерфейс", "Interface", "Інтерфейс")))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Both engine shells use exactly the same tab visibility and route policy.
/// Modern SwiftUI's native Tab.hidden preserves the hidden tab's view state
/// unlike conditionally removing its entire view. On iOS 16/17 the older
/// TabView API must remove the tab; its view-local state may reset, but this
/// preference never deletes files or interrupts server processes.
struct WorkspaceAwareTabView<Chats: View, Workspace: View, Settings: View>: View {
    @AppStorage(WorkspaceVisibilityPreference.disabledKey) private var workspaceDisabled = false
    @Binding var selection: Int
    @ViewBuilder let chats: () -> Chats
    @ViewBuilder let workspace: () -> Workspace
    @ViewBuilder let settings: () -> Settings

    private var activeSelection: Int {
        WorkspaceVisibilityPreference.visibleSelection(selection, disabled: workspaceDisabled)
    }

    private var visibleBinding: Binding<Int> {
        Binding(get: { activeSelection }, set: {
            selection = WorkspaceVisibilityPreference.visibleSelection($0, disabled: workspaceDisabled)
        })
    }

    private func normalizeSelection() {
        if selection != activeSelection { selection = activeSelection }
    }

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                TabView(selection: visibleBinding) {
                    Tab(value: 0) {
                        chats().modifier(TabContentFade(index: 0, selection: activeSelection))
                    } label: {
                        Label("Чаты", systemImage: "bubble.left.and.bubble.right").symbolVariant(.fill)
                    }
                    Tab(value: 2) {
                        workspace().modifier(TabContentFade(index: 2, selection: activeSelection))
                    } label: {
                        WorkspaceTabLabel()
                    }
                    .hidden(workspaceDisabled)
                    Tab(value: 4) {
                        settings().modifier(TabContentFade(index: 4, selection: activeSelection))
                    } label: {
                        Label("Настройки", systemImage: "gearshape").symbolVariant(.fill)
                    }
                }
            } else {
                TabView(selection: visibleBinding) {
                    chats().modifier(TabContentFade(index: 0, selection: activeSelection))
                        .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right").symbolVariant(.fill) }
                        .tag(0)
                    if !workspaceDisabled {
                        workspace().modifier(TabContentFade(index: 2, selection: activeSelection))
                            .tabItem { WorkspaceTabLabel() }
                            .tag(2)
                    }
                    settings().modifier(TabContentFade(index: 4, selection: activeSelection))
                        .tabItem { Label("Настройки", systemImage: "gearshape").symbolVariant(.fill) }
                        .tag(4)
                }
            }
        }
        .onAppear { normalizeSelection() }
        .onChange(of: workspaceDisabled) { _ in normalizeSelection() }
        .onChange(of: selection) { _ in normalizeSelection() }
    }
}
