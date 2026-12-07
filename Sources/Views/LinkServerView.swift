import SwiftUI
import UIKit

struct LinkServerView: View {
    @EnvironmentObject private var store: AppStore

    @State private var link = ""
    @State private var isConnecting = false
    @State private var errorText: String?

    var body: some View {
        ZStack {
            background

            ScrollView {
                VStack(spacing: 24) {
                    header
                    linkCard
                    hint
                }
                .padding(.horizontal, 22)
                .padding(.top, 64)
                .padding(.bottom, 40)
            }
        }
    }

    private var background: some View {
        LinearGradient(
            colors: [
                AppTheme.accent.opacity(0.22),
                Color(uiColor: .systemBackground)
            ],
            startPoint: .topLeading,
            endPoint: .center
        )
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(AppTheme.accent)
                    .frame(width: 76, height: 76)
                    .shadow(color: AppTheme.accent.opacity(0.35), radius: 18, y: 8)

                Image(systemName: "terminal.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("Подключите OpenCode")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)

            Text("Вставьте ссылку из команды opencode pair — и приложение получит доступ к вашим проектам, чатам и моделям.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ссылка на OpenCode Web")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField("http://…/auth/connect/…", text: $link, axis: .vertical)
                .lineLimit(2...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit(connect)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )

            Button(action: connect) {
                HStack(spacing: 8) {
                    if isConnecting {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(isConnecting ? "Подключаемся…" : "Подключиться")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .foregroundStyle(.white)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(AppTheme.accent)
                )
                .opacity(canConnect ? 1 : 0.45)
            }
            .disabled(!canConnect)

            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Запустите `opencode pair` на машине, где работает OpenCode", systemImage: "desktopcomputer")
            Label("Ссылка одноразовая и действует 5 минут", systemImage: "clock")
            Label("Телефон и сервер должны быть в одной сети или доступны через туннель", systemImage: "wifi")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private var canConnect: Bool {
        !isConnecting && !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func connect() {
        guard canConnect else { return }

        isConnecting = true
        errorText = nil
        let value = link

        Task { @MainActor in
            let success = await store.connect(usingLink: value)
            isConnecting = false
            if !success {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }
}
