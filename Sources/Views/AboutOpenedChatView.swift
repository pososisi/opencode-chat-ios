import SwiftUI
import CoreMotion
import UIKit
import Combine

/// Only listens to motion while the About page is visible in the foreground.
private final class AboutIconMotion: ObservableObject {
    @Published private(set) var offset = CGSize.zero
    private let manager = CMMotionManager()
    private var reference: CMAcceleration?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        reference = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates()
    }

    func sample() {
        guard manager.isDeviceMotionActive, let gravity = manager.deviceMotion?.gravity else { return }
        guard let reference else {
            self.reference = gravity
            return
        }
        func bounded(_ value: Double) -> CGFloat {
            CGFloat(max(-1, min(1, value * 2.4)))
        }
        let x = bounded(gravity.x - reference.x)
        let y = bounded(gravity.y - reference.y)
        let next = CGSize(width: offset.width * 0.78 + x * 0.22,
                          height: offset.height * 0.78 + y * 0.22)
        if abs(next.width - offset.width) > 0.002 || abs(next.height - offset.height) > 0.002 {
            offset = next
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        reference = nil
        offset = .zero
    }

    deinit {
        manager.stopDeviceMotionUpdates()
    }
}

private struct AboutIconHero: View {
    let size: CGFloat
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var motion = AboutIconMotion()
    @State private var preview = AppIconVariant.standard.previewName
    @State private var visible = false
    @GestureState private var drag = CGSize.zero
    private let clock = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    private var tilt: CGSize {
        if reduceMotion { return .zero }
        if drag != .zero {
            return CGSize(width: max(-1, min(1, drag.width / 65)),
                          height: max(-1, min(1, -drag.height / 65)))
        }
        return motion.offset
    }

    private func refresh() {
        preview = AppIconVariant.allCases.first { $0.alternateName == UIApplication.shared.alternateIconName }?.previewName
            ?? AppIconVariant.standard.previewName
        if visible && phase == .active && !reduceMotion {
            motion.start()
        } else {
            motion.stop()
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
        let x = tilt.width
        let y = tilt.height
        ZStack {
            if !reduceTransparency {
                Ellipse()
                    .fill(AppTheme.actionGradient)
                    .frame(width: size * 0.98, height: size * 0.72)
                    .blur(radius: size * 0.24)
                    .opacity(0.36)
                    .offset(x: -x * 17, y: size * 0.20 + y * 10)
            }
            ZStack {
                // The dark edge below the face gives the icon physical depth.
                ForEach(0..<5) { layer in
                    shape.fill(Color.black.opacity(0.48))
                        .offset(y: CGFloat(5 - layer) * 1.2)
                }
                Image(preview)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(shape)
                    .overlay {
                        if !reduceTransparency {
                            shape.fill(
                                RadialGradient(colors: [.white.opacity(0.23), .clear],
                                               center: UnitPoint(x: 0.28 + x * 0.24, y: 0.24 - y * 0.24),
                                               startRadius: 0, endRadius: size * 0.76)
                            )
                            .blendMode(.screen)
                        }
                    }
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.05), .white.opacity(0.28)],
                                           startPoint: UnitPoint(x: 0.2 + x * 0.2, y: 0),
                                           endPoint: .bottomTrailing),
                            lineWidth: 1.1
                        )
                    }
            }
            .frame(width: size, height: size)
            .rotation3DEffect(.degrees(Double(-y) * 19), axis: (x: 1, y: 0, z: 0), perspective: 0.48)
            .rotation3DEffect(.degrees(Double(x) * 19), axis: (x: 0, y: 1, z: 0), perspective: 0.48)
            .shadow(color: .black.opacity(0.42), radius: 19, x: -x * 10, y: 12 + y * 7)
            .contentShape(shape)
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .updating($drag) { value, state, _ in
                        if !reduceMotion { state = value.translation }
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: tilt)
        }
        .frame(width: size + 44, height: size + 36)
        .onAppear { visible = true; refresh() }
        .onDisappear { visible = false; motion.stop() }
        .onChange(of: phase) { _ in refresh() }
        .onChange(of: reduceMotion) { _ in refresh() }
        .onReceive(clock) { _ in
            if visible && phase == .active && !reduceMotion { motion.sample() }
        }
        .accessibilityHidden(true)
    }
}

