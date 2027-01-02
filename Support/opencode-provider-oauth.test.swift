import Foundation

@main struct OpenCodeProviderOAuthTests {
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func main() throws {
        typealias API = OpenCodeProviderOAuth
        let raw = """
        {"location":{},"data":[
          {"id":"openai","name":"OpenAI","methods":[
             {"type":"key","label":"API key"},
             {"type":"oauth","id":"device","label":"ChatGPT device"},
             {"type":"oauth","id":"browser","label":"ChatGPT browser","form":[{"type":"string","key":"region","title":"Region","required":true,"options":[{"value":"us","label":"US"},{"value":"eu","label":"EU"}]}]},
             {"type":"oauth","id":"unsafe","label":"Unsupported","form":[{"type":"external","key":"bad","url":"https://example.com"}]},
             {"type":"oauth","id":"hidden","label":"Hidden","form":[{"type":"string","key":"bad","hidden":true}]},
             {"type":"oauth","id":"../bad","label":"Traversal"}
          ],"connections":[]},
          {"id":"github-copilot","name":"GitHub Copilot","methods":[{"type":"oauth","id":"device","label":"Device login"}],"connections":[{"type":"credential","id":"crd_1","method":"oauth","label":"Account"}]},
          {"id":"other","name":"Other","methods":[],"connections":[{"type":"credential","id":"crd_2","method":"key","label":"API key"}]},
          {"id":"expired","name":"Expired","methods":[],"connections":[{"type":"credential","id":"crd_3","method":"oauth","label":"Expired","status":{"status":"needs_auth","message":"expired"}}]}
        ]}
        """
        let integrations = try decode(API.Response<[API.Integration]>.self, raw).data
        let methods = integrations.flatMap(\.oauthMethods)
        precondition(methods.map(\.methodID) == ["device","browser","device"])
        precondition(methods[0].connected == false && methods[2].connected)
        precondition(!integrations[2].oauthConnected && !integrations[3].oauthConnected)
        let form = integrations[0].methods[2]
        precondition(form.answer(["region":"eu"]) == ["region":"eu"])
        precondition(form.answer(["region":"unknown"]) == nil)
        precondition(form.answer(["region":"us","extra":"unexpected"]) == nil)
        precondition(form.answer([:]) == nil)
        for value in ["..", ".", "a/b", "a%2fb", "a?foo", "a#foo", ""] {
            precondition(!API.validPart(value))
        }
        let attempt = try decode(API.Response<API.Attempt>.self, """
        {"location":{},"data":{"attemptID":"at_abc","url":"https://auth.openai.com/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fauth%2Fcallback","instructions":"Open the browser and paste the redirect.","mode":"auto","paste":true,"time":{"created":1,"expires":2}}}
        """).data
        precondition(attempt.state(id: "id")?.paste == true)
        precondition(attempt.state(id: "id", afterSubmission: true)?.needsCode == false)
        precondition(attempt.acceptsCode("http://localhost:1455/auth/callback?code=value&state=one"))
        precondition(!attempt.acceptsCode("http://localhost:1456/auth/callback?code=value&state=one"))
        precondition(!attempt.acceptsCode("http://localhost:1455/auth/callback?code=value"))
        precondition(!attempt.acceptsCode("http://localhost:1455/auth/callback?code=value&code=other&state=one"))
        precondition(!attempt.acceptsCode("https://example.com/?code=value&state=one"))
        let device = try decode(API.Attempt.self, """
        {"attemptID":"attempt1","url":"https://github.com/login/device","instructions":"Enter ABCD-EFGH","mode":"auto","time":{"created":1,"expires":2}}
        """)
        precondition(device.state(id: "id")?.needsCode == false)
        precondition(!device.acceptsCode("some-code"))
        for url in ["http://auth.example.com", "https://127.0.0.1", "https://user:password@example.com", "file:///secret"] {
            let bad = try decode(API.Attempt.self, """
            {"attemptID":"a","url":"\(url)","instructions":"x","mode":"code"}
            """)
            precondition(bad.state(id: "id") == nil)
        }
        for status in ["pending","complete","failed","expired"] {
            let result = try decode(API.Response<API.Status>.self, """
            {"data":{"status":"\(status)","message":"Do not deliver raw server errors"}}
            """)
            precondition(result.data.status == status)
        }
        print("OpenCode provider OAuth wire/schema and validation checks passed")
    }
}
