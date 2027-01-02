import SwiftUI
import UIKit

struct RootView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @ObservedObject private var engines = EngineRegistry.shared

    var body: some View {
        let _ = paletteRevision
        Group {
            if let profile = engines.activeProfile {
                EngineWorkspace(profile: profile).id(profile.id)
            } else {
                ServicePicker()
            }
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .sheet(isPresented: $engines.adding) { ServicePicker(isAdding: true) }
        .task {
            CodemagicStore.shared.startMonitoring()
            GitHubStore.shared.startMonitoring()
        }
    }

    /// The tab bar follows the Juice direction: glass chrome, accent selected
    /// item, quiet gray for the rest. Called from `init` so the appearance is
    /// in place before the bar is built.
    static func applyTabBarAppearance() {
        // Preserve native Liquid Glass iOS 26 rendering; set only its inactive tint.
        UITabBar.appearance().unselectedItemTintColor = UIColor(AppTheme.inactiveTab)
        if #available(iOS 26.0, *) { return }
        let accent = UIColor(AppTheme.accent)
        let normal = UIColor(AppTheme.inactiveTab)

        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
        appearance.shadowColor = UIColor(AppTheme.glassStroke)

        for layout in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance
        ] {
            layout.selected.iconColor = accent
            layout.selected.titleTextAttributes = [.foregroundColor: accent]
            layout.normal.iconColor = normal
            layout.normal.titleTextAttributes = [.foregroundColor: normal]
        }

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

}

@MainActor
private struct EngineWorkspace: View {
    let profile: EngineProfile
    @StateObject private var store: AppStore
    @StateObject private var gateway: CodexGateway
    @ObservedObject private var engines = EngineRegistry.shared
    private let autoBackup = AutomaticCloudBackup.shared
    @AppStorage("opened.cloud.autosave.enabled.v1") private var autoBackupEnabled = false
    @Environment(\.scenePhase) private var phase
    @State private var backupScheduled = false
    @State private var connecting = false
    @State private var opened = false
    @State private var connectionError: String?
    @State private var showClaudeAPIForm = false
    @State private var claudeAPIKey = ""

    init(profile: EngineProfile) {
        self.profile = profile
        _store = StateObject(wrappedValue: Self.makeStore(profile))
        _gateway = StateObject(wrappedValue: CodexGateway(profileScope: profile.storageScope, diagnosticsProfileID: profile.id))

    }

    private static func makeStore(_ profile: EngineProfile) -> AppStore {
        let credentials = EngineRegistry.shared.credentials(for: profile.id)
        let connection = profile.kind.usesOpenCode ? credentials.map {
            OpenCodeConnection(baseURL: $0.address, password: $0.secret)
        } : nil
        return AppStore(initialConnection: connection, persistLegacy: false, storageScope: profile.storageScope, diagnosticsProfileID: profile.id, isOpenCodeFree: profile.kind == .openCodeFree)
    }

    private struct Lifecycle: Equatable {
        let active: Bool
        let retry: UUID
    }

    private var canConnect: Bool {
        phase == .active && !engines.adding && engines.activeProfile?.id == profile.id
    }

    private var canMonitorConnection: Bool {
        canConnect && !connecting && (profile.kind.usesOpenCode ? opened : gateway.ready)
    }

