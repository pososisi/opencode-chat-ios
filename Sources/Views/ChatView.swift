import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var draftSession: SessionInfo
    @State private var activeID: String
    @State private var draft = ""
    @State private var attachments: [PromptAttachment] = []
    @State private var outgoing: [OutgoingMessage] = []
    @State private var failures: [FailedMessage] = []
    @State private var attachmentError: String?
    @State private var isLoadingAttachments = false
    @State private var isPreparingSession = false
    @State private var isDropTargeted = false
    @State private var showFileImporter = false
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var showModelPicker = false
    @State private var showProcess = false
    @FocusState private var composerFocused: Bool

    private let maxAttachmentBytes = 20 * 1024 * 1024

    init(session: SessionInfo) {
        _draftSession = State(initialValue: session)
        _activeID = State(initialValue: session.id)
    }

    private var currentSession: SessionInfo {
        store.session(id: activeID) ?? draftSession
    }

    private var isDraft: Bool {
        currentSession.isDraft
    }

    private var messages: [OpenCodeMessage] {
        (store.messagesBySession[activeID] ?? []).filter { $0.isVisible }
    }

    private var isBusy: Bool {
        store.busySessions.contains(activeID)
    }

    private var progress: SessionProgress? {
        store.progress(for: activeID)
    }

    private var pendingPermissions: [PermissionRequest] {
        store.pendingPermissions[activeID] ?? []
    }

    private var modelName: String {
        guard let ref = currentSession.model else { return "Модель не выбрана" }
        if let match = store.models.first(where: { $0.providerID == ref.providerID && $0.modelID == ref.id }) {
            return match.name
        }
        return ref.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if store.messagesBySession[activeID] == nil && !isDraft {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if messages.isEmpty && !isBusy && outgoing.isEmpty && failures.isEmpty {
                        emptyState
                    }

                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 7) {
                            if shouldShowProcessPill(for: message), let progress {
                                ProcessPill(progress: progress) {
                                    showProcess = true
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            MessageBubble(message: message)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(message.id)
                    }

                    ForEach(outgoing) { item in
                        OutgoingBubble(message: item)
                            .id(item.id)
                    }

                    ForEach(failures) { item in
                        FailedBubble(message: item) {
                            retry(item)
                        } onDelete: {
                            failures.removeAll { $0.id == item.id }
                        }
                        .id(item.id)
                    }

                    if isBusy {
                        WorkingBubble(progress: progress) {
                            showProcess = true
                        }
                        .id("working")
                    } else if let progress, shouldShowDetachedProcessPill(progress) {
                        ProcessPill(progress: progress) {
                            showProcess = true
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _ in
                scrollToBottom(proxy)
            }
            .onChange(of: messages.last?.displayText) { _ in
                scrollToBottom(proxy)
            }
            .onChange(of: outgoing.count) { _ in
                scrollToBottom(proxy)
            }
            .onChange(of: failures.count) { _ in
                scrollToBottom(proxy)
            }
            .onChange(of: isBusy) { busy in
                if busy {
                    scrollToWorking(proxy)
                } else {
                    scrollToBottom(proxy)
                }
            }
            .onChange(of: progress?.phase) { _ in
                if isBusy {
                    scrollToWorking(proxy)
                }
            }
            .onChange(of: store.messagesBySession[activeID]) { updated in
                purgeOutgoing(with: updated)
            }
        }
        .background(AppTheme.chatBackground)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let permission = pendingPermissions.first {
                    PermissionCard(
                        request: permission,
                        extraCount: pendingPermissions.count - 1,
                        onReply: { decision in
                            Task { @MainActor in
                                await store.replyPermission(
                                    sessionID: activeID,
                                    requestID: permission.id,
                                    decision: decision
                                )
                            }
                        }
                    )
                }
                composer
            }
        }
        .navigationTitle(currentSession.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    showModelPicker = true
                } label: {
                    Image(systemName: "cpu")
                }
                .accessibilityLabel("Модель: \(modelName)")
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        showModelPicker = true
                    } label: {
                        Label("Модель: \(modelName)", systemImage: "cpu")
                    }

                    Button {
                        newName = currentSession.displayTitle
                        isRenaming = true
                    } label: {
                        Label("Переименовать чат", systemImage: "pencil")
                    }
                    .disabled(isDraft)

                    Button(role: .destructive) {
                        deleteSession()
                    } label: {
                        Label("Удалить чат", systemImage: "trash")
                    }
                    .disabled(isDraft)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("Название чата", isPresented: $isRenaming) {
            TextField("Название", text: $newName)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                rename()
            }
        }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(
                session: currentSession,
                onPick: isDraft ? { model in draftPick(model) } : nil
            )
                .environmentObject(store)
        }
        .sheet(isPresented: $showProcess) {
            ProcessSummaryView(sessionID: activeID)
                .environmentObject(store)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .task {
            if isDraft {
                store.prepareDraftMessages(sessionID: activeID)
            } else {
                await store.loadMessages(sessionID: activeID)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(AppTheme.accent)

            Text(currentSession.displayTitle)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            Text("Модель: \(modelName)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("Напишите сообщение — OpenCode продолжит этот чат.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private var composer: some View {
        VStack(spacing: 7) {
            if isDropTargeted {
                Label("Отпустите файл, чтобы прикрепить", systemImage: "arrow.down.doc.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if !attachments.isEmpty {
                attachmentStrip
            }

            if let attachmentError {
                Text(attachmentError)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }

            HStack(alignment: .bottom, spacing: 7) {
                Button {
                    showFileImporter = true
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Прикрепить файл")

                TextField(isBusy ? "Можно печатать…" : "Сообщение", text: $draft, axis: .vertical)
                    .font(.body)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .focused($composerFocused)
                    .padding(.vertical, 8)
                    .frame(minHeight: 36, alignment: .center)

                Button {
                    if isBusy {
                        stop()
                    } else {
                        send()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(actionButtonFill)
                            .frame(width: 36, height: 36)
                            .shadow(
                                color: actionButtonShadow,
                                radius: 7,
                                x: 0,
                                y: 3
                            )

                        if isPreparingSession {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else if isBusy {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .opacity(isBusy || isPreparingSession || canSend ? 1 : 0.55)
                }
                .buttonStyle(.plain)
                .disabled((!isBusy && !canSend) || isPreparingSession)
                .accessibilityLabel(isBusy ? "Остановить ответ" : "Отправить сообщение")
            }
            .padding(.leading, 5)
            .padding(.trailing, 5)
            .padding(.vertical, 5)
            .background(glassComposerBackground)
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? AppTheme.accent : Color.clear,
                        lineWidth: 2
                    )
            )
            .overlay(alignment: .trailing) {
                if isLoadingAttachments {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 48)
                }
            }
            .onDrop(
                of: [UTType.fileURL, .image, .pdf, .plainText, .data],
                isTargeted: $isDropTargeted
            ) { providers in
                handleDrop(providers)
            }
            .animation(.easeInOut(duration: 0.18), value: isDropTargeted)
        }
        .padding(.horizontal, 12)
        .padding(.top, 7)
        .padding(.bottom, 5)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
        }
    }

    private var glassComposerBackground: some View {
        Capsule(style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                            ? [
                                Color.white.opacity(0.055),
                                Color(uiColor: .systemGray5).opacity(0.42),
                                Color.black.opacity(0.08)
                            ]
                            : [
                                Color.white.opacity(0.68),
                                Color(uiColor: .systemGray5).opacity(0.58),
                                Color.white.opacity(0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.16 : 0.55),
                                AppTheme.glassStroke,
                                Color.black.opacity(colorScheme == .dark ? 0.16 : 0.05)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.10), radius: 12, x: 0, y: 5)
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    attachmentChip(attachment)
                }
                if !attachments.isEmpty {
                    Button {
                        attachments = []
                        attachmentError = nil
                    } label: {
                        Text("Очистить")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Color.secondary.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
        }
    }

    private func attachmentChip(_ attachment: PromptAttachment) -> some View {
        HStack(spacing: 7) {
            Image(systemName: iconName(for: attachment.mimeType))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.name)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                Text(AppFormat.bytes(attachment.byteCount))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }

            Button {
                attachments.removeAll { $0.id == attachment.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AppTheme.glassStroke, lineWidth: 1)
        )
        .frame(maxWidth: 230)
    }

    private var actionButtonFill: AnyShapeStyle {
        if isBusy {
            return AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.93, green: 0.32, blue: 0.36), AppTheme.danger],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        }
        if canSend || isPreparingSession {
            return AnyShapeStyle(LinearGradient(
                colors: [AppTheme.accentBright, AppTheme.accent],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        }
        return AnyShapeStyle(Color.secondary.opacity(0.28))
    }

    private var actionButtonShadow: Color {
        if isBusy {
            return AppTheme.danger.opacity(0.28)
        }
        return canSend ? AppTheme.accent.opacity(0.32) : Color.clear
    }

    private var canSend: Bool {
        !isBusy
            && !isPreparingSession
            && !isLoadingAttachments
            && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
    }

    private func shouldShowProcessPill(for message: OpenCodeMessage) -> Bool {
        guard !isBusy, message.isAssistant, let progress else { return false }
        return progress.assistantMessageID == message.id
            && progress.state != .running
            && !progress.steps.isEmpty
    }

    private func shouldShowDetachedProcessPill(_ progress: SessionProgress) -> Bool {
        guard progress.state != .running, progress.steps.count > 1 else { return false }
        guard let id = progress.assistantMessageID else { return true }
        return !messages.contains { $0.id == id }
    }

    private func send() {
        guard canSend else { return }

        let text = draft
        let files = attachments
        draft = ""
        attachments = []
        attachmentError = nil

        performSend(text: text, files: files)
    }

    private func performSend(text: String, files: [PromptAttachment]) {
        let echo = OutgoingMessage(text: text, files: files)
        outgoing.append(echo)

        let pendingSession = currentSession
        isPreparingSession = pendingSession.isDraft

        Task { @MainActor in
            var session = pendingSession

            if session.isDraft {
                let project = store.projects.first { $0.id == session.projectID }
                guard let created = await store.createSession(
                    in: project,
                    directory: session.location?.directory,
                    model: session.model
                ) else {
                    let message = store.errorMessage ?? "Не удалось создать чат на сервере."
                    store.clearError()
                    outgoing.removeAll { $0.id == echo.id }
                    failures.append(FailedMessage(text: text, attachments: files, message: message))
                    isPreparingSession = false
                    return
                }
                draftSession = created
                activeID = created.id
                session = created
            }

            isPreparingSession = false
            let outcome = await store.sendPrompt(text, attachments: files, in: session)

            switch outcome {
            case .sent:
                purgeOutgoing(with: store.messagesBySession[session.id])
            case .failed(let message):
                outgoing.removeAll { $0.id == echo.id }
                failures.append(FailedMessage(text: text, attachments: files, message: message))
            }
        }
    }

    private func retry(_ item: FailedMessage) {
        failures.removeAll { $0.id == item.id }
        performSend(text: item.text, files: item.attachments)
    }

    private func purgeOutgoing(with updated: [OpenCodeMessage]?) {
        guard let updated, !outgoing.isEmpty else { return }
        let userTexts = Set(
            updated
                .filter(\.isUser)
                .map { $0.displayText.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
        guard !userTexts.isEmpty else { return }
        outgoing.removeAll { item in
            userTexts.contains(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func draftPick(_ model: ModelInfo) {
        draftSession = draftSession.withModel(
            ModelRef(id: model.modelID, providerID: model.providerID)
        )
    }

    private func stop() {
        Task { @MainActor in
            await store.interrupt(sessionID: activeID)
        }
    }

    private func rename() {
        let title = newName
        Task { @MainActor in
            await store.renameSession(currentSession, title: title)
        }
    }

    private func deleteSession() {
        Task { @MainActor in
            if await store.deleteSession(currentSession) {
                dismiss()
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        if let last = outgoing.last {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
            return
        }
        if let last = failures.last {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
            return
        }
        guard let last = messages.last else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private func scrollToWorking(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.25)) {
            proxy.scrollTo("working", anchor: .bottom)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        isDropTargeted = false
        isLoadingAttachments = true

        Task { @MainActor in
            var loaded: [PromptAttachment] = []
            var errors: [String] = []

            for provider in providers {
                do {
                    if let attachment = try await attachment(from: provider) {
                        loaded.append(attachment)
                    }
                } catch {
                    errors.append(error.localizedDescription)
                }
            }

            appendAttachments(loaded, errors: errors)
            isLoadingAttachments = false
        }

        return true
    }

    private func attachment(from provider: NSItemProvider) async throws -> PromptAttachment? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }

                    do {
                        let url: URL?
                        if let value = item as? URL {
                            url = value
                        } else if let data = item as? Data {
                            url = URL(dataRepresentation: data, relativeTo: nil)
                        } else {
                            url = nil
                        }

                        guard let url else {
                            continuation.resume(returning: nil)
                            return
                        }
                        continuation.resume(returning: try Self.readAttachment(at: url))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }

        let typeID = provider.registeredTypeIdentifiers.first { identifier in
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .data)
        }

        guard let typeID else { return nil }
        let type = UTType(typeID)

        return try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeID) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let data else {
                    continuation.resume(returning: nil)
                    return
                }
                guard data.count <= self.maxAttachmentBytes else {
                    continuation.resume(throwing: AttachmentError("Файл больше 20 МБ."))
                    return
                }

                let mime = type?.preferredMIMEType ?? "application/octet-stream"
                let ext = type?.preferredFilenameExtension ?? "bin"
                var name = provider.suggestedName ?? "Вложение"
                if URL(fileURLWithPath: name).pathExtension.isEmpty {
                    name += ".\(ext)"
                }
                continuation.resume(returning: PromptAttachment(name: name, mimeType: mime, data: data))
            }
        }
    }

    private static func readAttachment(at url: URL) throws -> PromptAttachment {
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        if values.isDirectory == true {
            throw AttachmentError("Папки пока нельзя прикреплять.")
        }
        if let size = values.fileSize, size > 20 * 1024 * 1024 {
            throw AttachmentError("Файл больше 20 МБ.")
        }

        let data = try Data(contentsOf: url)
        guard data.count <= 20 * 1024 * 1024 else {
            throw AttachmentError("Файл больше 20 МБ.")
        }

        let type = UTType(filenameExtension: url.pathExtension)
        let mime = type?.preferredMIMEType ?? "application/octet-stream"
        return PromptAttachment(name: url.lastPathComponent, mimeType: mime, data: data)
    }

    private func appendAttachments(_ newItems: [PromptAttachment], errors: [String]) {
        var currentBytes = attachments.reduce(0) { $0 + $1.byteCount }
        var accepted: [PromptAttachment] = []
        var messages = errors

        for item in newItems {
            if currentBytes + item.byteCount > maxAttachmentBytes {
                messages.append("«\(item.name)» не поместился: лимит вложений 20 МБ.")
                continue
            }
            currentBytes += item.byteCount
            accepted.append(item)
        }

        attachments.append(contentsOf: accepted)
        if messages.isEmpty {
            attachmentError = nil
        } else {
            attachmentError = messages.joined(separator: " ")
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isLoadingAttachments = true

            Task { @MainActor in
                var loaded: [PromptAttachment] = []
                var errors: [String] = []
                for url in urls {
                    do {
                        loaded.append(try Self.readAttachment(at: url))
                    } catch {
                        errors.append(error.localizedDescription)
                    }
                }
                appendAttachments(loaded, errors: errors)
                isLoadingAttachments = false
            }

        case .failure(let error):
            attachmentError = error.localizedDescription
        }
    }

    private func iconName(for mime: String) -> String {
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("audio/") { return "waveform" }
        if mime.hasPrefix("video/") { return "film" }
        if mime.contains("pdf") { return "doc.richtext" }
        if mime.contains("json") || mime.hasPrefix("text/") { return "doc.text" }
        return "doc"
    }
}

private struct AttachmentError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

private struct OutgoingMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let files: [PromptAttachment]
}

private struct FailedMessage: Identifiable {
    let id = UUID()
    let text: String
    let attachments: [PromptAttachment]
    let message: String
}

private struct OutgoingBubble: View {
    let message: OutgoingMessage

    var body: some View {
        HStack(alignment: .top) {
            Spacer(minLength: 50)

            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                }

                if !message.files.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(message.files) { file in
                            HStack(spacing: 5) {
                                Image(systemName: "paperclip")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(file.name)
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Color.white.opacity(0.82))
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppTheme.bubbleUser.opacity(0.72))
            )
        }
    }
}

private struct FailedBubble: View {
    let message: FailedMessage
    let onRetry: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Spacer(minLength: 30)

            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.body)
                }

                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                    Text("Не отправлено")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(AppTheme.danger)

                Text(message.message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)

                HStack(spacing: 14) {
                    Button {
                        onRetry()
                    } label: {
                        Label("Повторить", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)

                    Button {
                        onDelete()
                    } label: {
                        Label("Удалить", systemImage: "trash")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 320, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppTheme.danger.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(AppTheme.danger.opacity(0.28), lineWidth: 1)
            )
        }
    }
}

