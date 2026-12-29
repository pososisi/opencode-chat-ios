import SwiftUI
import UIKit
import WebKit

private struct JuicePreviewItem: Identifiable {
    let id = UUID()
    let html: String
    let title: String
}

struct JuiceDesignCard: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let id: String
    let prompt: String

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var juice = JuiceStore.shared

    @State private var preview: JuicePreviewItem?
    @State private var isLoadingHTML = false
    @State private var isSharing = false
    @State private var errorText: String?

    private var job: JuiceJob? { juice.job(id: id) }

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 10) {
            header

            if !store.juiceConnected {
                setupState
            } else if let job {
                if job.isCompleted {
                    completedState(job)
                } else if job.isFailed {
                    failedState(job)
                } else {
                    workingState(job)
                }
            } else {
                workingState(nil)
            }

            if let errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ChatWordText(prompt, field: "design.prompt." + id)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.accent.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppTheme.accent.opacity(0.16), lineWidth: 0.8)
        )
        .task(id: "\(id)|\(prompt)") {
            await juice.run(id: id, prompt: prompt)
        }
        .sheet(item: $preview) { item in
            JuicePreviewSheet(item: item)
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.36, green: 0.30, blue: 0.92),
                                Color(red: 0.86, green: 0.32, blue: 0.62)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("Дизайн")
                    .font(.subheadline.weight(.semibold))
                Text("Juice-1 · tryjuice.ai")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if let job, job.isCompleted {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(AppTheme.accent)
            } else if job?.isFailed == true {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(AppTheme.danger)
            }
        }
    }

    private var setupState: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("tryjuice.ai не подключён", systemImage: "paintpalette")
                .font(.footnote.weight(.medium))
            Text("Добавьте API-ключ в Настройках → Интеграции, чтобы агент мог создавать дизайн.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    private func workingState(_ job: JuiceJob?) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)

            VStack(alignment: .leading, spacing: 2) {
                Text(job?.status == "pending" ? "В очереди…" : "Рисую экран и изображения…")
                    .font(.footnote.weight(.medium))
                Text("Обычно 1–3 минуты. Можно уйти из чата — дизайн продолжится.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    private func completedState(_ job: JuiceJob) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(job.title ?? "Дизайн готов")
                .font(.footnote.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    Task { @MainActor in await openPreview() }
                } label: {
                    HStack(spacing: 5) {
                        if isLoadingHTML {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "doc.text.magnifyingglass")
                        }
                        Text("Открыть")
                    }
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.accent)
                .disabled(isLoadingHTML)

                Button {
                    Task { @MainActor in await shareLink() }
                } label: {
                    HStack(spacing: 5) {
                        if isSharing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "link")
                        }
                        Text("Ссылка")
                    }
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.accent)
                .disabled(isSharing)

                Spacer(minLength: 0)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.accent.opacity(0.08))
        )
    }

    private func failedState(_ job: JuiceJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Не получилось", systemImage: "exclamationmark.circle")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.danger)
            Text(job.error ?? "tryjuice.ai не смог создать дизайн.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { @MainActor in
                    errorText = nil
                    await juice.retry(id: id)
                }
            } label: {
                Label("Повторить", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(AppTheme.accent)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.danger.opacity(0.08))
        )
    }

    private func openPreview() async {
        guard !isLoadingHTML else { return }
        isLoadingHTML = true
        errorText = nil

        do {
            let html = try await juice.html(id: id)
            preview = JuicePreviewItem(
                html: html,
                title: job?.title ?? "Дизайн"
            )
        } catch {
            errorText = error.localizedDescription
        }

        isLoadingHTML = false
    }

    private func shareLink() async {
        guard !isSharing else { return }
        isSharing = true
        errorText = nil

        do {
            let url = try await juice.share(id: id)
            await UIApplication.shared.open(url)
        } catch {
            errorText = error.localizedDescription
        }

        isSharing = false
    }
}

private struct JuicePreviewSheet: View {
    let item: JuicePreviewItem

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            JuiceWebView(html: item.html)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            dismiss()
                        }.tint(AppTheme.accent)
                    }
                }
        }
    }
}

private struct JuiceWebView: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.loadedHTML = html
        view.loadHTMLString(html, baseURL: URL(string: "https://designs.tryjuice.ai"))
    }

    final class Coordinator {
        var loadedHTML: String?
    }
}
