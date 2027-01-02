import Foundation

@main struct NodeRuntimeStatusTests {
    static func main() {
        let valid = "OPENED_NODE:/home/agent/.opened-chat/node-v24.24.0/bin/node\nOPENED_NODE_VERSION:v24.24.0"
        let node = IntegrationNodeRuntime.parseInstalled(valid)
        precondition(node?.version == "v24.24.0")
        precondition(node?.isManaged == true)
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE:/usr/bin/node\nOPENED_NODE_VERSION:v24.24.0")?.isManaged == false)
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE:/home/agent/.nvm/versions/node/v24.24.0/bin/node\nOPENED_NODE_VERSION:v24.24.0")?.isManaged == false)
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE:/home/agent/.opened-chat/node-v24.24.0-recovery.Abcd1234/bin/node\nOPENED_NODE_VERSION:v24.24.0")?.isManaged == true)
        precondition(node?.path.hasSuffix("/bin/node") == true)
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE:/usr/bin/node\nOPENED_NODE_VERSION:v22.22.1")?.version == "v22.22.1")
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE_MISSING") == nil)
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE:relative/node\nOPENED_NODE_VERSION:v22.22.1") == nil)
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE:/usr/bin/other\nOPENED_NODE_VERSION:v22.22.1") == nil)
        precondition(IntegrationNodeRuntime.parseInstalled("OPENED_NODE:/usr/bin/node\nOPENED_NODE_VERSION:invalid") == nil)
        precondition(!IntegrationNodeRuntime.checkCommand().contains("split('.')"))
        precondition(!IntegrationNodeRuntime.checkCommand(contextMode: true).contains("split('.')"))

        // All engines must resolve a scoped verified Node pair.
        for engine in ["opencode", "opencode-free", "codex", "claude", "hermes", "ensemble"] {
            for (contextMode, kind) in [(false, "gateway"), (true, "context")] {
                let expected = "host-profile.py\" node " + kind + " '" + engine + "'"
                precondition(IntegrationNodeRuntime.checkCommand(contextMode: contextMode, engine: engine).contains(expected))
                precondition(IntegrationNodeRuntime.ensureScript(contextMode: contextMode, engine: engine).contains(expected))
            }
        }
        // Shell-significant characters remain a single literal token.
        let engine = "test';$(echo BAD)"
        let quotedEngine = #"'test'\'';$(echo BAD)'"#
        precondition(IntegrationNodeRuntime.probe(engine: engine).contains("node gateway " + quotedEngine))
        let ensure = IntegrationNodeRuntime.ensureScript(engine: "codex")
        precondition(ensure.contains("host-profile.py"))
        precondition(ensure.contains("$profile\" verify"))
        precondition(ensure.contains("$profile\" gnu-node"))
        precondition(ensure.contains("sha256sum -c -"))
        precondition(ensure.contains("opened_node_path=$(opened_node diagnose)"))
        precondition(IntegrationNodeRuntime.checkCommand().contains("2>/dev/null"))
        print("Node runtime version parsing and scoped command checks passed")
    }
}
