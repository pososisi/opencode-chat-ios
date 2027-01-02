import Foundation

@main struct ProjectAttachmentTests {
    static func main() {
        func marker(_ path: String) -> String { "[[opened-file: {\"path\":\"\(path)\"}]]" }
        for path in ["out/beat.wav", "Документы/файл.pdf", "empty.txt", "my folder/image.png"] {
            precondition(ProjectAttachmentRequest.validPath(path))
        }
        for path in ["/x", "../x", "x/../../x", ".hidden/file", "x//file", "x/", "https://x", "a\\b", "x%20", "x?y", "x#y", "x\n", " token.txt", "out/credentials.json", "out/foo.har.gz", "key.pem", "id_rsa.pub", "secrets.txt", "auth.json", "env.local", "out/private-key.txt"] {
            precondition(!ProjectAttachmentRequest.validPath(path), path)
        }
        let fenced = "```json\n" + marker("no.pdf") + "\n```"
        let indented = "    " + marker("no.png")
        let text = ["hello", marker("out/beat.wav"), marker("out/beat.wav"), fenced, indented, "prefix " + marker("no.txt")].joined(separator: "\n")
        let result = ProjectAttachmentRequest.extract(text)
        precondition(result.requests.map(\.path) == ["out/beat.wav"])
        precondition(result.text == ["hello", fenced, indented, "prefix " + marker("no.txt")].joined(separator: "\n"))
        let cap = ProjectAttachmentRequest.extract((0..<9).map { marker("\($0).txt") }.joined(separator: "\n"))
        precondition(cap.requests.count == 5 && cap.text.isEmpty)
        precondition(ProjectAttachmentRequest.parse("[[opened-file: {\"path\":\"ok.txt\",\"url\":\"https://invalid\"}]]") == nil)
        precondition(ProjectAttachmentRequest.permitsMediaPreview(extension: "wav", header: Data("RIFF1234WAVE".utf8)))
        precondition(!ProjectAttachmentRequest.permitsMediaPreview(extension: "mp4", header: Data("#EXTM3U".utf8)))
        precondition(!ProjectAttachmentRequest.permitsMediaPreview(extension: "png", header: Data("<svg>".utf8)))
        print("Project attachments: passed")
    }
}
