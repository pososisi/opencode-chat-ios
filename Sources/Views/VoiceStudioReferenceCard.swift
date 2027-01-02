import AVFoundation
import CryptoKit
import SwiftUI

struct VoiceStudioReferenceCandidate: Equatable {
    let record: VoiceNoteRecord
    let transcript: String
}

/// Private device journal: no transcript, audio, credentials or server path.
/// A profile upload reservation is recorded before the POST; interrupted
/// uploads are not automatically tried again. Reuse the same verified profile
/// for subsequent commands referring to the same locally recorded sample.
@MainActor
private enum VoiceStudioReferenceJournal {
    struct Entry: Codable {
        let fingerprint: String
        let consent: VoiceStudioReferenceConsent
        var handle: VoiceStudioReferenceHandle?
    }
    private static func url() throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                             appropriateFor: nil, create: true)
            .appendingPathComponent("OpenedVoiceStudioReferences", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let values = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw VoiceAudioError.exportFailed }
        var protection = URLResourceValues(); protection.isExcludedFromBackup = true
        try dir.setResourceValues(protection)
        return dir.appendingPathComponent("journal.json")
    }
    private static func load() throws -> [String: Entry] {
        let file = try url()
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 1_048_576
        else { throw VoiceAudioError.exportFailed }
        return try JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))
    }
    private static func save(_ values: [String: Entry]) throws {
        let data = try JSONEncoder().encode(values)
        guard values.count <= 128, data.count <= 1_048_576 else { throw VoiceAudioError.exportFailed }
        try data.write(to: url(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private static func key(scope: String, note: UUID) -> String { scope + ":" + note.uuidString }
    static func entry(scope: String, note: UUID) throws -> Entry? { try load()[key(scope: scope, note: note)] }
    static func reserve(scope: String, note: UUID, fingerprint: String, consent: VoiceStudioReferenceConsent) throws {
        var entries = try load(); let id = key(scope: scope, note: note)
        guard entries[id] == nil else { throw VoiceAudioError.exportFailed }
        entries[id] = .init(fingerprint: fingerprint, consent: consent, handle: nil)
        try save(entries)
    }
    static func finish(scope: String, note: UUID, fingerprint: String, handle: VoiceStudioReferenceHandle) throws {
        var entries = try load(); let id = key(scope: scope, note: note)
        guard entries[id]?.fingerprint == fingerprint, entries[id]?.handle == nil else { throw VoiceAudioError.exportFailed }
        entries[id]?.handle = handle
        try save(entries)
    }
    static func remove(scope: String, note: UUID, expected: Entry) throws {
        var entries = try load(); let id = key(scope: scope, note: note)
        guard entries[id]?.consent == expected.consent, entries[id]?.handle == expected.handle else { throw VoiceAudioError.exportFailed }
        entries.removeValue(forKey: id)
        try save(entries)
    }
}

private enum VoiceStudioReferenceWAVConversion {
    /// Decode only the selected local recording, not a network path. No
    /// transcript or reference is generated from a substitute recording.
    static func wav(_ record: VoiceNoteRecord) throws -> Data {
        guard record.duration.isFinite, record.duration >= 1, record.duration <= 20,
              record.byteCount <= 20 * 1024 * 1024 else { throw VoiceAudioError.exportFailed }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vs-reference-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("recording.m4a")
        let output = root.appendingPathComponent("reference.wav")
        try VoiceNoteStore.audioData(for: record).write(to: input, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let reader = try AVAudioFile(forReading: input, commonFormat: .pcmFormatInt16, interleaved: true)
        let format = reader.processingFormat
        guard format.sampleRate.isFinite, (8_000...96_000).contains(format.sampleRate),
              (1...2).contains(format.channelCount), reader.length > 0,
              Double(reader.length) / format.sampleRate <= 20,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)
        else { throw VoiceAudioError.exportFailed }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        var writer: AVAudioFile? = try AVAudioFile(forWriting: output, settings: settings,
                                                  commonFormat: .pcmFormatInt16, interleaved: true)
        while reader.framePosition < reader.length {
            try Task.checkCancellation()
            try reader.read(into: buffer, frameCount: buffer.frameCapacity)
            guard buffer.frameLength > 0 else { throw VoiceAudioError.exportFailed }
            try writer?.write(from: buffer)
        }
        writer = nil
        try Task.checkCancellation()
        let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 44, size <= VoiceStudioReferenceAudio.maximumBytes else { throw VoiceAudioError.exportFailed }
        return try Data(contentsOf: output)
    }
}

/// A final assistant marker presents this card. Rendering it, scrolling,
/// playing local history and sending regular notes never upload anything.
@MainActor
struct VoiceStudioReferenceCard: View {
    let request: VoiceStudioReferenceRequest
    let candidate: VoiceStudioReferenceCandidate?
    let scope: String
    let conversationID: String
    let messageID: String
    let isCurrentScope: () -> Bool
    @EnvironmentObject private var store: AppStore
    @State private var confirming = false
    @State private var deleting = false
    @State private var task: Task<Void, Never>?
    @State private var problem: String?
    @State private var revision = UUID()
    @State private var result: VoiceNoteRecord?
    @State private var confirmationSnapshot: VoiceStudioPreferences.Snapshot?
    @State private var confirmationCandidate: VoiceStudioReferenceCandidate?
    @State private var confirmationRequest: VoiceStudioReferenceRequest?
    @State private var operationID = UUID()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var scopeHash: String {
        SHA256.hash(data: Data("\(scope.utf8.count):\(scope)\(conversationID.utf8.count):\(conversationID)".utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
    private var outputID: String {
        let material = "\(messageID.utf8.count):\(messageID)\(request.text.utf8.count):\(request.text)\(request.instructions.utf8.count):\(request.instructions)"
        return "voicestudio-reference:" + SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private var currentResult: VoiceNoteRecord? {
        guard let result, result.belongsTo(scope: scope, conversationID: conversationID),
              VoiceNoteStore.record(scope: scope, conversationID: conversationID, messageID: outputID)?.id == result.id else { return nil }
        return result
    }
    private var snapshot: VoiceStudioPreferences.Snapshot? {
        guard let value = VoiceStudioPreferences.snapshot, value.hasKey,
              let model = value.configuration.ttsModel,
              value.ttsModels.contains(where: { $0.id == model && $0.supportsCloning == true }) else { return nil }
        return value
    }
    private var eligible: VoiceStudioReferenceCandidate? {
        guard let candidate, !candidate.record.isPending, candidate.record.accepted,
              candidate.record.belongsTo(scope: scope, conversationID: conversationID),
              candidate.record.duration >= 1, candidate.record.duration <= 20,
              candidate.record.matchesTranscript(candidate.transcript) else { return nil }
        return candidate
    }
    private var journal: VoiceStudioReferenceJournal.Entry? {
        let _ = revision
        guard let record = eligible?.record else { return nil }
        return try? VoiceStudioReferenceJournal.entry(scope: scopeHash, note: record.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let result = currentResult {
                ScopedVoiceNoteBubble(record: result, isUser: false, isCurrentScope: {
                    isCurrentScope() && currentResult?.id == result.id
                })
            } else {
                Label(t("Голос по образцу", "Voice from sample", "Голос за зразком"), systemImage: "waveform")
                    .font(.headline)
                if eligible == nil {
                    Text(t("Нужна предшествующая голосовая запись в этом чате (1–20 секунд).", "An earlier voice note in this chat (1–20 seconds) is required.", "Потрібен попередній голосовий запис у цьому чаті (1–20 секунд)."))
                        .font(.caption).foregroundStyle(.secondary)
                } else if snapshot == nil {
                    Text(t("В настройках VoiceStudio выберите проверенную модель с клонированием и ключом.", "Choose a verified cloning model and key in VoiceStudio settings.", "У налаштуваннях VoiceStudio виберіть перевірену модель з клонуванням і ключем."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    if let sample = eligible {
                        Text(t("Образец: ", "Sample: ", "Зразок: ") + sample.record.createdAt.formatted(date: .abbreviated, time: .shortened) + " · " + String(Int(sample.record.duration.rounded())) + " s")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        guard isCurrentScope(), let target = snapshot, let sample = eligible, task == nil else { return }
                        confirmationCandidate = sample; confirmationRequest = request; confirmationSnapshot = target; deleting = false; confirming = true
                    } label: {
                        Label(task != nil ? t("Готовлю голос…", "Preparing voice…", "Готую голос…") :
                            t("Создать голосовое", "Generate voice message", "Створити голосове"), systemImage: "play.circle")
                            .frame(maxWidth: .infinity)
                    }.nativeStretchActionButton().tint(AppTheme.accent).disabled(task != nil)
                }
            }
            if let entry = journal, entry.fingerprint == VoiceStudioPreferences.snapshot?.credentialFingerprint {
                Button(t("Удалить образец с сервера", "Delete server sample", "Видалити зразок із сервера"), role: .destructive) {
                    guard isCurrentScope(), entry.consent.scope == scopeHash, let target = VoiceStudioPreferences.snapshot, let sample = eligible else { return }
                    confirmationCandidate = sample; confirmationRequest = request; confirmationSnapshot = target; deleting = true; confirming = true
                }.font(.caption).disabled(task != nil)
            }
            if let problem { Text(verbatim: problem).font(.caption).foregroundStyle(AppTheme.warning) }
        }
        .padding(10).frame(maxWidth: 320, alignment: .leading)
        .background(GlassRoundedBackground(cornerRadius: 18))
        .task(id: scopeHash + ":" + outputID) {
            result = nil
            guard isCurrentScope() else { return }
            result = VoiceNoteStore.record(scope: scope, conversationID: conversationID, messageID: outputID)
        }
        .onDisappear { operationID = UUID(); task?.cancel(); task = nil; confirming = false; deleting = false }
        .confirmationDialog(deleting
            ? t("Удалить образец VoiceStudio?", "Delete VoiceStudio sample?", "Видалити зразок VoiceStudio?")
            : t("Использовать запись как образец?", "Use the recording as a sample?", "Використати запис як зразок?"),
                            isPresented: $confirming, titleVisibility: .visible) {
            if deleting {
                Button(t("Удалить", "Delete", "Видалити"), role: .destructive) { deleteSample() }
            } else {
                Button(t("Это мой голос", "It's my voice", "Це мій голос")) { start(basis: .ownVoice) }
                Button(t("У меня есть разрешение", "I have the speaker's permission", "Я маю дозвіл мовця")) { start(basis: .speakerPermission) }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            if deleting {
                Text(t("Удаляется только созданный этой функцией образец. Голосовые в чате сохраняются.",
                       "Only the sample created by this feature is deleted. Chat voice messages remain.",
                       "Видаляється лише створений цією функцією зразок. Голосові в чаті зберігаються."))
            } else {
                Text(verbatim: (confirmationSnapshot?.configuration.endpoint ?? "") + "\n\n" +
                     t("На этот сервер будут переданы запись и её расшифровка, а также текст озвучивания ниже. Образец сохранится в VoiceStudio до удаления; на iPhone доступен для повторного использования 24 часа. Агент не получит аудио или ключ. Используйте только свой голос или голос с разрешения владельца.",
                       "The recording, its transcript and the requested speech below go to this server. VoiceStudio retains the sample until deleted; the iPhone can reuse it for 24 hours. The agent gets neither audio nor key. Use your own voice or one you have permission to use.",
                       "На цей сервер буде передано запис, його розшифровку й текст озвучення нижче. Зразок зберігається до видалення; iPhone може використати його повторно протягом 24 годин. Агент не отримає аудіо чи ключ. Використовуйте свій голос або голос із дозволу власника.") +
                     "\n\n" + (confirmationRequest?.text ?? "") + ((confirmationRequest?.instructions ?? "").isEmpty ? "" : "\n" + (confirmationRequest?.instructions ?? "")))
            }
        }
    }

    private func validate(_ value: VoiceStudioPreferences.Snapshot) throws {
        try Task.checkCancellation()
        guard isCurrentScope(), VoiceStudioPreferences.isCurrent(value), !scope.isEmpty, !conversationID.isEmpty
        else { throw CancellationError() }
    }

    private func start(basis: VoiceStudioReferenceConsent.Basis) {
        guard task == nil, currentResult == nil, let candidate = confirmationCandidate, candidate == eligible,
              let confirmedRequest = confirmationRequest, confirmedRequest == request, let value = confirmationSnapshot,
              let model = value.configuration.ttsModel, snapshot == value, isCurrentScope() else { return }
        let ticket = UUID(); operationID = ticket; problem = nil
        task = Task { @MainActor in
            defer { if operationID == ticket { task = nil; revision = UUID() } }
            do {
                try validate(value)
                let client = try VoiceStudioPreferences.client(for: value)
                let handle: VoiceStudioReferenceHandle
                if let entry = try VoiceStudioReferenceJournal.entry(scope: scopeHash, note: candidate.record.id) {
                    guard entry.fingerprint == value.credentialFingerprint, let stored = entry.handle,
                          stored.scope == scopeHash, stored.model == model,
                          stored.expiresAt > Date() else {
                        problem = t("Образец уже запрашивался. Проверьте профиль на сервере или удалите старый образец.", "A sample was already requested. Check the server profile or delete the old sample.", "Зразок уже запитувався. Перевірте профіль на сервері або видаліть старий зразок.")
                        return
                    }
                    handle = stored
                } else {
                    // No upload until both user confirmation and the agent
                    // command. Save reservation before crossing trust boundary.
                    let conversion = Task.detached(priority: .utility) { try VoiceStudioReferenceWAVConversion.wav(candidate.record) }
                    let wav = try await withTaskCancellationHandler(operation: { try await conversion.value }, onCancel: { conversion.cancel() })
                    try validate(value)
                    let consent = VoiceStudioReferenceConsent(scope: scopeHash, basis: basis)
                    var reserved = false
                    handle = try await client.uploadReference(wav: wav, transcript: candidate.transcript, model: model, consent: consent, beforeUpload: {
                        try validate(value)
                        if !reserved {
                            try VoiceStudioReferenceJournal.reserve(scope: scopeHash, note: candidate.record.id, fingerprint: value.credentialFingerprint, consent: consent)
                            reserved = true
                        }
                    })
                    // Persist even if the view vanished after remote success.
                    try VoiceStudioReferenceJournal.finish(scope: scopeHash, note: candidate.record.id, fingerprint: value.credentialFingerprint, handle: handle)
                    revision = UUID()
                }
                try validate(value)
                let data = try await client.synthesize(text: confirmedRequest.text, model: model, reference: handle, scope: scopeHash,
                    instructions: confirmedRequest.instructions, speed: 1, language: nil, beforeGeneration: { try validate(value) })
                try validate(value)
                let playable = try AVAudioPlayer(data: data)
                guard playable.duration.isFinite, playable.duration > 0 else { throw VoiceAudioError.exportFailed }
                result = try VoiceNoteStore.save(data: data, filename: "voicestudio-reference.wav", duration: playable.duration,
                    scope: scope, conversationID: conversationID, messageID: outputID)
            } catch {
                if operationID == ticket && isCurrentScope() && !Task.isCancelled {
                    problem = t("VoiceStudio не завершил запрос. Запись в чате сохранена.", "VoiceStudio did not complete the request. Your local recording is intact.", "VoiceStudio не завершив запит. Запис у чаті збережено.")
                }
            }
        }
    }

    private func deleteSample() {
        guard task == nil, let candidate = confirmationCandidate, candidate == eligible, confirmationRequest == request, let entry = journal,
              let value = confirmationSnapshot, entry.fingerprint == value.credentialFingerprint, isCurrentScope() else { return }
        let ticket = UUID(); operationID = ticket; problem = nil
        task = Task { @MainActor in
            defer { if operationID == ticket { task = nil; revision = UUID() } }
            do {
                try validate(value)
                let client = try VoiceStudioPreferences.client(for: value)
                if let handle = entry.handle {
                    try await client.deleteReference(handle, scope: scopeHash, beforeDelete: { try validate(value) })
                } else {
                    let removed = try await client.deletePendingReference(entry.consent, scope: scopeHash,
                        expectedEndpoint: value.configuration.endpoint, beforeDelete: { try validate(value) })
                    guard removed else {
                        problem = t("Профиль ещё не найден. Проверьте VoiceStudio; загрузка могла не завершиться.", "Profile not found yet. Check VoiceStudio; the upload may not have finished.", "Профіль ще не знайдено. Перевірте VoiceStudio; завантаження могло не завершитися.")
                        return
                    }
                }
                try VoiceStudioReferenceJournal.remove(scope: scopeHash, note: candidate.record.id, expected: entry)
            } catch {
                if operationID == ticket && isCurrentScope() && !Task.isCancelled {
                    problem = t("Не удалось подтвердить удаление образца.", "Sample deletion could not be confirmed.", "Не вдалося підтвердити видалення зразка.")
                }
            }
        }
    }
}
