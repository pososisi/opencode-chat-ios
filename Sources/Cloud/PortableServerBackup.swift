import Foundation
import CryptoKit

struct PortableBackupInfo: Codable {
    let kind: EngineKind
    let profileID: UUID
    let sourceRoot: String
    let createdAt: Date
    let omitted: Int
    var keychainSnapshot: Bool? = nil
}

enum PortableBackupExcludedFile: Error { case hardlink }

struct PortableFileInfo: Codable {
    let size: Int64
    let version: String
    let mode: Int
}

struct PortableStreamRef: Codable {
    let id: String
    let size: Int64
    let parts: Int
    let sha256: String
    let mode: Int

    static let chunkSize = 1024 * 1024
    var valid: Bool {
        UUID(uuidString: id) != nil && size >= 0 && parts >= 0 &&
        Int64(parts) == size / Int64(Self.chunkSize) + (size % Int64(Self.chunkSize) == 0 ? 0 : 1) &&
        sha256.count == 64 && sha256.allSatisfy { $0.isASCII && $0.isHexDigit } &&
        mode >= 0 && mode <= 0o777
    }
}

struct PortableRestoreResult {
    var files = 0
    var chats = 0
    var skipped = 0
}

/// A backup targets the selected profile, not the whole VPS. Traversal stays
/// below the workspace, with explicit bounded reads and no symlink recursion.
@MainActor
enum PortableServerBackup {
    private static let chunkSize = PortableStreamRef.chunkSize

    static func encode(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard let value = String(data: data, encoding: .utf8) else { throw MemoryError.invalidFile }
        return value
    }

    static func decode(_ text: String) throws -> CodexJSON {
        guard let result = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? CodexJSON else { throw MemoryError.invalidFile }
        return result
    }

    static func info(_ bundle: MemoryBackupBundle) throws -> PortableBackupInfo {
        guard let value = bundle.files["portable.json"] else { throw MemoryError.invalidFile }
        return try JSONDecoder().decode(PortableBackupInfo.self, from: Data(value.utf8))
    }

    private static func relative(_ path: String) throws -> [String] {
        let parts = path.components(separatedBy: "/")
        guard parts.allSatisfy({ CloudBackupPrivacy.validComponent($0) && !CloudBackupPrivacy.excluded($0) }),
              parts.count <= 48, path.utf8.count <= 2048 else { throw MemoryError.invalidFile }
        return parts
    }

