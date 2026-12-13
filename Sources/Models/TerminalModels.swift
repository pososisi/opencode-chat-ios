import Foundation

/// Shell routes answer with `{location, data}`, like most location-scoped
/// endpoints, so every shell call unwraps the same envelope.
struct ShellEnvelope<T: Decodable>: Decodable {
    let data: T
}

struct ShellCommandInfo: Decodable, Hashable {
    let id: String
    let status: String
    let command: String?
    let cwd: String?
    let exit: Int?
    let signal: String?
    let time: ShellCommandTime?

    var isRunning: Bool { status == "running" }

    var finishedLabel: String {
        switch status {
        case "timeout":
            return "Таймаут"
        case "killed":
            return "Прервано"
        default:
            if let exit, exit != 0 {
                return "Код \(exit)"
            }
            return "Готово"
        }
    }

    var failed: Bool {
        if status == "timeout" || status == "killed" { return true }
        return (exit ?? 0) != 0
    }
}

struct ShellCommandTime: Decodable, Hashable {
    let started: Int?
    let completed: Int?
}

struct ShellOutputPage: Decodable, Hashable {
    let output: String
    let cursor: Int
    let size: Int
    let truncated: Bool
}
