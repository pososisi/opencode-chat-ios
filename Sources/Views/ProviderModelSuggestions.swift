import SwiftUI

struct ProviderModelSuggestions: View {
    let baseURL: String
    let key: String
    let mode: ProviderModelProtocol
    @Binding var models: String
    var selectionLimit: Int? = nil
    var codexRules = false

    @State private var found: [String] = []
    @State private var search = ""
    @State private var status: String?
    @State private var loading = false
    @State private var usedAuthorization = false
    @State private var generation = UUID()
    @State private var lookup: Task<Void, Never>?

    private var endpoint: URL? {
        guard !codexRules || ProviderModelDiscovery.isCodexAddress(baseURL) else { return nil }
        return ProviderModelDiscovery.endpoint(baseURL, mode: mode)
    }
    private var chosen: [String] { ProviderModelDiscovery.ids(in: models) }
    private var visible: [String] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return found.filter {
            (secret.isEmpty || !$0.contains(secret)) && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))
        }
    }
    private var source: String { baseURL + "\n" + mode.rawValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(CatalogLanguage.text("Модели провайдера", "Provider models", "Моделі провайдера"))
                    .font(.subheadline.weight(.medium))
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button {
                    load(authorized: true)
                } label: {
                    Label(CatalogLanguage.text("Загрузить", "Load", "Завантажити"), systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(endpoint == nil || loading)
            }
            if let status {
                Text(verbatim: status).font(.caption).foregroundStyle(.secondary)
            }
            if !found.isEmpty {
                if found.count > 5 {
                    TextField(CatalogLanguage.text("Поиск модели", "Search models", "Пошук моделі"), text: $search)
                        .font(.caption)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible, id: \.self) { id in
                            Button {
                                models = ProviderModelDiscovery.append(id, to: models, limit: selectionLimit)
                            } label: {
                                HStack {
                                    Text(verbatim: id)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Image(systemName: chosen.contains(id) ? "checkmark.circle.fill" : "plus.circle")
                                        .font(.subheadline)
                                        .foregroundStyle(AppTheme.accent)
                                }
                                .frame(minHeight: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(chosen.contains(id) || (selectionLimit.map { $0 > 1 && chosen.count >= $0 } ?? false))
                            Divider()
                        }
                    }
                }
                .frame(height: CGFloat(min(max(visible.count, 1), 4)) * 37)
                Text(verbatim: "\(found.count) " + CatalogLanguage.text("найдено", "found", "знайдено"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .task(id: source) {
            reset()
            guard endpoint != nil else { return }
            let autoReceipt = generation
            do { try await Task.sleep(nanoseconds: 800_000_000) } catch { return }
            guard !Task.isCancelled, generation == autoReceipt, lookup == nil else { return }
            load(authorized: false)
        }
        .onChange(of: key) { _ in
            if usedAuthorization { reset() }
        }
        .onDisappear { reset() }
    }

    @MainActor private func reset() {
        generation = UUID()
        lookup?.cancel()
        lookup = nil
        found = []
        search = ""
        status = nil
        loading = false
        usedAuthorization = false
    }

    @MainActor private func load(authorized: Bool) {
        guard endpoint != nil else { return }
        lookup?.cancel()
        let receipt = UUID()
        generation = receipt
        let address = baseURL
        let auth = authorized ? key.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let protocolMode = mode
        usedAuthorization = !auth.isEmpty
        loading = true
        status = nil
        found = []
        search = ""
        lookup = Task { @MainActor in
            defer {
                if generation == receipt { loading = false; lookup = nil }
            }
            do {
                let result = try await ProviderModelCatalogClient.fetch(baseURL: address, key: auth, mode: protocolMode)
                guard generation == receipt, !Task.isCancelled else { return }
                found = codexRules ? result.filter(ProviderModelDiscovery.isCodexModel) : result
                if found.isEmpty {
                    status = CatalogLanguage.text("Список пуст. Введите ID вручную.", "No models found. Enter an ID manually.", "Список порожній. Введіть ID вручну.")
                }
            } catch {
                guard generation == receipt, !Task.isCancelled else { return }
                if let discoveryError = error as? ProviderModelDiscoveryError, case .http(let code) = discoveryError {
                    if !authorized && [401, 403].contains(code) {
                        status = CatalogLanguage.text("Введите API-ключ и нажмите «Загрузить».", "Enter your API key and tap Load.", "Введіть API-ключ і натисніть «Завантажити».")
                    } else {
                        status = "HTTP \(code). " + CatalogLanguage.text("Можно ввести ID вручную.", "You can enter an ID manually.", "Можна ввести ID вручну.")
                    }
                } else {
                    status = CatalogLanguage.text("Не удалось загрузить список. Можно ввести ID вручную.", "Could not load models. You can enter an ID manually.", "Не вдалося завантажити список. Можна ввести ID вручну.")
                }
            }
        }
    }
}
