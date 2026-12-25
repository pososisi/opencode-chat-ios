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
        print("Node runtime version parsing passed")
    }
}
