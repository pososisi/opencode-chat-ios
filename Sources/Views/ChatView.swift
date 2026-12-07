import SwiftUI
import UIKit

struct ChatView: View {
    let session: SessionInfo

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ""
    @State private var isRenaming = false
    @State private var newName = ""

    private var currentSession: SessionInfo {
        store.session(id: session.id) ?? session
    }

    private var messages: [OpenCodeMessage] {
        (store.messagesBySession[session.id] ?? []).filter { $0.isVisible }
    }

    private var isBusy: Bool {
        store.busySessions.contains(session.id)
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
            composer
        }
        .navigationTitle(currentSession.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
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

private struct MessageBubble: View {
    let message: OpenCodeMessage

    var body: some View {
        HStack {
            if message.isUser {
                Spacer(minLength: 50)
            }

            Text(message.displayText)
                .font(.body)
                .foregroundStyle(message.isUser ? Color.white : Color.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(message.isUser ? AppTheme.bubbleUser : AppTheme.bubbleAssistant)
                )

            if !message.isUser {
                Spacer(minLength: 50)
            }
        }
    }
}
