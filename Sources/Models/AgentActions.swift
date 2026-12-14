import Foundation

struct GitHubWorkflowRequest: Equatable {
    let workflowFile: String?
}

struct ArtifactDisplayRule: Equatable {
    let pattern: String
    let displayName: String?
    let isExclusion: Bool

    func matches(_ name: String) -> Bool {
        let candidates = [name, URL(fileURLWithPath: name).lastPathComponent]
        for candidate in candidates {
            if pattern.contains("*") {
                let escaped = NSRegularExpression.escapedPattern(for: pattern)
                    .replacingOccurrences(of: "\\*", with: ".*")
                let regex = "^\(escaped)$"
                if candidate.range(of: regex, options: [.regularExpression, .caseInsensitive]) != nil {
                    return true
                }
            } else if candidate.compare(pattern, options: .caseInsensitive) == .orderedSame {
                return true
            }
        }
        return false
    }
}

struct ArtifactDisplayRules: Equatable {
    let rules: [ArtifactDisplayRule]
    let limit: Int?

    private var positiveRules: [ArtifactDisplayRule] {
        rules.filter { !$0.isExclusion }
    }

    private var exclusions: [ArtifactDisplayRule] {
        rules.filter(\.isExclusion)
    }

    func selection(in names: [String]) -> [Int] {
        var chosen: [Int] = []

        if positiveRules.isEmpty {
            chosen = Array(names.indices)
        } else {
            for rule in positiveRules {
                for (index, name) in names.enumerated() where rule.matches(name) {
                    if !chosen.contains(index) {
                        chosen.append(index)
                    }
                }
            }
        }

        for exclusion in exclusions {
            chosen.removeAll { exclusion.matches(names[$0]) }
        }

        if let limit {
            chosen = Array(chosen.prefix(max(0, limit)))
        }
        return chosen
    }

    func customName(for name: String) -> String? {
        for rule in positiveRules where rule.matches(name) {
            if let displayName = rule.displayName, !displayName.isEmpty {
                return displayName
            }
        }
        return nil
    }
}

enum AgentActionMarker {
    static let startCodemagicBuild = "[[start-codemagic-build]]"
    static let runGitHubWorkflowName = "run-github-workflow"
    static let showArtifactsName = "show-artifacts"

    private final class ArtifactRulesBox: NSObject {
        let rules: ArtifactDisplayRules?

        init(_ rules: ArtifactDisplayRules?) {
            self.rules = rules
        }
    }

    private static let artifactRulesCache: NSCache<NSString, ArtifactRulesBox> = {
        let cache = NSCache<NSString, ArtifactRulesBox>()
        cache.countLimit = 128
        return cache
    }()

    static func artifactRules(in text: String) -> ArtifactDisplayRules? {
        let key = text as NSString
        if let cached = artifactRulesCache.object(forKey: key) {
            return cached.rules
        }

        let rules = parseArtifactRules(in: text)
        artifactRulesCache.setObject(ArtifactRulesBox(rules), forKey: key)
        return rules
    }

    private static func parseArtifactRules(in text: String) -> ArtifactDisplayRules? {
        guard let regex = artifactRulesRegex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.matches(in: text, range: range).last else { return nil }

        var body = ""
        if match.numberOfRanges > 1 {
            let bodyRange = match.range(at: 1)
            if bodyRange.location != NSNotFound, let swiftRange = Range(bodyRange, in: text) {
                body = String(text[swiftRange])
            }
        }

        var rules: [ArtifactDisplayRule] = []
        var limit: Int?
        let entries = body.split(whereSeparator: { character in
            character == ";" || character == "\n" || character == "|"
        })

        for raw in entries {
            var entry = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            entry = entry.trimmingCharacters(in: CharacterSet(charactersIn: "`\""))
            guard !entry.isEmpty else { continue }

            let lower = entry.lowercased()
            if lower.hasPrefix("limit=") || lower.hasPrefix("limit:") {
                let value = String(entry.dropFirst(6))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                limit = Int(value)
                continue
            }

            var isExclusion = false
            if entry.hasPrefix("!") {
                isExclusion = true
                entry = String(entry.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let parts = entry.components(separatedBy: "=>")
            let pattern = parts[0]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "`\""))
            guard !pattern.isEmpty else { continue }

            let display = parts.count > 1
                ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "`\""))
                : ""

