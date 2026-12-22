import SwiftUI
import UIKit

struct CodexFiles: View {
    @EnvironmentObject private var api: CodexGateway
    let path: String

    private func absolute(_ relative: String) throws -> String {
        guard path.hasPrefix("/"), !relative.hasPrefix("/"),
              !relative.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !relative.contains("\0") else { throw WorkspaceError.invalidPath }
        return relative.isEmpty ? path : (path as NSString).appendingPathComponent(relative)
    }

    var body: some View {
        WorkspaceBrowser(root: path, title: (path as NSString).lastPathComponent,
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
                         creationAvailable: api.workspaceToolsSupported)
        .id(path)
    }
}

struct CodexConsole: View {
    let directory: String
    @EnvironmentObject private var api: CodexGateway

    var body: some View {
        TerminalTabView(codex: api, projectDirectory: directory, embedsNavigation: false)
    }
}
