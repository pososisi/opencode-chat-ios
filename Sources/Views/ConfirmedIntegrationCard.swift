import SwiftUI
import CryptoKit

/// A standalone complete assistant marker is merely a proposal. Only a tap
/// and confirmation by the paired owner sends the actual signed API request.
struct ConfirmedToolRequest {
    let tool: String
    let arguments: CodexJSON
    let encoded: String

    private static let supported = Set(["opened_web_search", "opened_research_search",
                                         "opened_generate_image", "opened_design", "opened_browser", "opened_open_ui"])

    private static func fromLine(_ source: String) -> Self? {
        let line = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "[[opened-tool: "
        guard line.hasPrefix(prefix), line.hasSuffix("]]"), line.utf8.count < 18_000 else { return nil }
        let json = String(line.dropFirst(prefix.count).dropLast(2))
        guard let raw = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? CodexJSON,
              let tool = raw["tool"] as? String, supported.contains(tool),
              let args = raw["arguments"] as? CodexJSON,
              let data = try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys, .prettyPrinted]),
              let encoded = String(data: data, encoding: .utf8) else { return nil }
        return Self(tool: tool, arguments: args, encoded: encoded)
    }

    static func parse(_ text: String) -> Self? {
        text.components(separatedBy: .newlines).compactMap(fromLine).last
    }
    static func stripping(_ text: String) -> String {
        text.components(separatedBy: "\n").filter { fromLine($0) == nil }.joined(separator: "\n")
    }

    var title: String {
        switch tool {
        case "opened_web_search": return "Exa"
        case "opened_research_search", "opened_generate_image": return arguments["provider"] as? String ?? L10n.text("Инструмент агента")
        case "opened_design": return "Juice"
        case "opened_open_ui": return "Open UI"
        case "opened_browser": return "Steel"
        default: return L10n.text("Инструмент агента")
        }
    }

    var symbol: String {
        switch tool {
        case "opened_web_search", "opened_research_search": return "magnifyingglass"
        case "opened_generate_image": return "photo.badge.plus"
        case "opened_browser": return "safari"
        default: return "paintbrush.pointed"
        }
    }
}

