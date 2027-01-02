import SwiftUI
import UIKit

struct IntegrationActivation: Equatable {
    var configured: Bool
    var enabled: Bool
    var connected: Bool? = nil
    static let unavailable = Self(configured: false, enabled: false)
}

enum IntegrationBrand {
    // The matching monochrome paths are from the CC0 Simple Icons collection.
    // Unavailable logos use distinct SF Symbols instead of invented brand marks.
    private static let assets: [(String, String, UInt32)] = [
        ("brave", "brave", 0xFB542B), ("perplexity", "perplexity", 0x20808D),
        ("cloudflare", "cloudflare", 0xF38020), ("deepgram", "deepgram", 0x10D4A2),
        ("codemagic", "codemagic", 0x005ABF), ("gemini", "googlegemini", 0x6688EE), ("google gemini", "googlegemini", 0x6688EE),
        ("openrouter", "openrouter", 0x7769C9), ("github", "github", 0x646B79),
        ("gitlab", "gitlab", 0xFC6D26), ("gmail", "gmail", 0xEA4335),
        ("google drive", "googledrive", 0x34A853), ("google", "google", 0x4285F4),
        ("figma", "figma", 0xF24E1E), ("notion", "notion", 0x646B79),
        ("discord", "discord", 0x5865F2), ("dropbox", "dropbox", 0x0061FF),
        ("atlassian", "atlassian", 0x0052CC), ("jira", "jira", 0x0052CC),
        ("linear", "linear", 0x5E6AD2), ("trello", "trello", 0x0079BF)
    ]

    private static let atlasIndex = ["brand-atlassian": 0, "brand-brave": 1, "brand-cloudflare": 2,
        "brand-codemagic": 3, "brand-deepgram": 4, "brand-discord": 5, "brand-dropbox": 6,
        "brand-figma": 7, "brand-github": 8, "brand-gitlab": 9, "brand-gmail": 10, "brand-google": 11,
        "brand-googledrive": 12, "brand-googlegemini": 13, "brand-jira": 14, "brand-linear": 15,
        "brand-notion": 16, "brand-openrouter": 17, "brand-perplexity": 18, "brand-trello": 19]
    private static let logoImages: [String: UIImage] = {
        guard let atlas = UIImage(named: "brand-atlas")?.cgImage else { return [:] }
        return atlasIndex.reduce(into: [:]) { result, item in
            if let logo = atlas.cropping(to: CGRect(x: CGFloat((item.value % 5) * 192), y: CGFloat((item.value / 5) * 192), width: 192, height: 192)) {
                result[item.key] = UIImage(cgImage: logo)
            }
        }
    }()

    static func logo(_ asset: String) -> UIImage? { logoImages[asset] }

    static func asset(_ name: String) -> (String, Color)? {
        let normalized = name.lowercased().replacingOccurrences(of: "-", with: " ")
        guard let item = assets.first(where: { normalized == $0.0 || normalized.hasPrefix($0.0 + " ") }) else { return nil }
        return ("brand-" + item.1, color(item.2))
    }

    static func fallback(_ name: String) -> Color? {
        let value = name.lowercased()
        let palette: [(String, UInt32)] = [
            ("openai", 0x10A37F), ("groq", 0xF55036), ("speechmatics", 0x7358F0),
            ("exa", 0x4864FD), ("tavily", 0x0FAF9E), ("firecrawl", 0xF97316), ("steel", 0x6C7BFF),
            ("stability", 0x9F58D6), ("recraft", 0x0D9D74), ("juice", 0xE45A9B),
            ("xtool", 0xF05138), ("telegram", 0x26A5E4)
        ]
        return palette.first(where: { value == $0.0 || value.hasPrefix($0.0 + " ") }).map { color($0.1) }
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }
}

/// A success event is issued by an explicit, completed action only; never by
/// loading an existing configuration or showing a catalog badge.
struct IntegrationConfirmation: Equatable {
    enum Kind: Equatable {
        case verified, connected, enabled, authorized

        var title: String {
            switch self {
            case .verified: return CatalogLanguage.text("Ключ проверен", "Key verified", "Ключ перевірено")
            case .connected: return CatalogLanguage.text("Подключено", "Connected", "Підключено")
            case .enabled: return CatalogLanguage.text("Включено", "Enabled", "Увімкнено")
            case .authorized: return CatalogLanguage.text("Доступ подтверждён", "Access verified", "Доступ підтверджено")
            }
        }
    }

