import SwiftUI
import UIKit

enum AppHaptics {
    static func light() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
    }

    static func medium() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }
}

struct ThinkingGlyph: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var size: CGFloat = 22
    @State private var spin = false
    @State private var pulse = false

    var body: some View {
        let _ = paletteRevision
        ZStack {
            Circle()
                .stroke(
                    AngularGradient(
                        colors: [
                            AppTheme.working.opacity(0.15),
                            AppTheme.working,
                            AppTheme.workingWarm,
                            AppTheme.working.opacity(0.15)
                        ],
                        center: .center
                    ),
                    lineWidth: max(1.8, size * 0.1)
                )
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 2.2).repeatForever(autoreverses: false), value: spin)

            Circle()
                .trim(from: 0, to: 0.22)
                .stroke(AppTheme.workingWarm, style: StrokeStyle(lineWidth: max(1.8, size * 0.1), lineCap: .round))
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 1.4).repeatForever(autoreverses: false), value: spin)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [AppTheme.working, AppTheme.workingWarm],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size * 0.28, height: size * 0.28)
                .scaleEffect(pulse ? 1.25 : 0.82)
                .opacity(pulse ? 0.95 : 0.6)
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        }
        .frame(width: size, height: size)
        .onAppear {
            spin = true
            pulse = true
        }
        .accessibilityHidden(true)
    }
}

struct APITimeoutBadge: View {
    let until: Date
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { context in
            let remaining = until.timeIntervalSince(context.date)
            if remaining > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "hourglass")
                        .font(.system(size: compact ? 9 : 10, weight: .semibold))
                    Text(AppFormat.countdown(remaining))
                        .font(.system(size: compact ? 10 : 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(remaining < 60 ? AppTheme.danger : AppTheme.warning)
                .padding(.horizontal, compact ? 5 : 7)
                .padding(.vertical, compact ? 2 : 3)
                .background(
                    Capsule(style: .continuous)
                        .fill((remaining < 60 ? AppTheme.danger : AppTheme.warning).opacity(0.13))
                )
                .accessibilityLabel("Сброс лимита через \(AppFormat.countdown(remaining))")
            }
        }
    }
}

