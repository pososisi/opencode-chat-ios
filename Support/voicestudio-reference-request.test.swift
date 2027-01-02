import Foundation

@main struct ReferenceRequestTest {
    static func main() {
        let marker = #"[[opened-voice-reference: {"text":"Привет!","instructions":"тихо"}]]"#
        let parsed = VoiceStudioReferenceRequest.extract("Here\n" + marker + "\nDone")
        precondition(parsed.text == "Here\nDone")
        precondition(parsed.request?.text == "Привет!" && parsed.request?.instructions == "тихо")
        for raw in [
            "```swift\n" + marker + "\n```",
            "~~~\n" + marker + "\n~~~",
            "````\n```\n" + marker + "\n````",
            marker + "\n" + marker,
            "prefix " + marker,
            #"[[opened-voice-reference: {"text":"x","reference":"../../etc"}]]"#,
            #"[[opened-voice-reference: {"text":"https://url","instructions":""}]]"#,
            #"[[opened-voice-reference: {"text":"sk-1234567890123456"}]]"#,
            #"[[opened-voice-reference: {"text":"abc\nxyz"}]]"#,
            "[[opened-voice-reference: {bad}]]"
        ] {
            precondition(VoiceStudioReferenceRequest.extract(raw).request == nil)
            precondition(VoiceStudioReferenceRequest.extract(raw).text == raw)
        }
        precondition(VoiceStudioReferenceRequest.extract(#"[[opened-voice-reference: {"text":"Voice"}]]"#).request?.instructions == "")
        print("VoiceStudio reference proposal syntax, code-fence exclusion, malformed/ambiguous and URL/secret rejection passed")
    }
}
