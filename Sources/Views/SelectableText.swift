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

    private static let heightCache: NSCache<NSString, NSValue> = {
        let cache = NSCache<NSString, NSValue>()
        cache.countLimit = 1200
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

        if view.font != font {
            view.font = font
        }
        if view.textColor != color {
            view.textColor = color
        }

        guard let current = view.attributedText else {
            view.attributedText = Self.applyingColor(color, to: text)
            return
        }

        // The composed string already carries its colors. Avoid copying the
        // whole message on every SwiftUI update (this is the common case).
        if current.isEqual(to: text) {
            context.coordinator.pending = nil
            return
        }

        // Any change to a text view can dismiss the system edit menu. While
        // the user has a selection, hold updates back so the menu and the
        // highlighted range stay exactly where they are. The newest text is
        // applied when the selection goes away or a menu action is used.
        if view.selectedRange.length > 0 {
            context.coordinator.pending = Self.applyingColor(color, to: text)
            return
        }

        // Streaming appends text at the end. Appending to textStorage keeps the
        // selection and the system edit menu alive; resetting attributedText
        // closes the menu even when selectedRange is restored afterwards.
        // The delta is taken from the incoming string directly so a growing
        // answer costs O(delta) instead of copying the whole message.
        if text.length > current.length,
           (text.string as NSString).hasPrefix(current.string) {
            let deltaRange = NSRange(
                location: current.length,
                length: text.length - current.length
            )
            view.textStorage.beginEditing()
            view.textStorage.append(text.attributedSubstring(from: deltaRange))
            view.textStorage.endEditing()
            return
        }

        let prepared = Self.applyingColor(color, to: text)
        if current.isEqual(to: prepared) { return }

        let selection = view.selectedRange
        let selectsEverything = selection.location == 0
            && selection.length == current.length
            && current.length > 0

        view.attributedText = prepared

        if selectsEverything {
            view.selectedRange = NSRange(location: 0, length: prepared.length)
        } else if selection.length > 0,
                  selection.location != NSNotFound,
                  NSMaxRange(selection) <= prepared.length {
            view.selectedRange = selection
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

        let attributed = uiView.attributedText ?? NSAttributedString()
        guard attributed.length > 0 else {
            return CGSize(width: 0, height: 0)
        }

        // Look the measured size up before touching TextKit: even
        // `boundingRect` for short messages adds up when every visible bubble
        // re-renders while scrolling. The key is the content itself, so the
        // size is reused for every row that shows the same text at the same
        // width and font.
        let cacheKey = "\(Int(maxWidth.rounded()))|\(font.pointSize)|\(attributed.length)|\(attributed.string.hashValue)" as NSString
        if let cached = Self.heightCache.object(forKey: cacheKey) {
            return cached.cgSizeValue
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
        Self.heightCache.setObject(NSValue(cgSize: size), forKey: cacheKey, cost: 96)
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
        let result = NSMutableAttributedString(attributedString: text)
        let fullRange = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.foregroundColor, in: fullRange) { value, range, _ in
            if value == nil {
                result.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
        return result
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var askAgent: ((String) -> Void)?
        var selectionState: ((Bool) -> Void)?
        var pending: NSAttributedString?

        private var selectionActive = false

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
