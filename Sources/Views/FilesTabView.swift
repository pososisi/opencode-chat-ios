import SwiftUI
import UniformTypeIdentifiers

struct FilesTabView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var router = AppRouter.shared
    @AppStorage("openedchat.selected.project") private var selectedProjectID = ""

    private var project: Project? {
        store.visibleProjects.first(where: { $0.id == selectedProjectID }) ?? store.visibleProjects.first
    }

    var body: some View {
        NavigationStack {
            if let project {
                ProjectFilesView(project: project) { attachment in
                    router.openChat(project: project, attachment: attachment)
                }.id(project.id + ":" + project.canonical)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "folder").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Нет проекта").font(.headline)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppBackdrop())
                    .navigationTitle(Text("Файлы"))
            }
        }
    }
}

struct FileSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}
