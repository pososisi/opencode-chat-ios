import SwiftUI
import UIKit
import VisionKit
import Vision

/// A transient reference to the displayed UIKit surface. It never owns a
/// browser connection or requests a new remote screenshot.
@MainActor
final class SteelVisibleFrameSource: ObservableObject {
    weak var surface: SteelTouchSurface?

    func freeze() -> SteelFrozenPage? {
        guard let image = surface?.snapshotVisiblePage() else { return nil }
        return SteelFrozenPage(image: image)
    }
}

struct SteelFrozenPage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// The frozen image exists only for this presentation. Recognition is local;
/// the OS's text-selection menu allows an explicit user copy. The app never
/// writes the screenshot to disk, adds it to attachments, or exports it.
@MainActor
struct SteelFrozenTextOverlay: View {
    let page: SteelFrozenPage
    let dismiss: () -> Void
    @State private var reading = true
    @State private var fallbackText: String?
    @State private var problem = false
    @State private var useFallback = !ImageAnalyzer.isSupported

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text(verbatim: CatalogLanguage.text("Выделите текст", "Select text", "Виділіть текст"))
                    .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.headline).accentActionForeground()
                        .frame(width: 44, height: 44)
                        .modifier(InteractiveGlassPillSurface())
                }.buttonStyle(.plain)
                    .accessibilityLabel(CatalogLanguage.text("Закрыть", "Close", "Закрити"))
            }
            .padding(.horizontal, 12)
            if !useFallback {
                SteelLiveTextImage(image: page.image) { success in
                    if success { reading = false }
                    else { useFallback = true }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(uiImage: page.image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let fallbackText, !fallbackText.isEmpty {
                    ScrollView {
                        Text(verbatim: fallbackText).font(.body).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }
                    .frame(maxHeight: 180)
                    .background(GlassRoundedBackground(cornerRadius: 16))
                    .padding(.horizontal, 12)
                }
            }
            if reading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(verbatim: CatalogLanguage.text("Распознаём текст…", "Recognizing text…", "Розпізнаємо текст…"))
                        .font(.footnote)
                }.foregroundStyle(.secondary).padding(.bottom, 8)
            } else if problem {
                Text(verbatim: CatalogLanguage.text("Не удалось распознать текст.", "Text could not be recognized.", "Не вдалося розпізнати текст."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 8)
            }
        }
        .padding(.vertical, 8)
        .background { AppBackdrop().ignoresSafeArea() }
        .task(id: useFallback) {
            guard useFallback else { return }
            guard let image = page.image.cgImage else { reading = false; problem = true; return }
            // Vision fallback for older supported OS devices without Live Text.
            // Only the immutable, in-memory crop is processed by the worker.
            let worker = Task.detached(priority: .userInitiated) { () -> String? in
                guard !Task.isCancelled else { return nil }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                do {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    guard !Task.isCancelled else { return nil }
                    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                } catch { return nil }
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value },
                                                           onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            reading = false
            fallbackText = result
            problem = result?.isEmpty != false
        }
        .onDisappear { fallbackText = nil }
        .accessibilityAddTraits(.isModal)
    }
}

@MainActor
private struct SteelLiveTextImage: UIViewRepresentable {
    let image: UIImage
    let completed: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: image)
        view.backgroundColor = .clear
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.isUserInteractionEnabled = true
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let interaction = context.coordinator.interaction
        interaction.allowLongPressForDataDetectorsInTextMode = false
        interaction.preferredInteractionTypes = .textSelection
        view.addInteraction(interaction)
        context.coordinator.analyze(image, completed: completed)
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {}

    static func dismantleUIView(_ uiView: UIImageView, coordinator: Coordinator) {
        coordinator.cancel()
        uiView.removeInteraction(coordinator.interaction)
        uiView.image = nil
    }

    @MainActor final class Coordinator {
        let interaction = ImageAnalysisInteraction()
        private let analyzer = ImageAnalyzer()
        private var task: Task<Void, Never>?

        func analyze(_ image: UIImage, completed: @escaping (Bool) -> Void) {
            task = Task { [weak self] in
                guard let self else { return }
                do {
                    let result = try await self.analyzer.analyze(image, configuration: ImageAnalyzer.Configuration([.text]))
                    guard !Task.isCancelled else { return }
                    self.interaction.analysis = result
                    self.interaction.preferredInteractionTypes = .textSelection
                    completed(result.hasResults(for: .text))
                } catch {
                    if !Task.isCancelled { completed(false) }
                }
            }
        }

        func cancel() {
            task?.cancel()
            task = nil
            interaction.preferredInteractionTypes = []
            interaction.analysis = nil
        }
    }
}