/// Same About screen for every engine, using the actual selected Home Screen icon.
struct AboutOpenedChatView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }

    private let repository = URL(string: "https://github.com/pososisi/opencode-chat-ios")!

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    private func introduction(size: CGFloat) -> some View {
        VStack(spacing: 9) {
            AboutIconHero(size: size)
            Text("Opened Chat")
                .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                .foregroundStyle(AppTheme.primaryInk)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: t("Версия", "Version", "Версія") + " " + Self.version)
                .font(.system(.caption, design: .monospaced).weight(.medium))
                .foregroundStyle(AppTheme.accentBright)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(AppTheme.cardBackground))
                .overlay(Capsule().strokeBorder(AppTheme.accent.opacity(0.25), lineWidth: 1))
            Text(verbatim: t("Твои идеи. Твой сервер.", "Your ideas. Your server.", "Твої ідеї. Твій сервер."))
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.primaryInk)
                .padding(.top, 5)
            Text(verbatim: t("Открытый вайбкодинг на iPhone.", "Open vibe coding on iPhone.", "Відкритий вайбкодинг на iPhone."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func feature(_ title: String, _ detail: String, symbol: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(AppTheme.actionGradient)
                .frame(width: 38, height: 38)
                .background(AppTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accentBright)
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private var features: some View {
        VStack(spacing: 0) {
            feature(t("Пять движков", "Five engines", "П’ять рушіїв"),
                    "OpenCode · Codex · Claude Code · Hermes · Ensemble", symbol: "cpu")
            Divider().overlay(AppTheme.glassStroke).padding(.leading, 63)
            feature(t("От замысла до сборки", "From idea to build", "Від ідеї до збірки"),
                    t("Workspace, терминал, GitHub и сборки.", "Workspace, terminal, GitHub and builds.", "Workspace, термінал, GitHub і збірки."),
                    symbol: "hammer")
            Divider().overlay(AppTheme.glassStroke).padding(.leading, 63)
            feature(t("Больше, чем чат", "More than a chat", "Більше, ніж чат"),
                    t("MCP, браузер, голос и медиа.", "MCP, browser, voice and media.", "MCP, браузер, голос і медіа."),
                    symbol: "sparkles")
        }
        .background {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .fill(AppTheme.cardBackground)
                .overlay {
                    RoundedRectangle(cornerRadius: 23, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [AppTheme.accentSecondary.opacity(0.38), AppTheme.accent.opacity(0.16)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing),
                                      lineWidth: 1)
                }
        }
    }

    private var footer: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Link(destination: repository) {
                    Label("GitHub", systemImage: "arrow.up.right.square")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.actionInk)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(AppTheme.actionGradient, in: Capsule())
                }
                ShareLink(item: repository) {
                    Label(t("Поделиться", "Share", "Поділитися"), systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(GlassPillBackground())
                }
            }
            Text(verbatim: t("Открытый проект · сторонние API могут быть платными.",
                             "Open project · third-party APIs may have separate costs.",
                             "Відкритий проєкт · сторонні API можуть оплачуватися окремо."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    var body: some View {
        let _ = paletteRevision
        GeometryReader { geometry in
            let compact = geometry.size.height < 640
            ScrollView {
                VStack(spacing: compact ? 15 : 22) {
                    introduction(size: compact ? 128 : 166)
                    features
                    footer
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 20)
                .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 22 : 12)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
        }
        .background(AppBackdrop())
        .navigationTitle(t("О приложении", "About", "Про застосунок"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
    }
}
