import SwiftUI
import UIKit

struct CodexFiles: View {
    @EnvironmentObject private var api: CodexGateway
    let path: String
    @State private var chosenRoot: String?
    private var root: String { chosenRoot ?? path }
    private var permittedRoot: String { (api.cwd as NSString).standardizingPath }
    private var canGoUp: Bool {
        let current = (root as NSString).standardizingPath
        let prefix = permittedRoot.hasSuffix("/") ? permittedRoot : permittedRoot + "/"
        return !permittedRoot.isEmpty && current != permittedRoot && current.hasPrefix(prefix)
    }
    private var rootBack: (() -> Void)? {
        guard canGoUp else { return nil }
        return { chosenRoot = (root as NSString).deletingLastPathComponent }
    }

    private func absolute(_ relative: String) throws -> String {
        guard root.hasPrefix("/"), !relative.hasPrefix("/"),
              !relative.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !relative.contains("\0") else { throw WorkspaceError.invalidPath }
        return relative.isEmpty ? root : (root as NSString).appendingPathComponent(relative)
    }

    var body: some View {
        WorkspaceBrowser(root: root, title: (root as NSString).lastPathComponent,
                         list: { relative in
                             let entries = try await api.workspaceDirectory(path: absolute(relative))
                             return entries.compactMap { entry in
                                 guard let name = (entry["fileName"] ?? entry["name"]) as? String,
                                       !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                                       entry["isDirectory"] as? Bool == true || entry["isFile"] as? Bool != false else { return nil }
                                 let child = relative.isEmpty ? name : (relative as NSString).appendingPathComponent(name)
                                 return WorkspaceEntry(path: child, isDirectory: entry["isDirectory"] as? Bool == true,
                                                       size: entry["size"] as? Int)
                             }
                         },
                         read: { relative in
                             let result = try await api.workspaceRead(path: absolute(relative))
                             guard let encoded = result["dataBase64"] as? String, let data = Data(base64Encoded: encoded)
                             else { throw WorkspaceError.unavailable }
                             return WorkspaceSnapshot(data: data, modifiedAt: result["modifiedAt"] as? Double, writable: api.workspaceToolsSupported && result["modifiedAt"] is NSNumber)
                         },
                         write: { relative, original, data in
                             guard api.workspaceToolsSupported, let modifiedAt = original.modifiedAt else { throw WorkspaceError.upgradeRequired }
                             let result = try await api.call("workspace/write", ["path": try absolute(relative),
                                                                                "dataBase64": data.base64EncodedString(),
                                                                                "modifiedAt": modifiedAt])
                             return WorkspaceSnapshot(data: data, modifiedAt: result["modifiedAt"] as? Double)
                         },
                         create: { relative, directory in
                             guard api.workspaceToolsSupported else { throw WorkspaceError.upgradeRequired }
                             let target = try absolute(relative)
                             if directory {
                                 _ = try await api.call("workspace/createDirectory", ["path": target])
                             } else {
                                 _ = try await api.call("workspace/write", ["path": target, "dataBase64": "", "create": true])
                             }
                         },
                         creationAvailable: api.workspaceToolsSupported,
                         onRootBack: rootBack)
        .id(root)
        .onChange(of: path) { _ in chosenRoot = nil }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Menu {
                    // In Codex/Claude/Hermes the permitted workspace root is
                    // also the directory where projects are created. Do not
                    // offer `/` or duplicate two identical destinations.
                    Button { chosenRoot = permittedRoot } label: {
                        Label("Папка проектов", systemImage: root == permittedRoot ? "checkmark" : "folder")
                    }.disabled(permittedRoot.isEmpty)
                } label: { Image(systemName: "folder.badge.gearshape") }
                .accessibilityLabel("Выбрать папку")
            }
        }
    }
}

struct CodexConsole: View {
    let directory: String
    @EnvironmentObject private var api: CodexGateway

    var body: some View {
        TerminalTabView(codex: api, projectDirectory: directory, embedsNavigation: false)
    }
}
