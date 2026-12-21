import SwiftUI

struct CodexUsage: Decodable {
    let windows: [CodexWindow]
}

struct CodexWindow: Decodable, Identifiable {
    let id: String
    let bucket: String
    let name: String
    let remaining: Double
    let minutes: Int?
    let reset: TimeInterval?

    var resetsAt: Date? { reset.map { Date(timeIntervalSince1970: $0) } }
    var expired: Bool { resetsAt.map { $0 <= Date() } ?? false }
    var value: String { "\(Int(remaining.rounded(.down)))%" }
    var period: String {
        guard let minutes, minutes > 0 else {
            return id.hasSuffix(":primary") ? "Основной" : "Дополнительный"
        }
        if minutes == 10080 { return "Неделя" }
        if minutes % 1440 == 0 { return "\(minutes / 1440) дн." }
        if minutes % 60 == 0 { return "\(minutes / 60) ч" }
        return "\(minutes) мин"
    }
    var tint: Color { remaining <= 10 ? .red : AppTheme.accent }
}

private let usagePage = URL(string: "https://chatgpt.com/codex/settings/usage")!

struct CodexQuotaButton: View {
    let cloud: Bool
    @EnvironmentObject private var api: CodexGateway
    @State private var show = false

    var body: some View {
        if cloud {
            Link(destination: usagePage) {
                Image(systemName: "gauge").frame(width: 38, height: 38)
                    .background(ChromeCircleBackground(diameter: 38))
            }.accessibilityLabel("Лимиты на сайте ChatGPT")
        } else {
            Button { show = true } label: {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    HStack(spacing: 5) {
                        Image(systemName: "gauge")
                        if let quota = api.windows.first(where: { $0.bucket == "codex" }), !quota.expired,
                           api.limitsError == nil {
                            Text(quota.value).monospacedDigit().foregroundStyle(quota.tint)
                        } else if api.limitsLoading { ProgressView().controlSize(.small) }
                    }
                    .font(.subheadline.bold()).padding(.horizontal, 10).frame(height: 38)
                    .background(GlassPillBackground())
                }
            }.accessibilityHint("Остаток основного лимита. Открыть все периоды")
            .sheet(isPresented: $show) {
                NavigationStack {
                    CodexLimitsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Готово") { show = false }
                            }
                        }
                }.presentationDetents([.medium, .large])
            }
        }
    }
}

struct CodexLimitsView: View {
    @EnvironmentObject private var api: CodexGateway
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Осталось").font(.title2.bold())
                    Spacer()
                    if api.limitsLoading { ProgressView() }
                    else if api.supportsLimits {
                        Button { Task { await api.loadLimits(force: true) } } label: {
                            Image(systemName: "arrow.clockwise").frame(width: 40, height: 40)
                                .background(ChromeCircleBackground(diameter: 40))
                        }.accessibilityLabel("Обновить")
                    }
                }
                if !api.supportsLimits {
                    Text("Для счётчика перезапустите сервер через установщик из билда 64 или новее. Сохраните папку привязки.")
                } else if let error = api.limitsError {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                } else if api.windows.isEmpty && !api.limitsLoading {
                    Text("Codex не вернул данные о лимитах для этого аккаунта.")
                }
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    VStack(spacing: 12) {
                        ForEach(api.windows) { window in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(window.name + " · " + window.period).font(.headline)
                                    Spacer()
                                    Text(window.expired ? "—" : window.value)
                                        .font(.title3.bold().monospacedDigit())
                                }
                                if window.expired {
                                    Text("Период закончился. Обновите данные.").font(.footnote)
                                } else {
                                    ProgressView(value: window.remaining, total: 100).tint(window.tint)
                                    if let reset = window.resetsAt {
                                        Text("Сброс \(reset.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }.padding(16).background(JuiceCardBackground())
                        }
                    }
                }
                if let date = api.limitsUpdated {
                    Text("Данные на \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Периоды учитываются отдельно. Стоимость запроса зависит от модели и объёма работы.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link("Открыть лимиты в ChatGPT", destination: usagePage)
            }.padding(18)
        }
        .background(AppBackdrop()).navigationTitle("Лимиты Codex").navigationBarTitleDisplayMode(.inline)
        .task { await api.loadLimits() }
        .refreshable { await api.loadLimits(force: true) }
    }
}
