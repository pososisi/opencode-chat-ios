import Foundation

/// Generates a short local title from a completed first exchange, without a
/// second model request. Callers must check the turn finished successfully.
enum ChatContextTitle {
    static func make(question: String, answer: String) -> String? {
        let question = line(question)
        let answer = line(answer)
        guard !question.isEmpty, !answer.isEmpty else { return nil }
        // A substantive opening question is already a better topic label than
        // arbitrary assistant boilerplate. Short greeting/follow-up questions
        // benefit from the first answer as additional context.
        let words = question.split(separator: " ")
        var topic = question
        if words.count <= 4 && question.count < 24 &&
            !answer.localizedCaseInsensitiveContains(question) &&
            !question.localizedCaseInsensitiveContains(answer) {
            topic += " · " + answer
        }
        let prefix = String(topic.prefix(52))
        if topic.count <= 52 { return prefix }
        if let split = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: split) > 35 {
            return String(prefix[..<split]).trimmingCharacters(in: .punctuationCharacters) + "…"
        }
        return prefix + "…"
    }

    private static func line(_ value: String) -> String {
        let lines = value.components(separatedBy: .newlines)
        let first = lines.first { line in
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return !text.isEmpty && !text.hasPrefix("[[") && !text.hasPrefix("```")
        } ?? ""
        return first
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "#*_`>")))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