struct ConfirmedIntegrationCard: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.openedPullRefreshRevision) private var pullRefreshRevision
    let request: ConfirmedToolRequest
    let folder: String
    let threadID: String
    let messageID: String
    let onUse: (String) -> Void
    @EnvironmentObject private var api: CodexGateway
    @State private var requestID = ""
    @State private var confirm = false
    @State private var busy = false
    @State private var state = ""
    @State private var result = ""
    @State private var resultExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var storageKey: String {
        let value = [api.serverAddress, api.engineID, threadID, messageID, request.tool, request.encoded].joined(separator: "\u{1f}")
        return "opened.confirmed-tool." + SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var cardStatus: ChatIntegrationStatus {
        if state == "ready" { return .complete }
        if state == "failed" || state == "error" { return .failed }
        if state == "loading" { return .running }
        if busy { return .checking }
        return requestID.isEmpty ? .confirmation : .checking
    }

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 10) {
            ChatIntegrationHeader(title: request.title, symbol: request.symbol, status: cardStatus)
            if requestID.isEmpty {
                ChatWordText(L10n.text("Инструмент ожидает подтверждения владельца."), field: "integration.description").font(.caption).foregroundStyle(.secondary)
            }
            if let prompt = (request.arguments["prompt"] ?? request.arguments["query"]) as? String {
                ChatWordText(prompt, field: "integration.prompt").font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let path = request.arguments["path"] as? String {
                Label(path, systemImage: "doc").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            DisclosureGroup("Параметры") {
                Text(verbatim: request.encoded).font(.caption.monospaced()).textSelection(.enabled)
            }.font(.caption)
            if requestID.isEmpty {
                Button("Подтвердить вызов") { confirm = true }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule).disabled(busy || folder.isEmpty || threadID.isEmpty)
            } else {
                if busy || state == "loading" {
                    ProgressView().controlSize(.small)
                }
                if !result.isEmpty {
                    ChatWordText(result, field: "integration.result").font(.caption).textSelection(.enabled)
                        .lineLimit(resultExpanded ? nil : 6)
                    if result.count > 240 {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                resultExpanded.toggle()
                            }
                        } label: {
                            Label(L10n.text(resultExpanded ? "Свернуть" : "Показать полностью"),
                                  systemImage: resultExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                        }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                    }
                }
                if state == "ready" {
                    Button("Передать результат агенту") { onUse(result) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .alert("Выполнить вызов интеграции?", isPresented: $confirm) {
            Button("Выполнить") { Task { await start() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            if request.tool == "opened_open_ui" {
                Text(verbatim: CatalogLanguage.text("Бесплатный поиск по открытому каталогу GitHub. Ключи не нужны, файлы проекта не изменяются.", "Free lookup in the public GitHub catalog. No API keys or project file changes.", "Безкоштовний пошук у відкритому каталозі GitHub. Ключі не потрібні, файли проєкту не змінюються."))
            } else {
                Text("Параметры выше будут отправлены выбранному API. Вызов может быть платным. Файл будет сохранён только внутри выбранного проекта.")
            }
        }
        .task {
            requestID = UserDefaults.standard.string(forKey: storageKey) ?? ""
            if !requestID.isEmpty { await poll() }
        }
        .onChange(of: pullRefreshRevision) { revision in
            if revision != nil && !busy && state != "ready" && !requestID.isEmpty { Task { await poll() } }
        }
    }

    @MainActor private func start() async {
        guard !busy, requestID.isEmpty else { return }
        requestID = UUID().uuidString
        // Save before sending to avoid silently repeating an uncertain paid request.
        UserDefaults.standard.set(requestID, forKey: storageKey)
        busy = true
        defer { busy = false }
        do {
            let response = try await api.call("integration/execute", [
                "requestID": requestID, "confirmed": true, "tool": request.tool, "arguments": request.arguments,
                "cwd": folder, "threadId": threadID
            ])
            apply(response)
        } catch {
            result = L10n.error(error)
            state = "unknown"
        }
        if state == "loading" { busy = false; await poll() }
    }

    @MainActor private func poll() async {
        guard !requestID.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            for _ in 0..<100 {
                let response = try await api.call("integration/actionStatus", ["requestID": requestID])
                apply(response)
                if state != "loading" { return }
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
        } catch {
            if !Task.isCancelled { result = L10n.error(error); state = "unknown" }
        }
    }

    private func apply(_ response: CodexJSON) {
        state = response["state"] as? String ?? "unknown"
        result = response["result"] as? String ?? ""
    }
}

/// Compact, shared row for an agent tool. The badge represents the actual
/// event or the submitted request, never a fabricated percentage.
enum ChatIntegrationStatus: String {
    case confirmation, running, complete, failed, checking

    var title: String {
        switch self {
        case .confirmation: return L10n.text("Подтвердить вызов")
        case .running: return L10n.text("В процессе")
        case .complete: return L10n.text("Готово")
        case .failed: return L10n.text("Ошибка")
        case .checking: return L10n.text("Проверить состояние")
        }
    }

    var color: Color {
        switch self {
        case .confirmation, .running: return AppTheme.accent
        case .complete: return AppTheme.success
        case .failed: return AppTheme.danger
        case .checking: return .secondary
        }
    }

    var icon: String {
        switch self {
        case .confirmation: return "hand.raised"
        case .running: return "clock"
        case .complete: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .checking: return "arrow.clockwise"
        }
    }
}

struct ChatIntegrationHeader: View {
    let title: String
    let symbol: String
    let status: ChatIntegrationStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(status.color)
                .frame(width: 38, height: 38)
                .background(status.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                ChatWordText(title, field: "integration.header." + title).font(.subheadline.weight(.semibold))
                Label(status.title, systemImage: status.icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(status.color)
            }
            Spacer(minLength: 0)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: status)
    }
}
