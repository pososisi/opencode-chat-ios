import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ProjectFilesView: View {
    let project: Project
    let onAskAgent: (PromptAttachment) -> Void
    @EnvironmentObject private var store: AppStore

    var body: some View {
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
