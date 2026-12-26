import Foundation
import Security

@main struct TelegramPhoneLoginTests {
    static func main() {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 3072
        ]
        let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, nil)!
        let publicKey = SecKeyCopyPublicKey(privateKey)!
        let external = SecKeyCopyExternalRepresentation(publicKey, nil)! as Data
        let attempt = TelegramPhoneLogin.attemptID()
        let cipher = TelegramPhoneLogin.seal(["value": "fixture-code"], attempt: attempt, step: 2, key: external)!
        let encrypted = Data(base64Encoded: cipher)!
        precondition(encrypted.count == 384)
        precondition(!cipher.contains("fixture-code"))
        let plain = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionOAEPSHA256, encrypted as CFData, nil)! as Data
        let obj = try! JSONSerialization.jsonObject(with: plain) as! [String: Any]
        precondition(obj["value"] as? String == "fixture-code")
        precondition(obj["attempt"] as? String == attempt && obj["step"] as? Int == 2)
        precondition(TelegramPhoneLogin.isHTTPS("https://example.test"))
        precondition(!TelegramPhoneLogin.isHTTPS("http://example.test"))
        precondition(!TelegramPhoneLogin.isHTTPS("https://user:pass@example.test"))
        precondition(TelegramPhoneLogin.parse(#"OPENED_TG_LOGIN={"state":"code","step":2}"#)?.step == 2)
        precondition(TelegramPhoneLogin.parse(#"OPENED_TG_LOGIN={"state":"fake","step":2}"#) == nil)
        precondition(TelegramPhoneLogin.normalizedPhone("+1 (202) 555-0123") == "+12025550123")
        precondition(TelegramPhoneLogin.normalizedPhone("+91 00000 00000") == "+910000000000")
        precondition(TelegramPhoneLogin.normalizedPhone("+1\u{00A0}202 555 0123") == "+12025550123")
        precondition(TelegramPhoneLogin.normalizedPhone("12025550123") == nil)
        precondition(TelegramPhoneLogin.normalizedPhone("+1abc2025550123") == nil)
        precondition(TelegramPhoneLogin.normalizedPhone("+0123456789") == nil)
        precondition(TelegramPhoneLogin.normalizedAPIID(" 123456\n") == "123456")
        precondition(TelegramPhoneLogin.normalizedAPIHash("  " + String(repeating: "a", count: 32) + "\n") == String(repeating: "a", count: 32))
        precondition(TelegramPhoneLogin.normalizedAPIHash("") == nil)
        print("TelegramPhoneLogin Security framework and input validation tests passed")
    }
}
