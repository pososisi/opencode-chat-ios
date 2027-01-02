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
    private var permittedRoot: String { ServerWorkspaceAccess.absolutePath(api.cwd) ?? api.cwd }
    @State private var askDirectory = false
    @State private var directoryInput = ""
    @State private var showUpgrade = false
    @State private var checkingAccess = false
    @State private var accessEpoch = UUID()
    @State private var accessError: String?
    private var canGoUp: Bool { root != "/" && root.hasPrefix("/") }
    private var rootBack: (() -> Void)? {
        guard canGoUp else { return nil }
        return {
            let parent = (root as NSString).deletingLastPathComponent
            choosePath(parent.isEmpty ? "/" : parent)
        }
    }

    private func absolute(_ relative: String) throws -> String {
        guard root.hasPrefix("/"), !relative.hasPrefix("/"),
              !relative.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !relative.contains("\0") else { throw WorkspaceError.invalidPath }
        return relative.isEmpty ? root : (root as NSString).appendingPathComponent(relative)
    }

    private func choosePath(_ path: String) {
        guard let target = ServerWorkspaceAccess.absolutePath(path) else {
            accessError = CatalogLanguage.text("Укажите абсолютный путь", "Enter an absolute path", "Укажіть абсолютний шлях")
            return
        }
        requestedRoot = target
        if ServerWorkspaceAccess.contains(target, root: permittedRoot) {
            fullAccess = false; chosenRoot = target
        } else if fullAccess {
            openConfirmedPath()
        } else {
            showServerConfirmation = true
        }
    }

    private func openConfirmedPath() {
        guard !checkingAccess else { return }
        checkingAccess = true
        let target = requestedRoot
        let epoch = accessEpoch
        let profile = EngineRegistry.shared.activeProfile?.id
        let address = api.serverAddress
        Task { @MainActor in
            defer { if accessEpoch == epoch { checkingAccess = false } }
            @MainActor func isCurrent() -> Bool {
                accessEpoch == epoch && target == requestedRoot && address == api.serverAddress
                    && profile == EngineRegistry.shared.activeProfile?.id
            }
            do {
                let available = try await api.refreshServerBrowsingCapability()
                guard isCurrent() else { return }
                if !available {
                    showUpgrade = true
                    return
                }
                let result = try await api.call("workspace/directory", ["path": target, "fullAccess": true])
                guard isCurrent() else { return }
                guard let verified = result["path"] as? String else { throw WorkspaceError.invalidPath }
                chosenRoot = verified; fullAccess = true
            } catch {
                if isCurrent() { accessError = L10n.error(error) }
            }
        }
    }

    private func resetAccess() {
        accessEpoch = UUID()
        checkingAccess = false
        chosenRoot = nil
        fullAccess = false
        showUpgrade = false
        showServerConfirmation = false
        accessError = nil
    }

    private var folderMenu: some View {
        let server = api.nativeAuthScope
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        tree.item("files.projects", L10n.text("Папка проектов"), symbol: "folder", checked: root == permittedRoot,
                  enabled: !permittedRoot.isEmpty && !checkingAccess) {
            guard !checkingAccess, !permittedRoot.isEmpty else { return }
            resetAccess(); chosenRoot = permittedRoot
        }
        tree.item("files.root", L10n.text("Корень сервера"), symbol: "server.rack", checked: root == "/", enabled: !checkingAccess) {
            guard !checkingAccess else { return }; choosePath("/")
        }
        tree.item("files.absolute", L10n.text("Абсолютный путь"), symbol: "folder.badge.questionmark", enabled: !checkingAccess) {
            guard !checkingAccess else { return }; directoryInput = root; askDirectory = true
        }
        return PersistentNativeMenu(scope: server + "|files", tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && api.nativeAuthScope == server
        }, accessibilityTitle: L10n.text("Выбрать папку")) {
            Image(systemName: "folder.badge.gearshape").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    var body: some View {
        let importScope = api.nativeAuthScope
        let importRoot = root
        let importFullAccess = fullAccess
        WorkspaceBrowser(root: root, title: root == "/" ? L10n.text("Корень сервера") : ProjectLayout.title(root),
                         list: { relative in
                             let entries = try await api.workspaceDirectory(path: absolute(relative), fullAccess: fullAccess)
                             return entries.compactMap { entry in
                                 guard let name = (entry["fileName"] ?? entry["name"]) as? String,
                                       !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                                       entry["isDirectory"] as? Bool == true || entry["isFile"] as? Bool != false else { return nil }
                                 let child = relative.isEmpty ? name : (relative as NSString).appendingPathComponent(name)
                                 return WorkspaceEntry(path: child, isDirectory: entry["isDirectory"] as? Bool == true,
                                                       size: entry["size"] as? Int, modifiedAt: (entry["modifiedAt"] as? NSNumber)?.doubleValue)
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
                         onRootBack: rootBack,
                         trash: fullAccess ? nil : { entry in
                             guard api.supportsWorkspaceTrash else { throw WorkspaceError.upgradeRequired }
                             var params: CodexJSON = ["root":root, "path":try absolute(entry.path), "isDirectory":entry.isDirectory]
                             if let modifiedAt = entry.modifiedAt { params["modifiedAt"] = modifiedAt }
                             let receipt = try await api.call("workspace/trash", params)
                             guard let destination = receipt["trashPath"] as? String, !destination.isEmpty else { throw WorkspaceError.unavailable }
                             return destination
                         }, importScope: importScope, importFile: { relative, reader, size, progress in
                             guard root == importRoot, fullAccess == importFullAccess, api.nativeAuthScope == importScope else { throw CancellationError() }
                             guard !relative.hasPrefix("/"), !relative.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }), !relative.contains("\0") else { throw WorkspaceError.invalidPath }
                             let target = (importRoot as NSString).appendingPathComponent(relative)
                             try await api.importWorkspaceFile(path: target, fullAccess: importFullAccess, expectedScope: importScope,
                                                               reader: reader, size: size, progress: progress)
                         })
        .id(root + (fullAccess ? ":server" : ":project"))
        .onChange(of: path) { _ in resetAccess() }
        .onChange(of: api.serverAddress) { _ in resetAccess() }
        .alert("Полный доступ к файлам сервера?", isPresented: $showServerConfirmation) {
            Button("Открыть") { openConfirmedPath() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(CatalogLanguage.text("Файлы вне проекта могут быть конфиденциальными. Вы открываете их вручную с правами пользователя сервера; агент не получает этот доступ.", "Files outside the project may be confidential. You are browsing manually with the server user's permissions; the agent does not receive this access.", "Файли поза проєктом можуть бути конфіденційними. Ви відкриваєте їх вручну з правами користувача сервера; агент не отримує цей доступ."))
        }
        .alert("Рабочая папка", isPresented: $askDirectory) {
            TextField("Абсолютный путь", text: $directoryInput).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Открыть") {
                let target = directoryInput
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { choosePath(target) }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Ошибка", isPresented: Binding(get: { accessError != nil }, set: { if !$0 { accessError = nil } })) {
            Button("OK", role: .cancel) { accessError = nil }
        } message: { Text(accessError ?? "") }
        .sheet(isPresented: $showUpgrade) {
            ServerWorkspaceUpgrade(engine: api.engineID, requiresUpgrade: api.serverBrowsingRequiresUpgrade) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openConfirmedPath() }
            }
        }
        .overlay(alignment: .top) {
            if checkingAccess { ProgressView().padding(8).background(.regularMaterial, in: Capsule()) }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                folderMenu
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