struct ProviderAPIRow: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let provider: ProviderInfo
    let onTap: () -> Void

    @EnvironmentObject private var store: AppStore

    private var activeLabel: String? {
        store.activeAPILabel(for: provider)
    }

    private var timeout: Date? {
        store.timeout(for: provider)
    }

    var body: some View {
        let _ = paletteRevision
        Button(action: onTap) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(AppTheme.accent.opacity(0.12))
                    Image(systemName: "key.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(activeLabel ?? "API не выбран")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(activeLabel == nil ? Color.secondary : Color.primary)
                        .lineLimit(1)
                    Text(LocalizedStringKey(activeLabel == nil ? "Добавить ключ провайдера" : "API этого провайдера"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                if let timeout {
                    APITimeoutBadge(until: timeout, compact: true)
                }

                Text("Выбрать")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppTheme.accent.opacity(0.7))
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ConnectionPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let quality: ConnectionQuality
    var latency: Int?
    var history: [Int] = []
    var checkedAt: Date?
    var compact = false
    @State private var pulseExpansion = 1.0

    private var color: Color {
        switch quality {
        case .excellent:
            return Color(red: 0.16, green: 0.80, blue: 0.42)
        case .good:
            return Color(red: 0.48, green: 0.82, blue: 0.24)
        case .fair:
            return Color(red: 0.95, green: 0.72, blue: 0.16)
        case .poor:
            return Color(red: 0.96, green: 0.42, blue: 0.14)
        case .offline:
            return Color(red: 0.93, green: 0.21, blue: 0.25)
        case .unknown:
            return Color.secondary
        }
    }

    private var points: [ConnectionTrace.Point] {
        ConnectionTrace.points(history: history, latest: latency,
                               reachable: quality != .offline && quality != .unknown)
    }

    private func position(_ point: ConnectionTrace.Point, size: CGSize) -> CGPoint {
        let inset: CGFloat = compact ? 4 : 5
        return CGPoint(x: inset + CGFloat(point.x) * max(0, size.width - 2 * inset),
                       y: inset + CGFloat(point.y) * max(0, size.height - 2 * inset))
    }

    var body: some View {
        let trace = points
        Canvas { canvas, size in
            let background = Path(roundedRect: CGRect(origin: .zero, size: size),
                                  cornerRadius: size.height / 2)
            canvas.fill(background, with: .color(color.opacity(0.10)))
            if let last = trace.last {
                if trace.count > 1 {
                    var line = Path()
                    for (index, point) in trace.enumerated() {
                        let p = position(point, size: size)
                        if index == 0 { line.move(to: p) }
                        else { line.addLine(to: p) }
                    }
                    let lineWidth: CGFloat = compact ? 1.6 : 2
                    // The old glow and capsule silhouette remain, but every
                    // vertex now corresponds to an actual round-trip reading.
                    canvas.drawLayer { layer in
                        layer.addFilter(.blur(radius: compact ? 2.4 : 3.4))
                        layer.stroke(line, with: .color(color.opacity(0.65)),
                                     style: StrokeStyle(lineWidth: lineWidth * 2.2, lineCap: .round, lineJoin: .round))
                    }
                    canvas.stroke(line, with: .color(color),
                                  style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
                let dotRadius: CGFloat = compact ? 2.2 : 2.8
                let p = position(last, size: size)
                let dot = Path(ellipseIn: CGRect(x: p.x - dotRadius, y: p.y - dotRadius,
                                               width: dotRadius * 2, height: dotRadius * 2))
                canvas.fill(dot, with: .color(color))
            } else {
                // No measured signal: show an unmistakably inactive dash,
                // never a moving dot, wobble or generated waveform.
                var empty = Path()
                empty.move(to: CGPoint(x: 5, y: size.height / 2))
                empty.addLine(to: CGPoint(x: max(5, size.width - 5), y: size.height / 2))
                canvas.stroke(empty, with: .color(color.opacity(0.45)),
                              style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2, 3]))
            }
        }
        .overlay {
            // A single brief ring confirms that a real fresh sample arrived,
            // including equal RTTs. No perpetual display-link/TimelineView.
            if !reduceMotion, let last = trace.last {
                GeometryReader { geometry in
                    Circle().stroke(color, lineWidth: 1)
                        .frame(width: compact ? 6 : 8, height: compact ? 6 : 8)
                        .scaleEffect(1 + CGFloat(pulseExpansion) * 1.5)
                        .opacity(0.75 * (1 - pulseExpansion))
                        .position(position(last, size: geometry.size))
                }
                .allowsHitTesting(false)
            }
        }
        .frame(width: compact ? 38 : 56, height: compact ? 24 : 32)
        .task(id: checkedAt) {
            // Don't replay the pulse when reopening settings with old data.
            var reset = Transaction(animation: nil)
            reset.disablesAnimations = true
            guard !reduceMotion, !trace.isEmpty, let checkedAt,
                  abs(Date().timeIntervalSince(checkedAt)) < 1 else {
                withTransaction(reset) { pulseExpansion = 1 }
                return
            }
            withTransaction(reset) { pulseExpansion = 0 }
            do { try await Task.sleep(nanoseconds: 20_000_000) }
            catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.45)) { pulseExpansion = 1 }
        }
        .accessibilityHidden(true)
    }
}

struct ProcessPill: View {
    let progress: SessionProgress
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 7) {
                Image(systemName: progress.state == .failed ? "exclamationmark.triangle.fill" : "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                Text(verbatim: progress.state == .failed ? L10n.text("Процесс · ошибка")
                    : L10n.text("Процесс") + (progress.timingKnown ? " · " + AppFormat.elapsed(progress.elapsed()) : ""))
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundStyle(progress.state == .failed ? AppTheme.warning : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(AppTheme.cardBackground.opacity(0.75))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(AppTheme.glassStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Открыть сводку процесса")
    }
}
