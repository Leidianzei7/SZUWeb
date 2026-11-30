import Foundation
import Testing
@testable import SZUWebCore

/// 与桌面版共用的固定向量，涵盖 C++ 参考输出和示例账号的 Swift 编码输出。
struct SrunCryptoTests {
    struct Vector: Decodable { let content: String; let key: String; let expected: String }

    @Test func xEncodeMatchesReference() throws {
        let url = try #require(Bundle.module.url(forResource: "srun-vectors", withExtension: "json"))
        let vectors = try JSONDecoder().decode([Vector].self, from: Data(contentsOf: url))
        for v in vectors {
            let got = SrunCrypto.srunBase64(SrunCrypto.xEncode(Array(v.content.utf8), key: Array(v.key.utf8)))
            #expect(got == v.expected, "content=\(v.content)")
        }
    }

    @Test func hmacMD5RFC2202() {
        #expect(SrunCrypto.hmacMD5Hex(key: "Jefe", message: "what do ya want for nothing?")
                == "750c783e6ab0b503eaa86e310a5db738")
    }

    @Test func sha1Known() {
        #expect(SrunCrypto.sha1Hex("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d")
    }

    @Test func infoJSONMatchesNlohmannDump() {
        let json = SrunCrypto.infoJSON(username: "2021000000", password: "a\"b\\c/深", ip: "1.2.3.4", acid: "2")
        #expect(json == #"{"username":"2021000000","password":"a\"b\\c/深","ip":"1.2.3.4","acid":"2","enc_ver":"srun_bx1"}"#)
    }

    @Test func percentEncodeMatchesCurl() {
        #expect(percentEncode(",0,2021 abc~-._") == "%2C0%2C2021%20abc~-._")
        #expect(percentEncode("p@ss+/=") == "p%40ss%2B%2F%3D")
    }

    @Test func portalMessages() {
        #expect(PortalMessages.translate("E2553") == "帐号或密码错误")
        #expect(PortalMessages.translate("not_online_error") == "当前设备不在线")
        #expect(PortalMessages.describe(["error": "login_error", "ecode": "E2531", "error_msg": "x"], fallback: "f") == "用户不存在")
        #expect(PortalMessages.describe(["error": "weird"], fallback: "f") == "weird")
    }

    @Test func jsonp() throws {
        let d = try parseJSONP(#"jQuery_1({"error":"ok","st":1})"#)
        #expect(SrunClient.isSuccess(d))
    }
}
