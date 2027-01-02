import SwiftUI
import UIKit

private struct AskAgentActionKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
    var askAgentAction: ((String) -> Void)? {
        get { self[AskAgentActionKey.self] }
        set { self[AskAgentActionKey.self] = newValue }
    }
}

private struct SelectionStateActionKey: EnvironmentKey {
    static let defaultValue: ((Bool) -> Void)? = nil
}

extension EnvironmentValues {
    var selectionStateAction: ((Bool) -> Void)? {
        get { self[SelectionStateActionKey.self] }
        set { self[SelectionStateActionKey.self] = newValue }
    }
}

struct SelectableText: UIViewRepresentable {
    let text: NSAttributedString
    var font: UIFont = UIFont.preferredFont(forTextStyle: .body)
    var color: UIColor = .label

    @Environment(\.askAgentAction) private var askAgentAction
    @Environment(\.selectionStateAction) private var selectionStateAction

    // Exact attributed content (including paragraph style and inline markup)
    // is part of the key. Plain-string hashes can alias different layouts.
    private final class LayoutKey: NSObject {
        let text: NSAttributedString
        let width: CGFloat
        let font: UIFont
        let category: UIContentSizeCategory
        private let cachedHash: Int

        init(text: NSAttributedString, width: CGFloat, font: UIFont, category: UIContentSizeCategory) {
            self.text = text
            self.width = width
            self.font = font
            self.category = category
            var hasher = Hasher()
            hasher.combine(text.hash)
            hasher.combine(width)
            hasher.combine(font.hash)
            hasher.combine(category.rawValue)
            cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? LayoutKey else { return false }
            return width == other.width && font == other.font && category == other.category &&
                (text === other.text || text.isEqual(to: other.text))
        }
    }

