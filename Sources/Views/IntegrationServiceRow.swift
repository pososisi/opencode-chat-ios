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
            ("exa", 0x4864FD), ("tavily", 0x0FAF9E), ("firecrawl", 0xF97316),
            ("stability", 0x9F58D6), ("recraft", 0x0D9D74), ("juice", 0xE45A9B),
            ("xtool", 0xF05138)
        ]
        return palette.first(where: { value == $0.0 || value.hasPrefix($0.0 + " ") }).map { color($0.1) }
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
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

struct IntegrationServiceRow<Detail: View>: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let detail: String
    let symbol: String
    let tags: [String]
    let activation: Binding<Bool>
    let canToggle: Bool
    var busy = false
    var colorOverride: Color? = nil
    var onClose: () -> Void = {}
    @ViewBuilder var destination: () -> Detail
    @State private var showing = false

    var body: some View {
        let _ = paletteRevision
        HStack(alignment: .center, spacing: 10) {
            Button { showing = true } label: {
                HStack(alignment: .top, spacing: 12) {
                    IntegrationBrandBadge(name: title, symbol: symbol, colorOverride: colorOverride)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(verbatim: title).font(.body.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if !tags.isEmpty {
                            Text(verbatim: tags.joined(separator: " · ")).font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.accent).lineLimit(2)
                        }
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
                            Button(CatalogLanguage.text("Закрыть", "Close", "Закрити")) { showing = false }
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
    var tags: [String] = []
    var status: String? = nil
    var colorOverride: Color? = nil

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 12) {
            IntegrationBrandBadge(name: title, symbol: symbol, colorOverride: colorOverride, size: 62)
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
            if !tags.isEmpty {
                Label {
                    Text(verbatim: tags.joined(separator: " · "))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "tag")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.accent)
            }
            if let status {
                Text(verbatim: status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if reduceTransparency {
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
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
    }
}