private struct WorkingBubble: View {
    let progress: SessionProgress?
    let onTap: () -> Void

    @State private var pulse = false

    private var phase: String {
        progress?.phase ?? "Думаю…"
    }

    private var detail: String? {
        progress?.detail
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 12) {
                ThinkingGlyph(size: 24)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(phase)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [AppTheme.working, AppTheme.workingWarm],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )

                        if let progress {
                            TimelineView(.periodic(from: Date(), by: 1)) { context in
                                Text(AppFormat.elapsed(progress.elapsed(at: context.date)))
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.secondary.opacity(0.1)))
                            }
                        }
                    }

                    Text(detail ?? "OpenCode работает над ответом")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 5) {
                        if let progress, !progress.steps.isEmpty {
                            Text("Шагов: \(progress.steps.count)")
                            Text("·")
                        }
                        Text("Сводка процессов")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                }

                Spacer(minLength: 8)

                if let progress {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(AppFormat.elapsed(progress.elapsed()))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Image(systemName: "ellipsis")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.top, 1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: 340, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppTheme.cardBackground.opacity(0.9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        AppTheme.working.opacity(0.09),
                                        AppTheme.workingWarm.opacity(0.04)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(AppTheme.working.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: AppTheme.working.opacity(pulse ? 0.16 : 0.07), radius: pulse ? 12 : 6, y: 3)
            )
        }
        .buttonStyle(.plain)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityLabel("OpenCode работает. \(phase). Открыть сводку процессов.")
    }
}

