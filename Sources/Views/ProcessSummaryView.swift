import SwiftUI
import Combine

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
        case .target: return CatalogLanguage.text("Файлы", "Files", "Файли")
        case .request: return CatalogLanguage.text("Запрос", "Input", "Запит")
        case .response: return CatalogLanguage.text("Результат", "Output", "Результат")
        case .error: return CatalogLanguage.text("Ошибка", "Error", "Помилка")
        case .exitCode: return CatalogLanguage.text("Ошибка", "Error", "Помилка")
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

    static func actions(_ progress: SessionProgress) -> [SessionProgress.Step] {
        progress.steps.filter { step in
            // Old archives may still contain the former dialogue rows.
            step.kind != .request && step.kind != .answer &&
            step.title != "Сообщение о ходе работы"
        }
    }

    static func actionLabels(_ steps: [SessionProgress.Step]) -> [String] {
        var seen = Set<String>()
        return steps.map(\.title).filter { seen.insert($0).inserted }
    }

    static func fields(_ step: SessionProgress.Step) -> [ProcessTrace.Field] {
        var seen = Set<ProcessTrace.Field>()
        let evidence = step.evidence
        let tool = evidence.first { $0.kind == .tool }?.value ?? ""
        let shell = ProcessActionKind.named(tool) == .terminal || step.title == "Команда терминала"
        return evidence.compactMap { field -> ProcessTrace.Field? in
            // Keep only useful evidence. Working directory/exit code/tool ID
            // are not independent cards. Nonzero exits still affect status.
            if [.tool, .exitCode, .model, .resultSize].contains(field.kind) { return nil }
            var item = field
            if field.kind == .target {
                if shell { return nil }
                let hasRequest = evidence.contains { $0.kind == .request }
                if evidence.contains(where: { $0.kind == .request && $0.value == field.value }) { return nil }
                let fileAction = ["doc.text.magnifyingglass", "square.and.pencil", "folder"].contains(step.icon)
                if !fileAction {
                    if hasRequest { return nil }
                    item = ProcessTrace.Field(kind: .request, value: field.value)
                }
            }
            return seen.insert(item).inserted ? item : nil
        }
    }

    static func preview(_ step: SessionProgress.Step) -> String? {
        let visible = fields(step)
        return ProcessTrace.preview(visible)
    }

    static func toolName(_ step: SessionProgress.Step) -> String? {
        guard ["Инструмент", "MCP-инструмент", "Инструмент завершён", "Работаю с инструментом"].contains(step.title)
        else { return nil }
        return step.evidence.first { $0.kind == .tool }?.value
    }

}

// Native Hermes tool approvals are distinct from permission to launch the agent.
struct HermesPendingApproval: Equatable {
    let turnID: String
    let requestID: String
    let message: String
    let canApprove: Bool
    let canDeny: Bool
}