            rules.append(
                ArtifactDisplayRule(
                    pattern: pattern,
                    displayName: display.isEmpty ? nil : display,
                    isExclusion: isExclusion
                )
            )
        }

        guard !rules.isEmpty || limit != nil else { return nil }
        return ArtifactDisplayRules(rules: rules, limit: limit)
    }

    static func containsArtifactRules(in text: String) -> Bool {
        artifactRules(in: text) != nil
    }

    private static let startBuildCheckCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 256
        return cache
    }()

    static func containsStartBuild(in text: String) -> Bool {
        let key = text as NSString
        if let cached = startBuildCheckCache.object(forKey: key) {
            return cached.boolValue
        }

        let value = text.contains(startCodemagicBuild)
        startBuildCheckCache.setObject(NSNumber(value: value), forKey: key)
        return value
    }

    static func githubWorkflowRequest(in text: String) -> GitHubWorkflowRequest? {
        guard let regex = githubWorkflowRegex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }

        var file: String?
        if match.numberOfRanges > 1 {
            let fileRange = match.range(at: 1)
            if fileRange.location != NSNotFound, let swiftRange = Range(fileRange, in: text) {
                let value = text[swiftRange].trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { file = value }
            }
        }
        return GitHubWorkflowRequest(workflowFile: file)
    }

    private static let githubRequestCheckCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 256
        return cache
    }()

    static func containsGitHubWorkflowRequest(in text: String) -> Bool {
        let key = text as NSString
        if let cached = githubRequestCheckCache.object(forKey: key) {
            return cached.boolValue
        }

        let value = githubWorkflowRequest(in: text) != nil
        githubRequestCheckCache.setObject(NSNumber(value: value), forKey: key)
        return value
    }

    static func speakRequests(in text: String) -> [String] {
        guard let regex = speakRegex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            let valueRange = match.range(at: 1)
            guard valueRange.location != NSNotFound,
                  let swiftRange = Range(valueRange, in: text) else { return nil }
            let value = String(text[swiftRange])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    private static let speakCheckCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 256
        return cache
    }()

    static func containsSpeak(in text: String) -> Bool {
        let key = text as NSString
        if let cached = speakCheckCache.object(forKey: key) {
            return cached.boolValue
        }

        let value = !speakRequests(in: text).isEmpty
        speakCheckCache.setObject(NSNumber(value: value), forKey: key)
        return value
    }

    static func imageRequests(in text: String) -> [String] {
        guard let regex = imageRegex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            let valueRange = match.range(at: 1)
            guard valueRange.location != NSNotFound,
                  let swiftRange = Range(valueRange, in: text) else { return nil }
            let value = String(text[swiftRange])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    private static let imageCheckCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 256
        return cache
    }()

    static func containsImage(in text: String) -> Bool {
        let key = text as NSString
        if let cached = imageCheckCache.object(forKey: key) {
            return cached.boolValue
        }

        let value = !imageRequests(in: text).isEmpty
        imageCheckCache.setObject(NSNumber(value: value), forKey: key)
        return value
    }

    static func juiceRequests(in text: String) -> [String] {
        guard let regex = juiceRegex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            let valueRange = match.range(at: 1)
            guard valueRange.location != NSNotFound,
                  let swiftRange = Range(valueRange, in: text) else { return nil }
            let value = String(text[swiftRange])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    private static let juiceCheckCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 256
        return cache
    }()

    static func containsJuice(in text: String) -> Bool {
        let key = text as NSString
        if let cached = juiceCheckCache.object(forKey: key) {
            return cached.boolValue
        }

        let value = !juiceRequests(in: text).isEmpty
        juiceCheckCache.setObject(NSNumber(value: value), forKey: key)
        return value
    }

    // Marker checks run on every message each time a row is created while the
    // list scrolls. They are pure functions of the text, so the answers are
    // remembered: a long error or tool output no longer pays for several
    // regular-expression passes every time it re-enters the viewport.
    private static let markerCheckCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 256
        return cache
    }()

    private static let strippedTextCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 128
        return cache
    }()

    static func containsAny(in text: String) -> Bool {
        let key = text as NSString
        if let cached = markerCheckCache.object(forKey: key) {
            return cached.boolValue
        }

        let value = CodemagicConnectMarker.contains(in: text)
            || containsStartBuild(in: text)
            || containsGitHubWorkflowRequest(in: text)
            || containsArtifactRules(in: text)
            || containsSpeak(in: text)
            || containsImage(in: text)
            || containsJuice(in: text)
        markerCheckCache.setObject(NSNumber(value: value), forKey: key)
        return value
    }

    static func stripping(from text: String) -> String {
        let key = text as NSString
        if let cached = strippedTextCache.object(forKey: key) {
            return cached as String
        }

        var result = text.replacingOccurrences(of: startCodemagicBuild, with: "")
        result = CodemagicConnectMarker.stripping(from: result)

        if let regex = githubWorkflowRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        if let regex = artifactRulesRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        if let regex = speakRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        if let regex = imageRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        if let regex = juiceRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        strippedTextCache.setObject(result as NSString, forKey: key)
        return result
    }

    private static let githubWorkflowRegex = try? NSRegularExpression(
        pattern: #"\[\[run-github-workflow(?::\s*([^\]\r\n]+?))?\s*\]\]"#
    )

    private static let artifactRulesRegex = try? NSRegularExpression(
        pattern: #"\[\[show-artifacts(?::\s*([\s\S]*?))?\s*\]\]"#,
        options: [.caseInsensitive]
    )

    private static let speakRegex = try? NSRegularExpression(
        pattern: #"\[\[speak(?::\s*([\s\S]*?))?\s*\]\]"#,
        options: [.caseInsensitive]
    )

    private static let imageRegex = try? NSRegularExpression(
        pattern: #"\[\[image(?::\s*([\s\S]*?))?\s*\]\]"#,
        options: [.caseInsensitive]
    )

    private static let juiceRegex = try? NSRegularExpression(
        pattern: #"\[\[juice(?::\s*([\s\S]*?))?\s*\]\]"#,
        options: [.caseInsensitive]
    )
}

