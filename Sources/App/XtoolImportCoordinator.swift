import Foundation
import SwiftUI
import UIKit

private actor XtoolStaging {
    func prepare(reader: XtoolArchiveReader, destination: URL, progress: @escaping @MainActor (Int64, Int64) -> Void) async throws -> (Int64, String) {
        do {
            let total = try await reader.prepare()
            try Task.checkCancellation()
            if let available = try? destination.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               available < total + 4 * 1024 * 1024 {
                throw GatewayError("Not enough free space on the iPhone to stage the XIP.")
            }
            guard FileManager.default.createFile(atPath: destination.path, contents: nil,
                attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
                throw GatewayError("Could not reserve local storage for XIP.")
            }
            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }
            var offset: Int64 = 0
            var lastProgress = Date.distantPast
            while offset < total {
                try Task.checkCancellation()
                let bytes = try await reader.next(maxCount: 4 * 1024 * 1024)
                try handle.write(contentsOf: bytes)
                offset += Int64(bytes.count)
                if offset == total || Date().timeIntervalSince(lastProgress) >= 0.25 {
                    lastProgress = Date()
                    await progress(offset, total)
                }
            }
            let digest = try await reader.digest()
            try handle.synchronize()
            await reader.close()
            return (total, digest)
        } catch {
            await reader.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func suffix(source: URL, target: URL, offset: Int64, size: Int64) throws {
        try? FileManager.default.removeItem(at: target)
        guard offset > 0, offset < size,
              FileManager.default.createFile(atPath: target.path, contents: nil,
                attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        else { throw GatewayError("Could not reserve local storage for XIP continuation.") }
        do {
            let input = try FileHandle(forReadingFrom: source), output = try FileHandle(forWritingTo: target)
            defer { try? input.close(); try? output.close() }
            try input.seek(toOffset: UInt64(offset))
            var remaining = size - offset
            while remaining > 0 {
                try Task.checkCancellation()
                guard let bytes = try input.read(upToCount: Int(min(4 * 1024 * 1024, remaining))), !bytes.isEmpty else {
                    throw GatewayError("Archive changed while importing.")
                }
                try output.write(contentsOf: bytes)
                remaining -= Int64(bytes.count)
            }
            try output.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }
}

private final class XtoolBackgroundDelegate: NSObject, URLSessionDataDelegate {
    private var responseBodies: [Int: Data] = [:]

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let description = task.taskDescription
        let identifier = task.taskIdentifier
        DispatchQueue.main.async {
            XtoolImportCoordinator.shared.didSend(description: description, identifier: identifier, total: totalBytesSent)
        }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        if (responseBodies[id]?.count ?? 0) + data.count <= 65536 { responseBodies[id, default: Data()].append(data) }
        else { responseBodies[id] = Data() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let body = responseBodies.removeValue(forKey: task.taskIdentifier) ?? Data()
        let description = task.taskDescription
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let finalURL = task.response?.url
        let identifier = task.taskIdentifier
        DispatchQueue.main.async {
            XtoolImportCoordinator.shared.didComplete(description: description, identifier: identifier, status: status, finalURL: finalURL, data: body, error: error)
        }
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { XtoolImportCoordinator.shared.finishBackgroundEvents() }
    }
}

@MainActor
final class XtoolAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == XtoolImportCoordinator.sessionIdentifier else { completionHandler(); return }
        XtoolImportCoordinator.shared.handleBackgroundEvents(completionHandler)
    }
}

@MainActor
final class XtoolImportCoordinator: ObservableObject {
    static let shared = XtoolImportCoordinator()
    static let sessionIdentifier = "com.openedchat.ios.xtool.archive.v1"
    enum Phase: String, Codable { case preparing, uploading, paused, finished, failed, cancelled }
    struct Snapshot: Codable, Equatable {
        var phase: Phase
        var completedBytes: Int64
        var totalBytes: Int64
        var error: String?
        var detail: String?
        var name: String
        var canResume: Bool
        var revision: UUID
        var isBusy: Bool { phase == .preparing || phase == .uploading || (phase == .paused && canResume) || (phase == .failed && canResume) }
    }
    private enum Mode: String, Codable { case openCode, gateway, legacy }
    private struct Record: Codable {
        let id: UUID
        let scope: String
        let name: String
        let mode: Mode
        let endpoint: String
        let profileID: UUID?
        var size: Int64
        var sha256: String
        var remoteStage: String?
        var jobID: String?
        var offset: Int64
        var uploadOffset: Int64
        var phase: Phase
        var cancelRequested: Bool
    }
    @Published private var snapshots: [String: Snapshot] = [:]
    private var record: Record?
    private var operation: Task<Void, Never>?
    private var backgroundRestored = false
    private var activeTaskIdentifier: Int?
    private var pendingReconnect = false
    private var backgroundGrace: UIBackgroundTaskIdentifier = .invalid
    private let worker = XtoolStaging()
    private let delegate = XtoolBackgroundDelegate()
    private var completionHandler: (() -> Void)?
    private var currentHost: BuildHost?
    private weak var currentStore: AppStore?
    private lazy var background: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 48 * 3600
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        return URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
    }()

    private init() {
        if let url = try? outcomesURL(), let bytes = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([String: Snapshot].self, from: bytes) {
            snapshots = saved
        }
        if let file = try? journalURL(), let data = try? Data(contentsOf: file),
           let value = try? JSONDecoder().decode(Record.self, from: data) {
            record = value
            if value.size > 0 && !value.sha256.isEmpty {
                publish(value, phase: .paused, detail: pauseDetail(value), canResume: true)
            } else {
                removeFiles(value)
                record = nil; try? FileManager.default.removeItem(at: file)
                publish(value, phase: .failed, error: "Local preparation was interrupted. Select the archive again.", canResume: false)
            }
        }
        background.getAllTasks { tasks in
            DispatchQueue.main.async { self.restoreTasks(tasks) }
        }
    }

    func scope(host: BuildHost, store: AppStore) -> String {
        switch host {
        case .openCode: return "opencode|" + store.storageScope + "|" + store.menuReceiptScope
        case .codex(let api): return "gateway|" + api.nativeAuthScope
        }
    }
    func snapshot(for scope: String) -> Snapshot? { snapshots[scope] }
    func hasOtherTransfer(scope: String) -> Bool { record.map { $0.scope != scope } ?? false }

    private func folder() throws -> URL {
        var url = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("XtoolImport", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw GatewayError("Invalid local XIP folder.") }
        var flags = URLResourceValues(); flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
        return url
    }
    private func journalURL() throws -> URL { try folder().appendingPathComponent("pending.json") }
    private func outcomesURL() throws -> URL { try folder().appendingPathComponent("outcomes.json") }
    private func saveOutcomes() {
        let terminal = snapshots.filter { [.finished, .failed, .cancelled].contains($0.value.phase) && !$0.value.canResume }
        if let data = try? JSONEncoder().encode(terminal), let url = try? outcomesURL() {
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
    private func beginGrace() {
        guard backgroundGrace == .invalid else { return }
        backgroundGrace = UIApplication.shared.beginBackgroundTask(withName: "XIP import") {
            Task { @MainActor in
                if self.record?.phase != .preparing { self.operation?.cancel() }
                self.endGrace()
            }
        }
    }
    private func endGrace() {
        guard backgroundGrace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundGrace); backgroundGrace = .invalid
    }
    private func source(_ value: Record) throws -> URL { try folder().appendingPathComponent(value.id.uuidString + ".xip") }
    private func suffix(_ value: Record) throws -> URL { try folder().appendingPathComponent(value.id.uuidString + ".remaining") }
    private func ticketKey(_ value: Record) -> String { "xtool.background.ticket." + value.id.uuidString }
    private func save(_ value: Record) throws {
        let url = try journalURL()
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        record = value
    }
    private func removeFiles(_ value: Record) {
        if let url = try? source(value) { try? FileManager.default.removeItem(at: url) }
        if let url = try? suffix(value) { try? FileManager.default.removeItem(at: url) }
        KeychainStore.delete(ticketKey(value))
    }
    private func publish(_ value: Record, phase: Phase, completed: Int64? = nil, error: String? = nil, detail: String? = nil, canResume: Bool = false) {
        let next = Snapshot(phase: phase, completedBytes: completed ?? value.offset, totalBytes: value.size,
                            error: error, detail: detail, name: value.name, canResume: canResume, revision: value.id)
        if snapshots[value.scope] != next {
            snapshots[value.scope] = next
            if [.finished, .failed, .cancelled].contains(phase) && !canResume { saveOutcomes() }
        }
        LiveWork.set("xtool.import." + value.scope, kind: .setup, count: phase == .preparing || phase == .uploading ? 1 : 0)
    }
    private func pauseDetail(_ value: Record) -> String {
        switch value.mode {
        case .openCode: return CatalogLanguage.text("OpenCode продолжит с подтверждённого байта при возвращении в приложение.", "OpenCode resumes from the confirmed byte when you return to the app.", "OpenCode продовжить із підтвердженого байта після повернення до застосунку.")
        case .gateway: return CatalogLanguage.text("Передача сохранена. При необходимости продолжите с подтверждённого байта.", "The transfer is saved. Resume from the confirmed byte if needed.", "Передачу збережено. За потреби продовжіть із підтвердженого байта.")
        case .legacy: return CatalogLanguage.text("Обновите сервер для системной фоновой передачи. Старый сервер может начать заново.", "Update the server for system background transfer. The old server may restart the upload.", "Оновіть сервер для системної фонової передачі. Старий сервер може почати заново.")
        }
    }

    @discardableResult
    func start(host: BuildHost, store: AppStore, url: URL, alreadyAccessing: Bool) -> Bool {
        guard backgroundRestored, record == nil, operation == nil else { return false }
        let target = scope(host: host, store: store)
        let mode: Mode
        let endpoint: String
        switch host {
        case .openCode:
            guard store.isNetworkActive, let connection = store.connection else { return false }
            mode = .openCode; endpoint = connection.baseURL
        case .codex(let api):
            guard api.isNetworkActive, api.ready, api.supportsXtoolImport else { return false }
            mode = api.supportsSystemXtoolBackgroundImport ? .gateway : .legacy
            endpoint = api.serverAddress
        }
        let job = Record(id: UUID(), scope: target, name: url.lastPathComponent, mode: mode, endpoint: endpoint, profileID: store.diagnosticsProfileID,
                         size: 0, sha256: "", remoteStage: nil, jobID: nil, offset: 0, uploadOffset: 0, phase: .preparing, cancelRequested: false)
        do { try save(job) } catch { return false }
        currentHost = host; currentStore = store
        publish(job, phase: .preparing)
        let reader = XtoolArchiveReader(url: url, alreadyAccessing: alreadyAccessing)
        beginGrace()
        operation = Task { @MainActor in
            do {
                let local = try source(job)
                let result = try await worker.prepare(reader: reader, destination: local) { offset, total in
                    guard self.record?.id == job.id, self.record?.cancelRequested == false else { return }
                    var preview = job; preview.size = total
                    self.publish(preview, phase: .preparing, completed: offset)
                }
                guard var next = record, next.id == job.id, !next.cancelRequested, !Task.isCancelled else { throw CancellationError() }
                next.size = result.0; next.sha256 = result.1; next.phase = .paused
                try save(next)
                operation = nil; endGrace()
                resume(scope: target, host: currentHost ?? host, store: currentStore ?? store)
            } catch {
                await reader.close()
                guard record?.id == job.id else { return }
                if record?.cancelRequested == true { finish(job, phase: .cancelled) }
                else { finish(job, phase: .failed, error: L10n.error(error)) }
            }
        }
        return true
    }

    func reconnect(host: BuildHost, store: AppStore) {
        guard let value = record, value.scope == scope(host: host, store: store) else { return }
        currentHost = host; currentStore = store
        if value.cancelRequested { cancel(scope: value.scope); return }
        if operation != nil { pendingReconnect = true; return }
        guard backgroundRestored, operation == nil, snapshots[value.scope]?.phase != .uploading else { return }
        resume(scope: value.scope, host: host, store: store)
    }

    func resume(scope: String, host: BuildHost, store: AppStore) {
        guard backgroundRestored, operation == nil, let value = record, value.scope == scope,
              self.scope(host: host, store: store) == scope, value.size > 0, !value.sha256.isEmpty,
              !value.cancelRequested, snapshots[scope]?.phase != .uploading else { return }
        currentHost = host; currentStore = store
        pendingReconnect = false
        beginGrace()
        operation = Task { @MainActor in
            do {
                guard var next = record, next.id == value.id else { return }
                let local = try source(next)
                let details = try local.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard details.isRegularFile == true, details.isSymbolicLink != true, details.fileSize.map({ Int64($0) }) == next.size else {
                    throw GatewayError("Local source archive is unavailable.")
                }
                switch next.mode {
                case .openCode:
                    guard store.isNetworkActive else { throw CancellationError() }
                    if next.remoteStage == nil {
                        next.remoteStage = try await store.beginXcodeArchive(size: next.size)
                        guard let latest = record, latest.id == next.id else { throw CancellationError() }
                        next.cancelRequested = latest.cancelRequested
                        try save(next)
                        if next.cancelRequested { throw CancellationError() }
                    }
                    guard let stage = next.remoteStage else { throw GatewayError("Import expired or unavailable") }
                    publish(next, phase: .uploading, detail: pauseDetail(next), canResume: true)
                    try await store.resumeXcodeArchive(stage: stage, source: local, size: next.size, sha256: next.sha256) { offset, total in
                        guard var current = self.record, current.id == value.id, !current.cancelRequested else { return }
                        current.offset = offset
                        self.record = current
                        self.publish(current, phase: .uploading, detail: self.pauseDetail(current), canResume: true)
                    }
                    guard record?.id == next.id, record?.cancelRequested == false else { throw CancellationError() }
                    finish(next, phase: .finished)
                case .gateway:
                    guard case .codex(let api) = host, api.supportsSystemXtoolBackgroundImport else { throw GatewayError("Update the server to import Xcode in the background.") }
                    if next.jobID == nil || KeychainStore.read(ticketKey(next)) == nil {
                        guard api.isNetworkActive, api.ready else { throw CancellationError() }
                        let response = try await api.call("xtool/importBackgroundStart", ["size": next.size, "sha256": next.sha256, "confirmed": true, "requestId": next.id.uuidString])
                        guard let id = response["id"] as? String, validHex(id, count: 48),
                              let token = response["token"] as? String, validHex(token, count: 64),
                              response["path"] as? String == "/xtool/importBackground/" + id,
                              (response["size"] as? NSNumber)?.int64Value == next.size,
                              let latest = record, latest.id == next.id else { throw GatewayError("Invalid background import receipt.") }
                        next.cancelRequested = latest.cancelRequested
                        next.jobID = id
                        guard KeychainStore.save(token, for: ticketKey(next)) else { throw GatewayError("Could not save background import authorization.") }
                        try save(next)
                        if next.cancelRequested { throw CancellationError() }
                    }
                    let state = try await status(next)
                    guard record?.id == next.id, record?.cancelRequested == false else { throw CancellationError() }
                    if state.imported { finish(next, phase: .finished); return }
                    guard !["receiving", "publishing"].contains(state.state), state.offset >= 0, state.offset <= next.size else { throw GatewayError("Server is still processing the archive. Retry later.") }
                    next.offset = state.offset; next.uploadOffset = state.offset
                    guard !["canceled", "expired"].contains(state.state) else {
                        finish(next, phase: .failed, error: "Server import expired or was canceled. Choose the archive again.")
                        return
                    }
                    let uploadFile: URL
                    if next.offset == 0 { uploadFile = local }
                    else if next.offset == next.size {
                        uploadFile = try suffix(next)
                        try? FileManager.default.removeItem(at: uploadFile)
                        guard FileManager.default.createFile(atPath: uploadFile.path, contents: Data(), attributes: [.posixPermissions: 0o600]) else { throw GatewayError("Could not prepare archive verification.") }
                    } else {
                        uploadFile = try suffix(next)
                        try await worker.suffix(source: local, target: uploadFile, offset: next.offset, size: next.size)
                    }
                    guard record?.id == next.id, record?.cancelRequested == false, !Task.isCancelled else { throw CancellationError() }
                    var request = try authorizedRequest(next, method: "POST")
                    request.setValue(String(next.offset), forHTTPHeaderField: "X-Opened-Upload-Offset")
                    request.setValue(String(next.size - next.offset), forHTTPHeaderField: "Content-Length")
                    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                    next.phase = .uploading
                    try save(next)
                    let upload = background.uploadTask(with: request, fromFile: uploadFile)
                    upload.taskDescription = next.id.uuidString
                    activeTaskIdentifier = upload.taskIdentifier
                    publish(next, phase: .uploading, detail: CatalogLanguage.text("Системная фоновая передача iOS.", "iOS system background transfer.", "Системна фонова передача iOS."), canResume: true)
                    operation = nil; endGrace()
                    upload.resume()
                case .legacy:
                    guard case .codex(let api) = host, api.isNetworkActive, api.ready else { throw CancellationError() }
                    let reader = XtoolArchiveReader(url: local)
                    do {
                        _ = try await reader.prepare()
                        publish(next, phase: .uploading, detail: pauseDetail(next), canResume: true)
                        try await api.importXcodeArchive(reader: reader, size: next.size) { offset, total in
                            guard var current = self.record, current.id == value.id, !current.cancelRequested else { return }
                            current.offset = offset; self.record = current
                            self.publish(current, phase: .uploading, detail: self.pauseDetail(current), canResume: true)
                        }
                        await reader.close()
                    } catch { await reader.close(); throw error }
                    guard record?.id == next.id, record?.cancelRequested == false else { throw CancellationError() }
                    finish(next, phase: .finished)
                }
            } catch {
                guard var current = record, current.id == value.id else { return }
                operation = nil; endGrace()
                if current.cancelRequested { cancel(scope: current.scope); return }
                current.phase = .paused; try? save(current)
                publish(current, phase: .paused, error: error is CancellationError ? nil : L10n.error(error), detail: pauseDetail(current), canResume: true)
                if pendingReconnect, let host = currentHost, let store = currentStore, UIApplication.shared.applicationState == .active {
                    pendingReconnect = false
                    resume(scope: current.scope, host: host, store: store)
                }
            }
        }
    }

    private func validHex(_ value: String, count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    private func authorizedRequest(_ value: Record, method: String) throws -> URLRequest {
        guard let id = value.jobID, validHex(id, count: 48),
              let token = KeychainStore.read(ticketKey(value)), validHex(token, count: 64),
              var components = URLComponents(string: value.endpoint), components.scheme == "https",
              components.host != nil, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { throw GatewayError("Background import authorization unavailable.") }
        components.path = "/xtool/importBackground/" + id
        guard let url = components.url else { throw GatewayError("Invalid import endpoint.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
    private struct RemoteStatus { let state: String; let offset: Int64; let imported: Bool }
    private func status(_ value: Record, method: String = "GET") async throws -> RemoteStatus {
        let request = try authorizedRequest(value, method: method)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(pin: nil), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url, data.count <= 65536,
              (200..<300).contains(http.statusCode),
              let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              parsed["id"] as? String == value.jobID,
              let state = parsed["state"] as? String,
              let offset = (parsed["offset"] as? NSNumber)?.int64Value,
              (parsed["size"] as? NSNumber)?.int64Value == value.size,
              offset >= 0, offset <= value.size else { throw GatewayError("Could not confirm background upload status.") }
        return RemoteStatus(state: state, offset: offset, imported: parsed["imported"] as? Bool == true && offset == value.size)
    }
    func profileRemoved(_ profileID: UUID) {
        guard let value = record, value.profileID == profileID else { return }
        cancel(scope: value.scope)
    }

    func cancel(scope: String) {
        guard var value = record, value.scope == scope else { return }
        if value.cancelRequested && operation != nil { return }
        value.cancelRequested = true; record = value; try? save(value)
        if operation != nil { operation?.cancel(); return }
        operation = Task { @MainActor in
            let tasks = await background.allTasks
            tasks.filter { $0.taskDescription == value.id.uuidString }.forEach { $0.cancel() }
            var cleanupConfirmed = true
            if value.mode == .gateway, value.jobID == nil, value.size > 0 { cleanupConfirmed = false }
            if value.mode == .gateway, value.jobID == nil, let host = currentHost, let store = currentStore,
               self.scope(host: host, store: store) == value.scope, case .codex(let api) = host, api.isNetworkActive, api.ready,
               value.size > 0, !value.sha256.isEmpty {
                if let response = try? await api.call("xtool/importBackgroundCancel", ["requestId": value.id.uuidString, "confirmed": true]) {
                    if response["imported"] as? Bool == true { finish(value, phase: .finished); return }
                    cleanupConfirmed = response["canceled"] as? Bool == true
                } else { cleanupConfirmed = false }
            }
            if value.mode == .gateway, value.jobID != nil {
                if let remote = try? await status(value, method: "DELETE") {
                    if remote.imported { finish(value, phase: .finished); return }
                    cleanupConfirmed = ["canceled", "expired"].contains(remote.state)
                } else { cleanupConfirmed = false }
            }
            if value.mode == .openCode, let stage = value.remoteStage {
                if let host = currentHost, let store = currentStore, self.scope(host: host, store: store) == value.scope, store.isNetworkActive {
                    cleanupConfirmed = (try? await store.cancelXcodeArchive(stage: stage)) != nil
                } else { cleanupConfirmed = false }
            }
            guard record?.id == value.id else { return }
            finish(value, phase: .cancelled, error: cleanupConfirmed ? nil : CatalogLanguage.text("Передача отменена локально. Сервер не подтвердил удаление временного файла.", "Transfer cancelled locally. The server did not confirm temporary-file cleanup.", "Передачу скасовано локально. Сервер не підтвердив видалення тимчасового файлу."))
        }
    }
    private func finish(_ value: Record, phase: Phase, error: String? = nil) {
        guard record?.id == value.id else { return }
        operation = nil; endGrace()
        pendingReconnect = false
        activeTaskIdentifier = nil
        let completed = phase == .finished ? value.size : record?.offset ?? value.offset
        record = nil
        if let url = try? journalURL() { try? FileManager.default.removeItem(at: url) }
        removeFiles(value)
        publish(value, phase: phase, completed: completed, error: error)
    }
    private func restoreTasks(_ tasks: [URLSessionTask]) {
        backgroundRestored = true
        guard let value = record else { tasks.forEach { $0.cancel() }; return }
        let matching = tasks.filter { $0.taskDescription == value.id.uuidString && ($0.state == .running || $0.state == .suspended) }
        for task in tasks where task.taskDescription != value.id.uuidString { task.cancel() }
        if value.cancelRequested {
            matching.forEach { $0.cancel() }
            if value.mode == .gateway && value.jobID != nil { cancel(scope: value.scope) }
            else if let host = currentHost, let store = currentStore { reconnect(host: host, store: store) }
            else { publish(value, phase: .paused, detail: CatalogLanguage.text("Ожидаем подключения для завершения отмены.", "Waiting for connection to finish cancellation.", "Очікуємо підключення для завершення скасування."), canResume: false) }
            return
        }
        if value.mode != .gateway { matching.forEach { $0.cancel() } }
        if value.mode == .gateway, let active = matching.first, !value.cancelRequested {
            activeTaskIdentifier = active.taskIdentifier
            for duplicate in matching.dropFirst() { duplicate.cancel() }
            if active.state == .suspended { active.resume() }
            publish(value, phase: .uploading, detail: CatalogLanguage.text("Фоновая передача iOS продолжается.", "iOS background transfer continues.", "Фонова передача iOS триває."), canResume: true)
        } else if let host = currentHost, let store = currentStore {
            reconnect(host: host, store: store)
        }
    }
    func didSend(description: String?, identifier: Int, total: Int64) {
        guard let value = record, value.mode == .gateway, description == value.id.uuidString, !value.cancelRequested,
              activeTaskIdentifier == nil || activeTaskIdentifier == identifier else { return }
        publish(value, phase: .uploading, completed: min(value.size, value.uploadOffset + max(0, total)), detail: CatalogLanguage.text("Отправлено устройством; сервер проверит архив.", "Sent by the device; the server will verify the archive.", "Надіслано пристроєм; сервер перевірить архів."), canResume: true)
    }
    func didComplete(description: String?, identifier: Int, status: Int?, finalURL: URL?, data: Data, error: Error?) {
        guard var value = record, value.mode == .gateway, description == value.id.uuidString, !value.cancelRequested,
              activeTaskIdentifier == nil || activeTaskIdentifier == identifier else { return }
        activeTaskIdentifier = nil
        let expectedURL = (try? authorizedRequest(value, method: "GET"))?.url
        if error == nil, finalURL != nil, finalURL == expectedURL, let status, (200..<300).contains(status),
           let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           info["id"] as? String == value.jobID, info["imported"] as? Bool == true,
           (info["offset"] as? NSNumber)?.int64Value == value.size {
            finish(value, phase: .finished)
        } else {
            if let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               info["id"] as? String == value.jobID,
               let offset = (info["offset"] as? NSNumber)?.int64Value, offset >= 0, offset <= value.size {
                value.offset = offset
            }
            value.phase = .paused
            try? save(value)
            publish(value, phase: .paused, detail: pauseDetail(value), canResume: true)
        }
    }
    func handleBackgroundEvents(_ handler: @escaping () -> Void) { completionHandler = handler; _ = background }
    func finishBackgroundEvents() { let handler = completionHandler; completionHandler = nil; handler?() }
}
