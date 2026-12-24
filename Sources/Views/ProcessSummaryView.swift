import SwiftUI
import UIKit

// Expandable action timeline based on the layout principles of AI Elements
// Tool/Task and LangSmith trajectory views. Rendering is local SwiftUI.
private enum ProcessSummaryPresentation {
    static func status(_ progress: SessionProgress) -> String {
        if progress.outcomeKnown == false { return CatalogLanguage.text("Итог не сообщён", "Outcome unavailable", "Підсумок невідомий") }
        switch progress.state {
        case .running: return CatalogLanguage.text("В работе", "In progress", "У роботі")
        case .finished: return CatalogLanguage.text("Ответ получен", "Response received", "Відповідь отримано")
        case .failed: return CatalogLanguage.text("Ошибка", "Error", "Помилка")
        case .interrupted: return CatalogLanguage.text("Остановлено", "Stopped", "Зупинено")
        }
    }

    static func color(_ progress: SessionProgress) -> Color {
        if progress.outcomeKnown == false { return .secondary }
        switch progress.state {
        case .running: return AppTheme.working
        case .finished: return AppTheme.success
        case .failed: return AppTheme.warning
        case .interrupted: return .secondary
        }
    }

    static func icon(_ progress: SessionProgress) -> String {
        if progress.outcomeKnown == false { return "questionmark.circle" }
        switch progress.state {
        case .running: return "bolt.horizontal"
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .interrupted: return "stop.circle.fill"
        }
    }

    static func status(_ step: SessionProgress.Step) -> String {
        switch step.reportedOutcome {
        case .running: return CatalogLanguage.text("В работе", "Running", "У роботі")
        case .completed: return CatalogLanguage.text("Готово", "Done", "Готово")
        case .failed: return CatalogLanguage.text("Ошибка", "Error", "Помилка")
        case .interrupted: return CatalogLanguage.text("Остановлено", "Stopped", "Зупинено")
        case .unknown: return CatalogLanguage.text("Нет статуса", "Status unavailable", "Немає статусу")
        }
    }

    static func color(_ step: SessionProgress.Step) -> Color {
        switch step.reportedOutcome {
        case .running: return AppTheme.working
        case .completed: return AppTheme.success
        case .failed: return AppTheme.warning
        case .interrupted, .unknown: return .secondary
        }
    }

    static func label(_ kind: ProcessTrace.FieldKind) -> String {
        switch kind {
        case .tool: return CatalogLanguage.text("Инструмент", "Tool", "Інструмент")
        case .model: return CatalogLanguage.text("Модель", "Model", "Модель")
        case .target: return CatalogLanguage.text("Цель действия", "Target", "Ціль дії")
        case .request: return CatalogLanguage.text("Запрос", "Input", "Запит")
        case .response: return CatalogLanguage.text("Результат", "Output", "Результат")
        case .error: return CatalogLanguage.text("Ошибка", "Error", "Помилка")
        case .exitCode: return CatalogLanguage.text("Код выхода", "Exit code", "Код виходу")
        case .plan: return CatalogLanguage.text("План", "Plan", "План")
        case .summary: return CatalogLanguage.text("Сводка модели", "Model summary", "Стислий висновок моделі")
        case .attachments: return CatalogLanguage.text("Вложения", "Attachments", "Вкладення")
        case .agent: return CatalogLanguage.text("Агент / сервер", "Agent / server", "Агент / сервер")
        case .resultSize: return CatalogLanguage.text("Символов в результате", "Output characters", "Символів у результаті")
        case .changeCount: return CatalogLanguage.text("Изменённых файлов", "Changed files", "Змінених файлів")
        case .status: return CatalogLanguage.text("Попытка", "Attempt", "Спроба")
        case .tokens: return CatalogLanguage.text("Токены", "Tokens", "Токени")
        case .diff: return CatalogLanguage.text("Фрагмент изменений", "Change preview", "Фрагмент змін")
        }
    }

