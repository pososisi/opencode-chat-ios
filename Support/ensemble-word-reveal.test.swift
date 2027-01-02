import Foundation

@main
struct EnsembleWordRevealTests {
    static func main() {
        let text = "Привет 👋 Как у тебя дела?"
        let plan = EnsembleWordRevealPolicy.plan(text: text, previous: "")!
        precondition(plan.frames == ["Привет", "Привет 👋", "Привет 👋 Как", "Привет 👋 Как у", "Привет 👋 Как у тебя", text])
        precondition(plan.delayNanoseconds >= 30_000_000)
        let appended = text + " Всё хорошо."
        let next = EnsembleWordRevealPolicy.plan(text: appended, previous: text)!
        precondition(next.frames.first == text + " Всё")
        precondition(next.frames.last == appended)
        precondition(EnsembleWordRevealPolicy.plan(text: text, previous: "different") == nil)
        precondition(EnsembleWordRevealPolicy.plan(text: text, previous: text) == nil)

        let markdown = "Привет **мой дорогой друг** и [полезная ссылка](https://example.com) дальше"
        let formatted = EnsembleWordRevealPolicy.plan(text: markdown, previous: "")!
        precondition(formatted.frames == ["Привет", "Привет **мой дорогой друг**", "Привет **мой дорогой друг** и", "Привет **мой дорогой друг** и [полезная ссылка](https://example.com)", markdown])
        let code = "Use \u{60}let x = 1\u{60} first"
        precondition(EnsembleWordRevealPolicy.plan(text: code, previous: "")?.frames == ["Use", "Use \u{60}let x = 1\u{60}", code])
        let heading = "# Hello there"
        precondition(EnsembleWordRevealPolicy.plan(text: heading, previous: "")?.frames == ["# Hello", heading])

        let medium = Array(repeating: "word", count: 80).joined(separator: " ")
        let bounded = EnsembleWordRevealPolicy.plan(text: medium, previous: "")!
        precondition(bounded.frames.count == 40)
        precondition(bounded.frames.last == medium && bounded.frames.first == "word word")
        precondition(UInt64(bounded.frames.count - 1) * bounded.delayNanoseconds < 1_300_000_000)
        for ignored in [
            "Intro\n\u{60}\u{60}\u{60}\ncode\n\u{60}\u{60}\u{60}", "~~~code~~~",
            "Table\n| Value |", String(repeating: "x", count: 1200),
            Array(repeating: "x", count: 81).joined(separator: " ")
        ] {
            precondition(!EnsembleWordRevealPolicy.shouldAnimate(ignored))
            precondition(EnsembleWordRevealPolicy.plan(text: ignored, previous: "") == nil)
        }
        print("Ensemble word reveal: whole Unicode words, atomic Markdown spans, no replay and bounded timing passed")
    }
}