    var body: some View {
        ZStack {
            if profile.kind.usesOpenCode && opened {
                OpenCodeTabs()
            } else if !profile.kind.usesOpenCode && gateway.ready {
                CodexTabs { engines.remove(profile.id) }.environmentObject(gateway)
            } else {
                startup
            }
        }
        .sheet(isPresented: $gateway.claudeAccountLoginPresented) {
            ClaudeAccountLoginView(api: gateway, route: .standalone) {
                guard try await gateway.check() else { throw GatewayError("Claude account sign-in is not confirmed") }
            }
        }
        .environmentObject(store)
        .task(id: Lifecycle(active: canConnect, retry: engines.retryGeneration)) {
            store.setNetworkActive(canConnect)
            gateway.setNetworkActive(canConnect)
            guard canConnect else {
                engines.clearMeasurement(for: profile.id)
                backupScheduled = false
                autoBackup.disconnect(profileID: profile.id)
                return
            }
            await connect()
        }
        .task(id: canMonitorConnection) {
            guard canMonitorConnection else { return }
            await monitorConnection()
        }
        .onDisappear {
            engines.clearMeasurement(for: profile.id)
            autoBackup.disconnect(profileID: profile.id)
            store.setNetworkActive(false)
            gateway.setNetworkActive(false)
        }
        .onChange(of: autoBackupEnabled) { enabled in
            if enabled { backupScheduled = false; scheduleBackupOnce() }
        }
        .onReceive(store.connectionTelemetry.$sample) { sample in
            guard profile.kind.usesOpenCode, canConnect else { return }
            engines.measure(sample, for: profile.id)
            if opened, sample.quality == .offline, engines.wakeStatus != .offline {
                backupScheduled = false
                autoBackup.disconnect(profileID: profile.id)
                engines.report(.offline, for: profile.id)
            } else if opened, sample.quality != .offline, engines.wakeStatus == .offline {
                engines.report(.idle, for: profile.id)
                if !connecting {
                    Task { @MainActor in scheduleBackupOnce() }
                }
            }
        }
        .onChange(of: gateway.ready) { ready in
            guard canConnect, !profile.kind.usesOpenCode, ready, gateway.reachable, !connecting else { return }
            engines.report(.idle, for: profile.id)
            XtoolImportCoordinator.shared.reconnect(host: profile.kind.usesOpenCode ? .openCode : .codex(gateway), store: store)
            scheduleBackupOnce()
        }
        .onChange(of: gateway.reachable) { reachable in
            guard canConnect, !profile.kind.usesOpenCode else { return }
            if reachable, !gateway.ready { engines.report(.connecting, for: profile.id) }
            if reachable, gateway.ready, engines.wakeStatus == .offline {
                if engines.measurements[profile.id]?.quality == .offline {
                    engines.measure(.unknown, latency: nil, for: profile.id)
                }
                engines.report(.idle, for: profile.id)
                if !connecting { scheduleBackupOnce() }
            }
            if !reachable, gateway.ready, engines.wakeStatus != .pinging {
                backupScheduled = false
                autoBackup.disconnect(profileID: profile.id)
                engines.measure(.offline, latency: nil, for: profile.id)
                engines.report(.offline, for: profile.id)
            }
        }
        .onChange(of: store.busySessions) { sessions in
            guard engines.activeProfile?.id == profile.id else { return }
            LiveWork.set("opencode.chat", kind: .chat, count: sessions.count)
        }
    }

