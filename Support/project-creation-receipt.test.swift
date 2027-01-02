import Foundation

@main struct ProjectCreationReceiptTests {
    static func main() {
        let root = "/home/agent/work", name = "New-project", path = root + "/" + name
        let book: [String: Any] = ["project": path, "path": path, "indexPath": path + "/OPENED-PROJECT-BOOK.md", "mode": "project-book-v1", "state": "ready"]
        let fresh: [String: Any] = ["path": path, "created": true, "projectBook": book]
        precondition(ProjectCreationReceipt.parseManaged(root: root, name: name, response: fresh) == ProjectCreationReceipt(path: path, book: .ready))
        let old: [String: Any] = ["path": path]
        precondition(ProjectCreationReceipt.parseManaged(root: root, name: name, response: old) == ProjectCreationReceipt(path: path, book: .legacyServer))
        for value: Any in [false, 1, "true", NSNull()] {
            var bad = fresh; bad["created"] = value
            precondition(ProjectCreationReceipt.parseManaged(root: root, name: name, response: bad) == nil)
        }
        for (key, value) in [("path", path + "/obsidian-vault"), ("project", root + "/other"), ("indexPath", path + "/wrong.md"), ("mode", "obsolete"), ("state", "absent"), ("state", "conflict")] {
            var invalidBook = book; invalidBook[key] = value
            var bad = fresh; bad["projectBook"] = invalidBook
            precondition(ProjectCreationReceipt.parseManaged(root: root, name: name, response: bad) == nil)
        }
        for incorrect in [root + "/existing", root + "/../New-project", root + "/New-project/"] {
            var bad = fresh; bad["path"] = incorrect
            precondition(ProjectCreationReceipt.parseManaged(root: root, name: name, response: bad) == nil)
        }
        var noBook = fresh; noBook.removeValue(forKey: "projectBook")
        precondition(ProjectCreationReceipt.parseManaged(root: root, name: name, response: noBook) == nil)
        var noCreation = fresh; noCreation.removeValue(forKey: "created")
        precondition(ProjectCreationReceipt.parseManaged(root: root, name: name, response: noCreation) == nil)
        precondition(ProjectCreationReceipt.nativeOutcome("project-created-v1:ready") == .ready)
        precondition(ProjectCreationReceipt.nativeOutcome("project-created-v1:exists") == .exists)
        precondition(ProjectCreationReceipt.nativeOutcome("project-created-v1:existingDefault") == .existingDefault)
        precondition(ProjectCreationReceipt.nativeOutcome("project-created-v1:partial") == .partial)
        precondition(ProjectCreationReceipt.nativeOutcome("project-book-v1:ready") == nil)
        print("Fresh project receipts: exact managed creation/book proof, legacy distinction and partial native state passed")
    }
}
