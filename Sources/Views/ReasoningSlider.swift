import SwiftUI
import UIKit

/// Only returned model settings are selectable. This order is a presentation
/// hint for recognised effort levels, not a catalogue of supported levels.
enum ReasoningDepth {
    private static let order = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "pro"]

    static func rank(_ value: String) -> Int? { order.firstIndex(of: value.lowercased()) }

    static func title(_ value: String) -> String {
        switch value.lowercased() {
        case "none": return CatalogLanguage.text("Без рассуждений", "None", "Без міркувань")
        case "minimal": return CatalogLanguage.text("Минимальный", "Minimal", "Мінімальний")
        case "low": return CatalogLanguage.text("Лёгкий", "Low", "Легкий")
        case "medium": return CatalogLanguage.text("Средний", "Medium", "Середній")
        case "high": return CatalogLanguage.text("Высокий", "High", "Високий")
        case "xhigh": return CatalogLanguage.text("Очень высокий", "Extra high", "Дуже високий")
        case "max": return CatalogLanguage.text("Максимальный", "Maximum", "Максимальний")
        case "ultra": return CatalogLanguage.text("Ультра", "Ultra", "Ультра")
        case "pro": return CatalogLanguage.text("Профессиональный", "Professional", "Професійний")
        default: return value
        }
    }

    static var title: String { CatalogLanguage.text("Глубина мышления", "Reasoning depth", "Глибина мислення") }
    static var automatic: String { CatalogLanguage.text("Авто", "Auto", "Авто") }

    static func ordered(_ values: [String]) -> [String] {
        var seen = Set<String>()
        let unique = values.filter { !$0.isEmpty && seen.insert($0).inserted }
        // Unknown provider-specific settings retain their relative catalogue
        // order; their labels are not translated into invented effort levels.
        return unique.enumerated().sorted {
            let left = rank($0.element) ?? Int.max
            let right = rank($1.element) ?? Int.max
            return left == right ? $0.offset < $1.offset : left < right
        }.map(\.element)
    }
}

struct ReasoningSliderOption: Identifiable, Equatable {
    let value: String?
    let title: String
    var id: String { value.map { "value:" + $0 } ?? "default" }
}

struct ReasoningSliderRequest: Identifiable {
    let id = UUID()
    let modelID: String
    let providerID: String
    let scope: String
    let modelTitle: String
    let options: [ReasoningSliderOption]
    let selectedValue: String?
    var note: String? = nil
}

/// The drag is preview-only until the owner confirms; dismissing the sheet
/// leaves the previously selected model/effort unchanged. No network call is
/// made per drag step. The same control is used for all supported engines.
struct ReasoningSliderSheet: View {
    let request: ReasoningSliderRequest
    let onApply: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.paletteRevision) private var paletteRevision
    @State private var selectedIndex: Int?
    @State private var dragFraction: CGFloat?

    init(request: ReasoningSliderRequest, onApply: @escaping (String?) -> Void) {
        self.request = request
        self.onApply = onApply
        _selectedIndex = State(initialValue: request.options.firstIndex { $0.value == request.selectedValue })
    }

    private var count: Int { request.options.count }
    private var selected: ReasoningSliderOption? {
        guard let index = selectedIndex, request.options.indices.contains(index) else { return nil }
        return request.options[index]
    }
    private var selectionFraction: CGFloat {
        guard let index = selectedIndex, count > 1 else { return 0 }
        return CGFloat(index) / CGFloat(count - 1)
    }
    private var currentTitle: String { selected?.title ?? CatalogLanguage.text("Выберите уровень", "Choose a level", "Виберіть рівень") }

    var body: some View {
        let _ = paletteRevision
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати")) { dismiss() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                    Spacer()
                    Button(CatalogLanguage.text("Готово", "Done", "Готово")) {
                        guard let selected else { return }
                        onApply(selected.value)
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(minHeight: 44)
                    .disabled(selectedIndex == nil)
                }

                VStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .accessibilityHidden(true)
                    Text(verbatim: ReasoningDepth.title)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryInk)
                    Text(verbatim: request.modelTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                VStack(spacing: 9) {
                    Text(verbatim: currentTitle)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryInk)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7)
                        .id(currentTitle)
                        .transition(reduceMotion ? .identity : .opacity)
                        .frame(minHeight: 44)
                        .accessibilityHidden(true)

                    HStack(spacing: 8) {
                        stepButton(delta: -1, symbol: "minus", title: CatalogLanguage.text("Уменьшить глубину", "Decrease depth", "Зменшити глибину"))
                        sliderTrack
                        stepButton(delta: 1, symbol: "plus", title: CatalogLanguage.text("Увеличить глубину", "Increase depth", "Збільшити глибину"))
                    }

                    if count > 1 {
                        HStack(alignment: .top) {
                            Text(verbatim: request.options.first?.title ?? "")
                            Spacer(minLength: 18)
                            Text(verbatim: request.options.last?.title ?? "").multilineTextAlignment(.trailing)
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    }
                }
                .padding(14)
                .background(GlassRoundedBackground(cornerRadius: 24))
                if let note = request.note {
                    Text(verbatim: note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .background(reduceTransparency ? AppTheme.chatBackground : Color.clear)
    }

    private func stepButton(delta: Int, symbol: String, title: String) -> some View {
        Button {
            move(delta)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Capsule().fill(AppTheme.controlFill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(AppTheme.primaryInk)
        .disabled(count == 0 || selectedIndex.map { !(0..<count).contains($0 + delta) } == true)
        .accessibilityLabel(Text(verbatim: title))
    }

    private var sliderTrack: some View {
        GeometryReader { geo in
            let thumbWidth: CGFloat = 29
            let travel = max(0, geo.size.width - thumbWidth)
            let position = dragFraction ?? selectionFraction
            let hasSelection = selectedIndex != nil

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.controlFillDark)
                    .frame(height: 24)
                if hasSelection {
                    Capsule()
                        .fill(AppTheme.actionGradient)
                        .frame(width: max(thumbWidth, thumbWidth + travel * position), height: 24)
                }

                ForEach(0..<count, id: \.self) { index in
                    let fraction = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0
                    Circle()
                        .fill(Color.primary.opacity(hasSelection && CGFloat(index) <= CGFloat(selectedIndex ?? 0) ? 0.5 : 0.26))
                        .frame(width: 4, height: 4)
                        .position(x: thumbWidth / 2 + travel * fraction, y: geo.size.height / 2)
                }

                if hasSelection {
                    Capsule()
                        .fill(.white)
                        .frame(width: thumbWidth, height: 28)
                        .overlay {
                            Capsule().strokeBorder(.black.opacity(0.08), lineWidth: 0.8)
                        }
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                        .offset(x: travel * position)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard count > 0 else { return }
                        let fraction = travel > 0 ? min(1, max(0, (value.location.x - thumbWidth / 2) / travel)) : 0
                        dragFraction = fraction
                        select(Int((fraction * CGFloat(max(0, count - 1))).rounded()))
                    }
                    .onEnded { _ in
                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                            dragFraction = nil
                        }
                    }
            )
        }
        .frame(height: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ReasoningDepth.title))
        .accessibilityValue(Text(verbatim: currentTitle))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1)
            case .decrement: move(-1)
            @unknown default: break
            }
        }
    }

    private func move(_ delta: Int) {
        guard count > 0 else { return }
        let next = selectedIndex.map { min(count - 1, max(0, $0 + delta)) } ?? (delta > 0 ? 0 : count - 1)
        select(next)
    }

    private func select(_ index: Int) {
        guard request.options.indices.contains(index), index != selectedIndex else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            selectedIndex = index
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
