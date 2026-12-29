import Foundation
import SwiftUI
import UIKit

private struct ImageShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct GeneratedImageCard: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let id: String
    let prompt: String

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var images = CloudflareImageStore.shared

    @State private var image: UIImage?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var shareItem: ImageShareItem?

    private var cacheKey: String {
        CloudflareImageStore.key(prompt: prompt, model: store.cloudflareModel)
    }

    private var isGenerating: Bool {
        isLoading || images.generatingKeys.contains(cacheKey)
    }

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 10) {
            header

            if let image {
                InteractiveImagePreview(image: image, maxHeight: 300,
                                        shareURL: images.cachedURL(prompt: prompt))

                actions
            } else if isGenerating {
                loadingState
            } else if let errorText {
                errorState(errorText)
            } else if !store.cloudflareConnected {
                setupState
            } else {
                idleState
            }

            ChatWordText(prompt, field: "image.prompt." + id)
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
        .task(id: prompt) {
            await loadIfNeeded()
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.98, green: 0.62, blue: 0.12),
                                Color(red: 0.94, green: 0.34, blue: 0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "photo.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("Изображение")
                    .font(.subheadline.weight(.semibold))
                Text("\(store.cloudflareModel.shortTitle) · Cloudflare")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
    }

    private var loadingState: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("Рисую…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    private var idleState: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.title3)
                .foregroundStyle(AppTheme.accent)
            Text("Сгенерировать изображение")
                .font(.footnote.weight(.medium))
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            Task { @MainActor in await generate(regenerate: false) }
        }
    }

    private var setupState: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Cloudflare не подключён", systemImage: "cloud")
                .font(.footnote.weight(.medium))
            Text("Добавьте API-токен и Account ID в Настройках → Интеграции, чтобы агент мог рисовать.")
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

    private func errorState(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Не получилось", systemImage: "exclamationmark.circle")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.danger)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { @MainActor in await generate(regenerate: true) }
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

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                download()
            } label: {
                Label("Скачать", systemImage: "square.and.arrow.down")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(AppTheme.accent)

            Button {
                Task { @MainActor in await generate(regenerate: true) }
            } label: {
                Label("Ещё раз", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .accentActionForeground(minimumContrast: 4.5)
            .disabled(isGenerating)

            Spacer(minLength: 0)
        }
    }

    private func loadIfNeeded() async {
        guard store.cloudflareConnected else { return }

        if let cached = images.cachedURL(prompt: prompt) {
            apply(cached)
            return
        }

        if let failure = images.failures[cacheKey] {
            errorText = failure
            return
        }

        await generate(regenerate: false)
    }

    private func generate(regenerate: Bool) async {
        guard !isLoading else { return }
        guard store.cloudflareConnected else {
            errorText = CloudflareError.missingCredentials.localizedDescription
            return
        }

        isLoading = true
        errorText = nil

        do {
            let url: URL
            if regenerate {
                url = try await images.regenerate(
                    prompt: prompt,
                    model: store.cloudflareModel,
                    store: store
                )
            } else {
                url = try await images.image(
                    prompt: prompt,
                    model: store.cloudflareModel,
                    store: store
                )
            }
            apply(url)
        } catch is CancellationError {
            // The row went away; keep the cache state untouched.
        } catch {
            errorText = error.localizedDescription
        }

        isLoading = false
    }

    private func apply(_ url: URL) {
        guard let loaded = images.decodedImage(at: url) else {
            errorText = "Не удалось открыть сгенерированное изображение."
            return
        }
        image = loaded
        errorText = nil
    }

    private func download() {
        guard let source = images.cachedURL(prompt: prompt) else {
            return
        }

        do {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("openedchat-image-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension
            let target = directory.appendingPathComponent("Изображение Cloudflare.\(ext)")
            try FileManager.default.copyItem(at: source, to: target)
            shareItem = ImageShareItem(url: target)
        } catch {
            errorText = "Не удалось подготовить изображение для скачивания."
        }
    }
}
