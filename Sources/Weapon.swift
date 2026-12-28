import Foundation
import CommonCrypto

// kww / kwfv1 / kwscode / kwssectoken local generation (webweapon SDK
// first-visit fallback form, documented as accepted by the server).
// AES-128-CBC + PKCS7, IV == key, base64 output, K..W..<tag>.. shell.

enum Weapon {
    static let fingerprintKey = "K8wm5PvY9nX7qJc2"
    static let tokenKey = "H4tL6rNd3vB9xM5k"
    static let productName = "kuaishou-vision"
    static let href = "https://www.kuaishou.com/new-reco"

    static func randomString(_ n: Int) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<n).map { _ in alphabet.randomElement()! })
    }

    static func aesEncryptBase64(plain: String, key: String) -> String {
        let keyBytes = Array(key.utf8)
        let data = Array(plain.utf8)
        var out = [UInt8](repeating: 0, count: data.count + kCCBlockSizeAES128)
        var outLen = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                             CCOptions(kCCOptionPKCS7Padding),
                             keyBytes, keyBytes.count, keyBytes,
                             data, data.count, &out, out.count, &outLen)
        guard status == kCCSuccess else { return "" }
        return Data(out.prefix(outLen)).base64EncodedString()
    }

    static func wrap(_ cipherB64: String, tag: String) -> String {
        guard cipherB64.count > 6 else { return cipherB64 }
        let head = cipherB64.prefix(4)
        let mid = cipherB64.dropFirst(4).dropLast(2)
        let tail = cipherB64.suffix(2)
        return "K\(head)W\(mid)\(tag)\(tail)"
    }

    static func encodeURI(_ s: String) -> String {
        // JS encodeURI: leaves ;/?:@&=+$-_.!~*'()#, unescaped.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: ";/?:@&=+$-_.!~*'()#,")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func buildKwfv1(did: String) -> String {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let plain = "\(encodeURI(String(href.prefix(80))))|\(did)|\(productName)|\(nowMs)|\(randomString(8))"
        return wrap(aesEncryptBase64(plain: plain, key: fingerprintKey), tag: "F")
    }

    static func buildKwscode(did: String, secToken: String) -> String {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let plain = "\(encodeURI(String(href.prefix(80))))|\(did)|\(productName)|\(nowMs)|\(secToken.prefix(8))"
        return wrap(aesEncryptBase64(plain: plain, key: tokenKey), tag: "S")
    }
}

/// Guest session: locally generated did + webweapon cookies, persisted.
final class GuestSession {
    static let shared = GuestSession()

    let did: String
    let didv: String
    let kwfv1: String
    private var kwscode: String
    private var kwssectoken: String
    private var issuedAt: Date

    private init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: "ks_did"), !saved.isEmpty {
            did = saved
        } else {
            let hex = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            did = "web_" + hex
            defaults.set(did, forKey: "ks_did")
        }
        didv = String(Int64(Date().timeIntervalSince1970 * 1000))
        if let saved = defaults.string(forKey: "ks_kwfv1"), !saved.isEmpty {
            kwfv1 = saved
        } else {
            kwfv1 = Weapon.buildKwfv1(did: did)
            defaults.set(kwfv1, forKey: "ks_kwfv1")
        }
        kwssectoken = Weapon.randomString(64)
        kwscode = Weapon.buildKwscode(did: did, secToken: kwssectoken)
        issuedAt = Date()
    }

    var kww: String { kwfv1 }

    var cookieHeader: String {
        // kwscode/kwssectoken live ~6 minutes; renew when stale.
        if Date().timeIntervalSince(issuedAt) > 300 {
            kwssectoken = Weapon.randomString(64)
            kwscode = Weapon.buildKwscode(did: did, secToken: kwssectoken)
            issuedAt = Date()
        }
        let pairs: [(String, String)] = [
            ("did", did),
            ("didv", didv),
            ("kwfv1", kwfv1),
            ("kwscode", kwscode),
            ("kwssectoken", kwssectoken),
            ("kwpsecproductname", Weapon.productName),
            ("kpf", "PC_WEB"),
            ("clientid", "3"),
        ]
        return pairs.map { "\($0.0)=\($0.1)" }.joined(separator: "; ")
    }
}
