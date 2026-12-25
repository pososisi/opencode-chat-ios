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
        print("TelegramPhoneLogin Security framework tests passed")
    }
}
