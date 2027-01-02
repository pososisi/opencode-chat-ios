import Foundation

@main struct NativePluginAttachmentTests {
    static func main() {
        let wav = Data([82, 73, 70, 70, 0, 0, 0, 0, 87, 65, 86, 69])
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let audio: [String: Any] = ["type": "audio", "mimeType": "audio/wav", "data": wav.base64EncodedString(), "_meta": ["filename": "SECRET"]]
        let image: [String: Any] = ["type": "image", "mimeType": "image/png", "data": png.base64EncodedString()]
        let zip: [String: Any] = ["type": "resource", "resource": ["uri": "file:///secrets/key.pem", "mimeType": "application/zip", "blob": Data([0x50,0x4b,0x05,0x06]).base64EncodedString()]]
        let link: [String: Any] = ["type": "resource_link", "uri": "https://example.com/song.wav", "mimeType": "audio/wav"]
        let metadata: [String: Any] = ["type": "text", "text": "audio content", "_meta": audio]
        func item(_ content: [[String: Any]], status: String = "completed", type: String = "mcpToolCall") -> [String: Any] {
            ["id":"tool-1", "type":type, "status":status, "result":["content": content], "error":NSNull()]
        }
        let found = NativePluginAttachment.extract(from: item([audio, link, image, zip, metadata]))
        precondition(found.count == 3)
        precondition(found.map(\.id) == ["tool-1:0","tool-1:2","tool-1:3"])
        precondition(found.map(\.fileName) == ["artifact-1.wav", "artifact-3.png", "artifact-4.zip"])
        precondition(found[0].validatedBytes() == wav && found[0].isAudio)
        precondition(found[1].validatedBytes() == png && found[1].isImage)
        precondition(found[2].validatedBytes() != nil)
        let nonce = UUID(uuidString: "DEADBEEF-FEED-1234-9876-000000000001")!
        precondition(found[0].projectSavePath(directory: "/home/agent/work/project", nonce: nonce) ==
            "/home/agent/work/project/plugin-artifact-deadbeef-feed-1234-9876-000000000001.wav")
        for invalid in ["", "/", "relative", "/home/agent/work/../project", "/home/agent/work/project/", "/home/agent/work/./project", "/home/agent/work/.hidden", "/home/agent/work/foo\\bar"] {
            precondition(found[0].projectSavePath(directory: invalid) == nil)
        }
        precondition(found[0].projectSavePath(directory: "/work/project") != found[0].projectSavePath(directory: "/work/project"))
        precondition(NativePluginAttachment.extract(from: item([audio], status: "inProgress")).isEmpty)
        precondition(NativePluginAttachment.extract(from: item([audio], status: "failed")).isEmpty)
        precondition(NativePluginAttachment.extract(from: item([audio], type: "agentMessage")).isEmpty)
        var failed = item([audio])
        failed["error"] = ["message":"failed"]
        precondition(NativePluginAttachment.extract(from: failed).isEmpty)
        failed = item([audio]); failed["result"] = ["content":[audio], "isError":true]
        precondition(NativePluginAttachment.extract(from: failed).isEmpty)
        precondition(NativePluginAttachment.extract(from: item([link, metadata])).isEmpty)
        let linked = NativePluginAttachment.extract(from: item([link, metadata]), threadID: "thread-1", turnID: "turn-1")
        precondition(linked.count == 1)
        let origin = linked[0]
        precondition(origin.id == "tool-1:0" && origin.fileName == "artifact-1.wav")
        precondition(origin.reference?.threadID == "thread-1" && origin.reference?.turnID == "turn-1" && origin.reference?.itemID == "tool-1" && origin.reference?.contentIndex == 0)
        precondition(origin.validatedBytes() == nil)
        precondition(origin.validatedNativeResponse(mime:"audio/wav", base64:wav.base64EncodedString()) == wav)
        precondition(origin.validatedNativeResponse(mime:"audio/mpeg", base64:wav.base64EncodedString()) == nil)
        precondition(origin.validatedNativeResponse(mime:"audio/wav", base64:png.base64EncodedString()) == nil)
        precondition(found[0].validatedNativeResponse(mime:"audio/wav", base64:wav.base64EncodedString()) == nil)
        precondition(NativePluginAttachment.extract(from: item([link]), threadID:"", turnID:"turn-1").isEmpty)
        precondition(NativePluginAttachment.extract(from: item([["type":"resource_link","uri":"https://example.com","mimeType":"text/html"]]), threadID:"thread-1", turnID:"turn-1").isEmpty)
        var changed = link; changed["uri"] = "https://example.com/another.wav"
        precondition(NativePluginAttachment.extract(from:item([changed]), threadID:"thread-1", turnID:"turn-1").first != origin)
        precondition(NativePluginAttachment.extract(from: item([["type":"audio","mimeType":"image/png","data":png.base64EncodedString()]])).isEmpty)
        precondition(NativePluginAttachment.extract(from: item([["type":"resource","resource":["mimeType":"application/octet-stream","blob":wav.base64EncodedString()]]])).isEmpty)
        precondition(NativePluginAttachment.extract(from: item([["type":"resource","resource":["mimeType":"audio/wav","blob":wav.base64EncodedString(),"text":"x"]]])).isEmpty)
        precondition(NativePluginAttachment.extract(from: item(Array(repeating:audio,count:8))).count == 4)
        for invalid in ["a===","____", "YQ=A", "https://evil.com", "UklGRgAAAABXQVZF    ", Data("wrong magic".utf8).base64EncodedString()] {
            let result = NativePluginAttachment.extract(from: item([["type":"audio","mimeType":"audio/wav","data":invalid]]))
            precondition(result.first?.validatedBytes() == nil)
        }
        let huge = String(repeating:"A", count:NativePluginAttachment.maximumEncodedBytes + 4)
        precondition(NativePluginAttachment.extract(from:item([["type":"audio","mimeType":"audio/wav","data":huge]])).isEmpty)
        // Valid decoded length beyond cap, with encoded length still inside its ceiling.
        let tooBig = Data(repeating:0, count:NativePluginAttachment.maximumBytes + 1).base64EncodedString()
        let over = NativePluginAttachment.extract(from:item([["type":"audio","mimeType":"audio/wav","data":tooBig]]))
        precondition(over.first?.validatedBytes() == nil)
        print("Native MCP attachment tests passed")
    }
}