    let id = UUID()
    let createdAt = Date()
    let kind: Kind
}

/// One bounded, decorative pulse around the service icon; existing actions
/// remain immediately available. Reduce Motion preserves just the text.
struct IntegrationSuccessPulse: ViewModifier {
    let event: IntegrationConfirmation?
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 1
    @State private var played: UUID?

    func body(content: Content) -> some View {
        content.background {
            if !reduceMotion {
                ZStack {
                    Circle()
                        .fill(AppTheme.accent.opacity(Double(1 - progress) * 0.24))
                        .blur(radius: 9)
                    Circle()
                        .strokeBorder(AppTheme.accent.opacity(Double(1 - progress) * 0.40), lineWidth: 1)
                }
                .frame(width: size, height: size)
                .scaleEffect(1 + progress * 0.52)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .task(id: event?.id) {
            progress = 1
            guard let event, Date().timeIntervalSince(event.createdAt) < 1.5, played != event.id else { return }
            played = event.id
            guard !reduceMotion else { return }
            progress = 0
            // Commit the initial frame before beginning the single expansion.
            try? await Task.sleep(nanoseconds: 25_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.85)) { progress = 1 }
        }
    }
}

struct IntegrationConfirmationLabel: View {
    let event: IntegrationConfirmation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        Label(event.kind.title, systemImage: "checkmark.circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppTheme.accent)
            .opacity(reduceMotion || visible ? 1 : 0)
            .offset(y: reduceMotion || visible ? 0 : 3)
            .task(id: event.id) {
                if reduceMotion || Date().timeIntervalSince(event.createdAt) >= 1.5 { visible = true; return }
                visible = false
                withAnimation(.easeOut(duration: 0.26).delay(0.12)) { visible = true }
            }
    }
}

struct IntegrationBrandBadge: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let name: String
    let symbol: String
    var colorOverride: Color? = nil
    var size: CGFloat = 44

    private var color: Color {
        IntegrationBrand.asset(name)?.1 ?? colorOverride ?? IntegrationBrand.fallback(name) ?? AppTheme.accent
    }

