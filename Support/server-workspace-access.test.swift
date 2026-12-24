import Foundation

@main struct ServerWorkspaceAccessTests {
    static func main() {
        precondition(ServerWorkspaceAccess.absolutePath("/home/agent/work/../..") == "/home")
        precondition(ServerWorkspaceAccess.absolutePath("/tmp") == "/tmp")
        precondition(ServerWorkspaceAccess.absolutePath("/../../") == "/")
        precondition(ServerWorkspaceAccess.absolutePath("/a//b/./c/..") == "/a/b")
        precondition(ServerWorkspaceAccess.absolutePath("home/agent") == nil)
        precondition(ServerWorkspaceAccess.absolutePath("/home/\0") == nil)
        precondition(ServerWorkspaceAccess.contains("/home/agent/work/project", root: "/home/agent/work"))
        precondition(!ServerWorkspaceAccess.contains("/home/agent/work/../", root: "/home/agent/work"))
        precondition(!ServerWorkspaceAccess.contains("/home/agent/work2", root: "/home/agent/work"))
        precondition(ServerWorkspaceAccess.contains("/home", root: "/"))
        for engine in ["codex","claude","hermes"] {
            precondition(ServerWorkspaceAccess.restartCommand(engine: engine).contains(engine + "-setup.sh"))
            precondition(ServerWorkspaceAccess.restartCommand(engine: engine).hasSuffix("-- restart"))
        }
        print("Remote path scope and restart command checks passed.")
    }
}