    static func make(store: AppStore, api: CodexGateway?, profile: EngineProfile, mega: MegaCloudController,
                     progress: @MainActor (String) -> Void) async throws -> MemoryBackupBundle {
        guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
        guard store.busySessions.isEmpty, api?.busy != true else { throw GatewayError("Wait until active chats are finished before making a backup.") }
        CloudBackupPrivacy.begin()
        defer { CloudBackupPrivacy.end() }
        let root: String
        if let api { root = api.cwd; _ = try await api.projectDirectories() } else { root = try await store.openCodeBackupRoot() }
        guard root.hasPrefix("/"), root != "/", !root.hasSuffix("/"), !root.contains("/.opened-chat"),
              !root.contains("/.config"), !root.contains("/.ssh") else { throw MemoryError.invalidFile }
        let backupID = UUID().uuidString.lowercased()
        try await mega.beginStream(backupID: backupID)
        defer { mega.endStream() }
        var output: [String: String] = [:]
        var omitted = 0, chats = 0, projects = 0
        func add(_ path: String, _ text: String) throws { output[path] = text }
        func addReference(_ path: String, _ reference: PortableStreamRef) throws {
            try add(path, String(decoding: JSONEncoder().encode(reference), as: UTF8.self))
        }
        var queue = [""], visited = Set<String>()
        while let directory = queue.popLast() {
            try Task.checkCancellation()
            guard visited.insert(directory).inserted else { throw MemoryError.invalidFile }
            let entries: [(String, Bool, Int?)]
            if let api {
                let path = directory.isEmpty ? root : root + "/" + directory
                let listing = try await api.call("workspace/backupList", ["path": path])
                entries = (listing["entries"] as? [CodexJSON] ?? []).compactMap { item in
                    guard let name = item["fileName"] as? String else { return nil }
                    return (name, item["isDirectory"] as? Bool == true, (item["size"] as? NSNumber)?.intValue)
                }
            } else {
                entries = try await store.listWorkspaceFiles(directory: root, path: directory).map { ($0.name, $0.isDirectory, nil) }
            }
            for (name, isDirectory, size) in entries {
                try Task.checkCancellation()
                guard CloudBackupPrivacy.validComponent(name), !CloudBackupPrivacy.excluded(name) else { omitted += 1; continue }
                let path = directory.isEmpty ? name : directory + "/" + name
                _ = try relative(path)
                if isDirectory {
                    if directory.isEmpty && ProjectLayout.isDirectChild(root + "/" + name, root: root) { projects += 1 }
                    try add("directories/" + path, "")
                    queue.append(path)
                } else {
                    _ = size
                    let info: PortableFileInfo
                    do { info = try await fileInfo(store: store, api: api, root: root, path: path) }
                    catch PortableBackupExcludedFile.hardlink { omitted += 1; continue }
                    if let reference = try await uploadFile(store: store, api: api, mega: mega, root: root, path: path, info: info, progress: progress) {
                        try addReference("stream-file/" + path, reference)
                    } else { omitted += 1 }
                }
            }
            progress("MEGA · \(output.count) files")
        }

        if let api {
            var seen = Set<String>()
            let providerList = api.multiProviderSupported ? api.providerIDs : [api.engineID]
            for provider in providerList {
            var cursor: String?
            repeat {
                try Task.checkCancellation()
                var params: CodexJSON = ["limit": 100]
                if api.multiProviderSupported { params["openedProvider"] = provider }
                if let cursor { params["cursor"] = cursor }
                let page = try await api.call("thread/list", params)
                if let failed = page["unavailableProviders"] as? [String], !failed.isEmpty {
                    throw GatewayError("Some provider histories are unavailable. Backup was not uploaded.")
                }
                for entry in page["data"] as? [CodexJSON] ?? [] {
                    guard let id = entry["id"] as? String,
                          seen.insert(id.hasPrefix("restored-") ? id : provider + ":" + id).inserted else { continue }
                    var args: CodexJSON = ["threadId": id, "includeTurns": true]
                    if api.multiProviderSupported { args["openedProvider"] = entry["openedProvider"] as? String ?? provider }
                    let result = try await api.call("thread/read", args)
                    guard var thread = result["thread"] as? CodexJSON else { throw MemoryError.invalidFile }
                    if let selected = args["openedProvider"] as? String,
                       let config = api.customProviders.first(where: { $0["id"] as? String == selected }),
                       let endpoint = config["baseURL"] as? String, let model = config["model"] as? String {
                        thread["openedBackupProvider"] = ["baseURL": endpoint, "model": model]
                    }
                    if let turns = thread["turns"] as? [CodexJSON],
                       turns.contains(where: { ["inProgress","running","queued","pending"].contains($0["status"] as? String ?? "") }) {
                        throw GatewayError("Wait until active chats are finished before making a backup.")
                    }
                    let text = try encode(CloudBackupPrivacy.history(thread))
                    let digest = SHA256.hash(data: Data((provider + ":" + id).utf8)).map { String(format: "%02x", $0) }.joined()
                    let reference = try await uploadData(Data(text.utf8), mega: mega)
                    try addReference("stream-history/" + digest + ".json", reference); chats += 1
                }
                let next = page["nextCursor"] as? String
                if next != nil && next == cursor { throw MemoryError.invalidFile }
                cursor = next
            } while cursor != nil
            }
        } else {
            let sessions = try await store.portableOpenCodeSessions()
            for (index, session) in sessions.enumerated() {
                try Task.checkCancellation()
                let transfer = try await store.portableOpenCodeSession(id: session.id)
                let text = try encode(CloudBackupPrivacy.history(transfer))
                let digest = SHA256.hash(data: Data(session.id.utf8)).map { String(format: "%02x", $0) }.joined()
                try addReference("stream-chats/" + String(format: "%012d", index) + "-" + digest + ".json", try await uploadData(Data(text.utf8), mega: mega))
                chats += 1
            }
        }
        let memory: CodexJSON?
        if let api { memory = try? await api.call("custom/list") }
        else { memory = try? await store.agentMemoryList() }
        if let memory {
            var portableMemory = memory
            portableMemory.removeValue(forKey: "keys")
            try add("agent-memory.json", encode(CloudBackupPrivacy.metadata(portableMemory)))
        }
        try add("settings.json", encode(store.portableSettings()))
        try add("github.json", encode(CloudBackupPrivacy.metadata(GitHubStore.shared.backupJSON())))
        try add("codemagic.json", encode(CloudBackupPrivacy.metadata(CodemagicStore.shared.backupJSON())))
        try Task.checkCancellation()
        guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
        try KeychainRecovery.snapshot(backupID: backupID, profile: profile)
        let info = PortableBackupInfo(kind: profile.kind, profileID: profile.id, sourceRoot: root, createdAt: Date(), omitted: omitted, keychainSnapshot: true)
        try add("portable.json", String(decoding: try JSONEncoder().encode(info), as: UTF8.self))
        return MemoryBackupBundle(id: backupID, createdAt: info.createdAt, files: output, sessionCount: chats, projectCount: projects)
    }

