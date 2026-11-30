import Foundation

/// 本机在校园网（教学区或宿舍区）的登录会话。
public enum CampusSession: Equatable, Sendable {
    case srun(SrunOnlineInfo)
    case eportal(EPortalOnlineInfo)

    public var area: AuthMethod {
        switch self {
        case .srun: return .srun
        case .eportal: return .eportal
        }
    }

    public var account: String {
        switch self {
        case .srun(let info): return info.username
        case .eportal(let info): return info.account
        }
    }

    /// 认证服务器看到的在线 IP（经路由器上网时是路由器的 IP）。
    public var onlineIP: String {
        switch self {
        case .srun(let info): return info.onlineIP
        case .eportal(let info): return info.onlineIP
        }
    }

    public var usedBytes: Int64 {
        switch self {
        case .srun(let info): return info.usedBytes
        case .eportal(let info): return info.usedBytes
        }
    }

    public var usedSeconds: Int64 {
        switch self {
        case .srun(let info): return info.usedSeconds
        case .eportal(let info): return info.usedSeconds
        }
    }

    /// 注销该会话。本来就不在线时返回 nil。
    public func logout() async throws -> String? {
        switch self {
        case .srun(let info): return try await SrunClient().logout(info: info)
        case .eportal: return try await EPortalClient().logout()
        }
    }
}

/// 校园网登录状态，决定“注销”是否可用。
public enum CampusSessionState: Equatable, Sendable {
    /// 尚未查询。
    case unknown
    case online(CampusSession)
    /// 能连上认证服务器，但本机没有登录。
    case offline
    /// 教学区、宿舍区的认证服务器都连不上（不在校园网内）。
    case unreachable

    public var session: CampusSession? {
        if case .online(let session) = self { return session }
        return nil
    }

    /// 同时查询教学区与宿舍区。
    public static func query() async -> CampusSessionState {
        async let srun = probe { try await SrunClient().onlineInfo().map(CampusSession.srun) }
        async let dorm = probe { try await EPortalClient().onlineInfo().map(CampusSession.eportal) }
        let results = await [srun, dorm]
        if let session = results.compactMap({ $0 }).compactMap({ $0 }).first { return .online(session) }
        return results.contains { $0 != nil } ? .offline : .unreachable
    }

    /// 返回 nil 表示服务器不可达；`.some(nil)` 表示可达但未登录。
    private static func probe(_ query: @Sendable () async throws -> CampusSession?) async -> CampusSession?? {
        do { return .some(try await query()) } catch { return nil }
    }
}

public enum AccountMatch {
    /// 规范化账号：去空白、忽略大小写与运营商后缀（如 “@dx”）。
    public static func normalize(_ account: String) -> String {
        let trimmed = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.split(separator: "@", maxSplits: 1).first.map(String.init) ?? trimmed
    }

    /// 当前登录账号与设置账号不同（且未被确认为同一人的别名）时返回当前登录账号。
    public static func mismatch(current: String, saved: String?, aliases: [String]) -> String? {
        guard let saved else { return nil }
        let now = normalize(current)
        guard !now.isEmpty, now != normalize(saved), !aliases.map(normalize).contains(now) else { return nil }
        return current
    }

    public static func mismatchText(current: String, saved: String) -> String {
        "当前登录账号 \(current) 与设置账号 \(saved) 不同，注销后将使用设置账号登录。"
    }
}
