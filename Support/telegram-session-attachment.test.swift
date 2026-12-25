import Foundation

@main struct TelegramSessionAttachmentTests {
    private static func le16(_ value: Int) -> [UInt8] {
        [UInt8(value & 255), UInt8((value >> 8) & 255)]
    }
    private static func le32(_ value: Int) -> [UInt8] {
        le16(value & 65535) + le16((value >> 16) & 65535)
    }
    // Minimal ZIP central directory and end record, no real session material.
    private static func archive(name: String) -> Data {
        let bytes = Array(name.utf8)
        var central = Array(repeating: UInt8(0), count: 46)
        central.replaceSubrange(0..<4, with: le32(0x02014b50))
        central.replaceSubrange(28..<30, with: le16(bytes.count))
        central += bytes
        var end = Array(repeating: UInt8(0), count: 22)
        end.replaceSubrange(0..<4, with: le32(0x06054b50))
        end.replaceSubrange(8..<10, with: le16(1))
        end.replaceSubrange(10..<12, with: le16(1))
        end.replaceSubrange(12..<16, with: le32(central.count))
        return Data(central + end)
    }
    static func main() {
        precondition(TelegramSessionAttachment.sensitiveName("tdata.zip"))
        precondition(TelegramSessionAttachment.sensitiveName("key_datas"))
        precondition(TelegramSessionAttachment.sensitiveName("gotd.session.default.user.example.json"))
        precondition(!TelegramSessionAttachment.sensitiveName("architecture.zip"))
        precondition(TelegramSessionAttachment.looksLikeSession(name: "archive.zip", data: archive(name: "Telegram Desktop/tdata/key_datas")))
        precondition(TelegramSessionAttachment.looksLikeSession(name: "archive.zip", data: archive(name: "Telegram Desktop\\tdata\\key_data")))
        precondition(!TelegramSessionAttachment.looksLikeSession(name: "archive.zip", data: archive(name: "project/main.swift")))
        precondition(!TelegramSessionAttachment.looksLikeSession(name: "notes.txt", data: Data("tdata is a session".utf8)))
        precondition(!TelegramSessionAttachment.looksLikeSession(name: "archive.zip", data: Data([0x50, 0x4b])))
        print("Telegram session attachment protection passed")
    }
}