    private static func fileInfo(store: AppStore, api: CodexGateway?, root: String, path: String) async throws -> PortableFileInfo {
        if let api {
            let raw = try await api.call("workspace/backupReadInfo", ["path": root + "/" + path])
            guard let size = (raw["size"] as? NSNumber)?.int64Value, size >= 0,
                  let version = raw["version"] as? String, let mode = (raw["mode"] as? NSNumber)?.intValue else { throw MemoryError.invalidFile }
            return .init(size: size, version: version, mode: mode)
        }
        return try await store.backupFileInfo(directory: root, path: path)
    }

    private static func readChunk(store: AppStore, api: CodexGateway?, root: String, path: String,
                                  info: PortableFileInfo, offset: Int64) async throws -> Data {
        if let api {
            let raw = try await api.call("workspace/backupReadChunk", ["path": root + "/" + path,
                "version": info.version, "offset": offset, "count": chunkSize])
            guard let value = raw["dataBase64"] as? String, let bytes = Data(base64Encoded: value),
                  (raw["offset"] as? NSNumber)?.int64Value == offset + Int64(bytes.count) else { throw MemoryError.invalidFile }
            return bytes
        }
        return try await store.backupFileChunk(directory: root, path: path, info: info, offset: offset, count: chunkSize)
    }

    private static func uploadFile(store: AppStore, api: CodexGateway?, mega: MegaCloudController,
                                   root: String, path: String, info: PortableFileInfo,
                                   progress: @MainActor (String) -> Void) async throws -> PortableStreamRef? {
        // Scan before the first byte reaches MEGA. The server version is
        // checked on every read, and the second pass verifies the same hash.
        var scanHash = SHA256(), boundary = Data(), offset: Int64 = 0
        while offset < info.size {
            try Task.checkCancellation()
            let bytes = try await readChunk(store: store, api: api, root: root, path: path, info: info, offset: offset)
            guard Int64(bytes.count) == min(Int64(chunkSize), info.size - offset) else { throw MemoryError.invalidFile }
            var window = boundary; window.append(bytes)
            guard CloudBackupPrivacy.safeChunk(window, path: path) else { return nil }
            boundary = Data(window.suffix(8192))
            scanHash.update(data: bytes); offset += Int64(bytes.count)
            progress("MEGA · " + path + " · " + ByteCountFormatter.string(fromByteCount: offset, countStyle: .file))
        }
        let digest = scanHash.finalize().map { String(format: "%02x", $0) }.joined()
        let id = UUID().uuidString.lowercased()
        var sentHash = SHA256(), part = 0
        offset = 0
        boundary = Data()
        while offset < info.size {
            try Task.checkCancellation()
            let bytes = try await readChunk(store: store, api: api, root: root, path: path, info: info, offset: offset)
            guard Int64(bytes.count) == min(Int64(chunkSize), info.size - offset) else { throw MemoryError.invalidFile }
            var window = boundary; window.append(bytes)
            guard CloudBackupPrivacy.safeChunk(window, path: path) else { throw GatewayError("Source changed while backing up. Backup was not published.") }
            boundary = Data(window.suffix(8192))
            sentHash.update(data: bytes)
            try await mega.uploadPart(fileID: id, part: part, data: bytes)
            offset += Int64(bytes.count); part += 1
            progress("MEGA · " + path + " · " + ByteCountFormatter.string(fromByteCount: offset, countStyle: .file))
        }
        let verified = sentHash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == verified, (try await fileInfo(store: store, api: api, root: root, path: path)).version == info.version else {
            throw GatewayError("Source changed while backing up. Backup was not published.")
        }
        return PortableStreamRef(id: id, size: info.size, parts: part, sha256: digest, mode: info.mode)
    }

