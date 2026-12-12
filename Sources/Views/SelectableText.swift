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

struct SelectableText: UIViewRepresentable {
    let text: NSAttributedString
    var font: UIFont = UIFont.preferredFont(forTextStyle: .body)
    var color: UIColor = .label

    @Environment(\.askAgentAction) private var askAgentAction

    func makeCoordinator() -> Coordinator {
        Coordinator(askAgent: askAgentAction)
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
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.askAgent = askAgentAction

        if view.font != font {
            view.font = font
        }
        if view.textColor != color {
            view.textColor = color
        }

        let prepared = Self.applyingColor(color, to: text)
        guard let current = view.attributedText else {
            view.attributedText = prepared
            return
        }
        guard !current.isEqual(to: prepared) else { return }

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

        let measured = attributed.boundingRect(
            with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )

        // Short text should hug its content instead of taking the full bubble width.
        let idealWidth = ceil(measured.width)
        let width = idealWidth < maxWidth ? min(maxWidth, idealWidth + 1) : maxWidth
        let height = uiView.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height
        return CGSize(width: width, height: ceil(height))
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

    final class Coordinator: NSObject, UITextViewDelegate {
        var askAgent: ((String) -> Void)?

        init(askAgent: ((String) -> Void)?) {
            self.askAgent = askAgent
            super.init()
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
            ) { [weak textView] _ in
                guard let textView else { return }
                let selected = (textView.text as NSString).substring(with: textView.selectedRange)
                let value = selected.isEmpty ? textView.text : selected
                UIPasteboard.general.string = value
            }
            actions.append(copy)

            let selectAll = UIAction(
                title: "Выбрать все",
                image: UIImage(systemName: "selection.pin.in.out")
            ) { [weak textView] _ in
                textView?.selectAll(nil)
            }
            actions.append(selectAll)

            if let askAgent {
                let ask = UIAction(
                    title: "Спросить агента",
                    image: UIImage(systemName: "questionmark.bubble")
                ) { [weak textView] _ in
                    guard let textView else { return }
                    let selected = (textView.text as NSString).substring(with: textView.selectedRange)
                    let value = selected.trimmingCharacters(in: .whitespacesAndNewlines)
                    askAgent(value.isEmpty ? textView.text : value)
                }
                actions.append(ask)
            }

            return UIMenu(children: actions)
        }
    }
}
