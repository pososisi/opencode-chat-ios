import Foundation

@main struct ToolWorkflowTests {
    static func main() throws {
        let steps: [ToolWorkflow.Step] = [
            .init(kind: .cli, reference: "shotcut", tool: nil, task: "Inspect exported JSON"),
            .init(kind: .mcp, reference: "context7", tool: "resolve-library-id", task: "Look up the library"),
            .init(kind: .api, reference: "fetch-report", tool: nil, task: "Read the report"),
            .init(kind: .command, reference: "finish-report", tool: nil, task: "Prepare output from report")
        ]
        let recipe = ToolWorkflow(id: "report", title: "Report", steps: steps)
        let encoded = recipe.encoded()!
        precondition(ToolWorkflow.parse(encoded, file: recipe.fileName) == recipe)
        precondition(ToolWorkflow.parse(encoded, file: "OPENED-WORKFLOW-other.json") == nil)
        precondition(ToolWorkflow.id(from: "../OPENED-WORKFLOW-report.json") == nil)
        precondition(ToolWorkflow.id(from: "OPENED-WORKFLOW-../report.json") == nil)
        precondition(ToolWorkflow.parse(Data(repeating: 32, count: ToolWorkflow.maximumBytes+1), file: recipe.fileName) == nil)
        let invalid: [[String: Any]] = [
            ["kind":"cli","reference":"shotcut","task":"test","shell":"cat private"],
            ["kind":"mcp","reference":"demo","task":"test"],
            ["kind":"command","reference":"../demo","task":"test"],
            ["kind":"api","reference":"report","task":"api_key=secret-fixture"],
            ["kind":"mcp","reference":"demo","tool":"x;cmd","task":"test"],
            ["kind":"cli","reference":"shotcut","task":"visit https://example.test"],
            ["kind":"cli","reference":"shotcut","task":"Bearer fake-long-token"],
            ["kind":"cli","reference":"shotcut","task":"[[opened-run: x]]"]
        ]
        for item in invalid {
            let bad = try JSONSerialization.data(withJSONObject: ["version":1,"id":"report","title":"Report","steps":[item]])
            precondition(ToolWorkflow.parse(bad, file: recipe.fileName) == nil)
        }
        precondition(ToolWorkflow(id:"report",title:"Report",steps:Array(repeating:steps[0],count:9)).encoded() == nil)
        precondition(ToolWorkflow(id:"report",title:"Report",steps:[]).encoded() == nil)
        let prompt = recipe.launchMessage!
        precondition(prompt.contains("stop and request it") && prompt.contains("No hidden retries") && prompt.contains("ordinary permitted native tool") && prompt.contains("OPENED-COMMANDS/<id>.md"))
        print("Project workflow schema and safe explicit launch contract passed")
    }
}
