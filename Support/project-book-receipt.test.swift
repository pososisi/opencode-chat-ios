import Foundation

@main struct ProjectBookReceiptTests {
    static func main() {
        let project = "/home/agent/work/project"
        let index = project + "/OPENED-PROJECT-BOOK.md"
        for state in [ProjectBookReceipt.State.ready, .absent, .conflict] {
            let response: [String: Any] = [
                "project": project, "path": project, "indexPath": index,
                "mode": "project-book-v1", "state": state.rawValue
            ]
            precondition(ProjectBookReceipt.parse(project: project, response: response) == .current(state))
            precondition(ProjectBookReceipt.parseNative("project-book-v1:" + state.rawValue) == .current(state))
            // A ready legacy directory is NOT a ready root book.
            let legacy: [String: Any] = ["project": project, "path": project + "/obsidian-vault", "state": state.rawValue]
            precondition(ProjectBookReceipt.parse(project: project, response: legacy) == .legacy)
            precondition(ProjectBookReceipt.parseNative(state.rawValue) == nil)
        }

        let good: [String: Any] = ["project": project, "path": project, "indexPath": index, "mode": "project-book-v1", "state": "ready"]
        for (key, value) in [
            ("project", "/home/agent/work/other"),
            ("path", project + "/obsidian-vault"),
            ("indexPath", project + "/README.md"),
            ("indexPath", project + "/../OPENED-PROJECT-BOOK.md"),
            ("mode", "project-book-v2"),
            ("state", "configured")
        ] {
            var bad = good
            bad[key] = value
            precondition(ProjectBookReceipt.parse(project: project, response: bad) == nil)
        }
        for key in ["project", "path", "indexPath", "mode", "state"] {
            var missing = good; missing.removeValue(forKey: key)
            precondition(ProjectBookReceipt.parse(project: project, response: missing) == nil)
        }
        var inconsistentLegacy: [String: Any] = ["project": project, "path": project + "/obsidian-vault", "state": "ready"]
        inconsistentLegacy["mode"] = "project-book-v1"
        precondition(ProjectBookReceipt.parse(project: project, response: inconsistentLegacy) == nil)
        precondition(ProjectBookReceipt.parseNative("project-book-v1:ready extra") == nil)
        precondition(ProjectBookReceipt.parseNative("project-book-v2:ready") == nil)
        precondition(ProjectBookReceipt.parseNative("project-book-v1:") == nil)
        print("Project book receipt: exact root/index/mode and explicit legacy distinction passed")
    }
}