private struct PermissionCard: View {
    let request: PermissionRequest
    let extraCount: Int
    let onReply: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.orange)
                Text("OpenCode просит разрешение")
                    .font(.caption.weight(.semibold))
                Spacer()
                if extraCount > 0 {
                    Text("+\(extraCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(request.action)
                .font(.footnote.weight(.medium))

            if !request.resources.isEmpty {
                Text(request.resources.joined(separator: "\n"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            HStack(spacing: 10) {
                Button("Разрешить") {
                    onReply("once")
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)

                Button("Всегда") {
                    onReply("always")
                }
                .buttonStyle(.bordered)

                Button("Отклонить", role: .destructive) {
                    onReply("reject")
                }
                .buttonStyle(.borderless)

                Spacer()
            }
            .font(.caption)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }
}

private struct MessageBubble: View {
    let message: OpenCodeMessage

    var body: some View {
        HStack(alignment: .top) {
            if message.isUser {
                Spacer(minLength: 50)
            }

            HStack(alignment: .top, spacing: 6) {
                if message.isError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 3)
                }

                VStack(alignment: .leading, spacing: 8) {
                    if !message.displayText.isEmpty {
                        Text(message.displayText)
                            .font(.body)
                            .foregroundStyle(message.isUser ? Color.white : Color.primary)
                            .textSelection(.enabled)
                    }

                    if let files = message.files, !files.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                                HStack(spacing: 5) {
                                    Image(systemName: "paperclip")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(file.displayName)
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(message.isUser ? Color.white.opacity(0.8) : Color.secondary)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(bubbleColor)
            )

            if !message.isUser {
                Spacer(minLength: 50)
            }
        }
    }

    private var bubbleColor: Color {
        if message.isUser {
            return AppTheme.bubbleUser
        }
        if message.isError {
            return Color.orange.opacity(0.16)
        }
        return AppTheme.bubbleAssistant
    }
}
