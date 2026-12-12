import Foundation

struct GitHubWorkflowRequest: Equatable {
    let workflowFile: String?
}

enum AgentActionMarker {
    static let startCodemagicBuild = "[[start-codemagic-build]]"
    static let runGitHubWorkflowName = "run-github-workflow"

    static func containsStartBuild(in text: String) -> Bool {
        text.contains(startCodemagicBuild)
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

    static func containsGitHubWorkflowRequest(in text: String) -> Bool {
        githubWorkflowRequest(in: text) != nil
    }

    static func containsAny(in text: String) -> Bool {
        CodemagicConnectMarker.contains(in: text)
            || containsStartBuild(in: text)
            || containsGitHubWorkflowRequest(in: text)
    }

    static func stripping(from text: String) -> String {
        var result = text.replacingOccurrences(of: startCodemagicBuild, with: "")
        result = CodemagicConnectMarker.stripping(from: result)

        if let regex = githubWorkflowRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let githubWorkflowRegex = try? NSRegularExpression(
        pattern: #"\[\[run-github-workflow(?::\s*([^\]\r\n]+?))?\s*\]\]"#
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
