import Testing
@testable import SZUWebCore

struct AccountMatchTests {
    @Test func sameAccountNoNote() {
        #expect(AccountMatch.mismatch(current: "demo-card", saved: "demo-card", aliases: []) == nil)
        #expect(AccountMatch.mismatch(current: " demo-card@dx ", saved: "demo-card", aliases: []) == nil)
    }

    @Test func differentAccountShowsNote() {
        #expect(AccountMatch.mismatch(current: "demo-card", saved: "demo-student", aliases: []) == "demo-card")
        #expect(AccountMatch.mismatchText(current: "demo-card", saved: "demo-student")
                == "当前登录账号 demo-card 与设置账号 demo-student 不同，注销后将使用设置账号登录。")
    }

    @Test func confirmedAliasSuppressesNote() {
        #expect(AccountMatch.mismatch(current: "demo-card", saved: "demo-student", aliases: ["demo-card"]) == nil)
    }

    @Test func noSavedAccountOrEmptyCurrent() {
        #expect(AccountMatch.mismatch(current: "demo-card", saved: nil, aliases: []) == nil)
        #expect(AccountMatch.mismatch(current: "", saved: "demo-student", aliases: []) == nil)
    }
}
