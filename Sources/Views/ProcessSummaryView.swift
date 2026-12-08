import SwiftUI

struct ProcessSummaryView: View {
    let sessionID: String

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var progress: SessionProgress? {
        store.progress(for: sessionID)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let progress {
                    content(progress)
                } else {
                    ContentUnavailableViewCompat(
                        title: "Нет данных",
                        subtitle: "Сводка появится, когда OpenCode начнёт отвечать."
                    )
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Сводка процессов")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    if progress?.isRunning == true {
                        Button("Остановить", role: .destructive) {
                            Task { @MainActor in
                                await store.interrupt(sessionID: sessionID)
                            }
                        }
                    }
                }
            }
        }
    }

    private func content(_ progress: SessionProgress) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                header(progress)
                metrics(progress)
                steps(progress)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
    }

    private func header(_ progress: SessionProgress) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [AppTheme.working.opacity(0.18), AppTheme.workingWarm.opacity(0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    ThinkingGlyph(size: 26)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 4) {
                    Text(progress.phase)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    Text(progress.detail ?? statusDetail(progress))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Text(statusTitle(progress))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor(progress))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(statusColor(progress).opacity(0.12)))
            }

            TimelineView(.periodic(from: Date(), by: 1)) { context in
                HStack(spacing: 8) {
                    Image(systemName: "timer")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(AppFormat.elapsed(progress.elapsed(at: context.date)))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    Text(progress.isRunning ? "выполняется" : "затрачено")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(AppTheme.glassStroke, lineWidth: 1)
        )
    }

    private func metrics(_ progress: SessionProgress) -> some View {
        HStack(spacing: 10) {
            metric(
                icon: "wrench.and.screwdriver",
                value: "\(progress.toolCount)",
                title: "инструментов",
                tint: AppTheme.working
            )
            metric(
                icon: "brain.head.profile",
                value: "\(progress.reasoningCount)",
                title: "размышлений",
                tint: AppTheme.workingWarm
            )
            metric(
                icon: "textformat",
                value: "\(progress.answerCharacters)",
                title: "символов",
                tint: AppTheme.success
            )
        }
    }

    private func metric(icon: String, value: String, title: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AppTheme.glassStroke, lineWidth: 1)
        )
    }

    private func steps(_ progress: SessionProgress) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Сводка процессов")
                    .font(.headline)
                Spacer()
                if progress.isRunning {
                    ThinkingGlyph(size: 16)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if progress.steps.isEmpty {
                Text("Пока нет шагов.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 16)
            } else {
                ForEach(Array(progress.steps.enumerated()), id: \.element.id) { index, step in
                    stepRow(step, isLast: index == progress.steps.count - 1)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(AppTheme.glassStroke, lineWidth: 1)
        )
    }

    private func stepRow(_ step: SessionProgress.Step, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(stepColor(step).opacity(0.13))
                    Image(systemName: step.isFailed ? "exclamationmark" : step.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(stepColor(step))
                }
                .frame(width: 28, height: 28)

                if !isLast {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.16))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 3)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(step.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(step.isFailed ? AppTheme.warning : .primary)
                    Spacer(minLength: 4)
                    if step.isRunning {
                        ProgressView()
                            .controlSize(.small)
                    } else if step.isFailed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.warning)
                    }
                }

                if let subtitle = step.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let startedAt = step.startedAt {
                    Text(timeText(startedAt, finishedAt: step.finishedAt))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.bottom, isLast ? 2 : 14)
        }
        .padding(.horizontal, 14)
    }

    private func timeText(_ start: Date, finishedAt: Date?) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm:ss"
        let startText = formatter.string(from: start)

        if let finishedAt {
            let seconds = max(0, Int(finishedAt.timeIntervalSince(start).rounded()))
            if seconds < 1 {
                return startText
            }
            return "\(startText) · \(AppFormat.elapsed(TimeInterval(seconds)))"
        }
        return "\(startText) · сейчас"
    }

    private func stepColor(_ step: SessionProgress.Step) -> Color {
        if step.isFailed { return AppTheme.warning }
        if step.isRunning { return AppTheme.working }
        switch step.kind {
        case .tool:
            return AppTheme.accent
        case .reasoning:
            return AppTheme.workingWarm
        case .answer:
            return AppTheme.success
        case .request:
            return Color.secondary
        }
    }

    private func statusTitle(_ progress: SessionProgress) -> String {
        switch progress.state {
        case .running:
            return "Выполняется"
        case .finished:
            return "Готово"
        case .failed:
            return "Ошибка"
        case .interrupted:
            return "Остановлено"
        }
    }

    private func statusColor(_ progress: SessionProgress) -> Color {
        switch progress.state {
        case .running:
            return AppTheme.working
        case .finished:
            return AppTheme.success
        case .failed:
            return AppTheme.warning
        case .interrupted:
            return Color.secondary
        }
    }

    private func statusDetail(_ progress: SessionProgress) -> String {
        switch progress.state {
        case .running:
            return "OpenCode работает над ответом"
        case .finished:
            return "Ответ получен"
        case .failed:
            return progress.errorText ?? "Не удалось получить ответ"
        case .interrupted:
            return "Генерация остановлена"
        }
    }
}

private struct ContentUnavailableViewCompat: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
