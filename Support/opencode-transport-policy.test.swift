import Foundation

@main
struct OpenCodeTransportPolicyTests {
    static func main() {
        let normalize = OpenCodeTransportPolicy.normalizeBaseURL
        precondition(normalize("code.example.com")?.absoluteString == "https://code.example.com")
        precondition(normalize("192.168.1.5:4096")?.absoluteString == "https://192.168.1.5:4096")
        precondition(normalize("10.0.0.2:443/")?.scheme == "https")
        precondition(normalize("localhost:4096")?.scheme == "https")
        precondition(normalize("[::1]:4096")?.scheme == "https")
        precondition(normalize("server.local")?.scheme == "https")
        precondition(normalize("https://code.example.com/subpath/")?.absoluteString == "https://code.example.com/subpath")
        for insecure in ["http://192.168.1.5:4096", "http://127.0.0.1:4096", "http://server.local", "HTTP://public.example.com"] {
            precondition(normalize(insecure) == nil)
            precondition(OpenCodeTransportPolicy.explicitlyInsecure(insecure))
        }
        precondition(normalize("https://user:pass@code.example.com") == nil)
        precondition(normalize("ftp://code.example.com") == nil)
        let base = URL(string: "https://code.example.com/api")!
        precondition(OpenCodeTransportPolicy.sameSecureOrigin(URL(string: "https://code.example.com:443/api/info")!, base))
        precondition(!OpenCodeTransportPolicy.sameSecureOrigin(URL(string: "https://code.example.com:4096/api/info")!, base))
        precondition(!OpenCodeTransportPolicy.sameSecureOrigin(URL(string: "http://code.example.com/api/info")!, base))
        precondition(!OpenCodeTransportPolicy.sameSecureOrigin(URL(string: "https://other.example.com/api/info")!, base))
        print("OpenCode TLS-only transport and origin checks passed")
    }
}
