import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation

struct ChatView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var draftSession: SessionInfo
    @State private var activeID: String
    @State private var draft = ""
    @State private var automaticReceipts: [OpenedPendingReceipt] = []
    @State private var draftSaveTask: Task<Void, Never>?
    @State private var attachmentSaveTask: Task<Void, Never>?
    @State private var attachments: [PromptAttachment] = []
    @State private var outgoing: [OutgoingMessage] = []
    @State private var failures: [FailedMessage] = []
    @State private var attachmentError: String?
    @State private var showTelegramSessionWarning = false
    @State private var isLoadingAttachments = false
    @State private var isPreparingSession = false
    @State private var sendAttemptID = UUID()
    @State private var isDropTargeted = false
    @State private var isTranscriptDropTargeted = false
    private var dropHighlighted: Bool { (isDropTargeted || isTranscriptDropTargeted) && !isLoadingAttachments }
    @State private var showDocumentPicker = false
    @State private var workflowScope: ChatProjectBookScope?
    @State private var showPhotoPicker = false
    @State private var attachmentPopup = ComposerAttachmentPresentation()
    @State private var showCamera = false
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var sessionModels: [ModelInfo] = []
    @State private var pullRefreshRevision: UUID?
    @State private var sessionModelScope = ""
    private var modelCatalogueScope: String { store.menuReceiptScope + "|" + (sessionDirectory ?? "") }
    private var scopedSessionModels: [ModelInfo] { sessionModelScope == modelCatalogueScope ? sessionModels : [] }

    private func refreshSessionModels() async {
        let scope = modelCatalogueScope
        if sessionModelScope != scope {
            sessionModelScope = scope
            if !sessionModels.isEmpty { sessionModels = [] }
        }
        // Keep existing rows during same-directory refresh; an error isn't
        // an empty catalogue. Reject an obsolete response after scope change.
        guard let models = await store.modelsForSession(currentSession),
              !Task.isCancelled, scope == modelCatalogueScope, sessionModelScope == scope else { return }
        if sessionModels != models { sessionModels = models }
    }
    @State private var switchingVariant = false
    @State private var switchingAccess = false
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey(OpenCodeAgentMode.defaultPlanKey) ?? OpenCodeAgentMode.defaultPlanKey) private var planByDefault = false
    @State private var reasoningRequest: ReasoningSliderRequest?
    @State private var voiceConsent: ChatVoiceConsentRequest?
    @State private var normalVariantsBeforeFast: [String: String] = [:]
    @State private var showProcess = false
    @State private var showProcessHistory = false
    @State private var selectedProcessID: String?
    @State private var processHistory: [SessionProgress] = []
    @State private var archiveScope = ""
    @State private var historyTask: Task<Void, Never>?
    @State private var historyPending = false
    @State private var historyGeneration = UUID()
    @State private var processDetailTask: Task<Void, Never>?
    @State private var loadingProcessDetails = false
    @State private var showGit = false
    @State private var showCodemagicConnect = false
    @State private var codemagicReceiptScope = ""
    @State private var codemagicReceiptSession = ""
    @State private var codemagicReceiptBaseline: OpenedMenuReceipt.State?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTextSelected = false
    @State private var chatScroll = ChatScrollState()
    @State private var wordLedger = ChatWordLedger()
    @State private var wordBaseline: Set<String>?
    @State private var timelineCache = ChatTimelineCache()
    @State private var markupCache = ChatAssistantMarkupCache()
    @State private var lateReplyRetry = UUID()
    @State private var registeredInChat = false
    @State private var agentDraft = AgentFormDraft()
    @State private var agentDraftID: String?
    @State private var agentActiveField: String?
    @State private var agentHint: String?
    @State private var agentSubmitting = false
    @State private var commands: [CommandInfo] = []
    @State private var fileSuggestions: [FileSearchEntry] = []
    @State private var isLoadingFileSuggestions = false
    @State private var fileSearchTask: Task<Void, Never>?
    @State private var runningShell: String?
    @State private var pickedMentions: Set<String> = []
    @StateObject private var voiceNotes = VoiceMessageRecorder()
    @State private var voiceNoteRevision = 0
    @ObservedObject private var agentVoiceReplies = AgentVoiceReplies.shared
    @State private var agentVoiceObservedScope = ""
    @State private var agentVoiceObservedConversation = ""
    @FocusState private var composerFocused: Bool

    private let maxAttachmentBytes = 20 * 1024 * 1024
    private let openedEngineLabel: String

    init(session: SessionInfo, initialAttachments: [PromptAttachment] = []) {
        openedEngineLabel = EngineRegistry.shared.activeProfile?.kind == .openCodeFree ? "opencode free" : "opencode"
        let storageID = EngineRegistry.shared.activeProfile?.storageKey(session.id) ?? session.id
        let saved = DraftStore.load(sessionID: storageID)
        _draftSession = State(initialValue: session)
        _activeID = State(initialValue: session.id)
        _draft = State(initialValue: saved.text)
        let all = saved.attachments + initialAttachments
        let filtered = all.filter { !TelegramSessionAttachment.looksLikeSession(name: $0.name, data: $0.data) }
        _attachments = State(initialValue: filtered)
        _showTelegramSessionWarning = State(initialValue: all.count != filtered.count)
    }

    private var currentSession: SessionInfo {
        store.session(id: activeID) ?? draftSession
    }

    private var isDraft: Bool {
        currentSession.isDraft
    }

    private var messages: [OpenCodeMessage] {
        timelineCache.visibleMessages(store.messagesBySession[activeID] ?? [],
            hiddenUserIDs: OpenedHiddenReceiptTurns.ids(scope: store.menuReceiptScope, session: activeID))
    }

    private var runningCodemagicBuilds: [CodemagicBuildRecord] {
        codemagic.builds(for: activeID)
            .filter { codemagic.isBuildActive($0) && $0.messageID == nil }
    }

    private var finishedCodemagicBuilds: [CodemagicBuildRecord] {
        codemagic.builds(for: activeID)
            .filter { !codemagic.isBuildActive($0) && $0.messageID == nil }
    }

    private var runningGitHubRuns: [GitHubWorkflowRunRecord] {
        github.workflowRuns(for: activeID)
            .filter { github.isRunActive($0) && $0.messageID == nil }
    }

    private var finishedGitHubRuns: [GitHubWorkflowRunRecord] {
        github.workflowRuns(for: activeID)
            .filter { !github.isRunActive($0) && $0.messageID == nil }
    }

    private var timeline: [ChatTimelineEntry] {
        timelineCache.entries(messages: messages, builds: finishedCodemagicBuilds, runs: finishedGitHubRuns)
    }

    private var receiptBlockersCleared: Bool {
        !switchingAccess && activeAgentForm == nil && store.replyDeliveryNotices[activeID] == nil
    }

    private var isBusy: Bool {
        store.busySessions.contains(activeID)
    }

    private var lateReplyTaskID: String {
        activeID + "|" + (store.replyDeliveryNotices[activeID]?.id.uuidString ?? "") + "|" + String(isBusy)
            + "|" + String(scenePhase == .active) + "|" + String(store.isNetworkActive) + "|" + lateReplyRetry.uuidString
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
        return isBusy ? "Можно печатать…" : "Сообщение OpenCode…"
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

    private var activeComposerTrigger: ComposerTrigger? {
        guard activeAgentForm == nil, composerFocused else { return nil }
        return ComposerTrigger.active(in: draft)
    }

    private var activeComposerKind: String? {
        activeComposerTrigger?.symbol
    }

    private func suggestedCommands(for trigger: ComposerTrigger) -> [CommandInfo] {
        guard case .command(let query) = trigger else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return commands }
        return commands.filter {
            $0.name.lowercased().contains(needle)
                || $0.displayDescription.lowercased().contains(needle)
        }
    }

    private func suggestedFiles(for trigger: ComposerTrigger) -> [FileSearchEntry] {
        if case .file = trigger {
            return fileSuggestions
        }
        return []
    }

    private var voiceButtonVisible: Bool {
        activeAgentForm == nil
            && !isBusy
            && !isPreparingSession
            && !isLoadingAttachments
            && !switchingAccess
            && !canSend
    }

    private var composerSendDisabled: Bool {
        if activeAgentForm != nil {
            return !agentCanSubmit || agentSubmitting
        }
        if voiceButtonVisible {
            return false
        }
        return (!isBusy && !canSend) || isPreparingSession
    }

    private var composerSendOpacity: Double {
        if activeAgentForm != nil {
            return agentCanSubmit && !agentSubmitting ? 1 : 0.9
        }
        return isBusy || isPreparingSession || canSend || voiceButtonVisible ? 1 : 0.9
    }

    private var composerSendLabel: String {
        if activeAgentForm != nil {
            return "Отправить ответ"
        }
        if voiceButtonVisible {
            return "Голосовое сообщение"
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
        if store.isOpenCodeFree { return "OmniRoute" }
        guard let ref = currentSession.model else { return L10n.text("Модель не выбрана") }
        if let match = sessionModelInfo ?? store.models.first(where: { $0.providerID == ref.providerID && $0.id == ref.id }) {
            return match.name
        }
        return ref.id
    }

    private var sessionModelInfo: ModelInfo? {
        guard let ref = currentSession.model else { return nil }
        return scopedSessionModels.first { $0.id == ref.id && $0.providerID == ref.providerID }
    }

    private var availableModelVariants: [ModelVariant] {
        var seen = Set<String>()
        return (sessionModelInfo?.variants ?? []).filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }

    // Only actual named reasoning levels belong on the depth axis.
    // Fast and custom variants have their own, non-overlapping controls.
    private var reasoningVariants: [ModelVariant] {
        let ordered = ReasoningDepth.ordered(availableModelVariants.filter {
            !$0.isFast && ReasoningDepth.rank($0.id) != nil
        }.map(\.id))
        return ordered.compactMap { id in availableModelVariants.first { $0.id == id } }
    }

    private var fastVariants: [ModelVariant] { availableModelVariants.filter(\.isFast) }

    private var selectedFastVariant: Bool {
        fastVariants.contains { $0.id == currentSession.model?.variant }
    }

    private var fastModeActive: Bool {
        selectedFastVariant || sessionModelInfo?.experimental?.speed?.faster == true
    }

    private var otherVariants: [ModelVariant] {
        let depths = Set(reasoningVariants.map(\.id))
        return availableModelVariants.filter { !$0.isFast && !depths.contains($0.id) }
    }

    private func openReasoningSlider() {
        guard !switchingVariant, !isBusy, let model = currentSession.model,
              !reasoningVariants.isEmpty else { return }
        let options = [ReasoningSliderOption(value: nil, title: ReasoningDepth.automatic)]
            + reasoningVariants.map { ReasoningSliderOption(value: $0.id, title: ReasoningDepth.title($0.id)) }
        reasoningRequest = ReasoningSliderRequest(
            modelID: model.id, providerID: model.providerID, scope: store.storageKey(activeID),
            modelTitle: modelName, options: options, selectedValue: model.variant,
            note: selectedFastVariant ? CatalogLanguage.text("Выбор глубины заменит быстрый вариант этой модели.", "Choosing a depth replaces this model’s fast variant.", "Вибір глибини замінить швидкий варіант цієї моделі.") : nil
        )
    }

    private var selectedVariantName: String? {
        if store.isOpenCodeFree { return store.omniRouteMode(currentSession.model).label }
        guard let id = currentSession.model?.variant, !id.isEmpty else {
            return availableModelVariants.isEmpty ? nil : L10n.text("Авто")
        }
        if selectedFastVariant { return nil } // The separate lightning badge shows speed.
        return availableModelVariants.first(where: { $0.id == id })?.title ?? ModelVariant.title(for: id)
    }

    private var speedModels: [ModelInfo] {
        guard let current = sessionModelInfo else { return [] }
        let base = current.experimental?.speed?.base ?? current.id
        let eligible = scopedSessionModels.filter {
            $0.providerID == current.providerID && ($0.enabled ?? true)
            && store.isModelEnabled($0)
            && ($0.id == base || ($0.experimental?.speed?.base == base && $0.experimental?.speed?.faster == true))
        }
        return eligible.contains(where: { $0.experimental?.speed?.faster == true }) ? eligible : []
    }

    private func selectSpeed(_ model: ModelInfo) {
        guard !switchingVariant, !isBusy,
              let fresh = speedModels.first(where: { $0.uniqueKey == model.uniqueKey }),
              let ref = currentSession.model else { return }
        let variant = ref.variant.flatMap { value in
            fresh.variants?.contains(where: {
                $0.id == value && (!$0.isFast || fresh.experimental?.speed?.faster == true)
            }) == true ? value : nil
        }
        applyModelSelection(ModelRef(id: fresh.id, providerID: fresh.providerID, variant: variant))
    }

    private func selectVariant(_ variant: String?) {
        guard !switchingVariant, !isBusy, let ref = currentSession.model,
              variant == nil || availableModelVariants.contains(where: { $0.id == variant })
        else { return }
        applyModelSelection(ModelRef(id: ref.id, providerID: ref.providerID, variant: variant))
    }

    private func selectFastVariant(_ value: String?) {
        guard !switchingVariant, !isBusy, let ref = currentSession.model else { return }
        let key = store.storageKey(activeID) + "|" + ref.providerID + "|" + ref.id
        if let value {
            guard fastVariants.contains(where: { $0.id == value }) else { return }
            if !selectedFastVariant { normalVariantsBeforeFast[key] = ref.variant }
            selectVariant(value)
        } else {
            guard selectedFastVariant else { return }
            let previous = normalVariantsBeforeFast[key].flatMap { saved in
                availableModelVariants.contains(where: { $0.id == saved && !$0.isFast }) ? saved : nil
            }
            selectVariant(previous)
        }
    }

    private func applyModelSelection(_ selection: ModelRef) {
        if isDraft {
            draftSession = draftSession.withModel(selection)
            store.rememberModel(selection)
            return
        }
        switchingVariant = true
        Task { @MainActor in
            _ = await store.switchModel(sessionID: activeID, to: selection)
            switchingVariant = false
        }
    }

    private func selectOpenCodeAgent(_ mode: OpenCodeAgentMode) {
        guard !isBusy, !isPreparingSession, !switchingAccess, currentSession.agent != mode.rawValue else { return }
        if isDraft {
            draftSession = draftSession.withAgent(mode.rawValue)
            return
        }
        let expected = activeID
        switchingAccess = true
        Task { @MainActor in
            defer { switchingAccess = false }
            if let confirmed = await store.switchOpenCodeAgent(sessionID: expected, to: mode),
               activeID == expected {
                draftSession = draftSession.withAgent(confirmed.agent)
            }
        }
    }

    private var providerName: String {
        if store.isOpenCodeFree { return "OmniRoute" }
        guard let ref = currentSession.model else { return L10n.text("Провайдер не выбран") }
        return store.providers.first(where: { $0.id == ref.providerID })?.name ?? ref.providerID
    }

    private var project: Project? {
        store.project(for: currentSession)
    }

    private var sessionDirectory: String? {
        currentSession.location?.directory ?? project?.canonical
    }

    private var gitRepo: String? {
        github.repo(for: project)
    }

    private func openLegacyCodemagicSetup() {
        codemagicReceiptScope = store.menuReceiptScope
        codemagicReceiptSession = activeID
        codemagicReceiptBaseline = OpenedMenuEvidence.localSnapshot(service: "codemagic-bind", project: project, api: nil, store: store)?.state
        showCodemagicConnect = true
    }

    private func finishLegacyCodemagicSetup() {
        let scope = codemagicReceiptScope
        let session = codemagicReceiptSession
        codemagicReceiptScope = ""
        codemagicReceiptSession = ""
        guard !scope.isEmpty, scope == store.menuReceiptScope, session == activeID,
              let observed = OpenedMenuEvidence.localSnapshot(service: "codemagic-bind", project: project, api: nil, store: store) else { return }
        let state = OpenedMenuReceipt.afterDismissal(before: codemagicReceiptBaseline, after: observed.state)
        OpenedMenuReceiptStore.record(.init(service: "codemagic-bind", state: state), scope: scope, session: session)
        Task { @MainActor in await store.syncMenuReceipts(sessionID: session, expectedScope: scope) }
    }

    private var canOfferCodemagic: Bool {
        guard let project, let repo = github.repo(for: project), !repo.isEmpty else {
            return false
        }
        return codemagic.isAvailable && !codemagic.isProjectConnected(project)
    }

    var body: some View {
        let _ = paletteRevision
        mainContent
            .modifier(
                AttachmentPickerModifier(
                    showDocuments: $showDocumentPicker,
                    showCamera: $showCamera,
                    showPhotos: $showPhotoPicker,
                    remainingMediaSlots: remainingMediaSlots,
                    onPickURLs: handlePickedURLs,
                    onCameraImage: handleCameraImage,
                    onPhotos: loadPhotos
                )
            )
            .modifier(TelegramSessionWarningModifier(warning: $showTelegramSessionWarning, api: nil, directory: project?.canonical ?? ""))
            .task {
                if isDraft {
                    store.prepareDraftMessages(sessionID: activeID)
                } else {
                    await store.loadMessages(sessionID: activeID)
                    await store.syncProjectInstructions(sessionID: activeID, session: currentSession)
                }
            }
            .task(id: activeID) { reloadProcessHistory(); if !isPreparingSession { recoverPendingVoiceNotes() } }
            .onChange(of: store.menuReceiptScope) { _ in chatAuthScopeChanged() }
            // Only a visible chat performs the finite late-reply reconciliation.
            // The busy flag is part of the key so the task starts after the
            // current send has relinquished the transcript, not during it.
            .task(id: lateReplyTaskID) {
                guard !isBusy, scenePhase == .active, store.isNetworkActive,
                      let notice = store.replyDeliveryNotices[activeID] else { return }
                await store.recoverCompletedReply(sessionID: activeID, noticeID: notice.id)
            }
            .onChange(of: store.messagesBySession[activeID]) { _ in reloadProcessHistory(); observeAgentVoiceReplies() }
            .onChange(of: agentVoiceReplies.revision) { _ in observeAgentVoiceReplies() }
            .onChange(of: activeID) { _ in observeAgentVoiceReplies(); drainAutomaticReceipts() }
            .onChange(of: store.menuReceiptScope) { _ in observeAgentVoiceReplies(); drainAutomaticReceipts() }
            .onChange(of: progress?.state) { _ in reloadProcessHistory() }
            .onChange(of: isBusy) { busy in
                if busy {
                    isPreparingSession = false
                    voiceNotes.cancel()
                } else { observeAgentVoiceReplies(); drainAutomaticReceipts() }
            }
            .onChange(of: isPreparingSession) { busy in if !busy { drainAutomaticReceipts() } }
            .onChange(of: receiptBlockersCleared) { ready in if ready { drainAutomaticReceipts() } }
            .onChange(of: store.isNetworkActive) { active in if active { drainAutomaticReceipts() } }
            .onReceive(NotificationCenter.default.publisher(for: .openedVoiceNoteChanged)) { _ in voiceNoteRevision &+= 1 }
            .onChange(of: voiceNotes.busy) { recording in
                if recording {
                    cancelAgentVoiceReplies()
                    NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: nil)
                    composerFocused = false; attachmentPopup.close()
                } else { observeAgentVoiceReplies(); drainAutomaticReceipts() }
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active { cancelAgentVoiceReplies() }
                if phase == .background { voiceNotes.cancel() }
                if phase == .active { observeAgentVoiceReplies(); drainAutomaticReceipts() }
            }
            .onChange(of: selectedProcessID) { key in
                processDetailTask?.cancel()
                loadingProcessDetails = false
                if let key { loadSelectedProcessDetails(key) }
            }
            .onChange(of: showProcess) { visible in
                if !visible { processDetailTask?.cancel(); loadingProcessDetails = false }
            }
            .task(id: sessionDirectory) {
                let loaded = await store.fetchCommands(directory: sessionDirectory)
                if !loaded.isEmpty {
                    commands = loaded
                }
            }
            .task(id: modelCatalogueScope) { await refreshSessionModels() }
            .onChange(of: draft) { _ in
                refreshFileSuggestions()
                scheduleDraftSave()
            }
            .onChange(of: attachments) { _ in
                scheduleAttachmentSave()
            }
            .environment(\.askAgentAction) { snippet in
                askAgent(about: snippet)
            }
            .environment(\.selectionStateAction) { active in
                guard isTextSelected != active else { return }
                DispatchQueue.main.async {
                    isTextSelected = active
                    chatScroll.isTextSelectionActive = active
                }
            }
            .onAppear {
                observeAgentVoiceReplies()
                guard !registeredInChat else { return }
                registeredInChat = true
                ChatPresence.shared.enterChat()
                recoverPendingVoiceNotes()
            }
            .onDisappear {
                automaticReceipts.removeAll()
                cancelAgentVoiceReplies()
                voiceNotes.cancel()
                invalidateProcessHistory(clear: false)
                fileSearchTask?.cancel()
                flushDraft()
                guard registeredInChat else { return }
                registeredInChat = false
                ChatPresence.shared.leaveChat()
            }
    }

    private func chatAuthScopeChanged() {
        invalidateProcessHistory(clear: true)
        archiveScope = ""
        markupCache = ChatAssistantMarkupCache()
        outgoing.removeAll { $0.voiceNote != nil }
        failures.removeAll { $0.voiceNote != nil }
        recoverPendingVoiceNotes()
        // Do not derive private details from the previous connection's
        // cached transcript. The next observed message snapshot will reload.
    }

    private func cancelAgentVoiceReplies() {
        agentVoiceReplies.cancel(scope: agentVoiceObservedScope, conversationID: agentVoiceObservedConversation)
    }

    private func agentVoiceIsCurrent(scope: String, conversationID: String) -> Bool {
        scenePhase == .active && !isDraft && !isBusy &&
            store.isNetworkActive && scope == store.menuReceiptScope &&
            conversationID == activeID && !voiceNotes.busy
    }

    private func observeAgentVoiceReplies() {
        let scope = store.menuReceiptScope, conversation = activeID
        if scope != agentVoiceObservedScope || conversation != agentVoiceObservedConversation {
            cancelAgentVoiceReplies()
            agentVoiceObservedScope = scope
            agentVoiceObservedConversation = conversation
        }
        guard agentVoiceIsCurrent(scope: scope, conversationID: conversation),
              agentVoiceReplies.hasMode(scope: scope, conversationID: conversation),
              let authoritative = store.messagesBySession[conversation] else { return }
        // One actual final assistant message per user turn; a tool-only or
        // failed terminal item does not promote preceding planning text.
        var candidates: [AgentVoiceReplyCandidate] = []
        var last: OpenCodeMessage?
        var userTurnID: String?
        func appendFinal() {
            guard let userTurnID, let message = last, message.isFinished, message.effectiveError == nil,
                  !message.isTerminalError, !message.hasRunningTool, (message.files ?? []).isEmpty,
                  !["tool-calls", "tool_calls", "tool_use", "length", "error", "cancelled"].contains(message.finish ?? "") else { return }
            let display = message.displayText
            if !AgentActionMarker.speakRequests(in: display).isEmpty ||
                VoiceStudioReferenceRequest.extract(display).request != nil ||
                CLICredentialRequest.suppressAutomaticSpeech(display) {
                candidates.append(AgentVoiceReplyCandidate(messageID: message.id, text: "", isFinal: true, turnID: userTurnID))
                return
            }
            let menu = OpenedMenuRequest.extract(display)
            let memory = AgentMemoryRequest.extract(menu.text)
            let videos = ProjectVideoRequest.extract(memory.text)
            let attachments = ProjectAttachmentRequest.extract(videos.text)
            let text = XtoolChatRequest.stripping(from: AgentActionMarker.stripping(from: attachments.text))
            candidates.append(AgentVoiceReplyCandidate(messageID: message.id, text: AgentVoiceReplyPolicy.candidateText(raw: display, processed: text), isFinal: true, turnID: userTurnID))
        }
        for message in authoritative {
            if message.isUser { appendFinal(); userTurnID = message.id; last = nil }
            else if userTurnID != nil && message.isAssistant { last = message }
        }
        appendFinal()
        agentVoiceReplies.observe(scope: scope, conversationID: conversation, candidates: candidates, store: store,
            isCurrent: { agentVoiceIsCurrent(scope: scope, conversationID: conversation) })
    }

    private func scheduleDraftSave() {
        guard activeAgentForm == nil else { return }

        let id = activeID
        let text = draft
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            store.saveDraft(text, sessionID: id)
        }
    }

    private func scheduleAttachmentSave() {
        let id = store.storageKey(activeID)
        let files = attachments
        attachmentSaveTask?.cancel()
        attachmentSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            DraftStore.saveAttachments(files, sessionID: id)
        }
    }

    private func flushDraft() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        store.saveDraft(draft, sessionID: activeID)

        attachmentSaveTask?.cancel()
        attachmentSaveTask = nil
        DraftStore.saveAttachments(attachments, sessionID: store.storageKey(activeID))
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
        // One transparent transcript underneath the floating header and
        // composer, with safe insets so their content never covers the end.
        scrollingMessages
            .contentShape(Rectangle())
            .onDrop(of: ComposerDropReader.types, isTargeted: $isTranscriptDropTargeted) { providers in
                handleDrop(providers)
            }
            .chatFloatingChrome(keyboardFocused: composerFocused) {
                topInset
            } footer: {
                bottomInset
            }
            .composerAttachmentPopup(presentation: attachmentPopup, attachments: self.attachmentMenuActions, commands: self.attachmentCommandActions)
            .background(
                InteractivePopGesture()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            )
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(composerFocused ? .hidden : .visible, for: .tabBar)
            .alert("Название чата", isPresented: $isRenaming) {
                TextField("Название", text: $newName)
                Button("Отмена", role: .cancel) {}
                Button("Сохранить") {
                    rename()
                }
            }
            .sheet(item: $reasoningRequest) { request in
                ReasoningSliderSheet(request: request) { value in
                    guard request.scope == store.storageKey(activeID),
                          currentSession.model?.id == request.modelID,
                          currentSession.model?.providerID == request.providerID,
                          !isBusy, !switchingVariant else { return }
                    if value == nil || reasoningVariants.contains(where: { $0.id == value }) {
                        if currentSession.model?.variant != value { selectVariant(value) }
                    }
                }
            }
            .sheet(isPresented: Binding(get: { workflowScope != nil }, set: { if !$0 { workflowScope = nil } })) {
                if let expected = workflowScope {
                    ToolWorkflowPicker(api: nil, project: expected.project, current: {
                        currentProjectBook(expected) && !isBusy && !isPreparingSession
                    }, onDraft: { prompt in
                        guard currentProjectBook(expected), !isBusy, !isPreparingSession else { return }
                        draft = prompt + (draft.isEmpty ? "" : "\n\n" + draft)
                    })
                    .environmentObject(store)
                }
            }
            .sheet(isPresented: $showProcess) {
                processSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showGit) {
                if let gitRepo {
                    GitHubRepoView(repo: gitRepo)
                }
            }
            .sheet(isPresented: $showCodemagicConnect, onDismiss: finishLegacyCodemagicSetup) {
                if let project {
                    CodemagicConnectSheet(project: project, sessionID: nil)
                        .environmentObject(store)
                }
            }

    }

    private var scrollingMessages: some View {
        ScrollViewReader { proxy in
            messageScroll
                .scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        composerFocused = false
                    }
                )
                .onChange(of: messages.count) { _ in scrollToBottom(proxy) }
                .onChange(of: outgoing.count) { _ in scrollToBottom(proxy) }
                .onChange(of: runningShell) { _ in scrollToBottom(proxy) }
                .onChange(of: isBusy) { _ in scrollToBottom(proxy) }
                .onChange(of: composerFocused) { _ in scrollToBottom(proxy) }
                .onChange(of: store.messagesBySession[activeID]) { updated in
                    guard let updated else { return }
                    purgeOutgoing(with: updated)
                }
                .onAppear { scrollToBottom(proxy) }
                .onChange(of: activeID) { _ in
                    // The reader may already be browsing while a draft is
                    // promoted to its permanent ID. Never reset follow here.
                    scrollToBottom(proxy)
                }
                .overlay(alignment: .bottomTrailing) {
                    ChatScrollToBottomButton(state: chatScroll) {
                        chatScroll.cancelInertia()
                        chatScroll.follow()
                        scrollToBottom(proxy, animated: !reduceMotion, force: true)
                    }
                }
        }
    }

    private var messageScroll: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ChatScrollObserver(state: chatScroll)
                    .frame(width: 1, height: 1)

                LazyVStack(alignment: .leading, spacing: 14) {
                    messageListContent
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)

                ChatBottomAnchor(state: chatScroll)
                    .frame(maxWidth: .infinity)
                    .frame(height: 1)
                    .id("chat-bottom")
            }
        }
        .chatBottomAnchoring(chatScroll)
        .chatTranscriptEdges()
        .openedAlwaysVerticalBounce()
        .environment(\.openedPullRefreshRevision, pullRefreshRevision)
        .refreshable {
            guard !isBusy, !isPreparingSession, !voiceNotes.busy else { return }
            let scope = chatMenuScope
            if !isDraft { await store.loadMessages(sessionID: activeID) }
            guard !Task.isCancelled, chatMenuScope == scope else { return }
            await refreshSessionModels()
            if !Task.isCancelled, chatMenuScope == scope { pullRefreshRevision = UUID() }
        }
    }

    @ViewBuilder
    private var messageListContent: some View {
        if store.messagesBySession[activeID] == nil && !isDraft {
            if outgoing.isEmpty && failures.isEmpty && !isPreparingSession && !isBusy && runningShell == nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            }
        } else if messages.isEmpty && !isBusy && !isPreparingSession && outgoing.isEmpty && failures.isEmpty {
            emptyState
        }

        // The server may briefly provide the assistant reply before its
        // matching first user item; retain the optimistic first bubble above
        // all replies until the server acknowledges it.
        if !messages.contains(where: \.isUser) {
            outgoingBubbles
        }

        ForEach(timeline) { entry in
            switch entry.content {
            case .message(let message, let priorModel):
                messageRow(message, priorModel: priorModel)
                    .environment(\.chatWordScope, wordScope(for: message))
            case .browser(let activity):
                SteelBrowserCard(activity: activity, api: nil, threadID: activeID)
                    .frame(maxWidth: 320, alignment: .leading)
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

        if messages.contains(where: \.isUser) {
            outgoingBubbles
        }

        ForEach(failures) { item in
            failedRow(item)
                .id(item.id)
        }

        if let runningShell {
            RunningShellBubble(command: runningShell, directory: sessionDirectory)
                .id("running-shell")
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
        if !isBusy, let notice = store.replyDeliveryNotices[activeID] {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: replyDeliveryText(notice.kind))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    lateReplyRetry = UUID()
                } label: {
                    Text(verbatim: CatalogLanguage.text("Проверить ответ", "Check for reply", "Перевірити відповідь"))
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .disabled(!store.isNetworkActive || scenePhase != .active)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id("late-reply-notice")
        }
    }

    private func replyDeliveryText(_ kind: OpenCodeReplyDeliveryNotice.Kind) -> String {
        switch kind {
        case .toolOnly:
            return CatalogLanguage.text("Завершено без итогового текстового ответа", "Finished without a final text reply", "Завершено без остаточної текстової відповіді")
        case .awaitingReply:
            return CatalogLanguage.text("Процесс завершён. Сервер ещё не передал итоговый ответ.", "The process finished. The server has not delivered its final reply yet.", "Процес завершено. Сервер ще не передав остаточну відповідь.")
        case .statusUnknown:
            return CatalogLanguage.text("Связь прервана. Статус ответа пока неизвестен.", "Connection interrupted. Reply status is unknown.", "Зв'язок перервано. Статус відповіді поки невідомий.")
        }
    }

    private var outgoingBubbles: some View {
        ForEach(outgoing.filter { item in
            !messages.contains { item.matches($0, scope: store.menuReceiptScope, conversationID: activeID) }
        }) { item in
            VStack(alignment: .trailing, spacing: 6) {
                if let note = item.voiceNote {
                    openCodeVoiceTile(note, isUser: true)
                } else {
                    // Raw audio imports are ordinary attachments, not a
                    // generated voice note; preserve their typed text.
                    ForEach(item.files.filter { $0.mimeType.hasPrefix("audio/") }) { file in
                        let scope = voiceScope
                        SentVoiceMessageTile(name: file.name, data: file.data, isCurrentScope: { voiceScope == scope })
                            .disabled(voiceNotes.busy)
                    }
                    let files = item.files.filter { !$0.mimeType.hasPrefix("audio/") }.map(\.name)
                    if !item.text.isEmpty || !files.isEmpty {
                        MessageBubble(isUser: true, files: files, text: item.text)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .id(item.id)
        }
    }

    private func wordScope(for message: OpenCodeMessage) -> ChatWordScope? {
        guard !message.isUser, !message.isError, let wordBaseline,
              !wordBaseline.contains(message.id) else { return nil }
        return ChatWordScope(ledger: wordLedger, messageID: message.id)
    }

    private func messageRow(_ message: OpenCodeMessage, priorModel: ModelRef?) -> some View {
        Group {
            if message.isShell {
                ShellBubble(message: message, directory: sessionDirectory)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                messageRowBody(message, priorModel: priorModel)
            }
        }
    }

    private func isFinalVoiceReferenceRow(_ message: OpenCodeMessage) -> Bool {
        guard message.isAssistant, message.isFinished, message.effectiveError == nil,
              !message.isTerminalError, !message.hasRunningTool, (message.files ?? []).isEmpty,
              !["tool-calls", "tool_calls", "tool_use", "length", "error", "cancelled"].contains(message.finish ?? ""),
              let authoritative = store.messagesBySession[activeID],
              let index = authoritative.firstIndex(where: { $0.id == message.id && $0 == message }),
              authoritative[..<index].contains(where: \.isUser) else { return false }
        return !authoritative.dropFirst(index + 1).prefix(while: { !$0.isUser }).contains(where: \.isAssistant)
    }

    private func voiceReferenceCandidate(before message: OpenCodeMessage) -> VoiceStudioReferenceCandidate? {
        guard isFinalVoiceReferenceRow(message), let authoritative = store.messagesBySession[activeID],
              let index = authoritative.firstIndex(where: { $0.id == message.id }) else { return nil }
        let scope = store.menuReceiptScope
        for previous in authoritative[..<index].reversed() where previous.isUser && (previous.files ?? []).isEmpty {
            let transcript = previous.rawDisplayText
            if let note = VoiceNoteStore.recordForOpenCodeUser(scope: scope, conversationID: activeID,
                                                               messageID: previous.id, text: transcript),
               !note.isPending, note.accepted, note.belongsTo(scope: scope, conversationID: activeID),
               note.matchesTranscript(transcript) {
                return VoiceStudioReferenceCandidate(record: note, transcript: transcript)
            }
        }
        return nil
    }

    private func cliCredentialCards(_ requests: [CLICredentialRequest], message: OpenCodeMessage) -> some View {
        let capturedScope = voiceScope
        let capturedProfile = EngineRegistry.shared.activeProfile?.id
        let current = {
            capturedProfile != nil && EngineRegistry.shared.activeProfile?.id == capturedProfile &&
            voiceScope == capturedScope && store.isNetworkActive && !isBusy && !isPreparingSession &&
            isFinalVoiceReferenceRow(message)
        }
        return ForEach(requests, id: \.self) { request in
            if let tool = CLIHubCatalog.tool(request.toolID) {
                CLICredentialRequestCard(tool: tool, api: nil, isCurrentScope: current, onConfigured: { [session = activeID, auth = store.menuReceiptScope] configured in
                    guard current() else { return }
                    _ = queueAutomaticReceipt(.init(service: "cli-hub", state: configured ? .configured : .notConfigured, plugin: tool.id),
                        scope: auth, session: session, viewScope: capturedScope, profile: capturedProfile)
                })
                .id(capturedScope + ":" + message.id + ":" + request.toolID)
                .environmentObject(store)
                .frame(maxWidth: 320, alignment: .leading)
            }
        }
    }

    private func assistantMarkup(for message: OpenCodeMessage, displayText: String) -> ChatAssistantMarkup {
        let authoritative = ChatAssistantMarkup.requiresFinalValidation(displayText)
            && isFinalVoiceReferenceRow(message)
        let allowsGeneralCards = message.isAssistant && message.isFinished && message.effectiveError == nil
        let allowsAttachmentCards = allowsGeneralCards && !message.isTerminalError && !message.hasRunningTool
            && !["tool-calls", "tool_calls", "tool_use", "length", "error", "cancelled"].contains(message.finish ?? "")
        return markupCache.markup(displayText, authoritative: authoritative,
                                  complete: allowsGeneralCards, attachmentsAllowed: allowsAttachmentCards)
    }

    private func messageRowBody(_ message: OpenCodeMessage, priorModel: ModelRef?) -> some View {
        // `displayText` joins the content parts and scans for agent markers.
        // Read it once per row instead of once per check.
        let _ = voiceNoteRevision
        let displayText = message.displayText
        let markup = assistantMarkup(for: message, displayText: displayText)
        let reference = markup.reference
        let credentials = markup.credentials
        let note = message.isUser
            ? ((message.files ?? []).isEmpty ? VoiceNoteStore.recordForOpenCodeUser(scope: store.menuReceiptScope, conversationID: activeID, messageID: message.id, text: message.rawDisplayText) : nil)
            : (reference.request == nil && !CLICredentialRequest.suppressAutomaticSpeech(displayText) ? agentVoiceReplies.record(scope: store.menuReceiptScope, conversationID: activeID, messageID: message.id) : nil)
        let legacyVoiceFile: MessageFile? = {
            guard message.isUser, note == nil, LegacyVoiceNoteDisplay.isStandaloneCaption(displayText),
                  let files = message.files, files.count == 1,
                  let file = files.first, LegacyVoiceNoteDisplay.recorderFilename(file.displayName),
                  ["audio/mp4", "audio/x-m4a", "audio/m4a"].contains(file.mime ?? ""), file.hasInlineMedia else { return nil }
            return file
        }()
        let menu = markup.menu
        let memory = markup.memory
        let videos = markup.videos
        let attachments = markup.attachments
        let attachmentScope = projectBookScope
        let attachmentProfile = EngineRegistry.shared.activeProfile?.id
        let processedText = message.isUser ? displayText
            : XtoolChatRequest.stripping(from: AgentActionMarker.containsAny(in: attachments.text)
                ? AgentActionMarker.stripping(from: attachments.text) : attachments.text)
        let candidateText = AgentVoiceReplyPolicy.candidateText(raw: displayText, processed: processedText)
        let text = message.isAssistant ? AgentVoiceReplyPolicy.displayText(candidateText, isFinal: message.isFinished, fallback: processedText) : processedText
        let hasText = message.isUser
            ? !text.isEmpty
            : !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let inlineMedia = message.isUser ? (message.files ?? []).filter { $0.hasInlineMedia } : []
        let hasContent = hasText || (message.files ?? []).contains { !message.isUser || !$0.hasInlineMedia }
        let workflowRequest = message.isUser
            ? nil
            : AgentActionMarker.githubWorkflowRequest(in: displayText)
        let speakTexts = message.isUser || reference.request != nil || AgentVoiceReplyPolicy.isLiteral(displayText)
            ? []
            : AgentActionMarker.speakRequests(in: displayText)
        let imagePrompts = message.isUser
            ? []
            : AgentActionMarker.imageRequests(in: displayText)
        let juicePrompts = message.isUser
            ? []
            : AgentActionMarker.juiceRequests(in: displayText)
        let attachedBuilds = codemagic.builds(for: activeID)
            .filter { $0.messageID == message.id }
        let attachedRuns = github.workflowRuns(for: activeID)
            .filter { $0.messageID == message.id }

        return VStack(alignment: .leading, spacing: 7) {
            if let summary = processHistory.last(where: { $0.assistantMessageID == message.id }),
               !summary.isRunning {
                ProcessPill(progress: summary) {
                    selectedProcessID = summary.id
                    showProcessHistory = false
                    showProcess = true
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let note {
                if !message.isUser {
                    ModelAttributionCaption(label: MessageModelLabel.title(engine: openedEngineLabel, model: message.model?.id ?? priorModel?.id))
                }
                openCodeVoiceTile(note, isUser: message.isUser)
            } else if let legacyVoiceFile {
                let scope = voiceScope
                LegacyInlineVoiceBubble(file: legacyVoiceFile, caption: displayText,
                                        scope: store.menuReceiptScope, conversationID: activeID, messageID: message.id,
                                        isCurrentScope: { voiceScope == scope })
                    .disabled(voiceNotes.busy)
            } else {
                if !inlineMedia.isEmpty {
                    let scope = voiceScope
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(Array(inlineMedia.enumerated()), id: \.offset) { _, file in
                                OpenCodeSentMediaTile(file: file, isCurrentScope: { voiceScope == scope }).disabled(voiceNotes.busy)
                            }
                        }
                    }
                    .frame(maxWidth: 320, alignment: .trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if hasContent {
                    MessageBubble(
                        message: message,
                        text: text,
                        engineLabel: openedEngineLabel,
                        requestedModel: priorModel
                    )
                } else if message.isAssistant && !displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ModelAttributionCaption(label: MessageModelLabel.title(engine: openedEngineLabel, model: message.model?.id ?? priorModel?.id))
                }
            }
            if let request = reference.request {
                let capturedScope = voiceScope
                let capturedCandidate = voiceReferenceCandidate(before: message)
                VoiceStudioReferenceCard(request: request, candidate: capturedCandidate,
                    scope: store.menuReceiptScope, conversationID: activeID, messageID: message.id,
                    isCurrentScope: { voiceScope == capturedScope && !isBusy && !isPreparingSession &&
                        !voiceNotes.busy && isFinalVoiceReferenceRow(message) &&
                        voiceReferenceCandidate(before: message) == capturedCandidate })
                    .id(capturedScope + ":" + message.id)
                    .environmentObject(store)
                    .frame(maxWidth: 320, alignment: .leading)
            }

            if reference.request == nil, !CLICredentialRequest.suppressAutomaticSpeech(displayText), !message.isUser, note == nil, let offer = agentVoiceReplies.offer(scope: store.menuReceiptScope, conversationID: activeID),
               offer.messageID == message.id {
                AgentVoiceSetupCard(offer: offer)
                    .frame(maxWidth: 320, alignment: .leading)
            }

            if reference.request == nil, !CLICredentialRequest.suppressAutomaticSpeech(displayText), message.isAssistant, note == nil, agentVoiceReplies.failed(scope: store.menuReceiptScope, conversationID: activeID, messageID: message.id) {
                let scope = store.menuReceiptScope
                let conversation = activeID
                let viewScope = voiceScope
                AgentVoiceRetryCard {
                    agentVoiceReplies.retry(scope: scope, conversationID: conversation,
                        candidate: AgentVoiceReplyCandidate(messageID: message.id, text: candidateText, isFinal: true),
                        store: store, isCurrent: { voiceScope == viewScope && agentVoiceIsCurrent(scope: scope, conversationID: conversation)
                            && isFinalVoiceReferenceRow(message) })
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            if CodemagicConnectMarker.contains(in: displayText), canOfferCodemagic {
                CodemagicSuggestionCard(repo: gitRepo ?? "") {
                    openLegacyCodemagicSetup()
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            if !message.isUser,
               AgentActionMarker.containsStartBuild(in: displayText) {
                CodemagicStartBuildCard(
                    project: project,
                    sessionID: activeID,
                    messageID: message.id,
                    isConnected: codemagic.isProjectConnected(project),
                    onConnect: { openLegacyCodemagicSetup() }
                )
                .frame(maxWidth: 320, alignment: .leading)
            }

            if let workflowRequest {
                GitHubWorkflowActionCard(
                    project: project,
                    sessionID: activeID,
                    messageID: message.id,
                    repo: gitRepo,
                    requestedFile: workflowRequest.workflowFile
                )
                .environmentObject(store)
                .frame(maxWidth: 320, alignment: .leading)
            }

            ForEach(memory.requests) { request in
                AgentMemoryCard(request: request, api: nil, messageID: activeID + ":" + message.id,
                    projectDirectory: attachmentScope?.project, projectSessionID: activeID,
                    projectIsCurrent: { attachmentScope != nil && projectBookScope == attachmentScope
                        && attachmentProfile != nil && EngineRegistry.shared.activeProfile?.id == attachmentProfile
                        && currentSession.agent != OpenCodeAgentMode.plan.rawValue && !isBusy && !isPreparingSession }) { receipt in
                    if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy {
                        draft = receipt
                        send()
                    } else {
                        draft += (draft.isEmpty ? "" : "\n\n") + receipt
                        composerFocused = true
                    }
                }.frame(maxWidth: 320, alignment: .leading)
            }
            cliCredentialCards(credentials.requests, message: message)

            ForEach(menu.requests, id: \.self) { request in
                OpenedMenuCard(request: request, project: project, api: nil,
                               directory: sessionDirectory ?? "", sessionID: activeID, sourceID: message.id,
                               onReceipt: { [session = activeID, viewScope = voiceScope, profile = EngineRegistry.shared.activeProfile?.id] receipt, scope in
                    queueAutomaticReceipt(receipt, scope: scope, session: session, viewScope: viewScope, profile: profile, sourceID: message.id)
                }) { catalog in
                    draft += (draft.isEmpty ? "" : "\n\n") + catalog
                    composerFocused = true
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            ForEach(videos.requests, id: \.self) { request in
                if request.reference != nil || project != nil {
                    ProjectVideoCard(request: request, directory: project?.canonical ?? "", api: nil)
                        .frame(maxWidth: 320, alignment: .leading)
                }
            }

            if let attachmentScope {
                ForEach(attachments.requests, id: \.self) { request in
                    ProjectAttachmentCard(request: request, directory: attachmentScope.project, api: nil,
                        scope: attachmentScope.auth + "|" + attachmentScope.project + "|" + attachmentScope.chat + "|" + (attachmentProfile?.uuidString ?? ""),
                        isCurrent: { attachmentProfile != nil && EngineRegistry.shared.activeProfile?.id == attachmentProfile
                            && projectBookScope == attachmentScope })
                        .frame(maxWidth: 320, alignment: .leading)
                }
            }

            if !message.isUser, message.isFinished, let project,
               let request = XtoolChatRequest.in(text: displayText) {
                XtoolChatCard(host: .openCode, directory: project.canonical,
                              request: request, messageID: message.id)
                    .environmentObject(store)
                    .frame(maxWidth: 320, alignment: .leading)
            }

            if !message.isUser,
               let project,
               let path = OpenCodeXtool.artifactPath(in: displayText) {
                OpenCodeXtoolArtifactCard(directory: project.canonical, path: path)
                    .environmentObject(store)
                    .frame(maxWidth: 320, alignment: .leading)
            }

            if !attachedBuilds.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(attachedBuilds) { record in
                        CodemagicBuildBubble(
                            record: record,
                            project: project,
                            sessionID: activeID,
                            artifactRules: artifactRules
                        )
                    }
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            if !attachedRuns.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(attachedRuns) { record in
                        GitHubRunBubble(
                            record: record,
                            project: project,
                            artifactRules: artifactRules
                        )
                    }
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            if !imagePrompts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(imagePrompts.enumerated()), id: \.offset) { index, prompt in
                        GeneratedImageCard(
                            id: "\(message.id)-image-\(index)",
                            prompt: prompt
                        )
                        .environmentObject(store)
                    }
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            if !juicePrompts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(juicePrompts.enumerated()), id: \.offset) { index, prompt in
                        JuiceDesignCard(
                            id: "\(message.id)-juice-\(index)",
                            prompt: prompt
                        )
                        .environmentObject(store)
                    }
                }
                .frame(maxWidth: 320, alignment: .leading)
            }

            if !speakTexts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(speakTexts.enumerated()), id: \.offset) { index, text in
                        SpeakMessageCard(
                            id: "\(message.id)-speak-\(index)",
                            text: text
                        )
                        .environmentObject(store)
                    }
                }
                .frame(maxWidth: 320, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openCodeVoiceTile(_ note: VoiceNoteRecord, isUser: Bool) -> some View {
        let scope = voiceScope
        return ScopedVoiceNoteBubble(record: note, isUser: isUser, isCurrentScope: { voiceScope == scope })
            .disabled(voiceNotes.busy)
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    private func failedRow(_ item: FailedMessage) -> some View {
        let scope = voiceScope
        return FailedBubble(message: item, isCurrentScope: { voiceScope == scope }) {
            retry(item)
        } onDelete: {
            if let note = item.voiceNote { VoiceNoteStore.remove(note) }
            failures.removeAll { $0.id == item.id }
        }
    }

    @ViewBuilder
    private var bottomStatusRow: some View {
        if isBusy {
            WorkingBubble(progress: progress) {
                selectedProcessID = nil
                showProcessHistory = false
                showProcess = true
            }
            .id("working")
        } else if let summary = processHistory.last, !summary.isRunning,
                  !messages.contains(where: { $0.id == summary.assistantMessageID }) {
            ProcessPill(progress: summary) {
                selectedProcessID = summary.id
                showProcessHistory = false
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

    private var chatMenuScope: String { store.menuReceiptScope + "|" + activeID }

    private var projectBookScope: ChatProjectBookScope? {
        guard store.connection != nil, store.isNetworkActive, !store.menuReceiptScope.isEmpty,
              let directory = project?.canonical, sessionDirectory == directory,
              store.visibleProjects.contains(where: { $0.canonical == directory }) else { return nil }
        return .init(auth: store.menuReceiptScope, project: directory, chat: activeID)
    }
    private func currentProjectBook(_ expected: ChatProjectBookScope) -> Bool { projectBookScope == expected }
    private var topBar: some View {
        ChatHeaderChrome(
            title: currentSession.displayTitle,
            subtitle: [modelName, selectedVariantName].compactMap { $0 }.joined(separator: " · "),
            connected: store.connection != nil,
            fast: store.isOpenCodeFree ? store.omniRouteMode(currentSession.model) == .fast : fastModeActive,
            onBack: { dismiss() }
        ) {
            PersistentNativeMenu(scope: chatMenuScope, tree: chatMenu,
                accessibilityTitle: L10n.text("Ещё"), glassSymbol: "ellipsis") { ChatHeaderButtonGlyph(symbol: "ellipsis") }
                .modifier(ChatVoiceConsentControls(request: $voiceConsent, store: store, currentScope: { chatMenuScope }, available: { !isBusy && !isPreparingSession && !voiceNotes.busy }))
        }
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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: activeAgentForm?.id)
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

    /// A real provider speed tier or speed model is separate from reasoning.
    /// A fast variant occupies the one native variant slot; the native UIMenu
    /// tree keeps the same ordering and toggles without replacing its anchor.
    private func fastModeControl(_ tree: inout NativeMenuTree) {
        let faster = speedModels.filter { $0.experimental?.speed?.faster == true }
        let normal = speedModels.filter { $0.experimental?.speed?.faster != true }
        let enabled = !switchingVariant && !isBusy
        if fastVariants.isEmpty, faster.count == 1, normal.count == 1,
           let fastModel = faster.first, let baseModel = normal.first {
            let active = fastModeActive
            tree.item("speed.toggle", L10n.text("Быстрый режим"), symbol: active ? "bolt.fill" : "bolt",
                      checked: active, enabled: enabled) { selectSpeed(active ? baseModel : fastModel) }
        } else if speedModels.isEmpty, fastVariants.count == 1, let variant = fastVariants.first {
            let active = selectedFastVariant
            tree.item("speed.variant.toggle", L10n.text("Быстрый режим"), symbol: fastModeActive ? "bolt.fill" : "bolt",
                      checked: active, enabled: enabled) { selectFastVariant(active ? nil : variant.id) }
        } else if !speedModels.isEmpty || !fastVariants.isEmpty {
            tree.submenu(L10n.text("Быстрый режим"), symbol: fastModeActive ? "bolt.fill" : "bolt", enabled: enabled) { menu in
                for model in speedModels.sorted(by: { $0.uniqueKey < $1.uniqueKey }) {
                    menu.item("speed.model." + model.uniqueKey,
                              model.experimental?.speed?.faster == true ? model.name : L10n.text("Обычная скорость"),
                              symbol: model.experimental?.speed?.faster == true ? "bolt.fill" : "speedometer",
                              checked: currentSession.model?.id == model.id && !selectedFastVariant) {
                        selectSpeed(model)
                    }
                }
                if !fastVariants.isEmpty {
                    menu.section { variants in
                        variants.item("speed.variant.none", CatalogLanguage.text("Без быстрого варианта", "No fast variant", "Без швидкого варіанта"),
                                      symbol: "speedometer", checked: !selectedFastVariant) { selectFastVariant(nil) }
                        for variant in fastVariants {
                            variants.item("speed.variant." + variant.id, variant.title, symbol: "bolt.fill",
                                          checked: currentSession.model?.variant == variant.id) { selectFastVariant(variant.id) }
                        }
                    }
                }
            }
        }
    }

    private var chatMenu: NativeMenuTree {
        var tree = NativeMenuTree()
        let available = !switchingVariant && !isBusy
        let scope = chatMenuScope
        let voiceMenu = ChatVoiceModelMenu(store: store, scope: scope, currentScope: { chatMenuScope }, canAct: { !switchingVariant && !isBusy && !isPreparingSession && !voiceNotes.busy }, onVoiceStudioConsent: { snapshot, model, voice in
            guard chatMenuScope == scope, !isBusy, !isPreparingSession, !voiceNotes.busy else { return }
            voiceConsent = ChatVoiceConsentRequest(snapshot: snapshot, model: model, voice: voice, chatScope: scope, runtimeScope: store.voiceStudioRuntimeScope)
        })
        tree.section { modelMenu in
            if store.isOpenCodeFree {
                modelMenu.submenu(CatalogLanguage.text("Приоритет", "Priority", "Пріоритет") + " · " + store.omniRouteMode(currentSession.model).label,
                    symbol: "arrow.triangle.branch", enabled: available) { priorities in
                    for priority in OmniRoutePriority.allCases {
                        priorities.item("priority." + priority.id, priority.displayTitle, symbol: priority.symbol,
                            checked: store.omniRouteMode(currentSession.model) == priority,
                            enabled: store.omniRoutePriorityReady(priority)) {
                                guard chatMenuScope == scope, !switchingVariant, !isBusy, store.omniRoutePriorityReady(priority) else { return }
                                applyModelSelection(store.omniRouteRef(priority))
                            }
                    }
                }
                voiceMenu.append(to: &modelMenu, enabled: available && !isPreparingSession && !voiceNotes.busy)
            } else {
                OpenCodeInlineModelMenu(
                    models: scopedSessionModels.filter { ($0.enabled ?? true) && store.isModelEnabled($0) },
                    providers: store.providers,
                    current: currentSession.model,
                    title: "\(providerName) | \(modelName)",
                    onPick: { model in
                        guard chatMenuScope == scope, !switchingVariant, !isBusy,
                              let fresh = scopedSessionModels.first(where: { $0.uniqueKey == model.uniqueKey }),
                              (fresh.enabled ?? true), store.isModelEnabled(fresh) else { return }
                        let current = currentSession.model
                        guard current?.id != fresh.id || current?.providerID != fresh.providerID else { return }
                        applyModelSelection(store.modelRef(fresh))
                    }
                ).append(to: &modelMenu, enabled: available)
                voiceMenu.append(to: &modelMenu, enabled: available && !isPreparingSession && !voiceNotes.busy)

                if !reasoningVariants.isEmpty {
                    modelMenu.item("reasoning", ReasoningDepth.title, symbol: "slider.horizontal.3",
                                   enabled: available, action: openReasoningSlider)
                }
                fastModeControl(&modelMenu)
                if !otherVariants.isEmpty {
                    modelMenu.submenu(reasoningVariants.isEmpty ? (selectedVariantName ?? L10n.text("Режим модели")) : L10n.text("Режим модели"),
                        symbol: "brain", enabled: available) { variants in
                        if reasoningVariants.isEmpty {
                            variants.item("variant.auto", L10n.text("Авто"), symbol: "slider.horizontal.3",
                                          checked: currentSession.model?.variant == nil) { selectVariant(nil) }
                        }
                        for variant in otherVariants {
                            variants.item("variant." + variant.id, variant.title, symbol: "brain",
                                          checked: currentSession.model?.variant == variant.id) { selectVariant(variant.id) }
                        }
                    }
                }
            }
        }
        tree.section { access in
            access.submenu(CatalogLanguage.text("Доступ агента", "Agent access", "Доступ агента") + " · " +
                (currentSession.agent.flatMap(OpenCodeAgentMode.init(rawValue:))?.title ??
                 currentSession.agent ?? CatalogLanguage.text("По умолчанию", "Default", "За замовчуванням")),
                symbol: "hand.raised", enabled: !isBusy && !isPreparingSession && !switchingAccess) { modes in
                for mode in OpenCodeAgentMode.allCases {
                    modes.item("access." + mode.rawValue, mode.title, symbol: mode.symbol,
                               checked: currentSession.agent == mode.rawValue) { selectOpenCodeAgent(mode) }
                }
                modes.section { defaults in
                    let value = planByDefault
                    defaults.item("access.planDefault", CatalogLanguage.text("Plan для новых чатов", "Plan for new chats", "Plan для нових чатів"),
                                  checked: value) { if chatMenuScope == scope { planByDefault = !value } }
                }
            }
        }
        tree.section { management in
            management.item("chat.rename", L10n.text("Переименовать чат"), symbol: "pencil", enabled: !isDraft) {
                guard chatMenuScope == scope, !isDraft else { return }
                newName = currentSession.displayTitle
                isRenaming = true
            }
            management.item("chat.delete", L10n.text("Удалить чат"), symbol: "trash", enabled: !isDraft, destructive: true) {
                guard chatMenuScope == scope, !isDraft else { return }
                deleteSession()
            }
        }
        return tree.guarding { chatMenuScope == scope }
    }

    private var emptyState: some View {
        ChatEmptyState(title: currentSession.displayTitle, model: modelName, provider: providerName)
    }

    private var voiceScope: String { store.storageKey(activeID) + "|" + store.menuReceiptScope }

    private var composer: some View {
        let scope = voiceScope
        return VoiceMessageComposer(recorder: voiceNotes, microphoneVisible: voiceButtonVisible,
            scopeID: scope, isCurrentScope: { voiceScope == scope },
            onSendText: sendVoiceText, onSendAudio: sendVoiceAudio,
            normalContent: { normalComposer })
    }

    private var normalComposer: some View {
        VStack(spacing: 8) {
            if activeAgentForm == nil, dropHighlighted {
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

            if activeAgentForm == nil, let attachmentError {
                Text(attachmentError)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }

            if let trigger = activeComposerTrigger {
                ComposerAssistPanel(
                    trigger: trigger,
                    commands: suggestedCommands(for: trigger),
                    files: suggestedFiles(for: trigger),
                    isLoadingFiles: isLoadingFileSuggestions,
                    onPickCommand: { command in
                        completeComposer(with: "/" + command.name + " ")
                    },
                    onPickFile: { file in
                        if !file.isDirectory {
                            pickedMentions.insert(file.path)
                        }
                        completeComposer(with: "@" + file.path + (file.isDirectory ? "/" : "") + " ")
                    },
                    onPickShellExample: { example in
                        completeComposer(with: "!" + example + " ")
                    }
                )
                .padding(.horizontal, 6)
                .id(trigger.symbol)
                .transition(.composerPanel)
            }

            VStack(spacing: 4) {
                if activeAgentForm == nil, !attachments.isEmpty {
                    attachmentStrip
                        .padding(.top, 6)
                        .transition(composerAttachmentTransition(reduceMotion: reduceMotion))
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
                        ComposerAttachmentButton(presentation: attachmentPopup)
                            .disabled(isLoadingAttachments)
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

                    if voiceButtonVisible {
                        Color.clear.frame(width: 40, height: 40).accessibilityHidden(true)
                    } else {
                    Button {
                        if activeAgentForm != nil {
                            submitAgentForm()
                        } else if isBusy {
                            stop()
                        } else if canSend {
                            send()
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(sendCircleFill)
                                .frame(width: 40, height: 40)
                                .shadow(color: sendCircleShadow, radius: 9, x: 0, y: 3)

                            if isPreparingSession {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else if activeAgentForm != nil && agentSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else if activeAgentForm == nil && isBusy {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color.white)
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
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(GlassRoundedBackground(cornerRadius: 28))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(
                        dropHighlighted ? AppTheme.accent : Color.clear,
                        lineWidth: 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(
                        composerFocused ? AppTheme.accent.opacity(0.45) : Color.clear,
                        lineWidth: 1.1
                    )
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: composerFocused)
            )
            .overlay(alignment: .trailing) {
                if isLoadingAttachments {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 58)
                }
            }
            .onDrop(of: ComposerDropReader.types, isTargeted: $isDropTargeted) { providers in
                handleDrop(providers)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: dropHighlighted)
            .animation(composerAttachmentsAnimation(reduceMotion: reduceMotion), value: attachments.map(\.id))
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: activeComposerKind)
        .alert("Не удалось прикрепить файл", isPresented: attachmentErrorBinding) {
            Button("OK") {
                attachmentError = nil
            }
        } message: {
            Text(attachmentError ?? "")
        }
    }

    private var controlCircleFill: Color {
        AppTheme.controlFill
    }

    /// The send control is the one solid gradient element on the screen.
    private var sendIsAccent: Bool {
        voiceButtonVisible || isBusy || isPreparingSession || canSend
    }

    private var sendCircleFill: AnyShapeStyle {
        sendIsAccent ? AnyShapeStyle(AppTheme.actionGradient) : AnyShapeStyle(controlCircleFill)
    }

    private var sendArrowColor: Color {
        sendIsAccent ? .white : Color.white.opacity(0.34)
    }

    private var sendCircleShadow: Color {
        sendIsAccent ? AppTheme.accent.opacity(0.42) : Color.clear
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    ComposerMediaTile(data: attachment.data, identity: attachment.id,
                                      mimeType: attachment.mimeType, name: attachment.name,
                                      onRemove: {
                        attachments.removeAll { $0.id == attachment.id }
                        if attachments.isEmpty { attachmentError = nil }
                    })
                    .transition(composerAttachmentTransition(reduceMotion: reduceMotion))
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
        }
    }

    private func isComposerMedia(_ attachment: PromptAttachment) -> Bool {
        attachment.mimeType.hasPrefix("image/") || attachment.mimeType.hasPrefix("video/")
    }

    private var remainingMediaSlots: Int {
        max(0, 20 - attachments.filter(isComposerMedia).count)
    }

    private var canSend: Bool {
        !isBusy
            && !switchingAccess
            && !isPreparingSession
            && !isLoadingAttachments
            && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
    }

    @ViewBuilder
    private var processSheet: some View {
        if showProcessHistory {
            ProcessHistoryMenu(history: processHistory) { key in
                selectedProcessID = key
                showProcessHistory = false
            }
        } else {
            ProcessSummaryView(progress: selectedProgress, onStop: processStopAction, loadingDetails: loadingProcessDetails)
        }
    }

    private var selectedProgress: SessionProgress? {
        guard let key = selectedProcessID else { return progress }
        return processHistory.first(where: { $0.id == key })
    }

    private var processStopAction: (() -> Void)? {
        guard selectedProcessID == nil else { return nil }
        return { Task { @MainActor in await store.interrupt(sessionID: activeID) } }
    }

    private func invalidateProcessHistory(clear: Bool) {
        historyGeneration = UUID()
        historyTask?.cancel()
        historyTask = nil
        historyPending = false
        processDetailTask?.cancel()
        processDetailTask = nil
        loadingProcessDetails = false
        if clear { processHistory = [] }
    }

    private func processHistoryScope(endpoint: String, storageID: String, auth: String) -> String {
        [endpoint, storageID, auth].joined(separator: "\u{1f}")
    }

    private func reloadProcessHistory() {
        let auth = store.menuReceiptScope
        guard !isDraft, !auth.isEmpty, let endpoint = store.connection?.baseURL else {
            invalidateProcessHistory(clear: false)
            return
        }
        let sessionID = activeID
        let storageID = store.storageKey(sessionID)
        let scope = processHistoryScope(endpoint: endpoint, storageID: storageID, auth: auth)
        if archiveScope != scope {
            invalidateProcessHistory(clear: true)
            archiveScope = scope
        }
        // Cancelling an awaiting continuation does not cancel its queued
        // archive work. Keep at most one derivation in flight for this chat,
        // with a single pending bit for the newest snapshot.
        if historyTask != nil {
            if !historyPending { historyPending = true }
            return
        }
        let generation = historyGeneration
        historyTask = Task { @MainActor in
            defer {
                // A superseded worker may return after a replacement starts.
                if generation == historyGeneration { historyTask = nil }
            }
            @MainActor func current() -> Bool {
                !Task.isCancelled && generation == historyGeneration && archiveScope == scope &&
                    activeID == sessionID && store.menuReceiptScope == auth &&
                    store.connection?.baseURL == endpoint && store.storageKey(sessionID) == storageID
            }
            repeat {
                guard current() else { return }
                if historyPending { historyPending = false }
                let history = await ProcessHistory.loadDetailedOpenCodeQueued(
                    messages: store.messagesBySession[sessionID] ?? [], live: store.progressBySession[sessionID],
                    backend: "opencode", server: endpoint, sessionID: sessionID, storageID: storageID)
                guard current() else { return }
                let merged = ProcessHistory.merge(old: processHistory, fresh: history)
                if processHistory != merged { processHistory = merged }

                // Bound CPU/disk traffic while the live progress pill follows
                // its independent real-time state.
                do { try await Task.sleep(nanoseconds: 120_000_000) }
                catch { return }
                guard current() else { return }
            } while historyPending
        }
    }

    /// Only fetch earlier history when the owner opens an old cached process.
    /// Keep its raw, redacted details in memory, not the on-disk archive.
    private func loadSelectedProcessDetails(_ key: String) {
        let auth = store.menuReceiptScope
        guard !isDraft, !auth.isEmpty, let endpoint = store.connection?.baseURL,
              let selected = processHistory.first(where: { $0.id == key }),
              !selected.steps.contains(where: { $0.evidence.contains(where: { !$0.isArchiveSafe }) }) else { return }
        let sessionID = activeID, storageID = store.storageKey(sessionID)
        let scope = processHistoryScope(endpoint: endpoint, storageID: storageID, auth: auth)
        guard archiveScope == scope else { return }
        let generation = historyGeneration
        loadingProcessDetails = true
        processDetailTask = Task { @MainActor in
            @MainActor func current() -> Bool {
                !Task.isCancelled && generation == historyGeneration && archiveScope == scope &&
                    activeID == sessionID && selectedProcessID == key && store.menuReceiptScope == auth &&
                    store.connection?.baseURL == endpoint && store.storageKey(sessionID) == storageID
            }
            defer { if current() { loadingProcessDetails = false } }
            guard let messages = try? await store.fetchProcessMessages(sessionID: sessionID), current() else { return }
            let history = await ProcessHistory.loadDetailedOpenCodeQueued(messages: messages, live: nil,
                backend: "opencode", server: endpoint, sessionID: sessionID, storageID: storageID)
            guard current() else { return }
            processHistory = ProcessHistory.merge(old: processHistory, fresh: history)
        }
    }

    private enum SubmissionKind {
        case prompt
        case command(CommandInvocation)
        case shell(String)
    }

    private func submission(for text: String) -> SubmissionKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("!"), trimmed.count > 1 {
            let command = String(trimmed.dropFirst())
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !command.isEmpty {
                return .shell(command)
            }
        }

        if trimmed.hasPrefix("/") {
            let body = trimmed.dropFirst()
            let name = body.prefix { !$0.isWhitespace }
            if !name.isEmpty {
                let commandName = String(name)
                let plainName = name.allSatisfy {
                    $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_"
                }
                let arguments = body.dropFirst(name.count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if plainName {
                    return .command(
                        CommandInvocation(name: commandName, text: arguments)
                    )
                }
            }
        }

        return .prompt
    }

    private var attachmentMenuActions: [ComposerAttachmentAction] {
        var actions = [
            ComposerAttachmentAction(id: "files", title: L10n.text("Файлы"), symbol: "folder", enabled: !isLoadingAttachments) {
                composerFocused = false; showDocumentPicker = true
            },
            ComposerAttachmentAction(id: "photos", title: CatalogLanguage.text("Медиа", "Media", "Медіа"), symbol: "photo.on.rectangle", enabled: remainingMediaSlots > 0 && !isLoadingAttachments) {
                composerFocused = false; showPhotoPicker = true
            }
        ]
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            actions.append(ComposerAttachmentAction(id: "camera", title: L10n.text("Камера"), symbol: "camera", enabled: remainingMediaSlots > 0 && !isLoadingAttachments) {
                composerFocused = false; showCamera = true
            })
        }
        return actions
    }

    private var attachmentCommandActions: [ComposerAttachmentAction] {
        [
            ComposerAttachmentAction(id: "mention", title: L10n.text("@ — файл проекта"), symbol: "at") { insertComposerSymbol("@") },
            ComposerAttachmentAction(id: "commands", title: L10n.text("/ — команды"), symbol: "terminal") { insertComposerSymbol("/") },
            ComposerAttachmentAction(id: "workflows", title: CatalogLanguage.text("Сценарии", "Workflows", "Сценарії"), symbol: "arrow.triangle.branch",
                enabled: projectBookScope != nil && !isBusy && !isPreparingSession) {
                    guard let scope = projectBookScope, currentProjectBook(scope), !isBusy, !isPreparingSession else { return }
                    composerFocused = false; workflowScope = scope
                },
            ComposerAttachmentAction(id: "shell", title: L10n.text("! — терминал проекта"), symbol: "chevron.left.forwardslash.chevron.right") { insertComposerSymbol("!") }
        ]
    }

    private func insertComposerSymbol(_ symbol: String) {
        if draft.isEmpty || draft.last?.isWhitespace == true {
            draft += symbol
        } else if let last = draft.last, "@/!".contains(last) {
            draft.removeLast()
            draft += symbol
        } else {
            draft += " " + symbol
        }
        composerFocused = true
        AppHaptics.light()
    }

    private func completeComposer(with value: String) {
        if let trigger = ComposerTrigger.active(in: draft) {
            draft.removeLast(trigger.tokenLength)
        } else if !draft.isEmpty, draft.last?.isWhitespace != true {
            draft += " "
        }

        draft += value
        if !draft.hasSuffix(" ") {
            draft += " "
        }
        composerFocused = true
        AppHaptics.light()
    }

    private func refreshFileSuggestions() {
        fileSearchTask?.cancel()

        guard let trigger = ComposerTrigger.active(in: draft),
              case .file(let query) = trigger else {
            isLoadingFileSuggestions = false
            if !fileSuggestions.isEmpty {
                fileSuggestions = []
            }
            return
        }

        // `/api/fs/find` returns nothing for an empty query, so don't spend a
        // round-trip (and a spinner) right after the user typed only "@".
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            isLoadingFileSuggestions = false
            if !fileSuggestions.isEmpty {
                fileSuggestions = []
            }
            return
        }

        let directory = sessionDirectory
        isLoadingFileSuggestions = true
        fileSearchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }

            let results = await store.searchFiles(directory: directory, query: query, limit: 20)
            guard !Task.isCancelled else { return }

            fileSuggestions = results
            isLoadingFileSuggestions = false
        }
    }

    private func mentionReferences(in text: String) -> [PromptFileReference] {
        guard let directory = sessionDirectory, !directory.isEmpty else { return [] }
        var seen = Set<String>()
        var references: [PromptFileReference] = []

        for part in text.split(whereSeparator: { $0.isWhitespace }) {
            guard part.hasPrefix("@"), part.count > 1 else { continue }
            let path = String(part.dropFirst())
                .trimmingCharacters(in: CharacterSet(charactersIn: ",.;:)"))
            guard !path.isEmpty, pickedMentions.contains(path), !seen.contains(path) else {
                continue
            }

            let absolute = path.hasPrefix("/")
                ? path
                : (directory as NSString).appendingPathComponent(path)
            seen.insert(path)
            references.append(
                PromptFileReference(relativePath: path, absolutePath: absolute)
            )
        }

        return references
    }

    private var voiceSendAllowed: Bool {
        activeAgentForm == nil && !isBusy && !switchingAccess && !isPreparingSession && !isLoadingAttachments
    }

    private func sendVoiceText(_ transcript: String) -> Bool {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard voiceSendAllowed, !text.isEmpty, attachments.isEmpty,
              draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        // Explicit text mode uses the ordinary prompt path, not a recording,
        // a synthetic caption, or an attachment.
        performSend(text: text, files: [], forcePrompt: true)
        return true
    }

    private func sendVoiceAudio(_ recording: VoiceMessageDraft) -> Bool {
        let text = recording.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = store.menuReceiptScope
        guard voiceSendAllowed, !recording.data.isEmpty, !text.isEmpty, !scope.isEmpty,
              draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, attachments.isEmpty else { return false }
        do {
            // Save only decodable, finite non-empty recordings. No playback or
            // network audio request is needed to validate local AAC.
            let decoder = try AVAudioPlayer(data: recording.data)
            guard decoder.duration.isFinite, decoder.duration > 0 else { return false }
            let record = try VoiceNoteStore.saveDraft(recording, scope: scope, conversationID: activeID)
            performSend(text: text, files: [], forcePrompt: true, voiceNote: record, voiceRecordScope: scope)
            return true
        } catch { return false }
    }

    @discardableResult
    private func queueAutomaticReceipt(_ receipt: OpenedMenuReceipt, scope: String, session: String,
                                       viewScope: String, profile: UUID?, sourceID: String? = nil) -> Bool {
        guard receipt.canNotifyAutomatically, let profile, !scope.isEmpty,
              profile == EngineRegistry.shared.activeProfile?.id, scope == store.menuReceiptScope,
              session == activeID, viewScope == voiceScope, !isDraft else { return false }
        OpenedMenuReceiptStore.record(receipt, scope: scope, session: session)
        let pending = OpenedPendingReceipt(receipt: receipt, scope: scope, session: session, viewScope: viewScope, profile: profile, sourceID: sourceID)
        guard !pending.alreadyAttempted else { return false }
        if !automaticReceipts.contains(pending) {
            automaticReceipts.removeAll { $0.receipt.service == receipt.service && $0.receipt.plugin == receipt.plugin }
            automaticReceipts.append(pending)
        }
        drainAutomaticReceipts()
        return true
    }

    private func drainAutomaticReceipts() {
        automaticReceipts.removeAll { $0.scope != store.menuReceiptScope || $0.session != activeID
            || $0.viewScope != voiceScope || $0.profile != EngineRegistry.shared.activeProfile?.id || $0.alreadyAttempted }
        guard let pending = automaticReceipts.first, scenePhase == .active, store.isNetworkActive,
              !isBusy, !isPreparingSession, !switchingAccess, !voiceNotes.busy, !isDraft,
              activeAgentForm == nil, store.replyDeliveryNotices[activeID] == nil else { return }
        // Reserve immediately, without mutating the user's draft or creating
        // an optimistic bubble. The existing send admission owns the exact ID.
        let attempt = UUID()
        sendAttemptID = attempt
        isPreparingSession = true
        automaticReceipts.removeFirst()
        let session = currentSession
        Task { @MainActor in
            defer { if sendAttemptID == attempt { isPreparingSession = false; drainAutomaticReceipts() } }
            guard pending.scope == store.menuReceiptScope, pending.session == activeID,
                  pending.viewScope == voiceScope, pending.profile == EngineRegistry.shared.activeProfile?.id else { return }
            // A failed response may have been admitted. Do not replay;
            // the validated observation remains in historical context.
            _ = await store.sendPrompt(pending.receipt.notificationText,
                automaticReceipt: pending, in: session)
        }
    }

    private func send(forcePrompt: Bool = false) {
        guard canSend else { return }

        let text = draft
        let files = attachments
        // Reject sensitive attachments before consuming the draft.
        guard !files.contains(where: { TelegramSessionAttachment.looksLikeSession(name: $0.name, data: $0.data) }) else {
            showTelegramSessionWarning = true
            return
        }
        draftSaveTask?.cancel()
        draftSaveTask = nil
        attachmentSaveTask?.cancel()
        attachmentSaveTask = nil
        draft = ""
        attachments = []
        attachmentError = nil
        store.clearDraft(sessionID: activeID)
        AppHaptics.light()

        performSend(text: text, files: files, forcePrompt: forcePrompt)
    }

    private func performSend(text: String, files: [PromptAttachment], forcePrompt: Bool = false,
                             voiceNote: VoiceNoteRecord? = nil, voiceRecordScope: String? = nil) {
        wordLedger = ChatWordLedger()
        wordBaseline = Set(messages.map(\.id))
        chatScroll.follow()
        let kind: SubmissionKind = forcePrompt ? .prompt : submission(for: text)
        let voiceFirst = voiceNote != nil && (currentSession.isDraft || (store.messagesBySession[activeID]?.isEmpty == true))
        let echo = OutgoingMessage(text: text, files: files,
                                   baselineUserIDs: Set(messages.filter(\.isUser).map(\.id)), voiceNote: voiceNote)

        switch kind {
        case .prompt:
            outgoing.append(echo)
        case .command, .shell:
            // Commands are not chat messages: the server creates its own
            // synthetic/progress messages, so showing the typed "/name" as a
            // client bubble only makes it look like a prompt was sent.
            break
        }

        if case .shell(let command) = kind {
            runningShell = command
        }

        let pendingSession = currentSession
        // Reserve the composer synchronously, even for existing sessions.
        // Model validation can suspend before the store marks a turn busy.
        let attempt = UUID()
        sendAttemptID = attempt
        isPreparingSession = true

        Task { @MainActor in
            defer {
                if sendAttemptID == attempt { isPreparingSession = false }
            }
            var session = pendingSession
            var localNote = voiceNote
            guard voiceNote == nil || voiceRecordScope == store.menuReceiptScope else {
                outgoing.removeAll { $0.id == echo.id }
                return
            }

            if session.isDraft {
                let project = store.projects.first { $0.id == session.projectID }
                guard let created = await store.createSession(
                    in: project,
                    directory: session.location?.directory,
                    model: session.model,
                    agent: session.agent.flatMap(OpenCodeAgentMode.init(rawValue:))
                ) else {
                    let message = store.errorMessage ?? "Не удалось создать чат на сервере."
                    store.clearError()
                    outgoing.removeAll { $0.id == echo.id }
                    runningShell = nil
                    failures.append(FailedMessage(text: text, attachments: files, message: message, forcePrompt: forcePrompt, voiceNote: localNote, voiceScope: voiceRecordScope, voiceConversationID: session.id))
                    return
                }
                guard sendAttemptID == attempt, activeID == pendingSession.id,
                      voiceNote == nil || voiceRecordScope == store.menuReceiptScope else {
                    outgoing.removeAll { $0.id == echo.id }
                    return
                }
                // Promote before switching the visible identity; if storage
                // migration fails, the retry remains in its original draft.
                session = created
                // Promote the pending local audio to the permanent chat before
                // sending any transcript, without making an inference attachment.
                if let note = localNote, let voiceRecordScope {
                    do {
                        guard voiceRecordScope == store.menuReceiptScope else { throw CancellationError() }
                        let moved = try VoiceNoteStore.relocate(note, scope: voiceRecordScope, conversationID: session.id)
                        localNote = moved
                        if let index = outgoing.firstIndex(where: { $0.id == echo.id }) { outgoing[index].voiceNote = moved }
                    } catch {
                        outgoing.removeAll { $0.id == echo.id }
                        failures.append(FailedMessage(text: text, attachments: [], message: error.localizedDescription,
                            forcePrompt: true, voiceNote: note, voiceScope: voiceRecordScope, voiceConversationID: pendingSession.id))
                        return
                    }
                }
                draftSession = created
                activeID = created.id
                // sendPrompt synchronizes instructions before submitting.
                // Do not repeat that network round trip for a new chat.
            }

            switch kind {
            case .prompt:
                let references = forcePrompt ? [] : mentionReferences(in: text)
                let outcome = await store.sendPrompt(
                    text,
                    attachments: files,
                    fileReferences: references,
                    voiceNote: localNote,
                    voiceScope: voiceRecordScope,
                    activateVoiceReplies: voiceFirst,
                    in: session
                )

                switch outcome {
                case .sent:
                    purgeOutgoing(with: store.messagesBySession[session.id])
                case .failed(let message):
                    outgoing.removeAll { $0.id == echo.id }
                    if let note = localNote, let voiceRecordScope {
                        // A late receipt may settle just as the network error
                        // arrives. Never create a second card for that row.
                        guard voiceRecordScope == store.menuReceiptScope, session.id == activeID else { return }
                        if (store.messagesBySession[session.id] ?? []).contains(where: { $0.isUser && ($0.files ?? []).isEmpty
                            && VoiceNoteStore.recordForOpenCodeUser(scope: voiceRecordScope, conversationID: session.id,
                                                                   messageID: $0.id, text: $0.rawDisplayText)?.id == note.id }) { return }
                        let fresh = VoiceNoteStore.pendingRecords(scope: voiceRecordScope, conversationID: session.id)
                            .first(where: { $0.id == note.id }) ?? note
                        failures.append(FailedMessage(text: text, attachments: [], message: message, forcePrompt: true,
                            voiceNote: fresh, voiceScope: voiceRecordScope, voiceConversationID: session.id))
                    } else {
                        failures.append(FailedMessage(text: text, attachments: files, message: message, forcePrompt: forcePrompt))
                    }
                }

            case .command(let invocation):
                let outcome = await store.sendPrompt(text, command: invocation, in: session)
                outgoing.removeAll { $0.id == echo.id }

                switch outcome {
                case .sent:
                    break
                case .failed(let message):
                    failures.append(FailedMessage(text: text, attachments: [], message: message))
                }

            case .shell(let command):
                let outcome = await store.runShell(command, in: session)
                runningShell = nil
                if case .failed(let message) = outcome {
                    failures.append(FailedMessage(text: text, attachments: [], message: message))
                }
            }
        }
    }

    private func recoverPendingVoiceNotes() {
        let scope = store.menuReceiptScope
        guard !scope.isEmpty else { return }
        let tracked = Set(outgoing.compactMap { $0.voiceNote?.id } + failures.compactMap { $0.voiceNote?.id })
        for note in VoiceNoteStore.pendingRecords(scope: scope, conversationID: activeID) where !tracked.contains(note.id) {
            let visible = messages.contains { $0.isUser && ($0.files ?? []).isEmpty
                && VoiceNoteStore.recordForOpenCodeUser(scope: scope, conversationID: activeID,
                                                       messageID: $0.id, text: $0.rawDisplayText)?.id == note.id }
            guard !visible else { continue }
            if note.accepted && note.hasAcceptedIdentity {
                // Admitted to the server inbox, but not yet returned in the
                // message list. Show the same playable card after relaunch.
                outgoing.append(OutgoingMessage(text: note.transcript ?? "", files: [],
                    baselineUserIDs: Set(messages.filter(\.isUser).map(\.id)), voiceNote: note))
                continue
            }
            let issue = note.accepted
                ? CatalogLanguage.text("Сообщение принято сервером, но ID не подтверждён. Запись сохранена.", "Server accepted the message but did not confirm its ID. Recording kept.", "Сервер прийняв повідомлення, але ID не підтверджено. Запис збережено.")
                : note.deliveryUncertain
                    ? CatalogLanguage.text("Статус доставки неизвестен. Повтор использует тот же ID.", "Delivery is unknown. Retry uses the same ID.", "Статус доставки невідомий. Повтор використовує той самий ID.")
                    : CatalogLanguage.text("Запись не отправлена.", "Recording not sent.", "Запис не надіслано.")
            failures.append(FailedMessage(text: note.transcript ?? "", attachments: [], message: issue, forcePrompt: true,
                voiceNote: note, voiceScope: scope, voiceConversationID: activeID))
        }
    }

    private func retry(_ item: FailedMessage) {
        guard !isBusy, !isPreparingSession, !switchingAccess else { return }
        guard !item.attachments.contains(where: { TelegramSessionAttachment.looksLikeSession(name: $0.name, data: $0.data) }) else {
            showTelegramSessionWarning = true
            return
        }
        if let note = item.voiceNote {
            guard !note.accepted, item.voiceScope == store.menuReceiptScope,
                  item.voiceConversationID == activeID,
                  VoiceNoteStore.pendingRecords(scope: store.menuReceiptScope, conversationID: activeID)
                    .contains(where: { $0.id == note.id && !$0.accepted }) else { return }
        }
        failures.removeAll { $0.id == item.id }
        performSend(text: item.text, files: item.attachments, forcePrompt: item.forcePrompt,
                    voiceNote: item.voiceNote, voiceRecordScope: item.voiceScope)
    }

    private func purgeOutgoing(with updated: [OpenCodeMessage]?) {
        guard let updated, !outgoing.isEmpty || !failures.isEmpty else { return }
        outgoing.removeAll { item in updated.contains { item.matches($0, scope: store.menuReceiptScope, conversationID: activeID) } }
        failures.removeAll { item in
            guard let note = item.voiceNote else { return false }
            return updated.contains { $0.isUser && ($0.files ?? []).isEmpty
                && VoiceNoteStore.recordForOpenCodeUser(scope: store.menuReceiptScope, conversationID: activeID,
                                                       messageID: $0.id, text: $0.rawDisplayText)?.id == note.id }
        }
    }

    private func stop() {
        cancelAgentVoiceReplies()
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
        force: Bool = false
    ) {
        guard !isTextSelected else { return }
        chatScroll.requestBottom(animated: animated && !reduceMotion, explicit: force) { animate in
            if animate {
                withAnimation(.easeInOut(duration: 0.28)) { proxy.scrollTo("chat-bottom", anchor: .bottom) }
            } else {
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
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
        guard !providers.isEmpty, !isLoadingAttachments, activeAgentForm == nil else { return false }
        let session = activeID, scope = store.menuReceiptScope
        isDropTargeted = false; isTranscriptDropTargeted = false
        isLoadingAttachments = true
        return ComposerDropReader.load(providers, limit: 20, byteLimit: max(0, maxAttachmentBytes - attachments.reduce(0) { $0 + $1.byteCount })) { results, excess in
            defer { isLoadingAttachments = false }
            guard activeID == session, store.menuReceiptScope == scope else { return }
            var loaded: [PromptAttachment] = [], errors: [String] = []
            if excess > 0 { errors.append("Не более 20 вложений за раз.") }
            for result in results {
                switch result {
                case .success(let item): loaded.append(item)
                case .failure(let error):
                    if error is TelegramSessionWarning { showTelegramSessionWarning = true }
                    else { errors.append(error.localizedDescription) }
                }
            }
            appendAttachments(loaded, errors: errors)
            if !loaded.isEmpty { composerFocused = true }
        }
    }

    private func appendAttachments(_ newItems: [PromptAttachment], errors: [String]) {
        var currentBytes = attachments.reduce(0) { $0 + $1.byteCount }
        var accepted: [PromptAttachment] = []
        var messages = errors
        var slots = remainingMediaSlots

        for item in newItems {
            if TelegramSessionAttachment.looksLikeSession(name: item.name, data: item.data) {
                showTelegramSessionWarning = true; continue
            }
            if isComposerMedia(item), slots == 0 {
                messages.append(CatalogLanguage.text("Не более 20 медиафайлов.", "At most 20 media files.", "Не більше 20 медіафайлів."))
                continue
            }
            if currentBytes + item.byteCount > maxAttachmentBytes {
                messages.append("«\(item.name)» не поместился: лимит вложений 20 МБ.")
                continue
            }
            currentBytes += item.byteCount
            if isComposerMedia(item) { slots -= 1 }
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
                    loaded.append(try ComposerDocumentReader.readAttachment(at: url))
                } catch is TelegramSessionWarning {
                    showTelegramSessionWarning = true
                } catch {
                    errors.append(error.localizedDescription)
                }
            }
            appendAttachments(loaded, errors: errors)
            isLoadingAttachments = false
        }
    }

    private func loadPhotos(_ items: [ComposerGalleryItem]) {
        guard !items.isEmpty, !isLoadingAttachments, remainingMediaSlots > 0 else { return }
        let session = activeID, scope = store.menuReceiptScope
        let slots = remainingMediaSlots
        isLoadingAttachments = true
        Task { @MainActor in
            defer { isLoadingAttachments = false }
            var loaded: [PromptAttachment] = []
            var errors: [String] = []
            var remaining = max(0, maxAttachmentBytes - attachments.reduce(0) { $0 + $1.byteCount })

            for item in items.prefix(slots) {
                guard activeID == session, store.menuReceiptScope == scope, !Task.isCancelled else { return }
                guard remaining > 0 else {
                    errors.append(CatalogLanguage.text("Достигнут лимит вложений 20 МБ.", "The 20 MB attachment limit has been reached.", "Досягнуто ліміт вкладень 20 МБ."))
                    break
                }

                do {
                    let attachment = try await ComposerMediaImporter.attachment(from: item)
                    guard activeID == session, store.menuReceiptScope == scope, !Task.isCancelled else { return }
                    guard attachment.byteCount <= remaining else {
                        errors.append(CatalogLanguage.text("Медиа превышает остаток лимита 20 МБ.", "Media exceeds the remaining 20 MB limit.", "Медіа перевищує залишок ліміту 20 МБ."))
                        continue
                    }
                    remaining -= attachment.byteCount
                    loaded.append(attachment)
                } catch {
                    errors.append(CatalogLanguage.text("Не удалось добавить медиа: \(error.localizedDescription)", "Could not add media: \(error.localizedDescription)", "Не вдалося додати медіа: \(error.localizedDescription)"))
                }
            }
            guard activeID == session, store.menuReceiptScope == scope, !Task.isCancelled else { return }
            appendAttachments(loaded, errors: errors)
            if !loaded.isEmpty { composerFocused = true }
        }
    }

    private func handleCameraImage(_ image: UIImage) {
        guard !isLoadingAttachments, remainingMediaSlots > 0 else { return }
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


}

struct AttachmentError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

/// Immutable presentation of a transcript row. Parsing is pure; live scope,
/// message finality, permissions and card action handlers remain outside.
struct ChatAssistantMarkup {
    // A normal LF-only reply without a proposal never needs an authoritative
    // history search. Other newline scalars still need the older normalization
    // behavior of credential extraction, even when there is no proposal.
    static func requiresFinalValidation(_ text: String) -> Bool {
        if text.contains("[[opened-voice-reference: ") || text.contains("[[opened-cli-key: ") { return true }
        return text.unicodeScalars.contains { CharacterSet.newlines.contains($0) && $0.value != 10 }
    }

    let reference: (text: String, request: VoiceStudioReferenceRequest?)
    let credentials: (text: String, requests: [CLICredentialRequest])
    let menu: (text: String, requests: [OpenedMenuRequest])
    let memory: (text: String, requests: [AgentMemoryRequest])
    let videos: (text: String, requests: [ProjectVideoRequest])
    let attachments: (text: String, requests: [ProjectAttachmentRequest])

    init(_ text: String, authoritative: Bool, complete: Bool, attachmentsAllowed: Bool) {
        reference = authoritative ? VoiceStudioReferenceRequest.extract(text) : (text, nil)
        credentials = authoritative ? CLICredentialRequest.extract(reference.text) : (reference.text, [])
        menu = complete ? OpenedMenuRequest.extract(credentials.text) : (credentials.text, [])
        memory = complete ? AgentMemoryRequest.extract(menu.text) : (menu.text, [])
        videos = complete ? ProjectVideoRequest.extract(memory.text) : (memory.text, [])
        attachments = attachmentsAllowed ? ProjectAttachmentRequest.extract(videos.text) : (videos.text, [])
    }
}

final class ChatAssistantMarkupCache {
    private final class Box: NSObject {
        let value: ChatAssistantMarkup
        init(_ value: ChatAssistantMarkup) { self.value = value }
    }
    private let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 160
        cache.totalCostLimit = 6 * 1024 * 1024
        return cache
    }()

    func markup(_ text: String, authoritative: Bool, complete: Bool, attachmentsAllowed: Bool) -> ChatAssistantMarkup {
        let key = "\(authoritative)|\(complete)|\(attachmentsAllowed)|\(text)" as NSString
        if let cached = cache.object(forKey: key) { return cached.value }
        let value = ChatAssistantMarkup(text, authoritative: authoritative, complete: complete,
                                        attachmentsAllowed: attachmentsAllowed)
        // Parsing may retain several normalized variants plus request payloads.
        // Give large snapshots weighted cost; don't store giant messages.
        let cost = key.length * 16 + 128
        if cost <= 512 * 1024 { cache.setObject(Box(value), forKey: key, cost: cost) }
        return value
    }
}

private struct ChatTimelineEntry: Identifiable {
    enum Content {
        case message(OpenCodeMessage, priorModel: ModelRef?)
        case browser(SteelBrowserActivity)
        case codemagic(CodemagicBuildRecord)
        case github(GitHubWorkflowRunRecord)
    }

    let id: String
    let date: Date
    let content: Content
}

private final class ChatTimelineCache {
    private var rawMessages: [OpenCodeMessage] = []
    private var filtered: [OpenCodeMessage] = []
    private var lastHiddenUserIDs: Set<String> = []
    private var sortedMessages: [OpenCodeMessage] = []
    private var priorModels: [String: ModelRef] = [:]
    private var modelRevision = 0
    private var sortedModelRevision = -1
    private var sortedBuilds: [CodemagicBuildRecord] = []
    private var sortedRuns: [GitHubWorkflowRunRecord] = []
    private var sortedEntries: [ChatTimelineEntry] = []
    private var browserEntries: [ChatTimelineEntry] = []
    private struct BrowserPart: Equatable {
        let index: Int
        let part: OpenCodeMessage.ContentPart
    }
    private struct BrowserInput: Equatable {
        let id: String
        let createdAt: Date?
        let startsTurn: Bool
        let steelParts: [BrowserPart]

        init?(_ message: OpenCodeMessage) {
            startsTurn = message.isUser && !message.isAgentEvent
            steelParts = message.isAssistant
                ? (message.content ?? []).enumerated().compactMap { index, part in
                    part.isSteelBrowserTool ? BrowserPart(index: index, part: part) : nil
                }
                : []
            guard startsTurn || !steelParts.isEmpty else { return nil }
            id = message.id
            createdAt = message.createdAt
        }
    }
    private var browserSource: [BrowserInput] = []
    private var browserRevision = 0
    private var sortedBrowserRevision = -1

    // Fold every Steel command (including tabs, retries and stop) into the
    // original card. A reused session keeps its first timeline identity.
    private func collectBrowsers(_ raw: [BrowserInput]) -> [ChatTimelineEntry] {
        var groups: [(date: Date, activity: SteelBrowserActivity)] = []
        let grouping = SteelBrowserGrouping()
        var groupIndexes: [String: Int] = [:]
        var turnID = "initial"
        let ordered = raw.enumerated().sorted { lhs, rhs in
            let l = lhs.element.createdAt ?? .distantPast, r = rhs.element.createdAt ?? .distantPast
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map { $0.element }

        // Unknown historical calls are not allowed to swallow another UUID.
        // Resolve explicit references up front only to distinguish a pending
        // start from failed/unidentified legacy commands in the same turn.
        func evidence(_ part: OpenCodeMessage.ContentPart) -> (String?, SteelBrowserSession?) {
            let result = SteelBrowserSession.parse(part.steelBrowserResult)
            let supplied = SteelBrowserGrouping.canonicalSession(part.state?.input?.firstString(["sessionId"]))
            let actual = SteelBrowserGrouping.canonicalSession(result?.id)
            if let supplied, let actual, supplied != actual { return (supplied, nil) }
            return (supplied ?? actual, result)
        }
        var referencesByTurn: [String: Set<String>] = [:]
        for message in ordered {
            if message.startsTurn { turnID = message.id }
            for item in message.steelParts {
                if let reference = evidence(item.part).0 { referencesByTurn[turnID, default: []].insert(reference) }
            }
        }

        turnID = "initial"
        for message in ordered {
            if message.startsTurn { turnID = message.id }
            for item in message.steelParts {
                let partIndex = item.index, part = item.part
                let (reference, result) = evidence(part)
                let stepStatus = SteelBrowserActivity.toolStatus(part.state?.status)
                let pendingStart = reference == nil && part.state?.input?.firstString(["action"]) == "start"
                    && (stepStatus == .running || stepStatus == .checking)
                if reference == nil, !pendingStart, referencesByTurn[turnID]?.isEmpty == false { continue }
                let operation = pendingStart ? message.id + ":" + (part.id ?? String(partIndex)) : nil
                let groupID = grouping.group(for: turnID, session: reference, pendingOperation: operation)
                let index: Int
                if let known = groupIndexes[groupID] { index = known }
                else {
                    index = groups.count
                    groupIndexes[groupID] = index
                    groups.append((message.createdAt ?? .distantPast,
                                   SteelBrowserActivity(id: groupID, session: nil, status: .checking)))
                }
                if let result {
                    let prior = groups[index].activity.session
                    if SteelBrowserGrouping.mayReplace(previousStatus: prior?.status, previousExpiry: prior?.expiresAt,
                                                       incomingStatus: result.status) {
                        groups[index].activity.session = result
                    }
                }
                groups[index].activity.status = stepStatus
            }
        }
        return groups.map { group in
            ChatTimelineEntry(id: group.activity.id, date: group.date, content: .browser(group.activity))
        }
    }

    func visibleMessages(_ raw: [OpenCodeMessage], hiddenUserIDs: Set<String> = []) -> [OpenCodeMessage] {
        if raw != rawMessages || lastHiddenUserIDs != hiddenUserIDs {
            lastHiddenUserIDs = hiddenUserIDs
            rawMessages = raw
            let source = raw.compactMap(BrowserInput.init)
            // Unrelated streaming text must not reparse or regroup browser
            // sessions. Keep turn IDs and original tool part offsets intact.
            if source != browserSource {
                browserSource = source
                browserEntries = collectBrowsers(source)
                browserRevision += 1
            }
            // A hidden settings turn still selects a model. Keep its model
            // evidence without adding its private user row to the timeline.
            var visible: [OpenCodeMessage] = []
            var models: [String: ModelRef] = [:]
            var lastUserModel: ModelRef?
            for message in raw where message.isVisible && !message.isAgentEvent {
                if message.isUser {
                    lastUserModel = message.model
                    if hiddenUserIDs.contains(message.id) { continue }
                } else if message.isAssistant, message.model == nil, let lastUserModel {
                    models[message.id] = lastUserModel
                }
                visible.append(message)
            }
            filtered = visible
            if models != priorModels {
                priorModels = models
                modelRevision += 1
            }
        }
        return filtered
    }

    func entries(messages: [OpenCodeMessage], builds: [CodemagicBuildRecord],
                 runs: [GitHubWorkflowRunRecord]) -> [ChatTimelineEntry] {
        guard sortedMessages != messages || sortedBuilds != builds || sortedRuns != runs ||
                sortedBrowserRevision != browserRevision || sortedModelRevision != modelRevision else {
            return sortedEntries
        }
        sortedMessages = messages
        sortedBuilds = builds
        sortedRuns = runs
        sortedBrowserRevision = browserRevision
        sortedModelRevision = modelRevision
        var entries = messages.map { message in
            ChatTimelineEntry(id: "message-\(message.id)", date: message.createdAt ?? .distantPast,
                              content: .message(message, priorModel: priorModels[message.id]))
        }
        entries.append(contentsOf: browserEntries)
        entries.append(contentsOf: builds.map {
            ChatTimelineEntry(id: "codemagic-\($0.id)", date: $0.completedAt ?? $0.createdAt, content: .codemagic($0))
        })
        entries.append(contentsOf: runs.map {
            ChatTimelineEntry(id: "github-\($0.id)", date: $0.completedAt ?? $0.createdAt, content: .github($0))
        })
        let orderedEntries = entries.enumerated().sorted { lhs, rhs in
            if lhs.element.date == rhs.element.date {
                return lhs.offset < rhs.offset
            }
            return lhs.element.date < rhs.element.date
        }
        sortedEntries = orderedEntries.map { $0.element }
        return sortedEntries
    }
}

private struct OutgoingMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let files: [PromptAttachment]
    let baselineUserIDs: Set<String>
    var voiceNote: VoiceNoteRecord? = nil

    func matches(_ message: OpenCodeMessage, scope: String, conversationID: String) -> Bool {
        if let voiceNote {
            return message.isUser && (message.files ?? []).isEmpty
                && VoiceNoteStore.recordForOpenCodeUser(scope: scope, conversationID: conversationID,
                                                       messageID: message.id, text: message.rawDisplayText)?.id == voiceNote.id
        }
        return message.isUser && !baselineUserIDs.contains(message.id)
            && message.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                == text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct FailedMessage: Identifiable {
    let id = UUID()
    let text: String
    let attachments: [PromptAttachment]
    let message: String
    var forcePrompt = false
    var voiceNote: VoiceNoteRecord? = nil
    var voiceScope: String? = nil
    var voiceConversationID: String? = nil
}

private struct FailedBubble: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let message: FailedMessage
    let isCurrentScope: () -> Bool
    let onRetry: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let _ = paletteRevision
        HStack(alignment: .top) {
            Spacer(minLength: 30)

            VStack(alignment: .leading, spacing: 8) {
                if let note = message.voiceNote {
                    ScopedVoiceNoteBubble(record: note, isUser: true, isCurrentScope: isCurrentScope)
                } else if !message.text.isEmpty {
                    Text(message.text)
                        .font(.body)
                }

                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                    Text(message.voiceNote.map { $0.accepted || $0.deliveryUncertain } == true
                        ? CatalogLanguage.text("Статус неизвестен", "Status unknown", "Статус невідомий")
                        : CatalogLanguage.text("Не отправлено", "Not sent", "Не надіслано"))
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(AppTheme.danger)

                Text(message.message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)

                HStack(spacing: 14) {
                    if message.voiceNote?.accepted != true {
                        Button {
                            onRetry()
                        } label: {
                            Label("Повторить", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.accent)
                    }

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

private struct ShellBubble: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let message: OpenCodeMessage
    let directory: String?

    @State private var copied = false

    private var output: String {
        message.shellOutputText
    }

    private var statusText: String {
        if let code = message.shellExitCode {
            return "ошибка · " + code
        }
        switch message.status {
        case "running": return "выполняется"
        case "timeout": return "таймаут"
        case "killed": return "прервано"
        default: return "готово"
        }
    }

    private var statusColor: Color {
        if message.shellExitCode != nil {
            return AppTheme.coral
        }
        switch message.status {
        case "running": return AppTheme.accentSecondary
        case "timeout", "killed": return AppTheme.warning
        default: return AppTheme.mint
        }
    }

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "terminal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)

                Text(message.shellCommand)
                    .font(AppFont.mono(11.5, .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                if !output.isEmpty {
                    Button {
                        UIPasteboard.general.string = output
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                            .accentActionForeground()
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(copied ? "Скопировано" : "Копировать вывод")
                }

                Text(statusText)
                    .font(AppFont.micro(10))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(statusColor.opacity(0.12)))
                    .overlay(
                        Capsule().strokeBorder(statusColor.opacity(0.26), lineWidth: 0.8)
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if let directory, !directory.isEmpty {
                Text(directory)
                    .font(AppFont.mono(9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 12)
                    .padding(.bottom, output.isEmpty ? 10 : 8)
            }

            if !output.isEmpty {
                ChatWordText(output, field: "shell.output")
                    .font(AppFont.mono(11))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(40)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(AppTheme.terminalInk.opacity(0.55))
            }
        }
        .background(JuiceCardBackground(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: 560, alignment: .leading)
    }
}

private struct RunningShellBubble: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let command: String
    let directory: String?

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.mini)

                Text(command)
                    .font(AppFont.mono(11.5, .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                Text("выполняется")
                    .font(AppFont.micro(10))
                    .foregroundStyle(AppTheme.accentSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(AppTheme.accentSecondary.opacity(0.12)))
                    .overlay(
                        Capsule().strokeBorder(AppTheme.accentSecondary.opacity(0.26), lineWidth: 0.8)
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if let directory, !directory.isEmpty {
                Text(directory)
                    .font(AppFont.mono(9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
        }
        .background(JuiceCardBackground(cornerRadius: 18))
        .frame(maxWidth: 560, alignment: .leading)
    }
}

private struct WorkingBubble: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let progress: SessionProgress?
    let onTap: () -> Void

    @State private var pulse = false

    private var phase: String {
        progress?.phase ?? "Думаю…"
    }

    var body: some View {
        let _ = paletteRevision
        Button(action: onTap) {
            HStack(spacing: 7) {
                ThinkingGlyph(size: 15)

                Text(verbatim: L10n.text(phase))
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
            guard !reduceMotion else { return }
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
    @Environment(\.paletteRevision) private var paletteRevision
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
        let _ = paletteRevision
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                cardContent
                    .fixedSize(horizontal: false, vertical: true)

                ScrollView(.vertical, showsIndicators: false) {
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
                    .foregroundStyle(.white)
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
                    Text(LocalizedStringKey(acknowledged ? "Ознакомился" : "Отметить, что ознакомился"))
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
    @Environment(\.paletteRevision) private var paletteRevision
    let request: PermissionRequest
    let extraCount: Int
    let onReply: (String) -> Void

    var body: some View {
        let _ = paletteRevision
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

/// Owns its own subscription to the scroll state so flipping
/// `isFollowingBottom` re-renders only this small overlay instead of the whole
/// chat with every visible text view.
struct ChatScrollToBottomButton: View {
    @ObservedObject var state: ChatScrollState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onTap: () -> Void

    var body: some View {
        // The button is always in the hierarchy and only fades in. Inserting
        // it on the first scroll-up created its material surface right as the
        // list started moving, which showed up as a single hitch.
        Button(action: onTap) {
            Image(systemName: "arrow.down")
                .font(.system(size: 15, weight: .bold))
                .accentActionForeground()
                .frame(width: 38, height: 38)
                .background(AppTheme.cardBackground.opacity(0.94), in: Circle())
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: state.isFollowingBottom)
    }
}

// Shared caption, including a localized unknown-model fallback. No
// consultation of the currently selected model when rendering history.
enum MessageModelLabel {
    static func known(_ candidates: String?...) -> String? {
        for candidate in candidates {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, raw.count <= 160, raw != "hermes-agent", raw != "Custom API",
                  raw.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
            // Hermes wire IDs include an internal generated provider key; the
            // actual model often contains a genuine slash of its own.
            if let prefix = raw.range(of: #"^(custom:)?openedchat-[0-9a-f]{32}/"#, options: .regularExpression) {
                let model = String(raw[prefix.upperBound...])
                if !model.isEmpty { return model }
                continue
            }
            return raw
        }
        return nil
    }

    static var unknown: String {
        CatalogLanguage.text("Модель неизвестна", "Unknown model", "Модель невідома")
    }

    static func title(engine: String, model: String?) -> String {
        engine + " / " + (known(model) ?? unknown)
    }

    static func desk(engineID: String, engine: String, turn: CodexJSON, item: CodexJSON? = nil,
                     requested: String? = nil) -> String {
        if engineID == "ensemble" {
            // Older gateways incorrectly put the sender/member name in item.model.
            // Only explicit runtime metadata is a model; otherwise show the team
            // selection as a team and make the missing model clear.
            let program = item?["openedMemberProgram"] as? String ?? EnsembleClientObservation.primaryMember(turn)
            let memberEngine = ["codex": "Codex", "claude": "Claude Code", "opencode": "OpenCode"][program ?? ""] ?? engine
            if let actual = known(item?["openedActualModel"] as? String, turn["openedActualModel"] as? String) {
                return title(engine: memberEngine, model: actual)
            }
            if program != nil, let requested = known(item?["openedRequestedModel"] as? String) {
                // The launch receipt confirms the selected model, not a provider
                // report of the actual model that generated this response.
                return title(engine: memberEngine, model: requested) + " · " + CatalogLanguage.text("выбрана", "selected", "вибрана")
            }
            if memberEngine != engine { return title(engine: memberEngine, model: nil) }
            let team = known(turn["openedTeam"] as? String, turn["model"] as? String, requested)
            let prefix = CatalogLanguage.text("Команда", "Team", "Команда")
            return title(engine: engine, model: nil) + (team.map { " · " + prefix + ": " + $0 } ?? "")
        }
        let model = known(item?["openedActualModel"] as? String, turn["openedActualModel"] as? String,
                          item?["model"] as? String, turn["model"] as? String,
                          turn["openedRequestedModel"] as? String, requested)
        return title(engine: engine, model: model)
    }
}

struct ModelAttributionCaption: View {
    let label: String
    var body: some View {
        Text(verbatim: label)
            .font(AppFont.micro(10))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.leading, 2)
    }
}

struct MessageBubble: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isUser: Bool
    let isError: Bool
    let modelLabel: String?
    let files: [String]
    /// Display text with agent markers already stripped by the parent row.
    let text: String
    var typing: Bool = false

    init(message: OpenCodeMessage, text: String, typing: Bool = false, engineLabel: String = "opencode",
         requestedModel: ModelRef? = nil) {
        self.init(isUser: message.isUser, isError: message.isError,
                  modelLabel: message.isUser ? nil : MessageModelLabel.title(engine: engineLabel, model: message.model?.id ?? requestedModel?.id),
                  files: (message.files ?? []).filter { !message.isUser || !$0.hasInlineMedia }.map(\.displayName), text: text, typing: typing)
    }

    init(isUser: Bool, isError: Bool = false, modelLabel: String? = nil,
         files: [String] = [], text: String, typing: Bool = false) {
        self.isUser = isUser
        self.isError = isError
        self.modelLabel = modelLabel
        self.files = files
        self.text = text
        self.typing = typing
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var expanded = false

    /// Very long client messages are the expensive ones: one selectable text
    /// view with thousands of characters, laid out again on every scroll.
    /// The first screenful is shown by default; the rest opens on demand.
    private var isCollapsible: Bool {
        isUser && !typing && text.count > 1200
    }

    private var visibleText: String {
        guard isCollapsible, !expanded else { return text }
        let cut = text.index(text.startIndex, offsetBy: 700)
        var snippet = String(text[..<cut])
        if let lastBreak = snippet.lastIndex(where: { $0 == " " || $0 == "\n" }) {
            snippet = String(snippet[..<lastBreak])
        }
        return snippet.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    var body: some View {
        let _ = paletteRevision
        HStack(alignment: .top) {
            if isUser {
                Spacer(minLength: 50)
            }

            HStack(alignment: .top, spacing: 6) {
                if isError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 3)
                }

                VStack(alignment: .leading, spacing: 8) {
                    if !isUser, !text.isEmpty,
                       let model = modelLabel, !model.isEmpty {
                        ModelAttributionCaption(label: model)
                    }

                    if !text.isEmpty {
                        if isUser {
                            SelectableText(
                                text: NSAttributedString(
                                    string: visibleText,
                                    attributes: [
                                        .font: MarkdownText.bodyFont,
                                        .foregroundColor: UIColor.white
                                    ]
                                ),
                                font: MarkdownText.bodyFont,
                                color: .white
                            )
                        } else {
                            ChatWordReveal(text: text, field: "assistant.markdown") { rendered in
                                MarkdownText(text: rendered).equatable()
                                    .tint(AppTheme.accent)
                            }
                        }
                    }

                    if isCollapsible {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                expanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: L10n.text(expanded ? "Свернуть" : "Показать полностью"))
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.88))
                        }
                        .buttonStyle(.plain)
                    }

                    if !files.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                                HStack(spacing: 5) {
                                    Image(systemName: "paperclip")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(verbatim: file)
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isUser ? Color.white.opacity(0.8) : Color.secondary)
                            }
                        }
                    }

                }
            }
            .padding(.horizontal, isUser || isError ? 14 : 2)
            .padding(.vertical, isUser || isError ? 10 : 2)
            .background {
                bubbleBackground
            }
            .overlay(
                Group {
                    if isError {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(bubbleStroke, lineWidth: 0.8)
                    } else {
                        JuiceBubbleShape(corner: 20, tail: isUser ? 6 : 20)
                            .stroke(bubbleStroke, lineWidth: 0.8)
                    }
                }
            )
            .shadow(color: bubbleShadow, radius: isUser || isError ? 7 : 0, x: 0, y: 3)

            if !isUser {
                Spacer(minLength: 30)
            }
        }
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        let shape = JuiceBubbleShape(corner: 20, tail: isUser ? 6 : 20)

        // Message bubbles live in the scrolling content, and Apple's own
        // guidance is to keep Liquid Glass out of that layer: every glass
        // surface re-samples its backdrop on every scroll frame, and the cost
        // grows with the area it covers. A chat screen is almost entirely
        // bubbles, so the whole list kept paying for it. The frosted material
        // with the same gradient looks nearly identical and scrolls smoothly.
        // Glass stays on the chrome: the top bar, composer and buttons.
        //
        // The Juice direction gives the user one warm gradient bubble and leaves
        // the assistant on the bare backdrop, like a printed answer.
        if isError {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(bubbleTint)
                )
        } else if isUser {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(bubbleTint))
        } else {
            Color.clear
        }
    }

    private var bubbleTint: LinearGradient {
        if isError {
            return LinearGradient(
                colors: [
                    Color.orange.opacity(0.30),
                    Color.orange.opacity(0.16)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        if isUser {
            return LinearGradient(
                colors: [
                    AppTheme.accentSecondary.opacity(colorScheme == .dark ? 0.34 : 0.94),
                    AppTheme.accent.opacity(colorScheme == .dark ? 0.20 : 0.80)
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
        if isError {
            return Color.orange.opacity(0.36)
        }
        if isUser {
            return AppTheme.accentSecondary.opacity(colorScheme == .dark ? 0.42 : 0.55)
        }
        return .clear
    }

    private var bubbleShadow: Color {
        if isError {
            return Color.orange.opacity(0.18)
        }
        if isUser {
            return AppTheme.accent.opacity(colorScheme == .dark ? 0.26 : 0.20)
        }
        return .clear
    }
}

/// A bubble with one tighter corner: the tail sits at the bottom-right for the
/// user and every corner stays equal for anything else.
struct JuiceBubbleShape: Shape {
    var corner: CGFloat = 20
    var tail: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        let radius = min(corner, min(rect.width, rect.height) / 2)
        let tip = min(tail, min(rect.width, rect.height) / 2)
        var path = Path()

        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + radius),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tip))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - tip, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - radius),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + radius, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}


// The same chat chrome is used by both backends. Only the optional
// trailing controls (e.g. Codex quota) and the data source differ.
struct ChatHeaderButtonGlyph: View {
    let symbol: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .accentActionForeground()
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }

    @ViewBuilder var body: some View {
        if reduceTransparency {
            glyph.background(Circle().fill(Color(uiColor: .secondarySystemBackground)))
        } else if #available(iOS 26.0, *) {
            // No opaque neutral controlFill or extra material underneath:
            // the regular native glass is the only background layer.
            glyph.glassEffect(reduceMotion ? .regular : .regular.interactive(), in: Circle())
        } else {
            glyph.background(Circle().fill(.regularMaterial))
                .overlay(Circle().strokeBorder(AppTheme.glassStroke, lineWidth: 0.7))
        }
    }
}

struct ChatHeaderChrome<Trailing: View>: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let subtitle: String
    let connected: Bool
    let fast: Bool
    let onBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let _ = paletteRevision
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button(action: onBack) {
                    ChatHeaderButtonGlyph(symbol: "chevron.left")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: L10n.text("Назад")))

                VStack(spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 16, weight: .semibold)).tracking(-0.2)
                        .foregroundStyle(AppTheme.primaryInk)
                        .lineLimit(1).truncationMode(.tail)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 4) {
                        Circle().fill(connected ? AppTheme.mint : Color.secondary)
                            .frame(width: 5, height: 5)
                            .shadow(color: connected ? AppTheme.mint.opacity(0.8) : .clear, radius: 3)
                            .accessibilityHidden(true)
                        if fast {
                            Image(systemName: "bolt.fill")
                                .font(AppFont.micro(9.5))
                                .foregroundStyle(AppTheme.accent)
                                .accessibilityLabel(Text(verbatim: L10n.text("Быстрый режим")))
                        }
                        Text(verbatim: subtitle)
                            .font(AppFont.micro(9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 10)
                .background(GlassPillBackground())
                .overlay(Capsule().strokeBorder(AppTheme.glassStroke, lineWidth: 0.7))
                trailing()
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 6)
        .padding(.bottom, 9)
    }
}

struct ChatEmptyState: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let model: String
    let provider: String

    var body: some View {
        let _ = paletteRevision
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(AppTheme.actionGradient).frame(width: 64, height: 64)
                    .shadow(color: AppTheme.accent.opacity(0.35), radius: 18, y: 8)
                Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                    .frame(width: 64, height: 64)
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text(verbatim: title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            VStack(spacing: 3) {
                Text(verbatim: L10n.text("Модель") + ": " + model)
                    .font(.caption).foregroundStyle(.secondary)
                Text(verbatim: L10n.text("Провайдер") + ": " + provider)
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Text(verbatim: L10n.text("Напишите сообщение, чтобы начать диалог."))
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 54)
    }
}

struct ChatComposerGlyph: View {
    @Environment(\.colorScheme) private var colorScheme
    let symbol: String
    var tint: Color? = nil

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .accentActionForeground(semanticTint: tint)
            .frame(width: 40, height: 40)
            .background(Circle().fill(AppTheme.controlFill))
            .overlay(Circle().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.50), lineWidth: 0.7))
            .contentShape(Circle())
    }
}