    private static func uploadData(_ data: Data, mega: MegaCloudController) async throws -> PortableStreamRef {
        let id = UUID().uuidString.lowercased()
        var parts = 0
        for offset in stride(from: 0, to: data.count, by: chunkSize) {
            try Task.checkCancellation()
            try await mega.uploadPart(fileID: id, part: parts, data: data.subdata(in: offset..<min(data.count, offset + chunkSize)))
            parts += 1
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return .init(id: id, size: Int64(data.count), parts: parts, sha256: digest, mode: 0o600)
    }

    private static func reference(_ text: String) throws -> PortableStreamRef {
        let value = try JSONDecoder().decode(PortableStreamRef.self, from: Data(text.utf8))
        guard value.valid else { throw MemoryError.invalidFile }
        return value
    }

    private static func downloadData(_ ref: PortableStreamRef, mega: MegaCloudController) async throws -> Data {
        var data = Data(), hash = SHA256()
        for index in 0..<ref.parts {
            let bytes = try await mega.downloadPart(fileID: ref.id, part: index)
            guard Int64(bytes.count) == min(Int64(chunkSize), ref.size - Int64(data.count)) else { throw MemoryError.invalidFile }
            hash.update(data: bytes); data.append(bytes)
        }
        guard Int64(data.count) == ref.size, hash.finalize().map({ String(format: "%02x", $0) }).joined() == ref.sha256 else { throw MemoryError.invalidFile }
        return data
    }

    static func restore(_ bundle: MemoryBackupBundle, store: AppStore, api: CodexGateway?, profile: EngineProfile, mega: MegaCloudController,
                        progress: @escaping @MainActor (String) -> Void) async throws -> PortableRestoreResult {
        CloudBackupPrivacy.begin()
        defer { CloudBackupPrivacy.end() }
        let meta = try info(bundle)
        guard KeychainRecovery.connected(store: store, api: api, profile: profile) else { throw CancellationError() }
        guard meta.kind == profile.kind else { throw GatewayError("Select a server with the same engine as the backup.") }
        let root: String
        if let api { root = api.cwd; _ = try await api.projectDirectories() } else { root = try await store.openCodeBackupRoot() }
        guard root.hasPrefix("/"), root != "/", !root.hasSuffix("/") else { throw MemoryError.invalidFile }
        let hasStreams = bundle.files.keys.contains { $0.hasPrefix("stream-") }
        if hasStreams { try await mega.beginStream(backupID: bundle.id) }
        defer { if hasStreams { mega.endStream() } }
        var result = PortableRestoreResult()
        let directories = try bundle.files.keys.filter { $0.hasPrefix("directories/") }.map { key -> String in
            let path = String(key.dropFirst("directories/".count)); _ = try relative(path); return path
        }.sorted { $0.components(separatedBy: "/").count < $1.components(separatedBy: "/").count }
        // Validate all paths and content before writing anything.
        let files = try bundle.files.filter { $0.key.hasPrefix("workspace/") }.map { key, value -> (String, Data) in
            let path = String(key.dropFirst("workspace/".count)); _ = try relative(path)
            guard let data = Data(base64Encoded: value), CloudBackupPrivacy.safeFile(data, path: path) else { throw MemoryError.invalidFile }
            return (path, data)
        }
        let streams = try bundle.files.filter { $0.key.hasPrefix("stream-file/") }.map { key, value -> (String, PortableStreamRef) in
            let path = String(key.dropFirst("stream-file/".count)); _ = try relative(path)
            return (path, try reference(value))
        }
        for (key, value) in bundle.files where key.hasPrefix("stream-history/") || key.hasPrefix("stream-chats/") {
            _ = try reference(value)
        }
        // Existing entries are never overwritten. A non-directory at a needed
        // path stops restore rather than traversing it.
        for directory in directories {
            try Task.checkCancellation()
            let parent = directory.components(separatedBy: "/").dropLast().joined(separator: "/")
            let leaf = directory.components(separatedBy: "/").last ?? ""
            if let api {
                let nodes = try await api.workspaceDirectory(path: parent.isEmpty ? root : root + "/" + parent)
                if let found = nodes.first(where: { $0["fileName"] as? String == leaf }) {
                    guard found["isDirectory"] as? Bool == true else { throw MemoryError.invalidFile }
                } else { _ = try await api.call("workspace/createDirectory", ["path": root + "/" + directory]) }
            } else {
                let nodes = try await store.listWorkspaceFiles(directory: root, path: parent)
                if let found = nodes.first(where: { $0.name == leaf }) {
                    guard found.isDirectory else { throw MemoryError.invalidFile }
                } else { try await store.createWorkspaceItem(directory: root, path: directory, isDirectory: true) }
            }
        }

        for (path, data) in files.sorted(by: { $0.0 < $1.0 }) {
            try Task.checkCancellation()
            let parent = path.components(separatedBy: "/").dropLast().joined(separator: "/"), leaf = path.components(separatedBy: "/").last ?? ""
            if let api {
                let entries = try await api.workspaceDirectory(path: parent.isEmpty ? root : root + "/" + parent)
                if entries.contains(where: { $0["fileName"] as? String == leaf }) { result.skipped += 1; continue }
                try await write(api: api, path: root + "/" + path, data: data)
            } else {
                let entries = try await store.listWorkspaceFiles(directory: root, path: parent)
                if entries.contains(where: { $0.name == leaf }) { result.skipped += 1; continue }
                try await store.restoreBackupFile(directory: root, path: path, data: data)
            }
            result.files += 1; progress("MEGA · \(result.files) files restored")
        }

        for (path, ref) in streams.sorted(by: { $0.0 < $1.0 }) {
            try Task.checkCancellation()
            let parent = path.components(separatedBy: "/").dropLast().joined(separator: "/"), leaf = path.components(separatedBy: "/").last ?? ""
            if let api {
                let entries = try await api.workspaceDirectory(path: parent.isEmpty ? root : root + "/" + parent)
                if entries.contains(where: { $0["fileName"] as? String == leaf }) { result.skipped += 1; continue }
                let begin = try await api.call("workspace/backupWriteStart", ["path": root + "/" + path, "size": ref.size, "sha256": ref.sha256, "mode": ref.mode])
                guard let id = begin["id"] as? String else { throw MemoryError.invalidFile }
                do {
                    var offset: Int64 = 0
                    for part in 0..<ref.parts {
                        try Task.checkCancellation()
                        let data = try await mega.downloadPart(fileID: ref.id, part: part)
                        guard Int64(data.count) == min(Int64(chunkSize), ref.size - offset) else { throw MemoryError.invalidFile }
                        let receipt = try await api.call("workspace/backupWriteChunk", ["id": id, "offset": offset, "dataBase64": data.base64EncodedString()])
                        offset += Int64(data.count)
                        guard (receipt["offset"] as? NSNumber)?.int64Value == offset else { throw MemoryError.invalidFile }
                        progress("MEGA · " + path + " · " + ByteCountFormatter.string(fromByteCount: offset, countStyle: .file))
                    }
                    _ = try await api.call("workspace/backupWriteFinish", ["id": id])
                } catch {
                    _ = try? await api.call("workspace/backupWriteCancel", ["id": id]); throw error
                }
            } else {
                let entries = try await store.listWorkspaceFiles(directory: root, path: parent)
                if entries.contains(where: { $0.name == leaf }) { result.skipped += 1; continue }
                try await store.restoreBackupStream(directory: root, path: path, reference: ref) { part in
                    let bytes = try await mega.downloadPart(fileID: ref.id, part: part)
                    progress("MEGA · " + path + " · " + ByteCountFormatter.string(fromByteCount: min(ref.size, Int64(part + 1) * Int64(chunkSize)), countStyle: .file))
                    return bytes
                }
            }
            result.files += 1
        }

        for (path, text) in bundle.files.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            if path.hasPrefix("stream-history/"), let api {
                let ref = try reference(text)
                let begin = try await api.call("backup/historyStart", ["size": ref.size, "sha256": ref.sha256,
                    "source": meta.profileID.uuidString, "sourceRoot": meta.sourceRoot, "targetRoot": root, "confirmed": true])
                guard let id = begin["id"] as? String else { throw MemoryError.invalidFile }
                do {
                    var offset: Int64 = 0
                    for part in 0..<ref.parts {
                        let bytes = try await mega.downloadPart(fileID: ref.id, part: part)
                        guard Int64(bytes.count) == min(Int64(chunkSize), ref.size - offset) else { throw MemoryError.invalidFile }
                        let receipt = try await api.call("backup/historyChunk", ["id": id, "offset": offset, "dataBase64": bytes.base64EncodedString()])
                        offset += Int64(bytes.count)
                        guard (receipt["offset"] as? NSNumber)?.int64Value == offset else { throw MemoryError.invalidFile }
                    }
                    let receipt = try await api.call("backup/historyFinish", ["id": id])
                    if receipt["imported"] as? Bool == true { result.chats += 1 } else { result.skipped += 1 }
                } catch { _ = try? await api.call("backup/historyCancel", ["id": id]); throw error }
            } else if path.hasPrefix("stream-chats/"), api == nil {
                let raw = try await downloadData(try reference(text), mega: mega)
                guard let transfer = try JSONSerialization.jsonObject(with: raw) as? CodexJSON else { throw MemoryError.invalidFile }
                if try await store.importPortableOpenCodeHistory(transfer, sourceRoot: meta.sourceRoot, targetRoot: root) { result.chats += 1 }
                else { result.skipped += 1 }
            } else if path.hasPrefix("history/"), let api {
                var thread = try decode(text)
                let target = ProjectLayout.restoredDirectory(thread["cwd"] as? String, sourceRoot: meta.sourceRoot, targetRoot: root)
                if (try? await api.workspaceDirectory(path: target)) != nil { thread["cwd"] = target }
                else { thread["cwd"] = ProjectLayout.defaultPath(root: root) }
                let restored = try await api.call("backup/importHistory", ["confirmed": true, "source": meta.profileID.uuidString, "thread": thread])
                if restored["imported"] as? Bool == true { result.chats += 1 } else { result.skipped += 1 }
            } else if path.hasPrefix("chats/"), api == nil {
                if try await store.importPortableOpenCodeHistory(try decode(text), sourceRoot: meta.sourceRoot, targetRoot: root) { result.chats += 1 }
                else { result.skipped += 1 }
            }
        }
        if let memory = bundle.files["agent-memory.json"] {
            // Preserve portable agent commands/MCP definitions for review.
            // Reloading remote services or installing commands is a separate
            // owner-confirmed integration operation.
            UserDefaults.standard.set(memory, forKey: profile.storageKey("opened.restored.agent-memory"))
        }
        if let settings = bundle.files["settings.json"] {
            var restoredSettings = try decode(settings)
            if let selected = restoredSettings["selectedProject"] as? String, selected.hasPrefix("directory:") {
                let old = String(selected.dropFirst("directory:".count))
                restoredSettings["selectedProject"] = "directory:" + ProjectLayout.restoredDirectory(old, sourceRoot: meta.sourceRoot, targetRoot: root)
            }
            try store.restorePortableSettings(restoredSettings)
        }
        if let github = bundle.files["github.json"] { GitHubStore.shared.restore(from: CloudBackupPrivacy.metadata(try decode(github))) }
        if let codemagic = bundle.files["codemagic.json"] { CodemagicStore.shared.restore(from: CloudBackupPrivacy.metadata(try decode(codemagic))) }
        if api == nil { await store.refreshAll() }
        return result
    }

    private static func write(api: CodexGateway, path: String, data: Data) async throws {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let begin = try await api.call("workspace/backupWriteStart", ["path": path, "size": data.count, "sha256": digest])
        guard let id = begin["id"] as? String else { throw MemoryError.invalidFile }
        do {
            for offset in stride(from: 0, to: data.count, by: 120_000) {
                try Task.checkCancellation()
                let chunk = data.subdata(in: offset..<min(data.count, offset + 120_000))
                let receipt = try await api.call("workspace/backupWriteChunk", ["id": id, "offset": offset, "dataBase64": chunk.base64EncodedString()])
                guard (receipt["offset"] as? NSNumber)?.intValue == offset + chunk.count else { throw MemoryError.invalidFile }
            }
            _ = try await api.call("workspace/backupWriteFinish", ["id": id])
        } catch {
            _ = try? await api.call("workspace/backupWriteCancel", ["id": id])
            throw error
        }
    }
}
