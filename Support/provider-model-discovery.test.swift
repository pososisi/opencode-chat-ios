import Foundation

@main
struct ProviderModelDiscoveryTest {
    static func main() throws {
        let endpoint = ProviderModelDiscovery.endpoint
        precondition(endpoint(" https://example.com/v1/ ", .openAI)?.absoluteString == "https://example.com/v1/models")
        precondition(endpoint("https://example.com/proxy/v1", .openAI)?.absoluteString == "https://example.com/proxy/v1/models")
        precondition(endpoint("https://example.com", .anthropic)?.absoluteString == "https://example.com/v1/models")
        precondition(endpoint("https://example.com/v1", .anthropic)?.absoluteString == "https://example.com/v1/models")
        for bad in ["", "http://example.com/v1", "https://user:pass@example.com/v1", "https://example.com/v1?key=abc", "https://example.com/v1#other", "https:///v1"] {
            precondition(endpoint(bad, .openAI) == nil)
        }
        precondition(ProviderModelDiscovery.isCodexAddress("https://example.com/v1"))
        precondition(!ProviderModelDiscovery.isCodexAddress("https://example.com:8080/v1"))
        precondition(!ProviderModelDiscovery.isCodexAddress("https://127.0.0.1/v1"))
        precondition(!ProviderModelDiscovery.isCodexAddress("https://gateway.local/v1"))
        precondition(ProviderModelDiscovery.isCodexModel("other/model:free"))
        precondition(!ProviderModelDiscovery.isCodexModel("bad!model"))
        precondition(!ProviderModelDiscovery.isCodexModel(String(repeating: "a", count: 129)))
        precondition(ProviderModelDiscovery.ids(in: "one, two, one, ") == ["one", "two"])
        precondition(ProviderModelDiscovery.ids(in: "one; two\nthird") == ["one", "two", "third"])
        precondition(ProviderModelDiscovery.append("two", to: "one, ", limit: 32) == "one, two,")
        precondition(ProviderModelDiscovery.append("one", to: "one, ", limit: 32) == "one, ")
        precondition(ProviderModelDiscovery.append("two", to: "one, ", limit: 1) == "two,")
        precondition(ProviderModelDiscovery.append("three", to: "one, two, ", limit: 2) == "one, two, ")
        let ids = try ProviderModelDiscovery.parse(Data(#"{"data":[{"id":"one"},{"id":"one"},{"id":"other/model:free"},{"id":"bad,id"},{"id":"bad name"},{"id":"bad\nname"},{"display_name":"Not an ID"}]}"#.utf8))
        precondition(ids == ["one", "other/model:free"])
        let echoed = try ProviderModelDiscovery.parse(Data(#"{"data":[{"id":"prefix-TESTKEY"},{"id":"valid"},{"id":"fake\u202e"}]}"#.utf8), excludingSecret: "TESTKEY")
        precondition(echoed == ["valid"])
        let many = try JSONSerialization.data(withJSONObject: ["data": (0..<150).map { ["id": "model-\($0)"] }])
        let manyIDs = try ProviderModelDiscovery.parse(many)
        precondition(manyIDs.count == 150)
        precondition(manyIDs.last == "model-149")
        do {
            _ = try ProviderModelDiscovery.parse(Data(#"{"error":{"message":"no models"}}"#.utf8))
            preconditionFailure("error object accepted as catalog")
        } catch {}
        print("Provider discovery endpoint, parser and selection passed")
    }
}
