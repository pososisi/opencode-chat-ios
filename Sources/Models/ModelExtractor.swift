import Foundation

enum ModelExtractor {
    static let modelPattern = #"(?i)\b(?:gpt-[a-z0-9][a-z0-9._-]*|o[1-9](?:-[a-z0-9._-]+)?|chatgpt-[a-z0-9._-]+|claude-[a-z0-9._-]+|gemini-[a-z0-9._-]+|gemma-[a-z0-9._-]+|llama-[a-z0-9._-]+|mistral-[a-z0-9._-]+|mixtral-[a-z0-9._-]+|qwen[0-9a-z._-]*|deepseek-[a-z0-9._-]+|grok-[a-z0-9._-]+|command-[a-z0-9._-]+|phi-[a-z0-9._-]+)\b"#

    static func extract(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: modelPattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        var result: [String] = []

        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let value = String(text[matchRange]).lowercased()
            if seen.insert(value).inserted {
                result.append(value)
            }
        }

        return result.sorted()
    }

    static func fetchModels(from link: String) async throws -> [String] {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let url = URL(string: trimmed),
              let scheme = url.scheme,
              ["http", "https"].contains(scheme.lowercased())
        else {
            return extract(from: trimmed)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )

        let (data, _) = try await URLSession.shared.data(for: request)
        let text = String(data: data, encoding: .utf8) ?? ""
        return extract(from: text)
    }
}