enum AgentSignals {
    static let prefix = "Событие Opened chat:"

    static func codemagicConnected(_ connection: CodemagicProjectConnection, projectPath: String) -> String {
        let appName = connection.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let workflows = connection.workflows.map(\.id).joined(separator: ", ")
        return """
        \(prefix) клиент подключил Codemagic к проекту.
        Репозиторий: \(connection.repo)
        Приложение Codemagic: \(appName.isEmpty ? connection.appID : appName) (ID: \(connection.appID))
        Ветка: \(connection.branch)
        Workflows из codemagic.yaml: \(workflows)
        Папка проекта: \(projectPath)

        Продолжай работу. Если нужна сборка, попроси клиента запустить её маркером запуска сборки на отдельной строке.
        """
    }

    static func codemagicBuildStarted(
        connection: CodemagicProjectConnection,
        build: CodemagicBuildLink,
        projectPath: String
    ) -> String {
        let link = build.url?.absoluteString ?? "https://codemagic.io/app/\(connection.appID)"
        return """
        \(prefix) клиент запустил сборку Codemagic.
        Репозиторий: \(connection.repo)
        Приложение: \(connection.appID)
        Workflow: \(connection.selectedWorkflowID)
        Ветка: \(connection.branch)
        Сборка: \(link)
        Папка проекта: \(projectPath)

        Когда сборка завершится, клиент может скачать артефакты и сохранить их в \(projectPath)/builds/.
        """
    }

    static func githubWorkflowStarted(
        repo: String,
        workflowFile: String,
        branch: String,
        runURL: URL?,
        projectPath: String
    ) -> String {
        let link = runURL?.absoluteString ?? "https://github.com/\(repo)/actions"
        return """
        \(prefix) клиент запустил GitHub Actions workflow.
        Репозиторий: \(repo)
        Workflow: \(workflowFile)
        Ветка: \(branch)
        Запуск: \(link)
        Папка проекта: \(projectPath)

        Когда workflow завершится, клиент может скачать артефакты и сохранить их в \(projectPath)/builds/.
        """
    }

    static func artifactSaved(source: String, name: String, path: String) -> String {
        """
        \(prefix) клиент сохранил артефакт сборки в проект.
        Источник: \(source)
        Файл: \(name)
        Путь: \(path)
        """
    }
}