    private static let heightCache: NSCache<LayoutKey, NSValue> = {
        let cache = NSCache<LayoutKey, NSValue>()
        cache.countLimit = 256
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    func makeCoordinator() -> Coordinator {
        Coordinator(
            askAgent: askAgentAction,
            selectionState: selectionStateAction
        )
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.widthTracksTextView = true
        view.textContainer.maximumNumberOfLines = 0
        view.adjustsFontForContentSizeCategory = true
        view.dataDetectorTypes = []
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.linkTextAttributes = [
            .foregroundColor: UIColor.systemBlue,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.askAgent = askAgentAction
        context.coordinator.selectionState = selectionStateAction

        let coordinator = context.coordinator
        // The closure environment can change on every parent update; do not
        // touch TextKit for the same attributed content and configuration.
        guard coordinator.inputChanged(text, font: font, color: color) else { return }

        let prepared = Self.applyingColor(color, to: text)
        let current = view.attributedText ?? NSAttributedString()
        if current.isEqual(to: prepared) {
            coordinator.pending = nil
            return
        }

        // Any change to a text view can dismiss the system edit menu. While
        // the user has a selection retain only the most recent update.
        if view.selectedRange.length > 0 {
            coordinator.pending = prepared
            return
        }
        coordinator.pending = nil
        coordinator.invalidateLayout()

        // Appending is safe only if the attributed prefix itself is unchanged;
        // Markdown delimiters can retroactively change the style of old text.
        if prepared.length > current.length,
           (prepared.string as NSString).hasPrefix(current.string),
           prepared.attributedSubstring(from: NSRange(location: 0, length: current.length)).isEqual(to: current) {
            let range = NSRange(location: current.length, length: prepared.length - current.length)
            view.textStorage.beginEditing()
            view.textStorage.append(prepared.attributedSubstring(from: range))
            view.textStorage.endEditing()
        } else {
            view.attributedText = prepared
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: UITextView,
        context: Context
    ) -> CGSize? {
        guard let maxWidth = proposal.width, maxWidth.isFinite, maxWidth > 0 else {
            return nil
        }

        let coordinator = context.coordinator
        let category = uiView.traitCollection.preferredContentSizeCategory
        // Common path during scroll: no attributed-string access, hashing,
        // boundingRect, or UITextView sizing for an unchanged native row.
        if let size = coordinator.measuredSize(width: maxWidth, font: font, category: category) {
            return size
        }
        let attributed = uiView.attributedText ?? NSAttributedString()
        guard attributed.length > 0 else { return .zero }
        let cacheKey = LayoutKey(text: attributed, width: maxWidth, font: font, category: category)
        if let cached = Self.heightCache.object(forKey: cacheKey) {
            let size = cached.cgSizeValue
            coordinator.rememberSize(size, width: maxWidth, font: font, category: category)
            return size
        }

        // Long messages always wrap to the bubble width. Measuring them twice
        // (boundingRect + UITextView) is expensive and shows up as scroll hitches.
        let width: CGFloat
        if attributed.length <= 160 {
            let measured = attributed.boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            // Short text should hug its content instead of taking the full bubble width.
            let idealWidth = ceil(measured.width)
            width = idealWidth < maxWidth ? min(maxWidth, idealWidth + 1) : maxWidth
        } else {
            width = maxWidth
        }

        let height = uiView.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height
        let size = CGSize(width: width, height: ceil(height))
        let cost = attributed.length * 8 + 128
        if cost <= 512 * 1024 { Self.heightCache.setObject(NSValue(cgSize: size), forKey: cacheKey, cost: cost) }
        coordinator.rememberSize(size, width: maxWidth, font: font, category: category)
        return size
    }

    static func dismantleUIView(_ uiView: UITextView, coordinator: Coordinator) {
        coordinator.resetSelectionState()
    }

    private static func applyingColor(
        _ color: UIColor,
        to text: NSAttributedString
    ) -> NSAttributedString {
        guard text.length > 0 else { return text }
        let fullRange = NSRange(location: 0, length: text.length)
        var missing: [NSRange] = []
        text.enumerateAttribute(.foregroundColor, in: fullRange) { value, range, _ in
            if value == nil { missing.append(range) }
        }
        guard !missing.isEmpty else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        for range in missing { result.addAttribute(.foregroundColor, value: color, range: range) }
        return result
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var askAgent: ((String) -> Void)?
        var selectionState: ((Bool) -> Void)?
        var pending: NSAttributedString?

        private var selectionActive = false
        private var input: NSAttributedString?
        private var inputFont: UIFont?
        private var inputColor: UIColor?
        private var measured: [CGFloat: CGSize] = [:]
        private var measuredFont: UIFont?
        private var measuredCategory: UIContentSizeCategory?

        func inputChanged(_ text: NSAttributedString, font: UIFont, color: UIColor) -> Bool {
            if inputFont == font, inputColor == color,
               let input, input === text || input.isEqual(to: text) { return false }
            input = text
            inputFont = font
            inputColor = color
            return true
        }

        func invalidateLayout() { measured.removeAll(keepingCapacity: true) }

        func measuredSize(width: CGFloat, font: UIFont, category: UIContentSizeCategory) -> CGSize? {
            guard measuredFont == font, measuredCategory == category else {
                invalidateLayout()
                return nil
            }
            return measured[width]
        }

        func rememberSize(_ size: CGSize, width: CGFloat, font: UIFont, category: UIContentSizeCategory) {
            if measuredFont != font || measuredCategory != category || measured.count >= 4 {
                invalidateLayout()
            }
            measuredFont = font
            measuredCategory = category
            measured[width] = size
        }

        init(
            askAgent: ((String) -> Void)?,
            selectionState: ((Bool) -> Void)?
        ) {
            self.askAgent = askAgent
            self.selectionState = selectionState
            super.init()
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            // A tap that clears a selection should not also throw away the
            // keyboard state the selection menu belongs to.
            guard let textView = gesture.view as? UITextView,
                  textView.selectedRange.length == 0
            else { return }

            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil,
                from: nil,
                for: nil
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            // Let links, text selection and the edit menu keep working while
            // the tap-to-dismiss recognizer also fires.
            true
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let active = textView.selectedRange.length > 0
            reportSelection(active)

            guard !active else { return }
            flushPending(in: textView)
        }

        func flushPending(in textView: UITextView) {
            guard let pending else { return }
            self.pending = nil
            invalidateLayout()

            let selection = textView.selectedRange
            UIView.performWithoutAnimation {
                textView.attributedText = pending
            }
            if selection.location != NSNotFound,
               NSMaxRange(selection) <= pending.length {
                textView.selectedRange = selection
            }
            textView.invalidateIntrinsicContentSize()
            textView.setNeedsLayout()
            reportSelection(textView.selectedRange.length > 0)
        }

        func resetSelectionState() {
            reportSelection(false)
        }

        private func reportSelection(_ active: Bool) {
            guard active != selectionActive else { return }
            selectionActive = active
            selectionState?(active)
        }

        func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            var actions: [UIMenuElement] = []

            let copy = UIAction(
                title: "Копировать",
                image: UIImage(systemName: "doc.on.doc")
            ) { [weak self, weak textView] _ in
                guard let textView else { return }
                let selected = (textView.text as NSString).substring(with: textView.selectedRange)
                let value = selected.isEmpty ? textView.text : selected
                UIPasteboard.general.string = value
                self?.flushPending(in: textView)
            }
            actions.append(copy)

            let selectAll = UIAction(
                title: "Выбрать все",
                image: UIImage(systemName: "selection.pin.in.out")
            ) { [weak self, weak textView] _ in
                guard let textView else { return }
                self?.flushPending(in: textView)
                textView.selectAll(nil)
            }
            actions.append(selectAll)

            if let askAgent {
                let ask = UIAction(
                    title: "Спросить агента",
                    image: UIImage(systemName: "questionmark.bubble")
                ) { [weak self, weak textView] _ in
                    guard let textView else { return }
                    let selected = (textView.text as NSString).substring(with: textView.selectedRange)
                    let value = selected.trimmingCharacters(in: .whitespacesAndNewlines)
                    self?.flushPending(in: textView)
                    askAgent(value.isEmpty ? textView.text : value)
                }
                actions.append(ask)
            }

            return UIMenu(children: actions)
        }
    }
}
