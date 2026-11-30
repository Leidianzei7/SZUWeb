import Foundation

public enum AuthMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, srun, eportal
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return "自动（教学区优先）"
        case .srun: return "仅教学区"
        case .eportal: return "仅宿舍区"
        }
    }
}

public enum AuthMethod: String, Codable, Sendable {
    case srun = "教学区"
    case eportal = "宿舍区"
    case none = "—"
}

public struct AuthOutcome: Sendable {
    public var success: Bool
    public var method: AuthMethod
    public var message: String
    public var localIP: String
    public var date: Date
    /// 认证服务器接受了登录，但外网仍然无法访问（例如账号欠费、被限制上网）。此时 `success == false`。
    public var blockedAfterLogin = false
}

/// 组合两种认证方式：与参考实现一致，SRun 失败后回退 ePortal。
public enum Authenticator {
    /// 认证并确认外网真的可达。认证服务器返回成功（或“该设备已在线”）但外网仍不通时，
    /// 视为失败并标记 `blockedAfterLogin`，避免把“已认证但被限制上网”当成成功反复重试。
    public static func loginVerified(account: String, password: String, mode: AuthMode) async -> AuthOutcome {
        await verify(await login(account: account, password: password, mode: mode))
    }

    /// 认证成功后稍等片刻再探测外网（网关放行可能有延迟），共探测 `delays.count` 次。
    static func verify(_ outcome: AuthOutcome, delays: [Double] = [1, 2],
                       probe: @Sendable () async -> Bool = { await NetworkProbe.isOnline() }) async -> AuthOutcome {
        guard outcome.success else { return outcome }
        for delay in delays {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            if await probe() { return outcome }
        }
        var blocked = outcome
        blocked.success = false
        blocked.blockedAfterLogin = true
        blocked.message = "已登录\(outcome.method.rawValue)，但无法访问外网，可能已欠费或被限制访问。"
        blocked.date = Date()
        return blocked
    }

    public static func login(account: String, password: String, mode: AuthMode) async -> AuthOutcome {
        var srunError = ""
        var eportalError = ""

        if mode != .eportal {
            do {
                let msg = try await SrunClient().login(account: account, password: password)
                return AuthOutcome(success: true, method: .srun, message: msg,
                                   localIP: NetworkProbe.localIPv4() ?? "", date: Date())
            } catch {
                srunError = error.localizedDescription
            }
        }
        if mode != .srun {
            do {
                let msg = try await EPortalClient().login(account: account, password: password)
                return AuthOutcome(success: true, method: .eportal, message: msg,
                                   localIP: NetworkProbe.localIPv4() ?? "", date: Date())
            } catch {
                eportalError = error.localizedDescription
            }
        }

        srunError = trimmingEndPunctuation(srunError)
        eportalError = trimmingEndPunctuation(eportalError)
        let message: String
        switch mode {
        case .srun: message = "教学区：\(srunError)"
        case .eportal: message = "宿舍区：\(eportalError)"
        case .auto:
            message = srunError == eportalError
                ? "教学区、宿舍区：\(srunError)"
                : "教学区：\(srunError)；宿舍区：\(eportalError)"
        }
        return AuthOutcome(success: false, method: .none, message: message,
                           localIP: NetworkProbe.localIPv4() ?? "", date: Date())
    }
}
