import SwiftUI

struct WorkspaceChatPrintItem: Identifiable {
    let id: String
    let title: String
    let reference: String
    var updated: Date? = nil
    var gitRepo: String? = nil
    var pinned = false
}

/// Frozen row geometry for a single flight, in the list's local coordinates.
/// Every chat has its own destination instead of extrapolating from row one.
struct WorkspaceChatPrintFlight: Identifiable {
    let item: WorkspaceChatPrintItem
    let target: CGRect
    var id: String { item.id }
}

struct WorkspaceChatPrintState {
    var rowFrames: [String: CGRect] = [:]
    var viewport = CGRect.zero
    var flights: [WorkspaceChatPrintFlight] = []
    var progress: CGFloat = 0
    var printing = false
    var revealed = false
    var generation = UUID()

    func displaysRows(reduceMotion: Bool) -> Bool { reduceMotion || revealed }

    mutating func settleImmediately() {
        generation = UUID()
        revealed = true
        printing = false
        flights = []
    }

    @MainActor
    static func reveal(ready: Bool, reduceMotion: Bool, rows: [WorkspaceChatPrintItem], state: Binding<Self>) async {
        guard ready else {
            // The list's geometry does not necessarily change when it empties.
            var reset = Self()
            reset.viewport = state.wrappedValue.viewport
            state.wrappedValue = reset
            return
        }
        guard !state.wrappedValue.revealed else { return }
        let generation = UUID()
        state.wrappedValue.generation = generation
        defer {
            if state.wrappedValue.generation == generation {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                // Atomically swap the landed snapshots for native swipeable rows.
                withTransaction(transaction) {
                    var next = state.wrappedValue
                    next.revealed = true
                    next.printing = false
                    next.flights = []
                    state.wrappedValue = next
                }
            }
        }
        guard !reduceMotion, let first = rows.first else { return }
        for _ in 0..<10 {
            guard !Task.isCancelled, state.wrappedValue.generation == generation else { return }
            if state.wrappedValue.rowFrames[first.id] != nil, !state.wrappedValue.viewport.isEmpty { break }
            do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
        }
        // Allow the list to finish laying out its other visible rows as well.
        do { try await Task.sleep(nanoseconds: 32_000_000) } catch { return }
        guard !Task.isCancelled, state.wrappedValue.generation == generation else { return }
        let viewport = state.wrappedValue.viewport
        guard !viewport.isEmpty else { return }
        let measured = state.wrappedValue.rowFrames
        let flights: [WorkspaceChatPrintFlight] = rows.compactMap { row in
            guard let contentFrame = measured[row.id], !contentFrame.isEmpty else { return nil }
            let cardFrame = WorkspaceChatPrintLayout.rowFrame(contentFrame)
            guard cardFrame.intersects(viewport) else { return nil }
            let target = cardFrame.offsetBy(dx: -viewport.minX, dy: -viewport.minY)
            return WorkspaceChatPrintFlight(item: row, target: target)
        }
        guard !flights.isEmpty else { return }
        state.wrappedValue.flights = flights
        state.wrappedValue.progress = 0
        state.wrappedValue.printing = true
        do { try await Task.sleep(nanoseconds: 16_000_000) } catch { return }

        // Strictly sequential: the first card settles before the second starts.
        // Limit the overall wait for a long list of visible rows.
        let duration: Double = flights.count == 1 ? 0.34 : (flights.count > 5 ? 0.22 : 0.28)
        for index in flights.indices {
            guard !Task.isCancelled, state.wrappedValue.generation == generation else { return }
            withAnimation(.timingCurve(0.22, 0.68, 0.25, 1, duration: duration)) {
                state.wrappedValue.progress = CGFloat(index + 1)
            }
            do { try await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000)) } catch { return }
        }
    }
}

/// Permanently clear, noninteractive placeholder. Measure each row separately.
struct WorkspaceChatPrintPlaceholder<Content: View>: View {
    @Binding var state: WorkspaceChatPrintState
    let id: String
    private let content: Content

    init(state: Binding<WorkspaceChatPrintState>, id: String, @ViewBuilder content: () -> Content) {
        _state = state
        self.id = id
        self.content = content()
    }

    var body: some View {
        content
            .hidden()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .global)
            } action: { frame in
                guard !frame.isEmpty, !state.printing, !state.revealed else { return }
                if state.rowFrames[id] != frame { state.rowFrames[id] = frame }
            }
    }
}

enum WorkspaceChatPrintLayout {
    static let horizontalInset: CGFloat = 16
    static let verticalInset: CGFloat = 7
    static let cardGap: CGFloat = 2
    static let insets = EdgeInsets(top: verticalInset, leading: horizontalInset,
                                  bottom: verticalInset, trailing: horizontalInset)

    static func rowFrame(_ content: CGRect) -> CGRect {
        content.insetBy(dx: -horizontalInset, dy: -verticalInset)
    }

    static func rowProgress(_ progress: CGFloat, index: Int) -> CGFloat {
        max(0, min(1, progress - CGFloat(index)))
    }
}

/// The same independent backing is used during flight and in the native List.
struct WorkspaceChatPrintCardBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(AppTheme.cardBackground)
            .padding(.vertical, WorkspaceChatPrintLayout.cardGap)
    }
}

struct WorkspaceChatPrintOverlay: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var state: WorkspaceChatPrintState

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .global)
            } action: { frame in
                guard !frame.isEmpty, state.viewport != frame else { return }
                // If orientation or the container changes mid-flight, reveal
                // actual rows at once rather than moving toward stale positions.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    var next = state
                    next.viewport = frame
                    if next.printing {
                        next.settleImmediately()
                    }
                    state = next
                }
            }
            .overlay(alignment: .topLeading) {
                if state.printing && !reduceMotion && !state.flights.isEmpty {
                    GeometryReader { geometry in
                        WorkspacePrintedChatCards(flights: state.flights, viewport: geometry.size, progress: state.progress)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
                }
            }
    }
}

private struct WorkspacePrintedChatCards: View {
    let flights: [WorkspaceChatPrintFlight]
    let viewport: CGSize
    let progress: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(flights.indices, id: \.self) { index in
                let flight = flights[index]
                let row = flight.item
                let target = flight.target
                let fraction = WorkspaceChatPrintLayout.rowProgress(progress, index: index)
                // Each card starts entirely below the viewport, at its own X.
                // Clamping progress means future cards remain offscreen and
                // already landed ones do not move with the next card.
                let startY = viewport.height + target.height / 2
                let y = startY + (target.midY - startY) * fraction
                WorkspaceChatRow(title: row.title, reference: row.reference, updated: row.updated,
                                 gitRepo: row.gitRepo, pinned: row.pinned)
                    .padding(.horizontal, WorkspaceChatPrintLayout.horizontalInset)
                    .frame(width: target.width, height: target.height)
                    .background { WorkspaceChatPrintCardBackground() }
                    .position(x: target.midX, y: y)
            }
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
        .clipped()
    }
}
