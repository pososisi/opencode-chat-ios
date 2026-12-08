import SwiftUI
import UIKit

struct ChatView: View {
    let session: SessionInfo

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ""
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var showModelPicker = false

    private var currentSession: SessionInfo {
        store.session(id: session.id) ?? session
    }

    private var messages: [OpenCodeMessage] {
        (store.messagesBySession[session.id] ?? []).filter { $0.isVisible }
    }

    private var isBusy: Bool {
        store.busySessions.contains(session.id)
    }

    private var pendingPermissions: [PermissionRequest] {
        store.pendingPermissions[session.id] ?? []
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
                LazyVStack(spacing: 14) {
                    if store.messagesBySession[session.id] == nil {
                        ProgressView()
                            .padding(.top, 40)
                    } else if messages.isEmpty {
                        emptyState
                    }

                    ForEach(messages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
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
                                    sessionID: session.id,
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

                    Button(role: .destructive) {
                        deleteSession()
                    } label: {
                        Label("Удалить чат", systemImage: "trash")
                    }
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
            ModelPickerView(session: currentSession)
        }
        .task {
            await store.loadMessages(sessionID: session.id)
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
        VStack(spacing: 0) {
            if isBusy {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("OpenCode работает над ответом…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Остановить") {
                        Task { @MainActor in
                            await store.interrupt(sessionID: session.id)
                        }
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            Divider()
                .opacity(0.4)

            HStack(alignment: .bottom, spacing: 10) {
                TextField("Сообщение", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .disabled(isBusy)

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(AppTheme.accent, in: Circle())
                        .opacity(canSend ? 1 : 0.4)
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(.ultraThinMaterial)
    }

    private var canSend: Bool {
        !isBusy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }

        let text = draft
        draft = ""

        Task { @MainActor in
            await store.sendPrompt(text, in: session.id)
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
        guard let last = messages.last else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(last.id, anchor: .bottom)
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

private struct MessageBubble: View {
    let message: OpenCodeMessage

    var body: some View {
        HStack {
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

                Text(message.displayText)
                    .font(.body)
                    .foregroundStyle(message.isUser ? Color.white : Color.primary)
                    .textSelection(.enabled)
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