    static func request(_ progress: SessionProgress) -> SessionProgress.Step? { progress.steps.first { $0.kind == .request } }
    static func response(_ progress: SessionProgress) -> SessionProgress.Step? { progress.steps.last { $0.kind == .answer } }

    static func actions(_ progress: SessionProgress) -> [SessionProgress.Step] {
        let finalID = response(progress)?.id
        return progress.steps.filter { step in
            if step.kind == .request || step.id == finalID { return false }
            // An undisclosed reasoning block is not a reportable action.
            if step.kind == .reasoning && step.evidence.isEmpty && !step.isRunning { return false }
            return true
        }
    }

    static func preview(_ step: SessionProgress.Step?) -> String? {
        guard let step else { return nil }
        return ProcessTrace.preview(step.evidence) ?? step.subtitle
    }
}

struct ProcessSummaryView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.dismiss) private var dismiss
    let progress: SessionProgress?
    var onStop: (() -> Void)? = nil
    var loadingDetails = false

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            Group {
                if let progress {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            overview(progress)
                            if loadingDetails {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(verbatim: CatalogLanguage.text("Загружаем детали процесса…", "Loading action details…", "Завантажуємо деталі дії…"))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).padding(10).processCard()
                            }
                            if let request = ProcessSummaryPresentation.request(progress),
                               let preview = ProcessSummaryPresentation.preview(request) {
                                evidenceCard(request, heading: CatalogLanguage.text("Задача", "Task", "Завдання"), preview: preview)
                            }
                            actionTimeline(progress)
                            if let answer = ProcessSummaryPresentation.response(progress),
                               let preview = ProcessSummaryPresentation.preview(answer) {
                                evidenceCard(answer, heading: CatalogLanguage.text("Ответ агента", "Agent response", "Відповідь агента"), preview: preview)
                            }
                        }
                        .padding(16)
                        .padding(.bottom, 20)
                    }
                    .scrollIndicators(.hidden)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "list.bullet.rectangle").font(.system(size: 32)).foregroundStyle(.secondary)
                        Text("Нет данных").font(.headline)
                        Text(verbatim: CatalogLanguage.text("Действия появятся, когда сервер начнёт передавать результаты.", "Actions appear when the server reports them.", "Дії з’являться, коли сервер почне передавати результати."))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background { AppBackdrop().ignoresSafeArea() }
            .navigationTitle(Text("Сводка процессов"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if progress?.isRunning == true, let onStop { Button("Остановить", role: .destructive, action: onStop) }
                }
            }
        }
    }

    private func overview(_ progress: SessionProgress) -> some View {
        let color = ProcessSummaryPresentation.color(progress)
        let tools = progress.steps.filter { $0.kind == .tool }
        let completed = tools.filter { $0.reportedOutcome == .completed }.count
        let failed = tools.filter { $0.reportedOutcome == .failed }.count
        let files = tools.flatMap(\.evidence).filter { $0.kind == .changeCount }.compactMap { Int($0.value) }.reduce(0, +)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle().fill(color.opacity(0.15))
                    if progress.isRunning { ThinkingGlyph(size: 27) }
                    else {
                        Image(systemName: ProcessSummaryPresentation.icon(progress))
                            .font(.system(size: 24, weight: .semibold)).foregroundStyle(color)
                    }
                }.frame(width: 46, height: 46).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: ProcessSummaryPresentation.status(progress))
                        .font(.title3.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                    if let model = progress.reportedModel {
                        Text(verbatim: model).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    } else if progress.isRunning {
                        Text(verbatim: L10n.text(progress.phase)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            if !tools.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        metric(String(tools.count), CatalogLanguage.text("вызовов", "calls", "викликів"), "wrench.and.screwdriver", AppTheme.accent)
                        if completed > 0 { metric(String(completed), CatalogLanguage.text("завершено", "done", "завершено"), "checkmark", AppTheme.success) }
                        if failed > 0 { metric(String(failed), CatalogLanguage.text("с ошибкой", "errors", "з помилкою"), "exclamationmark.triangle", AppTheme.warning) }
                        if files > 0 { metric(String(files), CatalogLanguage.text("изменений файлов", "file changes", "змін файлів"), "doc.badge.gearshape", AppTheme.accent) }
                    }
                }.scrollIndicators(.hidden)
            }
        }.padding(16).processCard()
    }

    private func metric(_ value: String, _ label: String, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(color)
            Text(value).font(.caption.weight(.bold)).monospacedDigit()
            Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
        }.padding(.horizontal, 9).padding(.vertical, 8)
            .background(color.opacity(0.09), in: Capsule())
    }

    private func evidenceCard(_ step: SessionProgress.Step, heading: String, preview: String) -> some View {
        NavigationLink {
            ProcessStepDetailView(step: step)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(verbatim: heading).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                Text(verbatim: preview).font(.body).foregroundStyle(AppTheme.primaryInk).lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(14).processCard()
        }.buttonStyle(.plain)
    }

    private func actionTimeline(_ progress: SessionProgress) -> some View {
        let actions = ProcessSummaryPresentation.actions(progress)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: CatalogLanguage.text("Действия агента", "Agent actions", "Дії агента"))
                    .font(.headline).foregroundStyle(AppTheme.primaryInk)
                Spacer()
                if !actions.isEmpty { Text(String(actions.count)).font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.secondary) }
            }.padding(14)

            if actions.isEmpty {
                Text(verbatim: progress.isRunning
                     ? CatalogLanguage.text("Ожидаем действия от сервера.", "Waiting for actions from the server.", "Очікуємо дій від сервера.")
                     : CatalogLanguage.text("Сервер не передал отдельных действий для этого ответа.", "The server reported no separate actions for this response.", "Сервер не передав окремих дій для цієї відповіді."))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 16)
            } else {
                ForEach(Array(actions.enumerated()), id: \.element.id) { index, step in
                    NavigationLink {
                        ProcessStepDetailView(step: step)
                    } label: {
                        actionRow(step, last: index == actions.count - 1)
                    }.buttonStyle(.plain)
                }
            }
        }.processCard()
    }

    private func actionRow(_ step: SessionProgress.Step, last: Bool) -> some View {
        let color = ProcessSummaryPresentation.color(step)
        return HStack(alignment: .top, spacing: 11) {
            VStack(spacing: 3) {
                ZStack {
                    Circle().fill(color.opacity(0.12))
                    if step.reportedOutcome == .running { ProgressView().controlSize(.mini).tint(color) }
                    else { Image(systemName: step.isFailed ? "exclamationmark" : step.icon).font(.caption.weight(.semibold)).foregroundStyle(color) }
                }.frame(width: 32, height: 32)
                if !last { Rectangle().fill(AppTheme.glassStroke).frame(width: 1.5).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: L10n.text(step.title)).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                    Spacer(minLength: 3)
                    Text(verbatim: ProcessSummaryPresentation.status(step)).font(.caption2.weight(.medium)).foregroundStyle(color)
                }
                if let preview = ProcessSummaryPresentation.preview(step) {
                    Text(verbatim: preview).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                } else if let tool = step.evidence.first(where: { $0.kind == .tool }) {
                    Text(verbatim: tool.value).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 4).padding(.bottom, last ? 0 : 12)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).padding(.top, 10)
        }
        .padding(.horizontal, 14).padding(.bottom, last ? 14 : 0)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ProcessStepDetailView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let step: SessionProgress.Step

    private var fields: [ProcessTrace.Field] {
        // De-duplicate matching native and adapter fields without removing the
        // original order or constructing an imaginary result.
        var seen = Set<ProcessTrace.Field>()
        return step.evidence.filter { seen.insert($0).inserted }
    }

    private var copyText: String {
        fields.map { ProcessSummaryPresentation.label($0.kind) + ":\n" + $0.value }.joined(separator: "\n\n")
    }

    var body: some View {
        let _ = paletteRevision
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    let tint = ProcessSummaryPresentation.color(step)
                    ZStack {
                        Circle().fill(tint.opacity(0.14))
                        Image(systemName: step.isFailed ? "exclamationmark.triangle" : step.icon)
                            .font(.system(size: 19, weight: .semibold)).foregroundStyle(tint)
                    }.frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: L10n.text(step.title)).font(.headline).foregroundStyle(AppTheme.primaryInk)
                        Text(verbatim: ProcessSummaryPresentation.status(step)).font(.footnote.weight(.medium)).foregroundStyle(tint)
                    }
                    Spacer(minLength: 0)
                }.padding(14).processCard()

                if fields.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: CatalogLanguage.text("Подробности недоступны", "Details unavailable", "Подробиці недоступні"))
                            .font(.headline)
                        Text(verbatim: step.kind == .reasoning
                             ? CatalogLanguage.text("Движок не предоставил публичную сводку анализа.", "The engine did not expose a reasoning summary.", "Рушій не надав публічної сводки аналізу.")
                             : CatalogLanguage.text("Старые или ограниченные серверы передают только вид действия и его состояние.", "Older or limited servers report only the action and its state.", "Старі або обмежені сервери передають лише вид дії та її стан."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14).processCard()
                } else {
                    ForEach(fields) { field in
                        fieldCard(field)
                    }
                }
            }.padding(16)
        }
        .scrollIndicators(.hidden)
        .background { AppBackdrop().ignoresSafeArea() }
        .navigationTitle(Text(verbatim: CatalogLanguage.text("Детали действия", "Action details", "Деталі дії")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !copyText.isEmpty {
                    Button { UIPasteboard.general.string = copyText } label: { Image(systemName: "doc.on.doc") }
                        .accessibilityLabel("Скопировать")
                }
            }
        }
    }

    private func fieldCard(_ field: ProcessTrace.Field) -> some View {
        let code = field.kind.monospace || (step.kind == .tool && [.request, .response, .error].contains(field.kind))
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(verbatim: ProcessSummaryPresentation.label(field.kind)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = field.value
                } label: {
                    Image(systemName: "doc.on.doc").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("Скопировать")
            }
            Text(verbatim: field.value)
                .font(code ? .system(.subheadline, design: .monospaced) : .body)
                .foregroundStyle(field.kind == .error ? AppTheme.warning : AppTheme.primaryInk)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(code ? 10 : 0)
                .background {
                    if code { RoundedRectangle(cornerRadius: 10).fill(AppTheme.cardBackground) }
                }
        }.padding(14).processCard()
    }
}

