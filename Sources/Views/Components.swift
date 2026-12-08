import SwiftUI

struct ThinkingGlyph: View {
    var size: CGFloat = 22
    @State private var spin = false
    @State private var pulse = false

    var body: some View {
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
    let provider: ProviderInfo
    let onTap: () -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme

    private var activeLabel: String? {
        store.activeAPILabel(for: provider)
    }

    private var timeout: Date? {
        store.timeout(for: provider)
    }

    var body: some View {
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
                    Text(activeLabel == nil ? "Добавить ключ провайдера" : "API этого провайдера")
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

struct ProcessPill: View {
    let progress: SessionProgress
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 7) {
                Image(systemName: progress.state == .failed ? "exclamationmark.triangle.fill" : "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                Text(progress.state == .failed ? "Процесс · ошибка" : "Процесс · \(AppFormat.elapsed(progress.elapsed()))")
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
