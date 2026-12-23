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
    var compact = false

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

    private var amplitude: CGFloat {
        switch quality {
        case .excellent:
            return 1
        case .good:
            return 0.78
        case .fair:
            return 0.52
        case .poor:
            return 0.3
        case .offline:
            return 0.05
        case .unknown:
            return 0.12
        }
    }

    private var speed: Double {
        switch quality {
        case .excellent, .good:
            return 3.2
        case .fair:
            return 2.4
        case .poor:
            return 1.6
        case .offline:
            return 0.35
        case .unknown:
            return 1.2
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || quality == .offline || quality == .unknown)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate

            Canvas { canvas, size in
                let mid = Double(size.height) / 2
                let maxAmplitude = Double(size.height) * 0.34 * Double(amplitude)
                let isFlat = quality == .offline || quality == .unknown
                let width = Double(size.width)

                let background = Path(
                    roundedRect: CGRect(origin: .zero, size: size),
                    cornerRadius: size.height / 2
                )
                canvas.fill(background, with: .color(color.opacity(0.10)))

                var path = Path()
                var lastPoint = CGPoint(x: 0, y: CGFloat(mid))
                var position: Double = 0

                while position <= width {
                    let progress = position / max(1, width)
                    let envelope = sin(progress * .pi)
                    let y: Double

                    if isFlat {
                        let wobble = sin(progress * .pi * 6 + phase * 2.2) * 0.5
                        y = mid + wobble * (quality == .unknown ? 1.6 : 0.7)
                    } else {
                        let primary = sin(progress * .pi * 5 - phase * speed)
                        let secondary = sin(progress * .pi * 11 + phase * speed * 0.55) * 0.32
                        let noise = sin(progress * .pi * 23 - phase * speed * 1.4) * 0.08
                        let value = primary + secondary + noise
                        y = mid + value * maxAmplitude * envelope
                    }

                    let point = CGPoint(x: CGFloat(position), y: CGFloat(y))
                    if position == 0 {
                        path.move(to: point)
                    } else {
                        path.addLine(to: point)
                    }
                    lastPoint = point
                    position += compact ? 1 : 1.2
                }

                let lineWidth: CGFloat = compact ? 1.6 : 2

                canvas.drawLayer { layer in
                    layer.addFilter(.blur(radius: compact ? 2.4 : 3.4))
                    layer.stroke(
                        path,
                        with: .color(color.opacity(isFlat ? 0.45 : 0.8)),
                        style: StrokeStyle(lineWidth: lineWidth * 2.2, lineCap: .round, lineJoin: .round)
                    )
                }

                canvas.stroke(
                    path,
                    with: .linearGradient(
                        Gradient(colors: [color.opacity(0.25), color, color.opacity(0.35)]),
                        startPoint: CGPoint(x: 0, y: CGFloat(mid)),
                        endPoint: CGPoint(x: size.width, y: CGFloat(mid))
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )

                let pulse = 0.5 + 0.5 * sin(phase * 2.4)
                let dotRadius: CGFloat = (compact ? 2.2 : 2.8) + CGFloat(pulse) * (compact ? 0.6 : 0.9)
                let dot = Path(
                    ellipseIn: CGRect(
                        x: lastPoint.x - dotRadius,
                        y: lastPoint.y - dotRadius,
                        width: dotRadius * 2,
                        height: dotRadius * 2
                    )
                )
                canvas.drawLayer { layer in
                    layer.addFilter(.blur(radius: 3))
                    layer.fill(dot, with: .color(color.opacity(0.9)))
                }
                canvas.fill(dot, with: .color(color))
            }
        }
        .frame(
            width: compact ? 38 : 56,
            height: compact ? 24 : 32
        )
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