private extension View {
    func processCard() -> some View {
        self.background(
            RoundedRectangle(cornerRadius: 19, style: .continuous).fill(AppTheme.cardBackground)
        ).overlay(
            RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(AppTheme.glassStroke, lineWidth: 1)
        )
    }
}

struct ProcessHistoryMenu: View {
    let history: [SessionProgress]
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if history.isEmpty { Text("Нет данных").foregroundStyle(.secondary) }
                ForEach(Array(history.reversed())) { progress in
                    Button {
                        onSelect(progress.id)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: ProcessSummaryPresentation.icon(progress))
                                .font(.title3).foregroundStyle(ProcessSummaryPresentation.color(progress))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: ProcessSummaryPresentation.preview(ProcessSummaryPresentation.request(progress))
                                     ?? ProcessSummaryPresentation.status(progress))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.primaryInk).lineLimit(2)
                                if let preview = ProcessSummaryPresentation.preview(ProcessSummaryPresentation.response(progress)) {
                                    Text(verbatim: preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                HStack(spacing: 9) {
                                    Text(verbatim: ProcessSummaryPresentation.status(progress))
                                        .foregroundStyle(ProcessSummaryPresentation.color(progress))
                                    if progress.toolCount > 0 {
                                        Label(String(progress.toolCount), systemImage: "wrench.and.screwdriver")
                                    }
                                    if let model = progress.reportedModel { Text(verbatim: model).lineLimit(1) }
                                }.font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        }.padding(.vertical, 5)
                    }.buttonStyle(.plain).listRowBackground(AppTheme.cardBackground)
                }
            }
            .settingsSurface()
            .navigationTitle(Text(verbatim: L10n.text("История процессов")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
        }
    }
}
