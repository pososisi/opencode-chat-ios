import SwiftUI
import UIKit

struct WorkspaceChatPrintItem: Identifiable {
    let id: String
    let title: String
    let reference: String
    var updated: Date? = nil
    var gitRepo: String? = nil
    var pinned = false
}

struct WorkspaceChatPrintState {
    var firstRow = CGRect.zero
    var progress: CGFloat = 0
    var printing = false
    var revealed = false
    var generation = UUID()

    @MainActor
    static func reveal(ready: Bool, reduceMotion: Bool, state: Binding<Self>) async {
        guard ready else {
            state.wrappedValue = Self()
            return
        }
        guard !state.wrappedValue.revealed else { return }
        let generation = UUID()
        state.wrappedValue.generation = generation
        defer {
            if state.wrappedValue.generation == generation {
                state.wrappedValue.revealed = true
                state.wrappedValue.printing = false
            }
        }
        guard !reduceMotion else { return }
        for _ in 0..<8 {
            guard !Task.isCancelled, state.wrappedValue.generation == generation else { return }
            if !state.wrappedValue.firstRow.isEmpty { break }
            do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
        }
        guard !Task.isCancelled, state.wrappedValue.generation == generation,
              !state.wrappedValue.firstRow.isEmpty else { return }
        state.wrappedValue.progress = 0
        state.wrappedValue.printing = true
        do { try await Task.sleep(nanoseconds: 16_000_000) } catch { return }
        guard !Task.isCancelled, state.wrappedValue.generation == generation else { return }
        withAnimation(.timingCurve(0.22, 0.65, 0.27, 1, duration: 0.64)) {
            state.wrappedValue.progress = 1
        }
        do { try await Task.sleep(nanoseconds: 640_000_000) } catch { return }
        guard !Task.isCancelled, state.wrappedValue.generation == generation else { return }
        withAnimation(.easeOut(duration: 0.12)) {
            state.wrappedValue.revealed = true
            state.wrappedValue.printing = false
        }
    }
}

struct WorkspaceChatPrintRow: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var state: WorkspaceChatPrintState
    let first: Bool

    private var visible: Bool { reduceMotion || state.revealed }

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .listRowBackground(visible ? AppTheme.cardBackground : Color.clear)
            .listRowSeparator(visible ? .automatic : .hidden)
            .onGeometryChange(for: CGRect.self) { geometry in
                first && !visible ? geometry.frame(in: .global) : .zero
            } action: { frame in
                guard first, !visible, !frame.isEmpty, !state.printing else { return }
                state.firstRow = frame
            }
    }
}

struct WorkspaceChatPrintOverlay: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: WorkspaceChatPrintState
    let rows: [WorkspaceChatPrintItem]

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if state.printing && !reduceMotion && !rows.isEmpty {
                GeometryReader { geometry in
                    let global = geometry.frame(in: .global)
                    let top = launchEdge - global.minY
                    let target = state.firstRow.offsetBy(dx: -global.minX, dy: -global.minY)
                    if target.minY > top, target.minY < geometry.size.height {
                        WorkspacePrintedChatSheet(rows: rows, target: target, launchY: max(0, top),
                                                  viewport: geometry.size, progress: state.progress)
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
    }

    private var launchEdge: CGFloat {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        return max(0, (window?.safeAreaInsets.top ?? 24) - 4)
    }
}

private struct WorkspacePrintedChatSheet: View {
    let rows: [WorkspaceChatPrintItem]
    let target: CGRect
    let launchY: CGFloat
    let viewport: CGSize
    let progress: CGFloat

    private var width: CGFloat { min(viewport.width - 16, target.width + 32) }
    private var rowHeight: CGFloat { max(50, target.height + 8) }
    private var targetY: CGFloat { target.minY - 4 }
    private var visibleRows: [WorkspaceChatPrintItem] {
        let count = max(1, min(8, Int(ceil(max(0, viewport.height - targetY) / rowHeight))))
        return Array(rows.prefix(count))
    }
    private var height: CGFloat { CGFloat(visibleRows.count) * rowHeight }
    private var y: CGFloat { launchY + (targetY - launchY) * progress }
    private var scale: CGFloat { min(1, 134 / max(1, width)) + (1 - min(1, 134 / max(1, width))) * progress }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(visibleRows) { row in
                WorkspaceChatRow(title: row.title, reference: row.reference, updated: row.updated,
                                 gitRepo: row.gitRepo, pinned: row.pinned)
                    .padding(.horizontal, 16)
                    .frame(height: rowHeight)
                    .overlay(alignment: .bottom) {
                        if row.id != visibleRows.last?.id {
                            Rectangle().fill(AppTheme.glassStroke).frame(height: 0.5).padding(.leading, 64)
                        }
                    }
            }
        }
        .frame(width: width, height: height)
        .background(JuiceCardBackground(cornerRadius: 24))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .mask(alignment: .top) {
            Rectangle().frame(height: max(1, height * progress))
        }
        .scaleEffect(x: scale, y: 0.42 + 0.58 * progress, anchor: .top)
        .offset(x: target.midX - viewport.width / 2, y: y)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
    }
}