    private var startup: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 6) {
                        EngineWakeBanner()
                    }
                        .padding(.vertical, 2)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    if let connectionError {
                        Text(verbatim: connectionError).font(.footnote).foregroundStyle(.secondary)
                            .listRowBackground(AppTheme.cardBackground)
                    }
                    if profile.kind == .claude && (connectionError != nil || (!gateway.ready && !connecting && gateway.claudeAPIKeySupported)) {
                        if showClaudeAPIForm {
                            ClaudeAPIKeyField(key: $claudeAPIKey)
                        }
                        Button(ClaudeAPIKeyField.loginTitle) {
                            if !showClaudeAPIForm { showClaudeAPIForm = true; return }
                            gateway.error = nil
                            gateway.run {
                                guard let credentials = engines.credentials(for: profile.id) else { throw GatewayError("Saved key is missing") }
                                try await gateway.connect(credentials.address, credentials.secret, engine: "claude", rememberLegacy: false, claudeAPIKey: claudeAPIKey)
                                claudeAPIKey = ""; showClaudeAPIForm = false; connectionError = nil
                            }
                        }.disabled(connecting || gateway.busy || (showClaudeAPIForm && claudeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                        if let error = gateway.error { Text(verbatim: L10n.diagnostic(error)).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if profile.kind == .claude && !gateway.ready && gateway.claudeAccountLoginSupported {
                        Button(CatalogLanguage.text("Войти через аккаунт Claude", "Sign in with Claude account", "Увійти через акаунт Claude")) {
                            gateway.presentClaudeAccountLogin()
                        }.disabled(connecting || gateway.busy)
                    }
                    if !gateway.code.isEmpty {
                        Text(verbatim: gateway.code).font(.title.monospaced())
                        Link("Ввести код в ChatGPT", destination: URL(string: "https://auth.openai.com/codex/device")!)
                        Button("Проверить вход") {
                            gateway.run {
                                guard try await gateway.check() else { throw GatewayError("Вход ещё не завершён") }
                                engines.report(.idle, for: profile.id)
                                scheduleBackupOnce()
                            }
                        }
                    }
                }
                if engines.wakeStatus == .offline || !gateway.code.isEmpty || (profile.kind == .claude && !gateway.ready && !connecting) {
                    Section { EngineConnectionRows() }
                }
            }
            .settingsSurface()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { WorkspaceBrandHeader() }
            }
        }
    }

    /// One lightweight heartbeat for the selected, foreground workspace only.
    /// Never refresh the settings list, wake another profile, or retry in a tight loop.
    private func monitorConnection() async {
        var delay = ConnectionProbePolicy.interval
        while canMonitorConnection, !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard canMonitorConnection, !Task.isCancelled else { return }
            if profile.kind.usesOpenCode {
                let result = await store.ping()
                guard canMonitorConnection, !Task.isCancelled else { return }
                // A skipped in-flight sample is not a failure.
                delay = result == false ? ConnectionProbePolicy.failureInterval : ConnectionProbePolicy.interval
                if store.connectionQuality != .offline && !store.busySessions.isEmpty {
                    LiveWork.set("opencode.chat", kind: .chat, count: store.busySessions.count)
                }
                scheduleBackupOnce()
            } else {
                do {
                    let latency = try await gateway.probeLatency()
                    guard canMonitorConnection, !Task.isCancelled else { return }
                    if gateway.presenceUnavailable {
                        engines.measure(.unknown, latency: nil, for: profile.id)
                        delay = ConnectionProbePolicy.failureInterval
                        continue
                    }
                    delay = ConnectionProbePolicy.interval
                    guard let latency else { continue }
                    let quality: ConnectionQuality = latency < 300 ? .excellent : latency < 700 ? .good : latency < 1400 ? .fair : .poor
                    engines.measure(quality, latency: latency, for: profile.id)
                    if engines.wakeStatus == .offline {
                        engines.report(.idle, for: profile.id)
                    }
                    scheduleBackupOnce()
                } catch is CancellationError {
                    // Explicit retry or lifecycle change superseded this probe.
                    guard canMonitorConnection, !Task.isCancelled else { return }
                } catch {
                    guard canMonitorConnection, !Task.isCancelled else { return }
                    delay = ConnectionProbePolicy.failureInterval
                    backupScheduled = false
                    autoBackup.disconnect(profileID: profile.id)
                    engines.report(.offline, for: profile.id)
                }
            }
        }
    }

    private func scheduleBackupOnce() {
        guard canConnect, !backupScheduled,
              engines.wakeStatus == .idle else { return }
        if profile.kind.usesOpenCode {
            guard opened, store.connectionQuality != .offline else { return }
        } else {
            guard gateway.ready, gateway.reachable else { return }
        }
        backupScheduled = autoBackup.schedule(profile: profile, store: store, api: profile.kind.usesOpenCode ? nil : gateway)
    }

    private func connect() async {
        guard canConnect, !Task.isCancelled else { return }
        connecting = true
        defer { connecting = false }
        connectionError = nil
        engines.report(.pinging, for: profile.id)
        do {
            guard let credentials = engines.credentials(for: profile.id) else {
                throw GatewayError(CatalogLanguage.text("Нет сохранённого ключа", "Saved key is missing", "Немає збереженого ключа"))
            }
            if profile.kind.usesOpenCode {
                let reachable = await store.wakeForUse()
                guard canConnect, !Task.isCancelled else { return }
                guard reachable else { throw OpenCodeError.unreachable }
                // A retry may clear the registry while the store still has an
                // identical sample. Restore the actual measurement on wake.
                engines.measure(store.connectionTelemetry.sample, for: profile.id)
                if profile.kind == .openCodeFree {
                    engines.report(.settingUpOmniRoute, for: profile.id)
                    await store.ensureManagedOmniRoute()
                    guard canConnect, !Task.isCancelled else { return }
                }
                if !opened {
                    engines.report(.loading, for: profile.id)
                    await store.refreshAll()
                    guard canConnect, !Task.isCancelled else { return }
                    guard store.didLoadInitialWorkspace else { throw OpenCodeError.unreachable }
                    opened = true
                }
            } else {
                if !gateway.ready {
                    if profile.kind == .claude && gateway.claudeAccountLoginPresented && gateway.claudeAccountLoginSupported {
                        engines.report(.connecting, for: profile.id); return
                    }
                    try await gateway.connect(credentials.address, credentials.secret, engine: profile.kind.rawValue, rememberLegacy: false)
                    guard canConnect, !Task.isCancelled else { return }
                    if !gateway.ready { engines.report(.connecting, for: profile.id); return }
                }
                let latency = try await gateway.measureLatency()
                guard canConnect, !Task.isCancelled else { return }
                if let latency {
                    let quality: ConnectionQuality = latency < 300 ? .excellent : latency < 700 ? .good : latency < 1400 ? .fair : .poor
                    engines.measure(quality, latency: latency, for: profile.id)
                } else if gateway.presenceUnavailable || engines.measurements[profile.id] == nil {
                    engines.measure(.unknown, latency: nil, for: profile.id)
                }
            }
            engines.report(.idle, for: profile.id)
            scheduleBackupOnce()
        } catch {
            guard canConnect, !Task.isCancelled else { return }
            backupScheduled = false
            autoBackup.disconnect(profileID: profile.id)
            connectionError = L10n.error(error)
            engines.measure(.offline, latency: nil, for: profile.id)
            engines.report(.offline, for: profile.id)
        }
    }
}

