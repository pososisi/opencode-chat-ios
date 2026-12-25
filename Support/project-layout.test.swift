import Foundation

@main struct ProjectLayoutTests {
    static func main() {
        let root = "/home/agent/work"
        let first = root + "/new-project"
        let next = root + "/my-project"
        precondition(ProjectLayout.defaultPath(root: root) == first)
        precondition(ProjectLayout.title(first) == "New project")
        precondition(ProjectLayout.slug("  Мой   проект  ") == "Мой-проект")
        precondition(ProjectLayout.slug("new project") == "new-project")
        precondition(ProjectLayout.slug("../outside") == nil)
        precondition(ProjectLayout.slug(".hidden") == nil)
        precondition(ProjectLayout.slug("a/b") == nil)
        precondition(ProjectLayout.slug("a\\b") == nil)
        precondition(ProjectLayout.isDirectChild(first, root: root))
        precondition(!ProjectLayout.isDirectChild(root, root: root))
        precondition(!ProjectLayout.isDirectChild(first + "/agent-folder", root: root))
        precondition(!ProjectLayout.isDirectChild(root + "/.hidden", root: root))
        precondition(ProjectLayout.ordered([root, next, first, first, first + "/nested"], root: root) == [first, next])
        precondition(ProjectLayout.restoredDirectory("/old/work/my-project", sourceRoot: "/old/work", targetRoot: root) == next)
        precondition(ProjectLayout.restoredDirectory("/old/work/new-project", sourceRoot: "/old/work", targetRoot: root) == first)
        precondition(ProjectLayout.restoredDirectory("/old/work", sourceRoot: "/old/work", targetRoot: root) == first)
        precondition(ProjectLayout.restoredDirectory("/external/path", sourceRoot: "/old/work", targetRoot: root) == first)
        print("Project layout passed")
    }
}
