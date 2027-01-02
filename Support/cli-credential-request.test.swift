// swiftc Sources/Models/CLIHubCatalog.swift Sources/Models/CLICredentials.swift Sources/Models/CLICredentialRequest.swift Support/cli-credential-request.test.swift -o /tmp/cli-key-card && /tmp/cli-key-card
import Foundation

@main struct CredentialRequestTests {
    static func main() {
        let slugs = ["exa", "anygen", "novita", "minimax"]
        func marker(_ slug: String) -> String { "[[opened-cli-key: {\"tool\":\"\(slug)\"}]]" }
        for id in slugs {
            let input = "Please configure this integration.\n" + marker(id)
            let parsed = CLICredentialRequest.extract(input)
            precondition(parsed.requests.map(\.toolID) == [id])
            precondition(parsed.text == "Please configure this integration.")
        }
        let exa = marker("exa")
        precondition(CLICredentialRequest.suppressAutomaticSpeech(exa))
        precondition(CLICredentialRequest.suppressAutomaticSpeech("[[opened-cli-key: invalid secret syntax"))
        precondition(!CLICredentialRequest.suppressAutomaticSpeech("A normal message."))
        let duplicate = CLICredentialRequest.extract(exa + "\n" + exa + "\n" + marker("novita"))
        precondition(duplicate.requests.map(\.toolID) == ["exa", "novita"] && duplicate.text.isEmpty)
        let rejected = [
            marker("blender"), marker("safari"), marker("unknown"), marker("EXA"),
            marker("../exa"), marker("exa\\n"), marker("exa; cat key"),
            "[[opened-cli-key: {\"tool\":\"exa\",\"key\":\"secret\"}]]",
            "[[opened-cli-key: {\"tool\":\"exa\",\"host\":\"evil.example\"}]]",
            "[[opened-cli-key: {\"tool\":\"exa\",\"variable\":\"ANYGEN_API_KEY\"}]]",
            "[[opened-cli-key: {\"tool\":\"novita\",\"tool\":\"exa\"}]]",
            "[[opened-cli-key: {\"tool\":12}]]",
            "inline " + exa, exa + " trailing text",
            "> " + exa, "    " + exa, "\t" + exa,
            "```json\n" + exa + "\n```", "~~~~\n" + exa + "\n~~~\n" + exa,
            exa.dropLast().description
        ]
        for input in rejected {
            let result = CLICredentialRequest.extract(input)
            precondition(result.requests.isEmpty && result.text == input, input)
        }
        let exampleAndProposal = "```json\n" + exa + "\n```\n" + exa
        let result = CLICredentialRequest.extract(exampleAndProposal)
        precondition(result.requests.map(\.toolID) == ["exa"])
        precondition(result.text == "```json\n" + exa + "\n```")
        print("CLI credential request: all strict parser cases passed")
    }
}
