import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhotosUI

private struct ChatBottomScrollKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private extension EnvironmentValues {
    var scrollChatToBottom: () -> Void {
        get { self[ChatBottomScrollKey.self] }
        set { self[ChatBottomScrollKey.self] = newValue }
    }
}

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
    @State private var chatScroll = ChatScrollState()
    @State private var registeredInChat = false
    @State private var agentDraft = AgentFormDraft()
    @State private var agentDraftID: String?
    @State private var agentActiveField: String?
    @State private var agentHint: String?
    @State private var agentSubmitting = false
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

    private var activeAgentForm: FormRequest? {
        if let form = pendingForms.first {
            return form
        }
        guard let request = pendingQuestions.first else { return nil }

        let fields = request.questions.enumerated().map { index, question in
            FormField(
                key: "question-\(index)",
                type: question.multiple == true ? "multiselect" : "string",
                title: question.header,
                description: question.question,
                required: true,
                hidden: false,
                placeholder: nil,
                options: question.options.map {
                    FormOption(label: $0.label, value: $0.label, description: $0.description)
                },
                custom: question.custom,
                url: nil,
                when: nil,
                defaultValue: nil
            )
        }
        return FormRequest(
            id: request.id,
            sessionID: request.sessionID,
            title: "",
            fields: fields,
            metadata: nil
        )
    }

    private var activeAgentIsLegacyQuestion: Bool {
        pendingForms.isEmpty && !pendingQuestions.isEmpty
    }

    private var activeAgentFields: [FormField] {
        guard let form = activeAgentForm else { return [] }

        var values: [String: JSONValue] = [:]
        var fields: [FormField] = []

        for field in form.fields {
            guard conditionsHold(field.when, values: values) else { continue }

            // Hidden fields never render, but their defaults still participate
            // in conditions and in the answer — exactly like the OpenCode client.
            if field.hidden == true {
                if field.type != "external", let defaultValue = field.defaultValue {
                    values[field.key] = defaultValue
                }
                continue
            }

            fields.append(field)
            if let value = currentAnswerValue(field) {
                values[field.key] = value
            }
        }

        return fields
    }

    private var normalizedAgentKey: String? {
        if let key = agentActiveField,
           activeAgentFields.contains(where: { $0.key == key }) {
            return key
        }
        return activeAgentFields.first { fieldAllowsCustom($0) }?.key
            ?? activeAgentFields.first?.key
    }

    private var activeAgentField: FormField? {
        activeAgentFields.first { $0.key == normalizedAgentKey }
    }

    private var composerBinding: Binding<String> {
        guard activeAgentForm != nil, let key = normalizedAgentKey else {
            return $draft
        }
        return Binding(
            get: { agentDraft.custom[key] ?? "" },
            set: { value in
                agentDraft.custom[key] = value
                if !value.isEmpty,
                   let field = activeAgentFields.first(where: { $0.key == key }),
                   !field.isMultipleChoice {
                    agentDraft.selected[key] = []
                }
                agentHint = nil
            }
        )
    }

    private var agentCardMaxHeight: CGFloat {
        let screenHeight = UIScreen.main.bounds.height
        if composerFocused {
            return min(420, screenHeight * 0.46)
        }
        return min(720, screenHeight * 0.78)
    }

    private var composerPlaceholder: String {
        if activeAgentForm != nil {
            guard let field = activeAgentField else {
                return "Ответьте и отправьте"
            }
            if field.type == "external" {
                return "Отметьте, что ознакомились"
            }
            if field.type == "boolean" {
                return "Выберите да или нет"
            }
            guard fieldAllowsCustom(field) else {
                return "Выберите вариант и отправьте"
            }
            let title = (field.title ?? field.description ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? "Свой ответ" : "Свой ответ: \(title)"
        }
        return isBusy ? "Можно печатать…" : "Сообщение"
    }

    private var composerKeyboardType: UIKeyboardType {
        guard activeAgentForm != nil, let field = activeAgentField else {
            return .default
        }
        switch field.type {
        case "number":
            return .decimalPad
        case "integer":
            return .numberPad
        default:
            return .default
        }
    }

    private var composerSendDisabled: Bool {
        if activeAgentForm != nil {
            return !agentCanSubmit || agentSubmitting
        }
        return (!isBusy && !canSend) || isPreparingSession
    }

    private var composerSendOpacity: Double {
        if activeAgentForm != nil {
            return agentCanSubmit && !agentSubmitting ? 1 : 0.9
        }
        return isBusy || isPreparingSession || canSend ? 1 : 0.9
    }

    private var composerSendLabel: String {
        if activeAgentForm != nil {
            return "Отправить ответ"
        }
        return isBusy ? "Остановить ответ" : "Отправить сообщение"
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
            .onAppear {
                guard !registeredInChat else { return }
                registeredInChat = true
                ChatPresence.shared.enterChat()
            }
            .onDisappear {
                guard registeredInChat else { return }
                registeredInChat = false
                ChatPresence.shared.leaveChat()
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
                .environment(\.scrollChatToBottom) {
                    scrollToBottom(proxy, animated: false, throttle: 0.05)
                }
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
                    scrollToBottom(proxy, animated: false, throttle: 0.15)
                }
                .onChange(of: outgoing.count) { _ in
                    scrollToBottom(proxy, force: true)
                }
                .onChange(of: failures.count) { _ in
                    scrollToBottom(proxy, force: true)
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
                .onAppear {
                    // The delayed jumps exist because the list is still
                    // measuring itself on the first frames. Never run them
                    // while the reader has already grabbed the list: a forced
                    // scroll under a moving finger reads as a hitch.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        guard !chatScroll.isUserInteracting else { return }
                        scrollToBottom(proxy, animated: false, force: true)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        guard !chatScroll.isUserInteracting else { return }
                        scrollToBottom(proxy, animated: false, force: true)
                    }
                }
                .onChange(of: activeID) { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        guard !chatScroll.isUserInteracting else { return }
                        scrollToBottom(proxy, animated: false, force: true)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    ChatScrollToBottomButton(state: chatScroll) {
                        // A tap during inertia must win over the coasting
                        // scroll view, otherwise the button looks dead. Stop
                        // the deceleration right away, then let the proxy do
                        // the scroll on the next run loop: the touch that
                        // stops a fling is still being processed in this
                        // cycle, and a scroll started now is swallowed.
                        // The target stays SwiftUI's own bottom marker, so the
                        // list can never be sent past the end of the content.
                        chatScroll.cancelInertia()
                        chatScroll.follow()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                            scrollToBottom(proxy, animated: true, force: true)
                        }
                    }
                }
        }
    }

    private var messageScroll: some View {
        ScrollView {
            VStack(spacing: 0) {
                ChatScrollObserver(state: chatScroll)
                    .frame(width: 1, height: 1)

                LazyVStack(alignment: .leading, spacing: 14) {
                    messageListContent
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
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

        Color.clear
            .frame(height: 1)
            .id("chat-bottom")
    }

    private func messageRow(_ message: OpenCodeMessage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if shouldShowProcessPill(for: message), let progress {
                ProcessPill(progress: progress) {
                    showProcess = true
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if hasVisibleMessageContent(message) {
                MessageBubble(
                    message: message,
                    typing: startsTypingMessage(message)
                )
                .onAppear {
                    if startsTypingMessage(message) {
                        TypingHistory.mark(message.id)
                    }
                }
            }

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

    private func startsTypingMessage(_ message: OpenCodeMessage) -> Bool {
        guard isBusy, message.isAssistant else { return false }
        guard message.id == messages.last(where: { $0.isAssistant })?.id else { return false }
        return TypingHistory.shouldType(message.id)
    }

    private func hasVisibleMessageContent(_ message: OpenCodeMessage) -> Bool {
        if let files = message.files, !files.isEmpty {
            return true
        }

        if message.isUser {
            return !message.displayText.isEmpty
        }

        let text = AgentActionMarker.containsAny(in: message.displayText)
            ? AgentActionMarker.stripping(from: message.displayText)
            : message.displayText
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

            if let form = activeAgentForm {
                AgentPromptCard(
                    form: form,
                    fields: activeAgentFields,
                    extraCount: activeAgentIsLegacyQuestion
                        ? max(0, pendingQuestions.count - 1)
                        : max(0, pendingForms.count - 1),
                    draft: $agentDraft,
                    activeField: $agentActiveField,
                    hint: agentHint,
                    canSubmit: agentCanSubmit && !agentSubmitting,
                    isSubmitting: agentSubmitting,
                    maxHeight: agentCardMaxHeight,
                    onFocusCustom: { field in
                        agentActiveField = field.key
                        agentHint = nil
                        composerFocused = true
                    },
                    onSubmit: submitAgentForm,
                    onReject: rejectAgentForm
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
                .id(form.id)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            composer
        }
        .animation(.easeInOut(duration: 0.2), value: activeAgentForm?.id)
        .onChange(of: activeAgentForm?.id) { _ in
            syncAgentDraft()
        }
        .onChange(of: activeAgentFields.map(\.key)) { _ in
            normalizeActiveField()
        }
        .onAppear {
            syncAgentDraft()
        }
    }

    private func syncAgentDraft() {
        guard let form = activeAgentForm else {
            agentDraftID = nil
            agentActiveField = nil
            agentHint = nil
            agentSubmitting = false
            agentDraft = AgentFormDraft()
            return
        }

        guard agentDraftID != form.id else {
            normalizeActiveField()
            return
        }

        agentDraft = AgentFormDraft()
        seedAgentDefaults(from: form)
        agentDraftID = form.id
        agentHint = nil
        normalizeActiveField()
    }

    private func seedAgentDefaults(from form: FormRequest) {
        for field in form.fields where field.hidden != true {
            guard let value = field.defaultValue else { continue }

            switch field.type {
            case "boolean":
                if case .bool(let flag) = value {
                    agentDraft.flags[field.key] = flag
                }
            case "number", "integer":
                agentDraft.custom[field.key] = value.displayText
            case "multiselect":
                if case .array(let items) = value {
                    agentDraft.selected[field.key] = Set(items.compactMap(\.stringValue))
                }
            case "string":
                guard let text = value.stringValue, !text.isEmpty else { continue }
                if let options = field.options, !options.isEmpty {
                    if options.contains(where: { ($0.value ?? $0.label) == text }) {
                        agentDraft.selected[field.key] = [text]
                    } else if field.custom == true {
                        agentDraft.custom[field.key] = text
                    }
                } else {
                    agentDraft.custom[field.key] = text
                }
            default:
                break
            }
        }
    }

    private func normalizeActiveField() {
        let fields = activeAgentFields
        if let current = agentActiveField,
           fields.contains(where: { $0.key == current }) {
            return
        }
        agentActiveField = fields.first { fieldAllowsCustom($0) }?.key
            ?? fields.first?.key
    }

    private func conditionsHold(
        _ conditions: [FormCondition]?,
        values: [String: JSONValue]
    ) -> Bool {
        guard let conditions, !conditions.isEmpty else { return true }

        return conditions.allSatisfy { condition in
            guard let value = values[condition.key] else { return false }

            let hit: Bool
            if case .array(let items) = value {
                hit = items.contains(condition.value)
            } else {
                hit = value == condition.value
            }
            return condition.op == "eq" ? hit : !hit
        }
    }

    private func currentAnswerValue(_ field: FormField) -> JSONValue? {
        let custom = (agentDraft.custom[field.key] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        switch field.type {
        case "boolean", "external":
            if let flag = agentDraft.flags[field.key] {
                return .bool(flag)
            }
        case "number":
            if let value = Double(normalizedNumber(custom)), value.isFinite {
                return .number(value)
            }
        case "integer":
            if let value = Int(custom) {
                return .number(Double(value))
            }
        case "multiselect":
            var values = orderedSelection(for: field)
            if !custom.isEmpty {
                values.append(custom)
            }
            if !values.isEmpty {
                return .array(values.map { .string($0) })
            }
        default:
            if !custom.isEmpty {
                return .string(custom)
            }
            if let value = orderedSelection(for: field).first {
                return .string(value)
            }
        }

        return nil
    }

    private func fieldAllowsCustom(_ field: FormField) -> Bool {
        switch field.type {
        case "string":
            if let options = field.options, !options.isEmpty {
                return field.custom == true
            }
            return true
        case "multiselect":
            return field.custom == true
        case "number", "integer":
            return true
        default:
            return false
        }
    }

    private func normalizedNumber(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
    }

    private func fieldHasAnswer(_ field: FormField) -> Bool {
        let custom = (agentDraft.custom[field.key] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSelection = !(agentDraft.selected[field.key]?.isEmpty ?? true)

        switch field.type {
        case "boolean":
            return agentDraft.flags[field.key] != nil
        case "number":
            guard let value = Double(normalizedNumber(custom)) else { return false }
            return value.isFinite
        case "integer":
            return Int(custom) != nil
        case "multiselect":
            return hasSelection || !custom.isEmpty
        case "external":
            return agentDraft.flags[field.key] == true
        default:
            if let options = field.options, !options.isEmpty {
                return hasSelection || !custom.isEmpty
            }
            return !custom.isEmpty
        }
    }

    private func fieldIsRequired(_ field: FormField) -> Bool {
        // OpenCode always demands an acknowledgement for external fields,
        // even when the form omits `required`. Question-tool forms omit
        // `required` for every qN field but still expect all questions to be
        // answered; otherwise the model receives an empty answer for q1.
        if field.required == true || field.type == "external" { return true }
        return activeAgentForm?.isQuestionTool == true
    }

    private var agentCanSubmit: Bool {
        activeAgentFields.allSatisfy { field in
            !fieldIsRequired(field) || fieldHasAnswer(field)
        }
    }

    private func submitAgentForm() {
        guard let form = activeAgentForm, !agentSubmitting else { return }

        guard agentCanSubmit else {
            agentHint = "Ответьте на обязательные вопросы."
            agentActiveField = activeAgentFields.first {
                fieldIsRequired($0) && !fieldHasAnswer($0)
            }?.key
            return
        }

        let fields = activeAgentFields
        let payload = agentAnswerDictionary()
        let legacyAnswers = fields.map { field -> [String] in
            var values = orderedSelection(for: field)
            let custom = (agentDraft.custom[field.key] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !custom.isEmpty {
                values.append(custom)
            }
            return values
        }
        let isLegacy = activeAgentIsLegacyQuestion
        let sessionID = activeID

        agentHint = nil
        agentSubmitting = true
        composerFocused = false

        Task { @MainActor in
            defer { agentSubmitting = false }

            if isLegacy {
                await store.replyQuestion(
                    sessionID: sessionID,
                    requestID: form.id,
                    answers: legacyAnswers
                )
            } else {
                await store.replyForm(
                    sessionID: sessionID,
                    formID: form.id,
                    answer: payload
                )
            }

            let stillPending = (store.pendingForms[sessionID] ?? []).contains { $0.id == form.id }
                || (store.pendingQuestions[sessionID] ?? []).contains { $0.id == form.id }
            if !stillPending {
                agentDraft = AgentFormDraft()
                agentDraftID = nil
                agentActiveField = nil
                agentHint = nil
            }
        }
    }

    private func rejectAgentForm() {
        guard let form = activeAgentForm, !agentSubmitting else { return }
        let isLegacy = activeAgentIsLegacyQuestion
        let sessionID = activeID

        agentSubmitting = true
        composerFocused = false

        Task { @MainActor in
            defer { agentSubmitting = false }

            if isLegacy {
                await store.rejectQuestion(sessionID: sessionID, requestID: form.id)
            } else {
                await store.cancelForm(sessionID: sessionID, formID: form.id)
            }

            let stillPending = (store.pendingForms[sessionID] ?? []).contains { $0.id == form.id }
                || (store.pendingQuestions[sessionID] ?? []).contains { $0.id == form.id }
            if !stillPending {
                agentDraft = AgentFormDraft()
                agentDraftID = nil
                agentActiveField = nil
                agentHint = nil
            }
        }
    }

    private func agentAnswerDictionary() -> [String: Any] {
        guard let form = activeAgentForm else { return [:] }

        var result: [String: Any] = [:]
        var values: [String: JSONValue] = [:]

        for field in form.fields {
            guard conditionsHold(field.when, values: values) else { continue }

            if field.hidden == true {
                if field.type != "external",
                   let defaultValue = field.defaultValue,
                   let object = objectValue(for: field, value: defaultValue) {
                    result[field.key] = object
                    values[field.key] = defaultValue
                }
                continue
            }

            guard let value = currentAnswerValue(field),
                  let object = objectValue(for: field, value: value) else { continue }
            result[field.key] = object
            values[field.key] = value
        }

        return result
    }

    private func objectValue(for field: FormField, value: JSONValue) -> Any? {
        switch value {
        case .string(let text):
            return text
        case .bool(let flag):
            return flag
        case .number(let number):
            if field.type == "integer" {
                guard number.rounded() == number else { return nil }
                return Int(number)
            }
            return number
        case .array(let items):
            return items.compactMap(\.stringValue)
        case .object, .null:
            return nil
        }
    }

    private func orderedSelection(for field: FormField) -> [String] {
        let chosen = agentDraft.selected[field.key] ?? []
        let options = field.options ?? []
        let known = Set(options.map { $0.value ?? $0.label })
        let ordered = options.compactMap { option -> String? in
            let value = option.value ?? option.label
            return chosen.contains(value) ? value : nil
        }
        return ordered + chosen.subtracting(known).sorted()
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
            if activeAgentForm == nil, isDropTargeted {
                Label("Отпустите файл, чтобы прикрепить", systemImage: "arrow.down.doc.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if activeAgentForm == nil, isLoadingAttachments {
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

            if activeAgentForm == nil, !attachments.isEmpty {
                attachmentStrip
            }

            if activeAgentForm == nil, let attachmentError {
                Text(attachmentError)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }

            HStack(alignment: .bottom, spacing: 9) {
                if activeAgentForm != nil {
                    Image(systemName: "questionmark.bubble.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(controlCircleFill))
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    Color.white.opacity(colorScheme == .dark ? 0.10 : 0.50),
                                    lineWidth: 0.7
                                )
                        )
                        .accessibilityHidden(true)
                } else {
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
                }

                TextField(composerPlaceholder, text: composerBinding, axis: .vertical)
                    .font(.body)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .keyboardType(composerKeyboardType)
                    .focused($composerFocused)
                    .disabled(activeAgentForm != nil && !(activeAgentField.map { fieldAllowsCustom($0) } ?? false))
                    .padding(.vertical, 9)
                    .frame(minHeight: 40, alignment: .center)

                Button {
                    if activeAgentForm != nil {
                        submitAgentForm()
                    } else if isBusy {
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
                        } else if activeAgentForm != nil && agentSubmitting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color.black.opacity(0.65))
                        } else if activeAgentForm == nil && isBusy {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.black.opacity(0.76))
                                .frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(sendArrowColor)
                        }
                    }
                    .opacity(composerSendOpacity)
                }
                .buttonStyle(.plain)
                .disabled(composerSendDisabled)
                .accessibilityLabel(composerSendLabel)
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
        animated: Bool = false,
        throttle: TimeInterval = 0,
        force: Bool = false
    ) {
        // Never move the viewport out from under a selection: UIKit closes the
        // edit menu as soon as the selected text leaves the screen.
        guard !isTextSelected else { return }

        // While the reader is higher up, new text is added without pulling the
        // viewport down. Reading wins over the agent's progress.
        if !force {
            guard chatScroll.isFollowingBottom, !chatScroll.isUserInteracting else { return }
        }

        if throttle > 0 {
            let now = Date()
            guard now.timeIntervalSince(lastAutoScroll) >= throttle else { return }
            lastAutoScroll = now
        }

        func scroll(to id: AnyHashable) {
            if animated {
                // 0.2 s covered a long history in a dozen frames and read as a
                // jump. A slower ease gives the eye something to follow.
                withAnimation(.easeInOut(duration: 0.45)) {
                    proxy.scrollTo(id, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }

        scroll(to: "chat-bottom")
    }

    private func scrollToWorking(_ proxy: ScrollViewProxy) {
        guard !isTextSelected,
              chatScroll.isFollowingBottom,
              !chatScroll.isUserInteracting
        else { return }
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

private extension FormField {
    var showsCustomAnswer: Bool {
        switch type {
        case "string":
            if let options, !options.isEmpty {
                return custom == true
            }
            return true
        case "multiselect":
            return custom == true
        case "number", "integer":
            return true
        default:
            return false
        }
    }

    var isMultipleChoice: Bool {
        type == "multiselect"
    }
}

private struct AgentFormDraft {
    var selected: [String: Set<String>] = [:]
    var custom: [String: String] = [:]
    var flags: [String: Bool] = [:]
}

private struct AgentPromptCard: View {
    let form: FormRequest
    let fields: [FormField]
    let extraCount: Int
    @Binding var draft: AgentFormDraft
    @Binding var activeField: String?
    let hint: String?
    let canSubmit: Bool
    let isSubmitting: Bool
    let maxHeight: CGFloat
    let onFocusCustom: (FormField) -> Void
    let onSubmit: () -> Void
    let onReject: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var title: String {
        form.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var questionsLabel: String {
        let count = fields.count
        let mod100 = count % 100
        let mod10 = count % 10
        if mod100 >= 11 && mod100 <= 14 {
            return "\(count) вопросов"
        }
        switch mod10 {
        case 1:
            return "\(count) вопрос"
        case 2...4:
            return "\(count) вопроса"
        default:
            return "\(count) вопросов"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                cardContent
                    .fixedSize(horizontal: false, vertical: true)

                ScrollView(.vertical, showsIndicators: true) {
                    cardContent
                }
            }
            .frame(maxHeight: maxHeight)

            Divider()
                .opacity(0.35)

            HStack(spacing: 10) {
                Button {
                    onReject()
                } label: {
                    Label("Пропустить", systemImage: "xmark")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(isSubmitting)

                Spacer(minLength: 8)

                Button {
                    onSubmit()
                } label: {
                    Label(
                        isSubmitting ? "Отправляем…" : "Ответить",
                        systemImage: isSubmitting ? "clock" : "paperplane.fill"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(AppTheme.accent)
                .disabled(!canSubmit)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(AppTheme.glassStroke, lineWidth: 0.8)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.12),
            radius: 18,
            x: 0,
            y: 7
        )
        .accessibilityElement(children: .contain)
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                fieldSection(field, index: index)
            }

            footerHint
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(AppTheme.accent.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Агент спрашивает")
                    .font(.subheadline.weight(.semibold))

                Text(questionsLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            if extraCount > 0 {
                Text("+\(extraCount)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(AppTheme.cardBackground.opacity(0.7)))
            }
        }
    }

    private func fieldSection(_ field: FormField, index: Int) -> some View {
        let isActive = activeField == field.key

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Text("\(index + 1)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isActive ? Color.white : Color.secondary)
                    .frame(width: 21, height: 21)
                    .background(
                        Circle().fill(
                            isActive ? AppTheme.accent : AppTheme.cardBackground.opacity(0.9)
                        )
                    )

                VStack(alignment: .leading, spacing: 3) {
                    if let fieldTitle = field.title, !fieldTitle.isEmpty {
                        Text(fieldTitle)
                            .font(.footnote.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let description = field.description, !description.isEmpty {
                        Text(description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if field.isMultipleChoice {
                        Text("Можно выбрать несколько")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 4)

                if field.required == true || field.type == "external" || form.isQuestionTool {
                    Text("обяз.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            if field.type == "boolean" {
                booleanRow(field)
            } else if field.type == "external" {
                externalRow(field)
            } else {
                if let options = field.options, !options.isEmpty {
                    optionsList(field, options: options)
                }

                if field.showsCustomAnswer {
                    customRow(field)
                } else if field.options?.isEmpty ?? true {
                    inputHint(field)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    isActive
                    ? AppTheme.accent.opacity(0.06)
                    : AppTheme.cardBackground.opacity(0.32)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isActive
                    ? AppTheme.accent.opacity(0.34)
                    : AppTheme.glassStroke.opacity(0.8),
                    lineWidth: 0.8
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard field.showsCustomAnswer else { return }
            activeField = field.key
        }
    }

    private func optionsList(_ field: FormField, options: [FormOption]) -> some View {
        VStack(spacing: 6) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                optionButton(field, option: option)
            }
        }
    }

    private func optionButton(_ field: FormField, option: FormOption) -> some View {
        let value = option.value ?? option.label
        let isSelected = draft.selected[field.key]?.contains(value) == true

        return Button {
            if field.isMultipleChoice {
                if isSelected {
                    draft.selected[field.key]?.remove(value)
                } else {
                    draft.selected[field.key, default: []].insert(value)
                }
            } else {
                draft.selected[field.key] = [value]
                draft.custom[field.key] = ""
            }
        } label: {
            HStack(alignment: .top, spacing: 8) {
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
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        isSelected
                        ? AppTheme.accent.opacity(0.12)
                        : AppTheme.cardBackground.opacity(0.55)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected
                        ? AppTheme.accent.opacity(0.45)
                        : AppTheme.glassStroke,
                        lineWidth: 0.7
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func customRow(_ field: FormField) -> some View {
        let custom = (draft.custom[field.key] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isActive = activeField == field.key

        return Button {
            onFocusCustom(field)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(.caption)
                    .foregroundStyle(isActive ? AppTheme.accent : Color.secondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(custom.isEmpty ? "Свой ответ" : custom)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text("Напечатайте в строке ввода ниже")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                if isActive {
                    Text("внизу")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        isActive
                        ? AppTheme.accent.opacity(0.10)
                        : AppTheme.cardBackground.opacity(0.45)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isActive
                        ? AppTheme.accent.opacity(0.5)
                        : AppTheme.glassStroke,
                        lineWidth: 0.8
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func booleanRow(_ field: FormField) -> some View {
        HStack(spacing: 6) {
            booleanButton(field, title: "Да", value: true)
            booleanButton(field, title: "Нет", value: false)
        }
    }

    private func booleanButton(_ field: FormField, title: String, value: Bool) -> some View {
        let isSelected = draft.flags[field.key] == value

        return Button {
            draft.flags[field.key] = value
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(
                            isSelected
                            ? AppTheme.accent.opacity(0.16)
                            : AppTheme.cardBackground.opacity(0.55)
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected
                            ? AppTheme.accent.opacity(0.5)
                            : AppTheme.glassStroke,
                            lineWidth: 0.7
                        )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func externalRow(_ field: FormField) -> some View {
        let acknowledged = draft.flags[field.key] == true

        VStack(alignment: .leading, spacing: 7) {
            if let raw = field.url, let url = URL(string: raw) {
                Link(destination: url) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption)
                            .foregroundStyle(AppTheme.accent)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(field.title ?? "Открыть форму")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)

                            Text("Откроется в браузере")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.cardBackground.opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(AppTheme.glassStroke, lineWidth: 0.7)
                    )
                    .contentShape(Rectangle())
                }
            }

            Button {
                draft.flags[field.key] = !acknowledged
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: acknowledged ? "checkmark.circle.fill" : "circle")
                        .font(.footnote)
                    Text(acknowledged ? "Ознакомился" : "Отметить, что ознакомился")
                        .font(.caption.weight(.medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(acknowledged ? AppTheme.accent : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            acknowledged
                            ? AppTheme.accent.opacity(0.10)
                            : AppTheme.cardBackground.opacity(0.55)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            acknowledged
                            ? AppTheme.accent.opacity(0.45)
                            : AppTheme.glassStroke,
                            lineWidth: 0.7
                        )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func inputHint(_ field: FormField) -> some View {
        HStack(spacing: 6) {
            Image(systemName: field.type == "number" || field.type == "integer" ? "number" : "keyboard")
                .font(.caption2)
            Text(field.type == "number" || field.type == "integer"
                 ? "Введите число в строке ввода ниже"
                 : "Напишите ответ в строке ввода ниже")
                .font(.caption2)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var footerHint: some View {
        if isSubmitting {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Отправляем ответ…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else if let hint {
            Label(hint, systemImage: "exclamationmark.circle")
                .font(.caption2)
                .foregroundStyle(AppTheme.warning)
        } else if !canSubmit {
            Text("Выберите вариант или напишите свой ответ.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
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

private enum TypingHistory {
    static var messageIDs: Set<String> = []

    static func shouldType(_ id: String) -> Bool {
        !messageIDs.contains(id)
    }

    static func mark(_ id: String) {
        messageIDs.insert(id)
    }
}

private struct RevealedMarkdown: View {
    let text: String
    let typing: Bool

    @Environment(\.scrollChatToBottom) private var scrollChatToBottom
    @State private var visible: String
    @State private var task: Task<Void, Never>?

    init(text: String, typing: Bool) {
        self.text = text
        self.typing = typing
        // A brand-new streaming bubble starts at one character so its very
        // first chunk is typed too, not pasted in one piece. Long text means
        // the chat was opened in the middle of generation: show it as is.
        let animate = typing && !text.isEmpty && text.count <= 3_000
        _visible = State(initialValue: animate ? String(text.prefix(1)) : text)
    }

    var body: some View {
        MarkdownText(text: visible)
            .onAppear {
                if visible.count < text.count {
                    startReveal(to: text)
                }
            }
            .onChange(of: text) { newValue in
                update(to: newValue)
            }
            .onDisappear {
                task?.cancel()
            }
    }

    private func update(to newValue: String) {
        guard newValue != visible else { return }

        // The server sends text in 700 ms chunks. Reveal only the appended
        // part, a few characters at a time, so the bubble grows smoothly
        // instead of jumping a whole paragraph at once. This stays active
        // after the answer completes: the tail keeps typing at the same pace
        // instead of snapping to the end.
        guard newValue.hasPrefix(visible), visible.count < newValue.count else {
            finish(with: newValue)
            return
        }

        startReveal(to: newValue)
    }

    private func startReveal(to target: String) {
        task?.cancel()
        task = Task { @MainActor in
            // Spread only the newly appended text over many small frames so
            // the answer types calmly, like a person writing. The step is
            // derived from the backlog, so a very long answer still finishes
            // in a bounded time.
            var stepsLeft = min(32, max(1, (target.count - visible.count + 2) / 3))

            while !Task.isCancelled, visible.count < target.count {
                let remaining = target.count - visible.count
                let step = min(
                    remaining,
                    max(1, Int(ceil(Double(remaining) / Double(max(1, stepsLeft)))))
                )
                let end = target.index(target.startIndex, offsetBy: visible.count + step)
                visible = String(target[..<end])
                scrollChatToBottom()
                stepsLeft = max(1, stepsLeft - 1)
                try? await Task.sleep(nanoseconds: 45_000_000)
            }

            if !Task.isCancelled, visible != target {
                visible = target
                scrollChatToBottom()
            }
        }
    }

    private func finish(with newValue: String) {
        task?.cancel()
        if visible != newValue {
            visible = newValue
        }
    }
}

/// Owns its own subscription to the scroll state so flipping
/// `isFollowingBottom` re-renders only this small overlay instead of the whole
/// chat with every visible text view.
private struct ChatScrollToBottomButton: View {
    @ObservedObject var state: ChatScrollState
    let onTap: () -> Void

    var body: some View {
        // The button is always in the hierarchy and only fades in. Inserting
        // it on the first scroll-up created its material surface right as the
        // list started moving, which showed up as a single hitch.
        Button(action: onTap) {
            Image(systemName: "arrow.down")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.primary)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 8, y: 3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Вниз")
        .accessibilityHidden(state.isFollowingBottom)
        .padding(.trailing, 16)
        .padding(.bottom, 12)
        .opacity(state.isFollowingBottom ? 0 : 1)
        .scaleEffect(state.isFollowingBottom ? 0.85 : 1)
        .allowsHitTesting(!state.isFollowingBottom)
        .animation(.easeOut(duration: 0.15), value: state.isFollowingBottom)
    }
}

private struct MessageBubble: View {
    let message: OpenCodeMessage
    var typing: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var targetText: String {
        if message.isUser {
            return message.displayText
        }
        return AgentActionMarker.containsAny(in: message.displayText)
            ? AgentActionMarker.stripping(from: message.displayText)
            : message.displayText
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
                            RevealedMarkdown(text: targetText, typing: typing)
                                .tint(.blue)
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
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        // Error bubbles stay on the material path even on iOS 26: a tinted
        // Liquid Glass surface has to re-sample its backdrop on every scroll
        // frame, and the orange tint made the list hitch exactly while those
        // messages crossed the screen. The frosted material with the same
        // orange gradient looks almost identical and costs a fraction.
        if #available(iOS 26.0, *), !message.isError {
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
