import SwiftUI
import UIKit

struct WorkspaceTabLabel: View {
    var body: some View {
        Label {
            Text(verbatim: "Workspace")
        } icon: {
            Image(systemName: "folder.badge.gearshape")
        }
    }
}

struct WorkspaceSections<Files: View, Console: View>: View {
    private enum Section: Hashable { case files, terminal }

    private let files: Files
    private let terminal: Console
    @State private var section: Section = .files

    init(@ViewBuilder files: () -> Files, @ViewBuilder terminal: () -> Console) {
        self.files = files()
        self.terminal = terminal()
    }

    var body: some View {
        ZStack {
            // Both sections stay mounted. The views own their directory, editor
            // and terminal polling state; toggling the selector never resets or
            // cancels them. Each navigation stack has independent toolbar items.
            panel(files, for: .files)
            panel(terminal, for: .terminal)
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .onChange(of: section) { _ in
            // The invisible input/search field must not retain keyboard focus.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
        }
    }

    private func panel<Content: View>(_ content: Content, for panelSection: Section) -> some View {
        NavigationStack {
            content
                .navigationTitle(Text(verbatim: "Workspace"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Picker("Рабочее пространство", selection: $section) {
                            Text("Файлы").tag(Section.files)
                            Text("Терминал").tag(Section.terminal)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 186)
                    }
                }
        }
        .opacity(section == panelSection ? 1 : 0)
        .allowsHitTesting(section == panelSection)
        .accessibilityHidden(section != panelSection)
        .zIndex(section == panelSection ? 1 : 0)
    }
}