    var body: some View {
        let _ = paletteRevision
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27).fill(color.opacity(0.16))
            if let asset = IntegrationBrand.asset(name), let logo = IntegrationBrand.logo(asset.0) {
                Image(uiImage: logo).renderingMode(.template).resizable().scaledToFit()
                    .foregroundStyle(color).padding(size * 0.23)
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.41, weight: .semibold))
                    .foregroundStyle(color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// Addresses and capability tags are separate from service names and transient status.
// Credentials are described by their real connection method, never by their values.
struct IntegrationMetadata {
    var address: String? = nil
    var hashtags: [String] = []

    static func service(_ id: String) -> Self {
        let t = CatalogLanguage.text
        let search = t("#веб-поиск", "#web-search", "#вебпошук")
        let research = t("#исследования", "#research", "#дослідження")
        let extract = t("#извлечение-текста", "#text-extraction", "#витяг-тексту")
        let images = t("#изображения", "#images", "#зображення")
        let graphics = t("#графика", "#graphics", "#графіка")
        let design = t("#дизайн", "#design", "#дизайн")
        let builds = t("#сборка", "#builds", "#збірка")
        let stt = "#speech-to-text", tts = "#text-to-speech"
        let clientVoice = t("#голосовые клиента", "#client voice messages", "#голосові клієнта")
        let agentVoice = t("#голосовые агента", "#agent voice messages", "#голосові агента")
        switch id {
        case "exa": return .init(address: "api.exa.ai", hashtags: ["#api", search, extract])
        case "brave": return .init(address: "api.search.brave.com", hashtags: ["#api", search])
        case "tavily": return .init(address: "api.tavily.com", hashtags: ["#api", search, research])
        case "perplexity": return .init(address: "api.perplexity.ai", hashtags: ["#api", search, research])
        case "firecrawl": return .init(address: "api.firecrawl.dev", hashtags: ["#api", search, extract])
        case "steel": return .init(address: "api.steel.dev", hashtags: ["#api", t("#браузер", "#browser", "#браузер"), t("#автоматизация", "#automation", "#автоматизація")])
        case "openai": return .init(address: "api.openai.com", hashtags: ["#api", images])
        case "cloudflare": return .init(address: "api.cloudflare.com", hashtags: ["#api/token", images, "#workers-ai"])
        case "stability": return .init(address: "api.stability.ai", hashtags: ["#api", images, "#png"])
        case "recraft": return .init(address: "external.api.recraft.ai", hashtags: ["#api", images, graphics])
        case "gemini": return .init(address: "generativelanguage.googleapis.com", hashtags: ["#api", images, "#png"])
        case "openrouter-images": return .init(address: "openrouter.ai", hashtags: ["#api", images])
        case "openai-voice": return .init(address: "api.openai.com", hashtags: ["#api", tts, "#ios", agentVoice, "#multilingual"])
        case "groq": return .init(address: "api.groq.com", hashtags: ["#api", tts, agentVoice, "#english", "#arabic"])
        case "speechmatics": return .init(address: "speechmatics.com", hashtags: ["#api", tts, agentVoice, "#english"])
        case "deepgram": return .init(address: "api.deepgram.com", hashtags: ["#api", tts, agentVoice, "#Russia", "#english"])
        case "tinyasr": return .init(address: "github.com/dkaraush/tinyasr", hashtags: ["#local", "#ios", stt, clientVoice, "#english", "#Russia", "#Ukraine"])
        case "voicestudio": return .init(address: "github.com/debpalash/VoiceStudio", hashtags: ["#api", t("#свой сервер", "#self-hosted", "#власний сервер"), tts, agentVoice])
        case "apple-voice": return .init(address: "developer.apple.com", hashtags: ["#local", "#ios", tts, agentVoice, "#english", "#Russia", "#Ukraine", t("#бесплатно", "#free", "#безкоштовно")])
        case "elevenlabs": return .init(address: "api.elevenlabs.io", hashtags: ["#api", tts, agentVoice, "#english", "#Russia", "#Ukraine", "#multilingual"])
        case "supertonic": return .init(address: "huggingface.co/Supertone/supertonic-3", hashtags: ["#local", "#ios", tts, agentVoice, "#english", "#Russia", "#Ukraine", "#multilingual", t("#бесплатно", "#free", "#безкоштовно")])
        case "azure-speech": return .init(address: "tts.speech.microsoft.com", hashtags: ["#api", tts, agentVoice, "#F0", "#english", "#Russia", "#Ukraine"])
        case "open-ui": return .init(address: "github.com/21ar/open-ui", hashtags: ["#ui", design, "#motion", t("#бесплатно", "#free", "#безкоштовно")])
        case "juice": return .init(address: "api.tryjuice.ai", hashtags: ["#api", design, "#ui"])
        case "github": return .init(address: "api.github.com", hashtags: ["#api/token", "#git", "#ci/cd"])
        case "codemagic": return .init(address: "api.codemagic.io", hashtags: ["#api/token", "#ci/cd", builds, "#ipa"])
        case "telegram": return .init(address: "github.com/gotd/cli", hashtags: ["#cli", t("#аккаунт", "#account", "#акаунт"), "#local"])
        case "cli-hub": return .init(address: "clianything.cc", hashtags: ["#cli", "#local", "#agent"])
        case "context7": return .init(address: "context7.com", hashtags: ["#mcp", "#docs"])
        case "playwright-cli": return .init(address: "github.com/microsoft/playwright-cli", hashtags: ["#cli", "#browser"])
        case "chrome-devtools": return .init(address: "github.com/ChromeDevTools/chrome-devtools-mcp", hashtags: ["#cli", "#browser"])
        case "egm-review": return .init(address: "github.com/google/elephant-goldfish-model", hashtags: ["#review", "#agent"])
        case "agent-skills": return .init(address: "github.com/addyosmani/agent-skills", hashtags: ["#skills", "#local", "#code"])
        case "obsidian": return .init(address: "github.com/obsidianmd/obsidian-skills", hashtags: ["#markdown", "#skills", "#local"])
        case "graphify": return .init(address: "github.com/Graphify-Labs/graphify", hashtags: ["#cli", "#local", "#code"])
        case "context-mode": return .init(address: "github.com/mksglu/context-mode", hashtags: ["#mcp", "#context", "#local"])
        case "xtool": return .init(address: "github.com/xtool-org/xtool", hashtags: ["#swift", builds, "#ios"])
        default: return .init()
        }
    }
}

struct IntegrationMetadataLines: View {
    let metadata: IntegrationMetadata

    var body: some View {
        if let address = metadata.address, !address.isEmpty {
            Text(verbatim: address)
                .font(.caption2.weight(.medium))
                .foregroundStyle(AppTheme.accent)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(Text(verbatim: address))
        }
        if !metadata.hashtags.isEmpty {
            Text(verbatim: metadata.hashtags.joined(separator: "  "))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct IntegrationServiceRow<Detail: View>: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let detail: String
    let symbol: String
    let metadata: IntegrationMetadata
    let activation: Binding<Bool>
    let canToggle: Bool
    var busy = false
    var colorOverride: Color? = nil
    var confirmation: IntegrationConfirmation? = nil
    var onClose: () -> Void = {}
    @ViewBuilder var destination: () -> Detail
    @State private var showing = false

    var body: some View {
        let _ = paletteRevision
        HStack(alignment: .center, spacing: 10) {
            Button { showing = true } label: {
                HStack(alignment: .top, spacing: 12) {
                    IntegrationBrandBadge(name: title, symbol: symbol, colorOverride: colorOverride)
                        .modifier(IntegrationSuccessPulse(event: confirmation, size: 44))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(verbatim: title).font(.body.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        IntegrationMetadataLines(metadata: metadata)
                        if let confirmation { IntegrationConfirmationLabel(event: confirmation) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(CatalogLanguage.text("Открыть описание и настройки", "Open description and settings", "Відкрити опис і налаштування"))
            if busy {
                ProgressView().controlSize(.small).frame(width: 50)
            } else {
                Toggle(isOn: activation) { EmptyView() }
                    .labelsHidden().tint(AppTheme.accent).disabled(!canToggle)
                    .accessibilityLabel(Text(verbatim: title))
            }
        }
        .padding(.vertical, 5)
        .sheet(isPresented: $showing, onDismiss: onClose) {
            NavigationStack {
                destination()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showing = false } label: { Text(CatalogLanguage.text("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5) }
                        }
                    }
            }
            .integrationSheetBackdrop()
        }
    }
}

// Keep the lists, forms and sheets on the same full-screen theme as the workspace.
// Native navigation chrome remains responsible for the back/close controls.
extension View {
    func integrationSurface() -> some View {
        settingsSurface()
            .tint(AppTheme.accent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.regularMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    @ViewBuilder
    func integrationSheetBackdrop() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground { AppBackdrop() }
                .presentationDragIndicator(.visible)
        } else {
            self.presentationDragIndicator(.visible)
        }
    }
}

// A single branded overview, separate from editing controls. The icon is decorative;
// all text remains selectable by VoiceOver and wraps at accessibility text sizes.
struct IntegrationDetailHeader: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let detail: String
    let symbol: String
    var metadata = IntegrationMetadata()
    var status: String? = nil
    var colorOverride: Color? = nil
    var confirmation: IntegrationConfirmation? = nil
    var embeddedInSection = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 12) {
            IntegrationBrandBadge(name: title, symbol: symbol, colorOverride: colorOverride, size: 62)
                .modifier(IntegrationSuccessPulse(event: confirmation, size: 62))
                .background {
                    GlassRoundedBackground(cornerRadius: 17)
                }
            Text(verbatim: title)
                .font(.title2.weight(.bold))
                .foregroundStyle(AppTheme.primaryInk)
            Text(verbatim: detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                IntegrationMetadataLines(metadata: metadata)
            }
            if let confirmation { IntegrationConfirmationLabel(event: confirmation) }
            else if let status {
                Text(verbatim: status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(embeddedInSection ? 4 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if embeddedInSection {
                Color.clear
            } else if reduceTransparency {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            } else {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.thinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(AppTheme.glassStroke, lineWidth: 0.8)
                    }
            }
        }
        .listRowInsets(embeddedInSection ? EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16) : EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .listRowBackground(embeddedInSection ? AppTheme.cardBackground : Color.clear)
        .accessibilityElement(children: .combine)
    }
}
