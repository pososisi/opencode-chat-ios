import SwiftUI
import UIKit

struct CodexFiles: View {
    @EnvironmentObject private var api: CodexGateway
    let path: String
    @State private var chosenRoot: String?
    @State private var fullAccess = false
    @State private var requestedRoot = "/"
    @State private var showServerConfirmation = false
    private var root: String { chosenRoot ?? path }
    private var permittedRoot: String { (api.cwd as NSString).standardizingPath }
    private var canGoUp: Bool {
        if api.fullServerBrowsingSupported { return root != "/" && root.hasPrefix("/") }
        let current = (root as NSString).standardizingPath
        let prefix = permittedRoot.hasSuffix("/") ? permittedRoot : permittedRoot + "/"
        return !permittedRoot.isEmpty && current != permittedRoot && current.hasPrefix(prefix)
    }
    private var rootBack: (() -> Void)? {
        guard canGoUp else { return nil }
        return {
            let parent = (root as NSString).deletingLastPathComponent
            let target = parent.isEmpty ? "/" : parent
            if fullAccess || target == permittedRoot || target.hasPrefix(permittedRoot + "/") { chosenRoot = target }
            else { requestServerAccess(target) }
        }
    }

    private func absolute(_ relative: String) throws -> String {
        guard root.hasPrefix("/"), !relative.hasPrefix("/"),
              !relative.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !relative.contains("\0") else { throw WorkspaceError.invalidPath }
        return relative.isEmpty ? root : (root as NSString).appendingPathComponent(relative)
    }

    private func requestServerAccess(_ path: String) {
        if fullAccess { chosenRoot = path }
        else { requestedRoot = path; showServerConfirmation = true }
    }

    var body: some View {
        WorkspaceBrowser(root: root, title: root == "/" ? L10n.text("Корень сервера") : (root as NSString).lastPathComponent,
                         list: { relative in
                             let entries = try await api.workspaceDirectory(path: absolute(relative), fullAccess: fullAccess)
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
                             let result = try await api.workspaceRead(path: absolute(relative), fullAccess: fullAccess)
                             guard let encoded = result["dataBase64"] as? String, let data = Data(base64Encoded: encoded)
                             else { throw WorkspaceError.unavailable }
                             return WorkspaceSnapshot(data: data, modifiedAt: result["modifiedAt"] as? Double, writable: api.workspaceToolsSupported && result["modifiedAt"] is NSNumber)
                         },
                         write: { relative, original, data in
                             guard api.workspaceToolsSupported, let modifiedAt = original.modifiedAt else { throw WorkspaceError.upgradeRequired }
                             let result = try await api.call("workspace/write", ["path": try absolute(relative),
                                                                                "dataBase64": data.base64EncodedString(),
                                                                                "modifiedAt": modifiedAt, "fullAccess": fullAccess])
                             return WorkspaceSnapshot(data: data, modifiedAt: result["modifiedAt"] as? Double)
                         },
                         create: { relative, directory in
                             guard api.workspaceToolsSupported else { throw WorkspaceError.upgradeRequired }
                             let target = try absolute(relative)
                             if directory {
                                 _ = try await api.call("workspace/createDirectory", ["path": target, "fullAccess": fullAccess])
                             } else {
                                 _ = try await api.call("workspace/write", ["path": target, "dataBase64": "", "create": true, "fullAccess": fullAccess])
                             }
                         },
                         creationAvailable: api.workspaceToolsSupported,
                         onRootBack: rootBack)
        .id(root + (fullAccess ? ":server" : ":project"))
        .onChange(of: path) { _ in chosenRoot = nil; fullAccess = false }
        .alert("Полный доступ к файлам сервера?", isPresented: $showServerConfirmation) {
            Button("Открыть") { fullAccess = true; chosenRoot = requestedRoot }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Вне проекта могут находиться конфиденциальные файлы. Режим полного доступа не передаёт файлы агенту.")
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Menu {
                    Button { fullAccess = false; chosenRoot = permittedRoot } label: {
                        Label("Папка проектов", systemImage: root == permittedRoot ? "checkmark" : "folder")
                    }.disabled(permittedRoot.isEmpty)
                    if api.fullServerBrowsingSupported {
                        Button { requestServerAccess("/") } label: {
                            Label("Корень сервера", systemImage: root == "/" ? "checkmark" : "server.rack")
                        }
                    }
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
