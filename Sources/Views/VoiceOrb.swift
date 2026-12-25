import SwiftUI

/// Shared visual state for the local conversation and all gateway engines.
/// Speech amplitude is supplied by actual audio meters, never generated audio.
enum VoiceOrbMode: Equatable {
    case idle, connecting, listening, thinking, speaking, attention
}

struct VoiceOrb: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let mode: VoiceOrbMode
    let level: CGFloat

    private var animated: Bool {
        !reduceMotion && (mode == .connecting || mode == .listening || mode == .thinking || mode == .speaking)
    }

    var body: some View {
        GeometryReader { proxy in
            let side = max(0, min(204, proxy.size.width * 0.64, proxy.size.height * 0.92))
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { context in
                let time = animated ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 600) : 0
                let energy = max(0, min(1, level.isFinite ? level : 0))
                ZStack {
                    Circle()
                        .fill(AppTheme.accent.opacity(scheme == .dark ? 0.12 : 0.09))
                        .frame(width: side * 1.08, height: side * 1.08)
                        .blur(radius: 30)

                    // The same shape separates into four capsules instead of
                    // replacing a circle with an unrelated waveform view.
                    if mode == .connecting || mode == .thinking {
                        Circle().stroke(Color.white.opacity(0.12), lineWidth: 7)
                        Circle()
                            .trim(from: 0.03, to: 0.72)
                            .stroke(AppTheme.actionGradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(time * 125))
                            .padding(1)
                            .transition(.opacity)
                    }
                    VoiceMorphShape(
                        separation: mode == .speaking ? 1 : 0,
                        restingScale: mode == .connecting || mode == .thinking ? 0.56 : 0.86,
                        energy: energy,
                        time: time,
                        listening: mode == .listening,
                        reduceMotion: reduceMotion
                    )
                    .fill(Color.white, style: FillStyle(eoFill: false))
                    .opacity(mode == .attention ? 0.75 : 1)
                }
                .frame(width: side, height: side)
                .shadow(color: scheme == .dark ? .white.opacity(0.10) : .black.opacity(0.13), radius: 14)
                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78), value: mode)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Four identical overlapping contours form one sphere at rest. As the
/// separation animates, the contours move apart and shrink into capsules.
/// Winding fill keeps overlapping intermediate silhouettes solid white.
private struct VoiceMorphShape: Shape {
    var separation: CGFloat
    var restingScale: CGFloat
    let energy: CGFloat
    let time: TimeInterval
    let listening: Bool
    let reduceMotion: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(separation, restingScale) }
        set { separation = newValue.first; restingScale = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let fraction = min(1, max(0, separation))
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let base = side * max(0, restingScale) * (1 + (listening ? energy * 0.055 : 0))
        let width = side * 0.145
        let step = side * 0.203
        let weights: [CGFloat] = [0.56, 1, 0.88, 0.63]
        var result = Path()
        for bar in 0..<4 {
            let wobble = reduceMotion ? 1.0 : 0.65 + 0.35 * abs(sin(time * 7 + Double(bar) * 1.4))
            let targetHeight = side * (0.24 + 0.63 * energy * weights[bar] * CGFloat(wobble))
            let w = base + (width - base) * fraction
            let h = base + (targetHeight - base) * fraction
            let midX = center.x + (CGFloat(bar) - 1.5) * step * fraction
            let radius = min(w, h) / 2
            let stem = max(0, h / 2 - radius)
            let spread = max(0, w / 2 - radius)
            let contourEnergy = listening && !reduceMotion ? Double(energy) * Double(1 - fraction) : 0
            var contour = Path()
            for i in 0...96 {
                let theta = Double(i) / 96 * Double.pi * 2
                let c = cos(theta), s = sin(theta)
                let wave = sin(theta * 3 + time * 2.2) * 0.55 + sin(theta * 5 - time * 1.6) * 0.30
                let r = radius * CGFloat(1 + contourEnergy * 0.13 * wave)
                let point = CGPoint(x: midX + r * CGFloat(c) + (c >= 0 ? spread : -spread),
                                    y: center.y + r * CGFloat(s) + (s >= 0 ? stem : -stem))
                if i == 0 { contour.move(to: point) } else { contour.addLine(to: point) }
            }
            contour.closeSubpath()
            result.addPath(contour)
        }
        return result
    }
}

/// Compact model and current voice-state copy stays above the orb on every
/// engine. No centered transcript or old waveform card.
struct VoiceSessionCaption: View {
    let model: String
    let provider: String
    let speechModel: String
    let status: String
    var problem: String? = nil

    var body: some View {
        VStack(spacing: 7) {
            VStack(spacing: 3) {
                Text(verbatim: CatalogLanguage.text("Вам отвечает", "You’re speaking with", "Вам відповідає"))
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(verbatim: provider + CatalogLanguage.text(" с моделью ", " with model ", " з моделлю ") + speechModel)
                    .font(.headline.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text(verbatim: CatalogLanguage.text("Под управлением", "Powered by", "Під керуванням"))
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.top, 5)
                Text(verbatim: model)
                    .font(.headline.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                    .lineLimit(2).minimumScaleFactor(0.8)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            Text(verbatim: status)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let problem, !problem.isEmpty {
                Text(verbatim: L10n.diagnostic(problem))
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
