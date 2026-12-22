import SwiftUI
import CryptoKit

/// A standalone complete assistant marker is merely a proposal. Only a tap
/// and confirmation by the paired owner sends the actual signed API request.
struct ConfirmedToolRequest {
    let tool: String
    let arguments: CodexJSON
    let encoded: String

    private static let supported = Set(["opened_web_search", "opened_research_search",
                                         "opened_generate_image", "opened_design"])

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
        default: return L10n.text("Инструмент агента")
        }
    }

    var symbol: String {
        switch tool {
        case "opened_web_search", "opened_research_search": return "magnifyingglass"
        case "opened_generate_image": return "photo.badge.plus"
        default: return "paintbrush.pointed"
        }
    }
}

struct ConfirmedIntegrationCard: View {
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

    private var storageKey: String {
        let value = [api.serverAddress, api.engineID, threadID, messageID, request.tool, request.encoded].joined(separator: "\u{1f}")
        return "opened.confirmed-tool." + SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(request.title, systemImage: request.symbol).font(.headline).foregroundStyle(AppTheme.accent)
            Text("Инструмент ожидает подтверждения владельца.").font(.caption).foregroundStyle(.secondary)
            if let prompt = (request.arguments["prompt"] ?? request.arguments["query"]) as? String {
                Text(verbatim: prompt).font(.subheadline)
            }
            if let path = request.arguments["path"] as? String {
                Label(path, systemImage: "doc").font(.caption.monospaced())
            }
            DisclosureGroup("Параметры") {
                Text(verbatim: request.encoded).font(.caption.monospaced()).textSelection(.enabled)
            }.font(.caption)
            if requestID.isEmpty {
                Button("Подтвердить вызов") { confirm = true }
                    .buttonStyle(.borderedProminent).disabled(busy || folder.isEmpty || threadID.isEmpty)
            } else {
                if busy || state == "loading" { ProgressView().controlSize(.small) }
                if !result.isEmpty {
                    Text(verbatim: result).font(.caption).textSelection(.enabled).lineLimit(12)
                }
                if state == "ready" {
                    Button("Передать результат агенту") { onUse(result) }.buttonStyle(.bordered)
                } else if !busy {
                    Button("Проверить состояние") { Task { await poll() } }
                }
            }
        }
        .padding(14).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .confirmationDialog("Выполнить вызов интеграции?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Выполнить") { Task { await start() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Параметры выше будут отправлены выбранному API. Вызов может быть платным. Файл будет сохранён только внутри выбранного проекта.")
        }
        .task {
            requestID = UserDefaults.standard.string(forKey: storageKey) ?? ""
            if !requestID.isEmpty { await poll() }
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
