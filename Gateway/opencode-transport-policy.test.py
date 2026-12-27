"""Regression checks for all OpenCode credential-bearing request sites."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
model = (root / "Sources/Models/OpenCodeTransportPolicy.swift").read_text()
client = (root / "Sources/Network/OpenCodeClient.swift").read_text()
store = (root / "Sources/Stores/AppStore.swift").read_text()
view = (root / "Sources/Views/LinkServerView.swift").read_text()

assert '"https://" + trimmed' in model
assert 'components.scheme?.lowercased() == "https"' in model
assert 'url.scheme?.lowercased() == "https"' in model
assert 'url.user == nil, url.password == nil' in model
assert 'candidate.port ?? 443' in model and 'base.port ?? 443' in model
assert 'OpenCodeTransportPolicy.normalizeBaseURL(value)' in client

pair = client.split("static func parsePairingLink", 1)[1].split("func fetchInfo", 1)[0]
assert 'OpenCodeTransportPolicy.isSecureURL(url)' in pair
assert 'OpenCodeTransportPolicy.isSecureURL(link.baseURL)' in pair
assert 'OpenCodeTransportPolicy.sameSecureOrigin(url, link.baseURL)' in pair
assert 'delegate: ProjectVideoNoRedirect()' in pair
assert 'OpenCodeTransportPolicy.sameSecureOrigin(finalURL, url)' in pair

make_url = client.split("private func makeURL", 1)[1].split("private func get", 1)[0]
assert 'OpenCodeTransportPolicy.isSecureURL(baseURL)' in make_url
assert 'OpenCodeTransportPolicy.sameSecureOrigin(url, baseURL)' in make_url
raw = client.split("private func performRaw", 1)[1].split("func fetchConfigDocuments", 1)[0]
assert raw.index("OpenCodeTransportPolicy.isSecureURL(baseURL)") < raw.index("authorizationHeader")
assert 'delegate: ProjectVideoNoRedirect()' in raw
assert 'OpenCodeTransportPolicy.sameSecureOrigin(finalURL, url)' in raw
video = client.split("func readProjectVideo", 1)[1].split("func readWorkspaceFile", 1)[0]
assert 'makeURL(' in video and 'delegate: ProjectVideoNoRedirect()' in video
assert 'OpenCodeTransportPolicy.sameSecureOrigin(finalURL, url)' in video
assert re.search(r"willPerformHTTPRedirection[\s\S]{0,200}completionHandler\(nil\)", client)
assert client.count("transport.data(for: request, delegate: ProjectVideoNoRedirect())") == 2
assert 'transport.data(for: request)' not in client
assert 'OpenCodeTransportPolicy.explicitlyInsecure(baseURL)' in store
assert 'OpenCodeTransportPolicy.explicitlyInsecure(link)' in store
assert 'OpenCodeTransportPolicy.explicitlyInsecure(serverURL)' in view
assert 'даже в локальной сети' in client
assert 'OpenCodeTransportPolicy.swift Support/opencode-transport-policy.test.swift' in (root / "codemagic.yaml").read_text()
print("OpenCode credentials: HTTPS-only, same-origin, no redirect, explicit UI notice")
