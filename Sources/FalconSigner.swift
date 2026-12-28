import Foundation

// __NS_hxfalcon (sig4) signer for www.kuaishou.com web APIs.
// Reimplemented in Swift from the publicly documented algorithm structure
// (device-info prefix + BLAKE2s-variant digest + LFSR stream + XOR container).
// Pure Foundation, no dependencies. One instance per app session:
// startupRandom / count / guardCount feed into every signature.

final class FalconSigner {
    static let shared = FalconSigner()

    private var startupRandom: Int64
    private var count: Int64 = 100
    private var guardCount: Int64 = 100
    private let scriptsLen: Int64 = 24
    private let secsStack = "spatchRequest (https://p23-plat.wskwai.com/kos/nlav111422/ks-web/assets/index-bZyTA7JL.js:32:235479)"
    private let sdkVersion: Int64 = 43468
    private let lock = NSLock()

    init() {
        startupRandom = Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// Sign a www-side request. `query` excludes __NS_hxfalcon/caver.
    /// `bodyJSON` is the JSON body string when content type is JSON, else nil.
    /// www side omits empty form/requestBody keys from the sign input.
    func sign(path: String, query: [(String, String)], bodyJSON: String?) -> String {
        lock.lock()
        defer { lock.unlock() }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let rand48 = Int64.random(in: 0...281474976710655)
        return encode(path: path, query: query, bodyJSON: bodyJSON, nowMs: nowMs, rand48: rand48)
    }

    private func encode(path: String, query: [(String, String)], bodyJSON: String?,
                        nowMs: Int64, rand48: Int64) -> String {
        let prefix = Self.devicePrefix(scriptsLen: scriptsLen, guardCount: guardCount,
                                       secsStack: secsStack, secsCount: count)
        guardCount += 1

        // Serialize sign input: path + sorted "k=v" items (caver first in
        // insertion but sorting decides final order) + JSON body if present.
        var items: [String] = ["caver=2"]
        for (k, v) in query where !k.contains("__NS") {
            items.append("\(k)=\(v)")
        }
        items.sort()
        var serialized = path + items.joined()
        if let bodyJSON, !bodyJSON.isEmpty, bodyJSON != "{}" {
            serialized += bodyJSON
        } else if bodyJSON == "{}" {
            // www side: empty JSON body key omitted from sign input.
        }

        let stream = Self.ctsApply(Array(Self.blakeHex(serialized + prefix).utf8))
        let xorDigest: [UInt8] = [45, 211, 69, 192]
        let digest = (0..<4).map { String(format: "%02x", stream[$0] ^ xorDigest[$0 % 4]) }.joined()

        let envRaw: [UInt8] = [0xe0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        let xorEnv: [UInt8] = [123, 86, 62, 218]
        let env = (0..<envRaw.count).map { String(format: "%02x", envRaw[$0] ^ xorEnv[$0 % 4]) }.joined()

        let body = "4b54" + Self.leHex(sdkVersion, 2) + "ab"
            + Self.leHex(startupRandom, 6)
            + Self.leHex(rand48, 6)
            + "0100000001"
            + Self.leHex(count ^ 3131873467, 4)
            + digest
            + Self.leHex(nowMs ^ 3360347992, 6)
            + env + Self.hexChecksum(env)
        count += 1
        return prefix + "$HE_" + Self.container(body, checksum: Self.hexChecksum(body))
    }

    // MARK: - Device prefix (HUDR_)

    static func devicePrefix(scriptsLen: Int64, guardCount: Int64,
                             secsStack: String, secsCount: Int64) -> String {
        var blob: [UInt8] = [45, 61, 0, 2]
        blob += [68, 0] + le(scriptsLen, 4)
        blob += [112, 0] + le(guardCount, 4)
        blob += [114, 1] + le(Int64(secsStack.count), 2) + Array(secsStack.utf8)
        blob += [115, 0] + le(secsCount, 4)
        let xored = blob.map { $0 ^ 35 }
        return "HUDR_" + b64URL(chacha(xored))
    }

    static func le(_ value: Int64, _ nbytes: Int) -> [UInt8] {
        if nbytes >= 4 && value >= (1 << 32) { return [255, 255, 255, 255] }
        return (0..<nbytes).map { UInt8((value >> (8 * $0)) & 0xFF) }
    }

    static func leHex(_ value: Int64, _ nbytes: Int) -> String {
        (0..<nbytes).map { String(format: "%02x", (value >> (8 * $0)) & 0xFF) }.joined()
    }

    static func b64URL(_ data: [UInt8]) -> String {
        Data(data).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: ".")
    }

    static func hexChecksum(_ hex: String) -> String {
        let bytes = hexToBytes(hex)
        let total = bytes.reduce(0) { $0 + Int($1) }
        let v = total > 255 ? ((-total) & 0xFF) : (total & 0xFF)
        return String(format: "%02x", v)
    }

    static func container(_ hex: String, checksum: String) -> String {
        let raw = hexToBytes(hex + checksum)
        guard let key = raw.last else { return "" }
        var out = raw.dropLast().map { $0 ^ key }
        out.append(key)
        return out.map { String(format: "%02x", $0) }.joined()
    }

    static func hexToBytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            out.append(UInt8(hex[idx..<next], radix: 16) ?? 0)
            idx = next
        }
        return out
    }

    // MARK: - ChaCha20 variant (fixed constants)

    static func rotl(_ x: UInt32, _ n: UInt32) -> UInt32 { (x << n) | (x >> (32 - n)) }
    static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

    static func chachaBlock(_ state: [UInt32]) -> [UInt32] {
        var w = state
        for _ in 0..<10 {
            for (a, b, c, d) in [(0,4,8,12),(1,5,9,13),(2,6,10,14),(3,7,11,15),
                                 (0,5,10,15),(1,6,11,12),(2,7,8,13),(3,4,9,14)] {
                w[a] = w[a] &+ w[b]; w[d] = rotl(w[d] ^ w[a], 16)
                w[c] = w[c] &+ w[d]; w[b] = rotl(w[b] ^ w[c], 12)
                w[a] = w[a] &+ w[b]; w[d] = rotl(w[d] ^ w[a], 8)
                w[c] = w[c] &+ w[d]; w[b] = rotl(w[b] ^ w[c], 7)
            }
        }
        return (0..<16).map { w[$0] &+ state[$0] }
    }

    static func chacha(_ data: [UInt8]) -> [UInt8] {
        var state: [UInt32] = [394484062, 2378328696, 630790222, 1922531795,
                               4183807412, 394484062, 1106561997, 2378328696,
                               630790222, 2546784104, 2891127470, 1922531795,
                               1, 2215853858, 1643070585, 1849059804]
        var block = chachaBlock(state)
        var out: [UInt8] = []
        var k = 0
        for byte in data {
            if k == 64 {
                state[12] = state[12] &+ 1
                block = chachaBlock(state)
                k = 0
            }
            out.append(byte ^ UInt8((block[k >> 2] >> ((k & 3) << 3)) & 0xFF))
            k += 1
        }
        return out
    }

    // MARK: - BLAKE2s variant

    static let sigma: [[Int]] = [
        [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15],
        [14,10,4,8,9,15,13,6,1,12,0,2,11,7,5,3],
        [11,8,12,0,5,2,15,13,10,14,3,6,7,1,9,4],
        [7,9,3,1,13,12,11,14,2,6,5,10,4,0,15,8],
        [9,0,5,7,2,4,10,15,14,1,11,12,6,8,3,13],
        [2,12,6,10,0,11,8,3,4,13,7,5,15,14,1,9],
        [12,5,1,15,14,13,4,10,0,7,6,3,9,2,8,11],
        [13,11,7,14,12,1,3,9,5,0,15,4,8,6,2,10],
        [6,15,14,9,11,3,0,8,12,2,13,7,1,4,10,5],
        [10,2,8,4,7,6,1,5,15,11,9,14,3,12,13,0],
    ]
    static let blakeIV: [UInt32] = [2837534710, 2845986804, 2436420605, 706843635,
                                    719254516, 2557931286, 2596197199, 2432949778]

    static func blakeG(_ v: inout [UInt32], _ a: Int, _ b: Int, _ c: Int, _ d: Int,
                       _ x: UInt32, _ y: UInt32) {
        v[a] = v[a] &+ v[b] &+ x; v[d] = rotr(v[d] ^ v[a], 16)
        v[c] = v[c] &+ v[d];      v[b] = rotr(v[b] ^ v[c], 12)
        v[a] = v[a] &+ v[b] &+ y; v[d] = rotr(v[d] ^ v[a], 8)
        v[c] = v[c] &+ v[d];      v[b] = rotr(v[b] ^ v[c], 7)
    }

    static func blakeCompress(_ h: inout [UInt32], _ words: [UInt32], _ off: Int,
                              _ counter: Int, _ length: Int, _ final: Bool) {
        var v = h + blakeIV
        v[12] ^= UInt32(counter & 0xFFFFFFFF)
        if final { v[14] ^= 0xFFFFFFFF }
        var m = [UInt32](repeating: 0, count: 16)
        for i in 0..<length { m[i % 16] ^= words[off + i] }
        for sg in sigma {
            blakeG(&v, 0, 4, 8, 12, m[sg[0]], m[sg[1]])
            blakeG(&v, 1, 5, 9, 13, m[sg[2]], m[sg[3]])
            blakeG(&v, 2, 6, 10, 14, m[sg[4]], m[sg[5]])
            blakeG(&v, 3, 7, 11, 15, m[sg[6]], m[sg[7]])
            blakeG(&v, 0, 5, 10, 15, m[sg[8]], m[sg[9]])
            blakeG(&v, 1, 6, 11, 12, m[sg[10]], m[sg[11]])
            blakeG(&v, 2, 7, 8, 13, m[sg[12]], m[sg[13]])
            blakeG(&v, 3, 4, 9, 14, m[sg[14]], m[sg[15]])
        }
        for i in 0..<8 { h[i] = h[i] ^ v[i] ^ v[i + 8] }
    }

    static func blakeHex(_ text: String) -> String {
        var raw = Array(text.utf8)
        while raw.count % 4 != 0 { raw.append(0) }
        var words: [UInt32] = []
        for i in stride(from: 0, to: raw.count, by: 4) {
            words.append(UInt32(raw[i]) | UInt32(raw[i+1]) << 8
                         | UInt32(raw[i+2]) << 16 | UInt32(raw[i+3]) << 24)
        }
        var h = blakeIV
        h[0] ^= 16842784
        var remain = words.count, off = 0, counter = 0
        while remain > 64 {
            counter += 64; remain -= 64
            blakeCompress(&h, words, off, counter, 64, false)
            off += 64
        }
        counter += remain
        blakeCompress(&h, words, off, counter, remain, true)
        return h.map { String(format: "%08x", $0) }.joined()
    }

    // MARK: - LFSR stream (cts)

    static func ctsApply(_ data: [UInt8]) -> [UInt8] {
        let eo: [UInt8] = [98,0,0,128, 49,117,185,253, 224,172,104,36, 223,155,87,19,
                           32,0,0,64, 2,0,0,16, 255,255,255,127, 255,255,255,63,
                           0,0,0,240, 0,0,0,192, 0,0,0,128, 255,255,255,15]
        func u32(_ lo: Int) -> UInt32 {
            UInt32(eo[lo]) | UInt32(eo[lo+1]) << 8 | UInt32(eo[lo+2]) << 16 | UInt32(eo[lo+3]) << 24
        }
        var r0 = u32(12), r1 = u32(8), r2 = u32(4)
        let p0 = u32(0), f1 = u32(16), f2 = u32(20)
        let m0 = u32(24), m1 = u32(28), m2 = u32(44)
        let h0 = u32(40), h1 = u32(36), h2 = u32(32)
        let key = Array("Vuz4fCHxn1CO".utf8)
        for i in 0..<4 {
            let byte = UInt32(key[i + 4])
            r0 = (r0 << 8) | byte
            r1 = (r1 << 8) | byte
            r2 = (r2 << 8) | byte
        }
        if r0 == 0 { r0 = 324508639 }
        if r1 == 0 { r1 = 610839776 }
        if r2 == 0 { r2 = 4256789809 }

        func next() -> Int {
            var out = 0
            var b0: UInt32 = r1 & 1
            var b1: UInt32 = r2 & 1
            for _ in 0..<8 {
                if r0 & 1 != 0 {
                    r0 = (r0 ^ (p0 >> 1)) | h0
                    if r1 & 1 != 0 {
                        r1 = (r1 ^ (f1 >> 1)) | h1
                        b0 = 1
                    } else {
                        r1 = (r1 >> 1) & m1
                        b0 = 0
                    }
                } else {
                    r0 = (r0 >> 1) & m0
                    if r2 & 1 != 0 {
                        r2 = (r2 ^ (f2 >> 1)) | h2
                        b1 = 1
                    } else {
                        r2 = (r2 >> 1) & m2
                        b1 = 0
                    }
                }
                out = (out << 1) | Int(b0 ^ b1)
                if out > 127 { out -= 256 } else if out < -128 { out += 256 }
            }
            return out
        }
        return data.map { UInt8((Int($0) ^ (next() + 3)) & 0xFF) }
    }
}
