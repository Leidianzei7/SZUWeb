import Foundation
import Testing
@testable import SZUWebCore

struct AuthVerifyTests {
    private func outcome(_ success: Bool) -> AuthOutcome {
        AuthOutcome(success: success, method: .srun, message: "该设备已在线", localIP: "10.0.0.2", date: Date())
    }

    @Test func reachableStaysSuccess() async {
        let r = await Authenticator.verify(outcome(true), delays: [0, 0]) { true }
        #expect(r.success && !r.blockedAfterLogin)
    }

    @Test func unreachableBecomesBlockedFailure() async {
        let r = await Authenticator.verify(outcome(true), delays: [0, 0]) { false }
        #expect(!r.success && r.blockedAfterLogin)
        #expect(r.message == "已登录教学区，但无法访问外网，可能已欠费或被限制访问。")
    }

    @Test func failureIsNotProbed() async {
        let r = await Authenticator.verify(outcome(false), delays: [0]) { Issue.record("不应探测"); return true }
        #expect(!r.success && !r.blockedAfterLogin)
    }
}

struct ErrorTextTests {
    @Test func trailingPunctuationRemoved() {
        #expect(trimmingEndPunctuation("TLS错误导致安全连接失败。") == "TLS错误导致安全连接失败")
        #expect(trimmingEndPunctuation("连接超时") == "连接超时")
        #expect(trimmingEndPunctuation(" A connection error occurred. ") == "A connection error occurred")
    }

    @Test func tlsErrorIsShort() {
        let e = AuthError.from(URLError(.secureConnectionFailed), stage: "登录请求失败")
        #expect(e.localizedDescription == "安全连接失败")
    }
}
