import CryptoKit
import Foundation

/// 深澜 (SRun) 认证所需的加密原语，逐字节对齐网页端 Portal.js 与 AutoSZUWeb 的实现。
public enum SrunCrypto {
    static let srunAlphabet = Array("LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/3dlbfKwv6xztjI7DeBE45QA".utf8)
    static let standardAlphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)

    /// 每 4 字节按小端拼为一个 UInt32，可选在末尾追加原始字节长度。
    static func words(_ data: [UInt8], includeLength: Bool) -> [UInt32] {
        var values: [UInt32] = []
        values.reserveCapacity(data.count / 4 + 2)
        var index = 0
        while index < data.count {
            var value: UInt32 = 0
            for offset in 0..<4 where index + offset < data.count {
                value |= UInt32(data[index + offset]) << UInt32(offset * 8)
            }
            values.append(value)
            index += 4
        }
        if includeLength {
            values.append(UInt32(truncatingIfNeeded: data.count))
        }
        return values
    }

    /// XXTEA 变体（SRun xEncode）。
    public static func xEncode(_ content: [UInt8], key: [UInt8]) -> [UInt8] {
        if content.isEmpty { return [] }
        var v = words(content, includeLength: true)
        var k = words(key, includeLength: false)
        while k.count < 4 { k.append(0) }

        let n = v.count - 1
        var z = v[n]
        var y = v[0]
        let delta: UInt32 = 0x9E37_79B9
        var total: UInt32 = 0
        var rounds = 6 + 52 / (n + 1)

        func mix(_ p: Int, _ e: UInt32) -> UInt32 {
            var m = (z >> 5) ^ (y << 2)
            m = m &+ (((y >> 3) ^ (z << 4)) ^ (total ^ y))
            m = m &+ (k[Int((UInt32(p) & 3) ^ e)] ^ z)
            return m
        }

        while rounds > 0 {
            total = total &+ delta
            let e = (total >> 2) & 3
            for p in 0..<n {
                y = v[p + 1]
                v[p] = v[p] &+ mix(p, e)
                z = v[p]
            }
            y = v[0]
            v[n] = v[n] &+ mix(n, e)
            z = v[n]
            rounds -= 1
        }

        var output: [UInt8] = []
        output.reserveCapacity(v.count * 4)
        for value in v {
            output.append(UInt8(value & 0xFF))
            output.append(UInt8((value >> 8) & 0xFF))
            output.append(UInt8((value >> 16) & 0xFF))
            output.append(UInt8((value >> 24) & 0xFF))
        }
        return output
    }

    /// 标准 Base64 后替换为 SRun 自定义字母表（'=' 填充保持不变）。
    public static func srunBase64(_ data: [UInt8]) -> String {
        if data.isEmpty { return "" }
        let encoded = Data(data).base64EncodedData()
        var mapping = [UInt8](repeating: 0, count: 256)
        for i in 0..<256 { mapping[i] = UInt8(i) }
        for (i, c) in standardAlphabet.enumerated() { mapping[Int(c)] = srunAlphabet[i] }
        let mapped = encoded.map { mapping[Int($0)] }
        return String(decoding: mapped, as: UTF8.self)
    }

    public static func hmacMD5Hex(key: String, message: String) -> String {
        let mac = HMAC<Insecure.MD5>.authenticationCode(
            for: Data(message.utf8), using: SymmetricKey(data: Data(key.utf8)))
        return Data(mac).hexString
    }

    public static func sha1Hex(_ text: String) -> String {
        Data(Insecure.SHA1.hash(data: Data(text.utf8))).hexString
    }

    /// 构造 `info` 字段使用的 JSON（键顺序固定、紧凑、不转义 '/' 与非 ASCII，与 nlohmann::json::dump() 一致）。
    public static func infoJSON(username: String, password: String, ip: String, acid: String) -> String {
        let pairs: [(String, String)] = [
            ("username", username), ("password", password),
            ("ip", ip), ("acid", acid), ("enc_ver", "srun_bx1"),
        ]
        return "{" + pairs.map { "\"\($0.0)\":\"\(jsonEscape($0.1))\"" }.joined(separator: ",") + "}"
    }

    static func jsonEscape(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    /// `{SRBX1}` + SRun Base64(xEncode(info, challenge))
    public static func encodedInfo(username: String, password: String, ip: String, acid: String,
                                   challenge: String) -> String {
        let json = infoJSON(username: username, password: password, ip: ip, acid: acid)
        return "{SRBX1}" + srunBase64(xEncode(Array(json.utf8), key: Array(challenge.utf8)))
    }

    /// 登录 chksum：challenge 逐段前置后取 SHA1。
    public static func checksum(challenge c: String, username: String, hmd5: String, acid: String,
                                ip: String, n: String, type: String, info: String) -> String {
        sha1Hex(c + username + c + hmd5 + c + acid + c + ip + c + n + c + type + c + info)
    }
}

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
