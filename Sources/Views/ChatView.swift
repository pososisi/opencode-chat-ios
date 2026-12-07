import SwiftUI
import UIKit

struct ChatView: View {
    let projectID: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ""
    @State private var isRenaming = false
    @State private var newName = ""
    @FocusState private var inputFocused: Bool

    private var project: Project? {
        store.project(id: projectID)
    }

    var body: some View {
        Group {
            if let project {
                messageList(project)
            } else {
                missingProject
            }
        }
        .background(AppTheme.chatBackground)
        .safeAreaInset(edge: .bottom) {
            if project != nil {
                composer
            }
        }
        .navigationTitle(project?.name ?? "Чат")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        newName = project?.name ?? ""
                        isRenaming = true
                    } label: {
                        Label("Переименовать", systemImage: "pencil")
                    }

                    Button(role: .destructive) {
                        store.delete(projectID)
                        dismiss()
                    } label: {
                        Label("Удалить проект", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("Название проекта", isPresented: $isRenaming) {
            TextField("Название", text: $newName)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                store.rename(projectID, to: newName)
            }
        }
    }

    private var missingProject: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Чат удалён")
                .font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func messageList(_ project: Project) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if project.messages.isEmpty {
                        emptyState
                    }

                    ForEach(project.messages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: project.messages.count) { _ in
                guard let last = project.messages.last else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(AppTheme.accent)
            Text("Новый проект")
                .font(.title3.weight(.semibold))
            Text("Напишите сообщение, чтобы начать диалог.\nМодели подключаются в настройках.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private var composer: some View {
        VStack(spacing: 0) {
            Divider()
                .opacity(0.4)

            HStack(alignment: .bottom, spacing: 10) {
                TextField("Сообщение", text: $draft, axis: .vertical)
                    .focused($inputFocused)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )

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
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && project != nil
    }

    private func send() {
        guard canSend else { return }
        store.send(text: draft, to: projectID)
        draft = ""
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role.isUser {
                Spacer(minLength: 50)
            }

            Text(message.text)
                .font(.body)
                .foregroundStyle(message.role.isUser ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(message.role.isUser ? AppTheme.bubbleUser : AppTheme.bubbleAssistant)
                )

            if !message.role.isUser {
                Spacer(minLength: 50)
            }
        }
    }
}
