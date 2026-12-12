import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhotosUI

struct ChatView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared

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
    @State private var showDocumentPicker = false
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var showModelPicker = false
    @State private var showProcess = false
    @State private var showGit = false
    @State private var showCodemagicConnect = false
    @State private var showCodemagicBuild = false
    @State private var showGitHubWorkflow = false
    @State private var lastAutoScroll = Date.distantPast
    @State private var isTextSelected = false
    @FocusState private var composerFocused: Bool

    private let maxAttachmentBytes = 20 * 1024 * 1024

    init(session: SessionInfo, initialAttachments: [PromptAttachment] = []) {
        _draftSession = State(initialValue: session)
        _activeID = State(initialValue: session.id)
        _attachments = State(initialValue: initialAttachments)
    }

    private var currentSession: SessionInfo {
        store.session(id: activeID) ?? draftSession
    }

    private var isDraft: Bool {
        currentSession.isDraft
    }

    private var messages: [OpenCodeMessage] {
        (store.messagesBySession[activeID] ?? []).filter { $0.isVisible && !$0.isAgentEvent }
    }

    private var runningCodemagicBuilds: [CodemagicBuildRecord] {
        codemagic.builds(for: activeID).filter { codemagic.isBuildActive($0) }
    }

    private var finishedCodemagicBuilds: [CodemagicBuildRecord] {
        codemagic.builds(for: activeID).filter { !codemagic.isBuildActive($0) }
    }

    private var runningGitHubRuns: [GitHubWorkflowRunRecord] {
        github.workflowRuns(for: activeID).filter { github.isRunActive($0) }
    }

    private var finishedGitHubRuns: [GitHubWorkflowRunRecord] {
        github.workflowRuns(for: activeID).filter { !github.isRunActive($0) }
    }

    private var timeline: [ChatTimelineEntry] {
        var entries: [ChatTimelineEntry] = []

        for message in messages {
            entries.append(
                ChatTimelineEntry(
                    id: "message-\(message.id)",
                    date: message.createdAt ?? .distantPast,
                    content: .message(message)
                )
            )
        }

        for record in finishedCodemagicBuilds {
            entries.append(
                ChatTimelineEntry(
                    id: "codemagic-\(record.id)",
                    date: record.completedAt ?? record.createdAt,
                    content: .codemagic(record)
                )
            )
        }

        for record in finishedGitHubRuns {
            entries.append(
                ChatTimelineEntry(
                    id: "github-\(record.id)",
                    date: record.completedAt ?? record.createdAt,
                    content: .github(record)
                )
            )
        }

        return entries.sorted {
            if $0.date == $1.date {
                return $0.id < $1.id
            }
            return $0.date < $1.date
        }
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

    private var pendingQuestions: [QuestionRequest] {
        store.pendingQuestions[activeID] ?? []
    }

    private var pendingForms: [FormRequest] {
        store.pendingForms[activeID] ?? []
    }

    private var artifactRules: ArtifactDisplayRules? {
        for message in messages.reversed() where !message.isUser {
            if let rules = AgentActionMarker.artifactRules(in: message.displayText) {
                return rules
            }
        }
        return nil
    }

    private var modelName: String {
        guard let ref = currentSession.model else { return "Модель не выбрана" }
        if let match = store.models.first(where: { $0.providerID == ref.providerID && $0.modelID == ref.id }) {
            return match.name
        }
        return ref.id
    }

    private var providerName: String {
        guard let ref = currentSession.model else { return "Провайдер не выбран" }
        return store.providers.first(where: { $0.id == ref.providerID })?.name ?? ref.providerID
    }

    private var project: Project? {
        store.project(for: currentSession)
    }

    private var gitRepo: String? {
        github.repo(for: project)
    }

    private var canOfferCodemagic: Bool {
        guard let project, let repo = github.repo(for: project), !repo.isEmpty else {
            return false
        }
        return codemagic.isAvailable && !codemagic.isProjectConnected(project)
    }

    var body: some View {
        mainContent
            .modifier(
                AttachmentPickerModifier(
                    showDocuments: $showDocumentPicker,
                    showCamera: $showCamera,
                    showPhotos: $showPhotoPicker,
                    photoItems: $photoItems,
                    onPickURLs: handlePickedURLs,
                    onCameraImage: handleCameraImage,
                    onPhotos: loadPhotos
                )
            )
            .task {
                if isDraft {
                    store.prepareDraftMessages(sessionID: activeID)
                } else {
                    await store.loadMessages(sessionID: activeID)
                    await store.syncProjectInstructions(sessionID: activeID, session: currentSession)
                }
            }
            .environment(\.askAgentAction) { snippet in
                askAgent(about: snippet)
            }
            .environment(\.selectionStateAction) { active in
                guard isTextSelected != active else { return }
                DispatchQueue.main.async {
                    isTextSelected = active
                }
            }
    }

    private func askAgent(about snippet: String) {
        let trimmed = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let quote = "«\(trimmed)» "
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft = quote
        } else if draft.hasSuffix("\n") {
            draft += quote
        } else {
            draft += "\n" + quote
        }
        composerFocused = true
    }

    private var mainContent: some View {
        scrollingMessages
            .background(AppTheme.chatBackground)
            .background(
                InteractivePopGesture()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            )
            .safeAreaInset(edge: .top, spacing: 0) {
                topInset
            }
            .safeAreaInset(edge: .bottom) {
                bottomInset
            }
            .toolbar(.hidden, for: .navigationBar)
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
            .sheet(isPresented: $showGit) {
                if let gitRepo {
                    GitHubRepoView(repo: gitRepo)
                }
            }
            .sheet(isPresented: $showCodemagicConnect) {
                if let project {
                    CodemagicConnectSheet(project: project, sessionID: activeID)
                        .environmentObject(store)
                }
            }
            .sheet(isPresented: $showCodemagicBuild) {
                if let project {
                    CodemagicBuildSheet(project: project, sessionID: activeID)
                        .environmentObject(store)
                }
            }
            .sheet(isPresented: $showGitHubWorkflow) {
                if let project {
                    GitHubWorkflowSheet(project: project, sessionID: activeID)
                        .environmentObject(store)
                }
            }
    }

    private var scrollingMessages: some View {
        ScrollViewReader { proxy in
            messageScroll
                .scrollDismissesKeyboard(.interactively)
                .scrollEdgeEffectHiddenIfAvailable()
                .simultaneousGesture(
                    TapGesture().onEnded {
                        composerFocused = false
                    }
                )
                .onChange(of: messages.count) { _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: messages.last?.displayText) { _ in
                    scrollToBottom(proxy, animated: false, throttle: 0.3)
                }
                .onChange(of: outgoing.count) { _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: failures.count) { _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: codemagic.builds(for: activeID).count) { _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: github.workflowRuns(for: activeID).count) { _ in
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
                    guard let updated else { return }
                    purgeOutgoing(with: updated)
                }
        }
    }

    private var messageScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                messageListContent
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
        }
    }

    @ViewBuilder
    private var messageListContent: some View {
        if store.messagesBySession[activeID] == nil && !isDraft {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else if messages.isEmpty && !isBusy && outgoing.isEmpty && failures.isEmpty {
            emptyState
        }

        ForEach(timeline) { entry in
            switch entry.content {
            case .message(let message):
                messageRow(message)
            case .codemagic(let record):
                CodemagicBuildBubble(
                    record: record,
                    project: project,
                    sessionID: activeID,
                    artifactRules: artifactRules
                )
            case .github(let record):
                GitHubRunBubble(record: record, project: project, artifactRules: artifactRules)
            }
        }

        ForEach(outgoing) { item in
            OutgoingBubble(message: item)
                .id(item.id)
        }

        ForEach(failures) { item in
            failedRow(item)
                .id(item.id)
        }

        ForEach(runningCodemagicBuilds) { record in
            CodemagicBuildBubble(
                record: record,
                project: project,
                sessionID: activeID,
                artifactRules: artifactRules
            )
            .id("running-codemagic-\(record.id)")
        }

        ForEach(runningGitHubRuns) { record in
            GitHubRunBubble(record: record, project: project, artifactRules: artifactRules)
                .id("running-github-\(record.id)")
        }

        bottomStatusRow
    }

    private func messageRow(_ message: OpenCodeMessage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if shouldShowProcessPill(for: message), let progress {
                ProcessPill(progress: progress) {
                    showProcess = true
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            MessageBubble(
                message: message,
                typing: !message.isUser && isBusy && message.id == messages.last?.id
            )

            if CodemagicConnectMarker.contains(in: message.displayText), canOfferCodemagic {
                CodemagicSuggestionCard(repo: gitRepo ?? "") {
                    showCodemagicConnect = true
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            if !message.isUser,
               AgentActionMarker.containsStartBuild(in: message.displayText) {
                CodemagicStartBuildCard(
                    project: project,
                    sessionID: activeID,
                    isConnected: codemagic.isProjectConnected(project),
                    onConnect: { showCodemagicConnect = true }
                )
                .frame(maxWidth: 320, alignment: .leading)
            }

            if !message.isUser,
               AgentActionMarker.containsGitHubWorkflowRequest(in: message.displayText) {
                GitHubWorkflowActionCard(
                    project: project,
                    sessionID: activeID,
                    repo: gitRepo,
                    requestedFile: AgentActionMarker.githubWorkflowRequest(in: message.displayText)?.workflowFile
                )
                .environmentObject(store)
                .frame(maxWidth: 320, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func failedRow(_ item: FailedMessage) -> some View {
        FailedBubble(message: item) {
            retry(item)
        } onDelete: {
            failures.removeAll { $0.id == item.id }
        }
    }

    @ViewBuilder
    private var bottomStatusRow: some View {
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

    @ViewBuilder
    private var topInset: some View {
        VStack(spacing: 0) {
            topBar

            if let gitRepo {
                GitStatusBar(repo: gitRepo) {
                    showGit = true
                }
            }
        }
    }

    private var topBar: some View {
        ZStack {
            HStack(spacing: 0) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Назад")

                Spacer(minLength: 0)

                Menu {
                    chatMenu
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Ещё")
            }

            Text(currentSession.displayTitle)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 48)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 6)
        .frame(height: 52)
        .background {
            GlassPillBackground()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    private var bottomInset: some View {
        VStack(spacing: 0) {
            if let form = pendingForms.first {
                FormCard(
                    request: form,
                    extraCount: pendingForms.count - 1,
                    onSubmit: { answer in
                        Task { @MainActor in
                            await store.replyForm(
                                sessionID: activeID,
                                formID: form.id,
                                answer: answer
                            )
                        }
                    },
                    onReject: {
                        Task { @MainActor in
                            await store.cancelForm(
                                sessionID: activeID,
                                formID: form.id
                            )
                        }
                    }
                )
                .id(form.id)
            } else if let question = pendingQuestions.first {
                QuestionCard(
                    request: question,
                    extraCount: pendingQuestions.count - 1,
                    onReply: { answers in
                        Task { @MainActor in
                            await store.replyQuestion(
                                sessionID: activeID,
                                requestID: question.id,
                                answers: answers
                            )
                        }
                    },
                    onReject: {
                        Task { @MainActor in
                            await store.rejectQuestion(
                                sessionID: activeID,
                                requestID: question.id
                            )
                        }
                    }
                )
                .id(question.id)
            }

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

    @ViewBuilder
    private var chatMenu: some View {
        Button {
            showModelPicker = true
        } label: {
            Label("\(providerName) | \(modelName)", systemImage: "cpu")
        }

        if codemagic.isAvailable, codemagic.isProjectConnected(project) {
            Button {
                showCodemagicBuild = true
            } label: {
                Label("Собрать в Codemagic", systemImage: "hammer")
            }
        }

        if gitRepo != nil, github.isConfigured {
            Button {
                showGitHubWorkflow = true
            } label: {
                Label("Запустить GitHub workflow", systemImage: "play.circle")
            }
        }

        Divider()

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
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [AppTheme.accentBright.opacity(0.95), AppTheme.accent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 64, height: 64)
                    .shadow(color: AppTheme.accent.opacity(0.35), radius: 18, y: 8)

                Circle()
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                    .frame(width: 64, height: 64)

                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text(currentSession.displayTitle)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            VStack(spacing: 3) {
                Text("Модель: \(modelName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Провайдер: \(providerName)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Text("Напишите сообщение, чтобы начать диалог.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 54)
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if isDropTargeted {
                Label("Отпустите файл, чтобы прикрепить", systemImage: "arrow.down.doc.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if isLoadingAttachments {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Прикрепляю файл…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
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

            HStack(alignment: .bottom, spacing: 9) {
                Menu {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Фото из галереи", systemImage: "photo.on.rectangle")
                    }

                    Button {
                        showDocumentPicker = true
                    } label: {
                        Label("Файлы", systemImage: "folder")
                    }

                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            showCamera = true
                        } label: {
                            Label("Камера", systemImage: "camera")
                        }
                    }
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.66))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(controlCircleFill))
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    Color.white.opacity(colorScheme == .dark ? 0.10 : 0.50),
                                    lineWidth: 0.7
                                )
                        )
                        .contentShape(Circle())
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .accessibilityLabel("Прикрепить файл")

                TextField(isBusy ? "Можно печатать…" : "Сообщение", text: $draft, axis: .vertical)
                    .font(.body)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .focused($composerFocused)
                    .padding(.vertical, 9)
                    .frame(minHeight: 40, alignment: .center)

                Button {
                    if isBusy {
                        stop()
                    } else {
                        send()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(sendCircleFill)
                            .frame(width: 40, height: 40)
                            .shadow(color: sendCircleShadow, radius: 6, x: 0, y: 3)

                        if isPreparingSession {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color.black.opacity(0.65))
                        } else if isBusy {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.black.opacity(0.76))
                                .frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(sendArrowColor)
                        }
                    }
                    .opacity(isBusy || isPreparingSession || canSend ? 1 : 0.9)
                }
                .buttonStyle(.plain)
                .disabled((!isBusy && !canSend) || isPreparingSession)
                .accessibilityLabel(isBusy ? "Остановить ответ" : "Отправить сообщение")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(liquidGlassComposer)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? AppTheme.accent : Color.clear,
                        lineWidth: 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        composerFocused ? AppTheme.accent.opacity(0.40) : Color.clear,
                        lineWidth: 1.1
                    )
                    .animation(.easeInOut(duration: 0.2), value: composerFocused)
            )
            .overlay(alignment: .trailing) {
                if isLoadingAttachments {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 58)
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
        .padding(.top, 2)
        .padding(.bottom, 2)
        .alert("Не удалось прикрепить файл", isPresented: attachmentErrorBinding) {
            Button("OK") {
                attachmentError = nil
            }
        } message: {
            Text(attachmentError ?? "")
        }
    }

    private var liquidGlassComposer: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                            ? [
                                Color.white.opacity(0.10),
                                Color.white.opacity(0.015),
                                Color.white.opacity(0.045)
                            ]
                            : [
                                Color.white.opacity(0.46),
                                Color.white.opacity(0.06),
                                Color.white.opacity(0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.22 : 0.78),
                                Color.white.opacity(colorScheme == .dark ? 0.05 : 0.22),
                                Color.black.opacity(colorScheme == .dark ? 0.34 : 0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.13 : 0.44),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 16)
                    .blur(radius: 3)
                    .padding(.horizontal, 16)
                    .padding(.top, 1)
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.13),
                radius: 20,
                x: 0,
                y: 8
            )
    }

    private var controlCircleFill: Color {
        colorScheme == .dark
            ? Color(uiColor: .systemGray4).opacity(0.82)
            : Color(uiColor: .systemGray5)
    }

    private var sendCircleFill: Color {
        isBusy || isPreparingSession || canSend
            ? Color.white
            : controlCircleFill
    }

    private var sendArrowColor: Color {
        isBusy || isPreparingSession || canSend
            ? Color.black.opacity(0.82)
            : Color.primary.opacity(0.34)
    }

    private var sendCircleShadow: Color {
        isBusy || isPreparingSession || canSend
            ? Color.black.opacity(colorScheme == .dark ? 0.38 : 0.16)
            : Color.clear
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
        AppHaptics.light()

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
                await store.syncProjectInstructions(sessionID: created.id, session: created)
            }

            isPreparingSession = false
            let outcome = await store.sendPrompt(text, attachments: files, in: session)

            switch outcome {
            case .sent:
                purgeOutgoing(with: store.messagesBySession[session.id])
                let seed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let titleSeed = seed.isEmpty ? (files.first?.name ?? "") : seed
                await store.autoTitleSession(session, firstMessage: titleSeed)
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
        AppHaptics.medium()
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

    private func scrollToBottom(
        _ proxy: ScrollViewProxy,
        animated: Bool = true,
        throttle: TimeInterval = 0
    ) {
        // Never move the viewport out from under a selection: UIKit closes the
        // edit menu as soon as the selected text leaves the screen.
        guard !isTextSelected else { return }

        if throttle > 0 {
            let now = Date()
            guard now.timeIntervalSince(lastAutoScroll) >= throttle else { return }
            lastAutoScroll = now
        }

        func scroll(to id: AnyHashable) {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }

        if let last = outgoing.last {
            scroll(to: last.id)
            return
        }
        if let last = failures.last {
            scroll(to: last.id)
            return
        }
        guard let last = messages.last else { return }
        scroll(to: "message-\(last.id)")
    }

    private func scrollToWorking(_ proxy: ScrollViewProxy) {
        guard !isTextSelected else { return }
        withAnimation(.easeOut(duration: 0.25)) {
            proxy.scrollTo("working", anchor: .bottom)
        }
    }

    private var attachmentErrorBinding: Binding<Bool> {
        Binding(
            get: { attachmentError != nil },
            set: { newValue in
                if !newValue {
                    attachmentError = nil
                }
            }
        )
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

        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        if values?.isDirectory == true {
            throw AttachmentError("Папки пока нельзя прикреплять.")
        }
        if let size = values?.fileSize, size > 20 * 1024 * 1024 {
            throw AttachmentError("Файл больше 20 МБ.")
        }

        let data = try readCoordinatedData(at: url)
        guard data.count <= 20 * 1024 * 1024 else {
            throw AttachmentError("Файл больше 20 МБ.")
        }

        let type = UTType(filenameExtension: url.pathExtension)
        let mime = type?.preferredMIMEType ?? "application/octet-stream"
        return PromptAttachment(name: url.lastPathComponent, mimeType: mime, data: data)
    }

    private static func readCoordinatedData(at url: URL) throws -> Data {
        var coordinatorError: NSError?
        var result: Result<Data, Error>?

        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            do {
                result = .success(try Data(contentsOf: readURL, options: [.mappedIfSafe]))
            } catch {
                result = .failure(error)
            }
        }

        if let coordinatorError {
            throw coordinatorError
        }
        guard let result else {
            throw AttachmentError("Не удалось прочитать файл. Попробуйте выбрать его из «На iPhone» или iCloud Drive.")
        }

        do {
            return try result.get()
        } catch {
            return try Data(contentsOf: url, options: [.mappedIfSafe])
        }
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

    private func handlePickedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else {
            attachmentError = nil
            isLoadingAttachments = false
            return
        }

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
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        isLoadingAttachments = true
        photoItems = []

        Task { @MainActor in
            var loaded: [PromptAttachment] = []
            var errors: [String] = []

            for (index, item) in items.enumerated() {
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    errors.append("Не удалось прочитать фото №\(index + 1).")
                    continue
                }
                let type = item.supportedContentTypes.first
                let ext = type?.preferredFilenameExtension ?? "jpg"
                loaded.append(
                    PromptAttachment(
                        name: "photo-\(index + 1).\(ext)",
                        mimeType: type?.preferredMIMEType ?? "image/jpeg",
                        data: data
                    )
                )
            }

            appendAttachments(loaded, errors: errors)
            isLoadingAttachments = false
        }
    }

    private func handleCameraImage(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.85) else {
            attachmentError = "Не удалось обработать снимок камеры."
            return
        }
        let attachment = PromptAttachment(
            name: "camera-\(Int(Date().timeIntervalSince1970)).jpg",
            mimeType: "image/jpeg",
            data: data
        )
        appendAttachments([attachment], errors: [])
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

private struct ChatTimelineEntry: Identifiable {
    enum Content {
        case message(OpenCodeMessage)
        case codemagic(CodemagicBuildRecord)
        case github(GitHubWorkflowRunRecord)
    }

    let id: String
    let date: Date
    let content: Content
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

    @Environment(\.colorScheme) private var colorScheme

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
            .background {
                let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                if #available(iOS 26.0, *) {
                    shape
                        .fill(.clear)
                        .glassEffect(
                            .regular.tint(AppTheme.bubbleUser.opacity(0.55)),
                            in: shape
                        )
                } else {
                    shape.fill(AppTheme.bubbleUser.opacity(0.72))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.24 : 0.34), lineWidth: 0.8)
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

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 7) {
                ThinkingGlyph(size: 15)

                Text(phase)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [AppTheme.working, AppTheme.workingWarm],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .lineLimit(1)

                if let progress, !progress.steps.isEmpty {
                    Text("· \(progress.steps.count)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if let progress {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in
                        Text(AppFormat.elapsed(progress.elapsed(at: context.date)))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(AppTheme.accent)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(AppTheme.cardBackground.opacity(0.9))
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        AppTheme.working.opacity(0.08),
                                        AppTheme.workingWarm.opacity(0.03)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(AppTheme.working.opacity(0.16), lineWidth: 1)
                    )
                    .shadow(color: AppTheme.working.opacity(pulse ? 0.12 : 0.05), radius: pulse ? 8 : 4, y: 2)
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

private struct QuestionCard: View {
    let request: QuestionRequest
    let extraCount: Int
    let onReply: ([[String]]) -> Void
    let onReject: () -> Void

    @State private var selected: [Int: Set<Int>] = [:]
    @State private var customAnswers: [Int: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundStyle(AppTheme.accent)
                Text("Агент спрашивает")
                    .font(.caption.weight(.semibold))
                Spacer()
                if extraCount > 0 {
                    Text("+\(extraCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(Array(request.questions.enumerated()), id: \.offset) { index, question in
                questionView(question, index: index)
            }

            HStack(spacing: 10) {
                Button("Отправить") {
                    onReply(answers)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .disabled(!canSubmit)

                Button("Пропустить") {
                    onReject()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)

                Spacer()
            }
            .font(.caption)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private func questionView(_ question: QuestionInfo, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(question.header)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(question.question)
                .font(.footnote.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)

            if question.multiple == true {
                Text("Можно выбрать несколько")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 6) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { optionIndex, option in
                    optionButton(option, questionIndex: index, optionIndex: optionIndex, multiple: question.multiple == true)
                }
            }

            if question.custom != false {
                TextField("Свой ответ", text: customBinding(index), axis: .vertical)
                    .font(.footnote)
                    .lineLimit(1...3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.cardBackground.opacity(0.8))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(AppTheme.glassStroke, lineWidth: 0.7)
                    )
            }
        }
    }

    private func optionButton(
        _ option: QuestionOption,
        questionIndex: Int,
        optionIndex: Int,
        multiple: Bool
    ) -> some View {
        let isSelected = selected[questionIndex]?.contains(optionIndex) == true

        return Button {
            if multiple {
                if selected[questionIndex]?.contains(optionIndex) == true {
                    selected[questionIndex]?.remove(optionIndex)
                } else {
                    selected[questionIndex, default: []].insert(optionIndex)
                }
            } else {
                selected[questionIndex] = [optionIndex]
            }
        } label: {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.footnote)
                    .foregroundStyle(isSelected ? AppTheme.accent : Color.secondary)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    if let description = option.description, !description.isEmpty {
                        Text(description)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? AppTheme.accent.opacity(0.12) : AppTheme.cardBackground.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? AppTheme.accent.opacity(0.5) : AppTheme.glassStroke,
                        lineWidth: 0.7
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func customBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { customAnswers[index] ?? "" },
            set: { customAnswers[index] = $0 }
        )
    }

    private var canSubmit: Bool {
        request.questions.indices.allSatisfy { index in
            let hasSelection = !(selected[index] ?? []).isEmpty
            let hasCustom = !(customAnswers[index] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
            return hasSelection || hasCustom
        }
    }

    private var answers: [[String]] {
        request.questions.indices.map { index in
            let question = request.questions[index]
            var values = (selected[index] ?? [])
                .sorted()
                .compactMap { question.options.indices.contains($0) ? question.options[$0].label : nil }

            let custom = (customAnswers[index] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !custom.isEmpty {
                values.append(custom)
            }
            return values
        }
    }
}

private struct FormCard: View {
    let request: FormRequest
    let extraCount: Int
    let onSubmit: ([String: Any]) -> Void
    let onReject: () -> Void

    @State private var selected: [String: Set<String>] = [:]
    @State private var texts: [String: String] = [:]
    @State private var flags: [String: Bool] = [:]

    private var fields: [FormField] {
        request.fields.filter { $0.hidden != true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundStyle(AppTheme.accent)
                Text("Агент спрашивает")
                    .font(.caption.weight(.semibold))
                Spacer()
                if extraCount > 0 {
                    Text("+\(extraCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if !request.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(request.title)
                    .font(.footnote.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(fields, id: \.key) { field in
                fieldView(field)
            }

            HStack(spacing: 10) {
                Button("Отправить") {
                    onSubmit(answer)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .disabled(!canSubmit)

                Button("Пропустить") {
                    onReject()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)

                Spacer()
            }
            .font(.caption)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private func fieldView(_ field: FormField) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title = field.title, !title.isEmpty {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let description = field.description, !description.isEmpty {
                Text(description)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            switch field.type {
            case "multiselect":
                optionList(field, multiple: true)
                customField(field)
            case "boolean":
                booleanField(field)
            case "number", "integer":
                numberField(field)
            case "string":
                if let options = field.options, !options.isEmpty {
                    optionList(field, multiple: false)
                    customField(field)
                } else {
                    textField(field, placeholder: field.placeholder ?? "Ответ")
                }
            default:
                textField(field, placeholder: field.placeholder ?? "Ответ")
            }
        }
    }

    private func optionList(_ field: FormField, multiple: Bool) -> some View {
        VStack(spacing: 6) {
            ForEach(Array((field.options ?? []).enumerated()), id: \.offset) { _, option in
                optionButton(field, option: option, multiple: multiple)
            }
        }
    }

    private func optionButton(_ field: FormField, option: FormOption, multiple: Bool) -> some View {
        let value = option.value ?? option.label
        let isSelected = selected[field.key]?.contains(value) == true

        return Button {
            if multiple {
                if isSelected {
                    selected[field.key]?.remove(value)
                } else {
                    selected[field.key, default: []].insert(value)
                }
            } else {
                selected[field.key] = [value]
                texts[field.key] = ""
            }
        } label: {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.footnote)
                    .foregroundStyle(isSelected ? AppTheme.accent : Color.secondary)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    if let description = option.description, !description.isEmpty {
                        Text(description)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? AppTheme.accent.opacity(0.12) : AppTheme.cardBackground.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? AppTheme.accent.opacity(0.5) : AppTheme.glassStroke,
                        lineWidth: 0.7
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func customField(_ field: FormField) -> some View {
        if field.custom != false {
            textField(field, placeholder: "Свой вариант")
        }
    }

    private func textField(_ field: FormField, placeholder: String) -> some View {
        TextField(placeholder, text: textBinding(field.key), axis: .vertical)
            .font(.footnote)
            .lineLimit(1...3)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AppTheme.cardBackground.opacity(0.8))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppTheme.glassStroke, lineWidth: 0.7)
            )
    }

    private func numberField(_ field: FormField) -> some View {
        TextField(field.placeholder ?? "Число", text: textBinding(field.key))
            .font(.footnote)
            .keyboardType(field.type == "integer" ? .numberPad : .decimalPad)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AppTheme.cardBackground.opacity(0.8))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppTheme.glassStroke, lineWidth: 0.7)
            )
    }

    private func booleanField(_ field: FormField) -> some View {
        HStack(spacing: 6) {
            booleanButton(field, title: "Да", value: true)
            booleanButton(field, title: "Нет", value: false)
        }
    }

    private func booleanButton(_ field: FormField, title: String, value: Bool) -> some View {
        let isSelected = flags[field.key] == value

        return Button {
            flags[field.key] = value
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(isSelected ? AppTheme.accent.opacity(0.16) : AppTheme.cardBackground.opacity(0.65))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? AppTheme.accent.opacity(0.5) : AppTheme.glassStroke,
                            lineWidth: 0.7
                        )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func textBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { texts[key] ?? "" },
            set: { texts[key] = $0 }
        )
    }

    private var canSubmit: Bool {
        fields.allSatisfy { field in
            guard field.required == true else { return true }
            return hasAnswer(field)
        }
    }

    private func hasAnswer(_ field: FormField) -> Bool {
        let custom = (texts[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        switch field.type {
        case "multiselect":
            return !(selected[field.key]?.isEmpty ?? true) || !custom.isEmpty
        case "boolean":
            return flags[field.key] != nil
        case "number":
            return Double(custom) != nil
        case "integer":
            return Int(custom) != nil
        default:
            if let options = field.options, !options.isEmpty {
                return !custom.isEmpty || !(selected[field.key]?.isEmpty ?? true)
            }
            return !custom.isEmpty
        }
    }

    private var answer: [String: Any] {
        var result: [String: Any] = [:]

        for field in fields {
            let custom = (texts[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            switch field.type {
            case "multiselect":
                var values = orderedSelection(field)
                if !custom.isEmpty {
                    values.append(custom)
                }
                if !values.isEmpty {
                    result[field.key] = values
                }
            case "boolean":
                if let flag = flags[field.key] {
                    result[field.key] = flag
                }
            case "number":
                if let number = Double(custom) {
                    result[field.key] = number
                }
            case "integer":
                if let number = Int(custom) {
                    result[field.key] = number
                }
            default:
                if !custom.isEmpty {
                    result[field.key] = custom
                } else if let value = selected[field.key]?.first {
                    result[field.key] = value
                }
            }
        }

        return result
    }

    private func orderedSelection(_ field: FormField) -> [String] {
        let chosen = selected[field.key] ?? []
        let ordered = (field.options ?? []).compactMap { option -> String? in
            let value = option.value ?? option.label
            return chosen.contains(value) ? value : nil
        }
        let known = Set((field.options ?? []).map { $0.value ?? $0.label })
        return ordered + chosen.subtracting(known).sorted()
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
    var typing = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var revealed: String?

    private var targetText: String {
        if message.isUser {
            return message.displayText
        }
        return AgentActionMarker.containsAny(in: message.displayText)
            ? AgentActionMarker.stripping(from: message.displayText)
            : message.displayText
    }

    private var shownText: String {
        if let revealed {
            return revealed
        }
        return typing ? "" : targetText
    }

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
                    if message.isUser ? !message.displayText.isEmpty : !targetText.isEmpty {
                        if message.isUser {
                            SelectableText(
                                text: NSAttributedString(
                                    string: message.displayText,
                                    attributes: [
                                        .font: MarkdownText.bodyFont,
                                        .foregroundColor: UIColor.white
                                    ]
                                ),
                                font: MarkdownText.bodyFont,
                                color: .white
                            )
                        } else {
                            ZStack(alignment: .topLeading) {
                                // Reserve the final height only while the answer is
                                // being typed. Historical messages render a single
                                // text layer, which keeps scrolling smooth.
                                if typing {
                                    MarkdownText(text: targetText)
                                        .opacity(0)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                                MarkdownText(text: shownText)
                                    .tint(.blue)
                            }
                        }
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
            .background {
                bubbleBackground
            }
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(bubbleStroke, lineWidth: 0.8)
            )
            .shadow(color: bubbleShadow, radius: 7, x: 0, y: 3)

            if !message.isUser {
                Spacer(minLength: 50)
            }
        }
        .task(id: targetText) {
            await reveal()
        }
    }

    @MainActor
    private func reveal() async {
        guard !message.isUser else { return }

        if revealed == nil {
            if typing && !targetText.isEmpty {
                revealed = ""
            } else {
                revealed = targetText
                return
            }
        }

        var value = revealed ?? ""
        guard targetText.hasPrefix(value) else {
            revealed = targetText
            return
        }

        let delta = String(targetText.dropFirst(value.count))
        guard !delta.isEmpty else { return }

        for chunk in Self.typingChunks(delta) {
            if Task.isCancelled { return }
            value += chunk
            revealed = value
            try? await Task.sleep(nanoseconds: 35_000_000)
        }

        revealed = targetText
    }

    private static func typingChunks(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""

        for character in text {
            current.append(character)
            if character == " " || character == "\n" || character == "\t" {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        guard !tokens.isEmpty else { return [text] }

        let step = max(1, min(5, tokens.count / 120))
        var chunks: [String] = []
        var index = 0
        while index < tokens.count {
            let end = min(index + step, tokens.count)
            chunks.append(tokens[index..<end].joined())
            index = end
        }
        return chunks
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        if #available(iOS 26.0, *) {
            shape
                .fill(.clear)
                .glassEffect(.regular.tint(bubbleGlassTint), in: shape)
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(bubbleTint))
        }
    }

    private var bubbleGlassTint: Color {
        if message.isError {
            return Color.orange.opacity(0.24)
        }
        if message.isUser {
            return AppTheme.bubbleUser.opacity(0.55)
        }
        let gray = colorScheme == .dark ? UIColor.systemGray4 : UIColor.systemGray5
        return Color(uiColor: gray).opacity(0.55)
    }

    private var bubbleTint: LinearGradient {
        if message.isError {
            return LinearGradient(
                colors: [
                    Color.orange.opacity(0.30),
                    Color.orange.opacity(0.16)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        if message.isUser {
            return LinearGradient(
                colors: [
                    AppTheme.bubbleUser.opacity(0.88),
                    AppTheme.bubbleUser.opacity(0.62)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        let gray = colorScheme == .dark ? UIColor.systemGray4 : UIColor.systemGray5
        return LinearGradient(
            colors: [
                Color(uiColor: gray).opacity(colorScheme == .dark ? 0.82 : 0.78),
                Color(uiColor: gray).opacity(colorScheme == .dark ? 0.60 : 0.52)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var bubbleStroke: Color {
        if message.isError {
            return Color.orange.opacity(0.36)
        }
        if message.isUser {
            return Color.white.opacity(colorScheme == .dark ? 0.24 : 0.34)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07)
    }

    private var bubbleShadow: Color {
        if message.isUser {
            return AppTheme.bubbleUser.opacity(colorScheme == .dark ? 0.22 : 0.14)
        }
        return Color.black.opacity(colorScheme == .dark ? 0.24 : 0.06)
    }
}