struct HermesApprovalCard: View {
    let approval: HermesPendingApproval
    var onDecision: (HermesPendingApproval, Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(CatalogLanguage.text("Ожидается подтверждение действия", "Tool approval required", "Потрібне підтвердження дії"),
                  systemImage: "exclamationmark.shield")
                .font(.headline).foregroundStyle(AppTheme.warning)
            Text(verbatim: approval.message)
                .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            if approval.canApprove || approval.canDeny {
                HStack {
                    if approval.canDeny {
                        Button(CatalogLanguage.text("Отклонить", "Deny", "Відхилити"), role: .destructive) {
                            onDecision(approval, false)
                        }.buttonStyle(.bordered)
                    }
                    if approval.canApprove {
                        Button(CatalogLanguage.text("Разрешить один раз", "Allow once", "Дозволити один раз")) {
                            onDecision(approval, true)
                        }.buttonStyle(.borderedProminent)
                    }
                }
            } else {
                Text(verbatim: CatalogLanguage.text("Сервер не передал запрос целиком. Остановите процесс.", "The server did not expose a complete request. Stop the run.", "Сервер не передав повний запит. Зупиніть процес."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).processCard()
    }
}

// A presented navigation destination can keep its initial value even after the
// parent refreshes. Share a live reference so the open detail reflects polling.
private final class ProcessDetailSource: ObservableObject {
    @Published var progress: SessionProgress?
    @Published var approval: HermesPendingApproval?
}

struct ProcessSummaryView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.dismiss) private var dismiss
    let progress: SessionProgress?
    var onStop: (() -> Void)? = nil
    var loadingDetails = false
    var approval: HermesPendingApproval? = nil
    var onApproval: ((HermesPendingApproval, Bool) -> Void)? = nil
    @StateObject private var detailSource = ProcessDetailSource()

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            Group {
                if let progress {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            overview(progress)
                            if let approval, let onApproval {
                                HermesApprovalCard(approval: approval, onDecision: onApproval)
                            }
                            if loadingDetails {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(verbatim: CatalogLanguage.text("Загружаем детали процесса…", "Loading action details…", "Завантажуємо деталі дії…"))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).padding(10).processCard()
                            }
                            actionTimeline(progress)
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
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) } }
                ToolbarItem(placement: .confirmationAction) {
                    if progress?.isRunning == true, let onStop { Button("Остановить", role: .destructive, action: onStop) }
                }
            }
        }
        .onAppear {
            detailSource.progress = progress
            detailSource.approval = approval
        }
        .onChange(of: progress) { next in detailSource.progress = next }
        .onChange(of: approval) { next in detailSource.approval = next }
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
                        ProcessStepDetailView(initialStep: step, source: detailSource, onApproval: onApproval, onStop: onStop)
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
                } else if let tool = ProcessSummaryPresentation.toolName(step) {
                    Text(verbatim: tool).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 4).padding(.bottom, last ? 0 : 12)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).padding(.top, 10)
        }
        .padding(.horizontal, 14).padding(.bottom, last ? 14 : 0)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct ProcessStepDetailView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let initialStep: SessionProgress.Step
    @ObservedObject var source: ProcessDetailSource
    var onApproval: ((HermesPendingApproval, Bool) -> Void)?
    var onStop: (() -> Void)?
    private var step: SessionProgress.Step {
        if let current = source.progress?.steps.first(where: { $0.id == initialStep.id }) { return current }
        var fallback = initialStep
        if source.progress?.isRunning == false && fallback.reportedOutcome == .running { fallback.outcome = .unknown }
        return fallback
    }

    private var fields: [ProcessTrace.Field] { ProcessSummaryPresentation.fields(step) }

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
                        if let tool = ProcessSummaryPresentation.toolName(step) {
                            Text(verbatim: tool).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }.padding(14).processCard()

                if let approval = source.approval, let onApproval {
                    HermesApprovalCard(approval: approval, onDecision: onApproval)
                }
                if step.reportedOutcome == .running, let onStop {
                    Button(role: .destructive, action: onStop) {
                        Label("Остановить", systemImage: "stop.circle")
                    }.buttonStyle(.bordered)
                }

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
    }

    private func fieldCard(_ field: ProcessTrace.Field) -> some View {
        let code = field.kind.monospace || (step.kind == .tool && [.request, .response, .error].contains(field.kind))
        return VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: field.kind == .request &&
                ProcessActionKind.named(step.evidence.first { $0.kind == .tool }?.value ?? "") == .terminal
                ? CatalogLanguage.text("Команда", "Command", "Команда")
                : ProcessSummaryPresentation.label(field.kind))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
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
                                let actions = ProcessSummaryPresentation.actions(progress)
                                let labels = ProcessSummaryPresentation.actionLabels(actions)
                                Text(verbatim: labels.isEmpty
                                     ? CatalogLanguage.text("Без отдельных действий", "No separate actions", "Без окремих дій")
                                     : labels.prefix(3).map { L10n.text($0) }.joined(separator: " · "))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.primaryInk).lineLimit(2)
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
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) } }
            }
        }
    }
}
