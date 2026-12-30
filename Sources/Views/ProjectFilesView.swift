import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ProjectFilesView: View {
    let project: Project
    let onAskAgent: (PromptAttachment) -> Void
    var onRootBack: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore

    init(project: Project, onRootBack: (() -> Void)? = nil,
         onAskAgent: @escaping (PromptAttachment) -> Void) {
        self.project = project
        self.onRootBack = onRootBack
        self.onAskAgent = onAskAgent
    }

    var body: some View {
        let scope = store.workspaceImportScope
        WorkspaceBrowser(root: project.canonical, title: project.displayName,
                         list: { relative in
                             try await store.listWorkspaceFiles(project: project, path: relative).map {
                                 WorkspaceEntry(path: $0.path, isDirectory: $0.isDirectory, size: nil)
                             }
                         },
                         read: { relative in
                             WorkspaceSnapshot(data: try await store.readProjectFile(project: project, path: relative), modifiedAt: nil)
                         },
                         write: { relative, original, data in
                             try await store.saveWorkspaceFile(project: project, path: relative, previous: original.data, data: data)
                             return WorkspaceSnapshot(data: data, modifiedAt: nil)
                         },
                         create: { relative, directory in
                             try await store.createWorkspaceItem(project: project, path: relative, directory: directory)
                         },
                         ask: { entry, data in
                             let type = UTType(filenameExtension: (entry.name as NSString).pathExtension)
                             onAskAgent(PromptAttachment(name: entry.name, mimeType: type?.preferredMIMEType ?? "application/octet-stream", data: data))
                         }, onRootBack: onRootBack, trash: { entry in
                             try await store.trashWorkspaceItem(directory: project.canonical, path: entry.path, isDirectory: entry.isDirectory)
                         }, importScope: scope, importFile: { relative, reader, size, progress in
                             try await store.importWorkspaceFile(directory: project.canonical, path: relative, expectedScope: scope,
                                                                 reader: reader, size: size, progress: progress)
                         })
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
