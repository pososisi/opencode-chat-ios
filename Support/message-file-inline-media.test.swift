import Foundation

@main struct MessageFileInlineMediaTests {
    static func main() throws {
        let decoder = JSONDecoder()
        let filename = "voice-3e144a3f-bfcc-4889-9041-d869943a8b36.m4a"
        // Native V2 FileAttachment uses raw base64 in data, not a data URI.
        let fixture = """
        {"data":"AQIDBA==","mime":"audio/mp4","source":{"type":"inline"},"name":"\(filename)"}
        """
        let file = try decoder.decode(MessageFile.self, from: Data(fixture.utf8))
        precondition(file.hasInlineMedia)
        precondition(file.displayName == filename)
        precondition(file.inlineMediaURI == "data:audio/mp4;base64,AQIDBA==")
        precondition(file.decodedInlineMedia()?.data == Data([1, 2, 3, 4]))
        for source in [
            #"{"uri":"data:audio/mp4;base64,AQIDBA==","mime":"audio/mp4"}"#,
            #"{"source":{"type":"inline","uri":"data:audio/mp4;base64,AQIDBA=="},"mime":"audio/mp4"}"#
        ] {
            let legacy = try decoder.decode(MessageFile.self, from: Data(source.utf8))
            precondition(legacy.hasInlineMedia)
            precondition(legacy.inlineMediaURI == "data:audio/mp4;base64,AQIDBA==")
            precondition(legacy.decodedInlineMedia()?.data == Data([1, 2, 3, 4]))
        }
        for source in [
            #"{"uri":"https://example.com/voice.m4a","mime":"audio/mp4"}"#,
            #"{"data":"AQIDBA==","mime":"audio/mp4","source":{"type":"uri","uri":"file:///private/data"}}"#,
            #"{"data":"AQIDBA==","mime":"text/plain","source":{"type":"inline"}}"#,
            #"{"data":"AQIDBA==","mime":"audio/mp4;base64,evil","source":{"type":"inline"}}"#,
            #"{"name":"voice.m4a","mime":"audio/mp4"}"#
        ] {
            let nonInline = try decoder.decode(MessageFile.self, from: Data(source.utf8))
            precondition(!nonInline.hasInlineMedia && nonInline.inlineMediaURI == nil)
            precondition(nonInline.decodedInlineMedia() == nil)
        }
        for bad in ["AQIDBA=", "AQIDBB==", "AQIDBA== ", "notBase64"] {
            let payload = try JSONSerialization.data(withJSONObject: ["data": bad, "mime": "audio/mp4", "source": ["type": "inline"]])
            precondition(try! decoder.decode(MessageFile.self, from: payload).decodedInlineMedia() == nil)
        }
        print("Native and legacy inline media schema checks passed")
    }
}
