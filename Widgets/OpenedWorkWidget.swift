import ActivityKit
import SwiftUI
import WidgetKit

@available(iOS 16.2, *)
struct OpenedWorkWidget: Widget {
    private func accent(_ state: OpenedWorkAttributes.ContentState) -> Color {
        let cleaned = state.accentHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(cleaned, radix: 16) ?? 0x9EA7F5
        let r = Double((value >> 16) & 255) / 255
        let g = Double((value >> 8) & 255) / 255
        let b = Double(value & 255) / 255
        // A dark or custom accent still needs contrast on the island.
        let lift = (0.2126*r + 0.7152*g + 0.0722*b) < 0.42 ? 0.26 : 0.0
        return Color(red: r + (1-r)*lift, green: g + (1-g)*lift, blue: b + (1-b)*lift)
    }
    private func glyph(_ state: OpenedWorkAttributes.ContentState, stale: Bool) -> String {
        if stale { return "arrow.clockwise.circle" }
        switch state.kind {
        case "build": return "hammer.fill"
        case "setup": return "gearshape.2.fill"
        default: return "bubble.left.and.bubble.right.fill"
        }
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OpenedWorkAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: glyph(context.state, stale: context.isStale))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(accent(context.state))
                    .frame(width: 48, height: 48)
                    .background(accent(context.state).opacity(0.14), in: RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Opened Chat")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(verbatim: context.isStale ? context.state.staleTitle : context.state.title)
                        .font(.headline)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                if !context.isStale {
                    Text(context.state.startedAt, style: .timer)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 44)
                        .foregroundStyle(accent(context.state))
                }
            }
            .padding(15)
            .activityBackgroundTint(Color(red: 0.10, green: 0.10, blue: 0.11))
            .activitySystemActionForegroundColor(accent(context.state))
            .foregroundStyle(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: glyph(context.state, stale: context.isStale))
                        .foregroundStyle(accent(context.state))
                        .font(.title3.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        Text(context.state.startedAt, style: .timer)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(accent(context.state))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(verbatim: context.isStale ? context.state.staleTitle : context.state.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: glyph(context.state, stale: context.isStale))
                    .foregroundStyle(accent(context.state))
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "clock").foregroundStyle(.secondary)
                } else {
                    Text(context.state.startedAt, style: .timer)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .frame(width: 43)
                        .foregroundStyle(accent(context.state))
                }
            } minimal: {
                Image(systemName: glyph(context.state, stale: context.isStale))
                    .foregroundStyle(accent(context.state))
            }
            .keylineTint(accent(context.state))
        }
    }
}

@main
struct OpenedWorkWidgetBundle: WidgetBundle {
    var body: some Widget {
        OpenedWorkWidget()
    }
}