struct OpenCodeTabs: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var router = AppRouter.shared


    var body: some View {
        Group {
                WorkspaceAwareTabView(selection: tabSelection) {
                    ChatsView()
                } workspace: {
                    WorkspaceSections {
                        FilesTabView(embedsNavigation: false)
                    } terminal: {
                        TerminalTabView(embedsNavigation: false)
                    }
                } settings: {
                    SettingsView()
                }
                .tint(AppTheme.accent)
                .foregroundStyle(AppTheme.primaryInk)
                .onAppear {
                    RootView.applyTabBarAppearance()
                }
                .onChange(of: theme.revision) { _ in
                    RootView.applyTabBarAppearance()
                }
                .alert("Ошибка", isPresented: errorBinding) {
                    Button("OK") {
                        store.clearError()
                    }
                } message: {
                    Text(verbatim: L10n.diagnostic(store.errorMessage ?? ""))
                }
        }
        .background { AppBackdrop().ignoresSafeArea() }
    }

    private var tabSelection: Binding<Int> {
        Binding(
            get: { router.selectedTab },
            set: { newValue in
                router.selectedTab = newValue
            }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { newValue in
                if !newValue {
                    store.clearError()
                }
            }
        )
    }
}

/// Leave the native tab bar and navigation geometry entirely in place.
/// Only opacity changes, without a delayed offset or clipping safe areas.
struct TabContentFade: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let selection: Int

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || selection == index ? 1 : 0.9)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selection)
            .background { AppBackdrop().ignoresSafeArea() }
    }
}
