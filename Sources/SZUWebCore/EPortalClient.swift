import Foundation

/// 当前设备在宿舍区 Dr.COM 系统中的在线信息（/drcom/chkstatus）。
public struct EPortalOnlineInfo: Equatable, Sendable {
    public var account: String
    public var onlineIP: String
    public var usedBytes: Int64
    public var usedSeconds: Int64
    public var vlanID: Int64 = 0
}

/// 宿舍区（ePortal / Dr.COM）认证：http://172.30.255.42:801/eportal/portal/login
extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}

public struct EPortalClient: Sendable {
    public static let loginBase = "http://172.30.255.42:801/eportal/portal/login"
    public static let logoutBase = "http://172.30.255.42:801/eportal/portal/logout"
    /// 网页端请求中的 AC 地址与脚本版本（抓包所得）。
    static let acIP = "172.30.255.41"
    static let jsVersion = "4.1.3"
    /// 状态查询与注销接口在 80 端口（与网页端“注销页”一致）。
    public static let drcomBase = "http://172.30.255.42/drcom/"

    public init() {}

    /// 查询当前设备在线信息；未在线返回 nil。
    public func onlineInfo() async throws -> EPortalOnlineInfo? {
        let json = try await drcom("chkstatus", stage: "查询在线信息失败")
        guard Self.isOK(json["result"]) else { return nil }
        let ip = json.string("v46ip").isEmpty ? json.string("v4ip") : json.string("v46ip")
        // Dr.COM：time 单位为分钟，flow 单位为 KB。
        return EPortalOnlineInfo(account: json.string("uid"), onlineIP: ip,
                                 usedBytes: json.int64("flow") * 1024, usedSeconds: json.int64("time") * 60,
                                 vlanID: json.int64("vid"))
    }

    /// 注销当前设备。与网页端在线页的“注销”按钮一致（login_method=1 → /eportal/portal/logout），
    /// 注销后再查询一次，确认确实已下线。
    /// - Returns: 服务器消息；当前设备本来就不在线时返回 nil（这是状态，不是错误）。
    public func logout() async throws -> String? {
        guard let info = try await onlineInfo() else { return nil }
        let query = buildQuery([
            ("callback", "dr1004"), ("login_method", "1"),
            ("user_account", "drcom"), ("user_password", "123"),   // 网页端固定传这两个占位值
            ("ac_logout", "0"), ("register_mode", "1"),
            ("wlan_user_ip", info.onlineIP), ("wlan_user_ipv6", ""), ("wlan_vlan_id", String(info.vlanID)),
            ("wlan_user_mac", "000000000000"), ("wlan_ac_ip", Self.acIP), ("wlan_ac_name", ""),
            ("jsVersion", Self.jsVersion), ("v", String(Int.random(in: 500...10499))), ("lang", "zh"),
        ])
        guard let url = URL(string: Self.logoutBase + "?" + query) else {
            throw AuthError.badResponse("请求参数编码失败")
        }
        let response: HTTPClient.Response
        do {
            response = try await HTTPClient(timeout: 8).get(url)
        } catch {
            throw AuthError.from(error, stage: "注销请求失败")
        }
        let json = try parseJSONP(response.text)
        let message = json.string("msg")
        guard Self.isOK(json["result"]) else {
            let detail = message.count > 1 ? message : "服务器返回 result=\(json.string("result"))\(message.isEmpty ? "" : "，msg=\(message)")"
            throw AuthError.rejected(detail)
        }
        // 确认确实已下线（网关处理可能稍有延迟）。
        for delay: UInt64 in [500_000_000, 1_500_000_000] {
            try? await Task.sleep(nanoseconds: delay)
            if case .success(nil) = await Result(catching: { try await onlineInfo() }) {
                return "已注销宿舍区登录"
            }
        }
        throw AuthError.rejected("服务器已确认注销，但仍显示在线，请稍后刷新")
    }

    private func drcom(_ path: String, stage: String) async throws -> [String: Any] {
        let query = buildQuery([("callback", "dr1002"), ("jsVersion", "4.X"),
                                ("v", String(Int.random(in: 500...10499))), ("lang", "zh")])
        guard let url = URL(string: Self.drcomBase + path + "?" + query) else {
            throw AuthError.badResponse("请求参数编码失败")
        }
        let response: HTTPClient.Response
        do {
            response = try await HTTPClient(timeout: 5).get(url)
        } catch {
            throw AuthError.from(error, stage: stage)
        }
        return try parseJSONP(response.text)
    }

    static func isOK(_ value: Any?) -> Bool {
        if let n = value as? NSNumber { return n.intValue == 1 }
        if let s = value as? String { return s == "1" || s == "ok" }
        return false
    }

    public func login(account: String, password: String) async throws -> String {
        // user_account 形如 ",0,账号"，逗号同样需要编码。
        let urlString = Self.loginBase
            + "?user_account=" + percentEncode(",0," + account)
            + "&user_password=" + percentEncode(password)
        guard let url = URL(string: urlString) else {
            throw AuthError.badResponse("请求参数编码失败")
        }
        let http = HTTPClient()
        let response: HTTPClient.Response
        do {
            response = try await http.get(url)
        } catch {
            throw AuthError.from(error, stage: "登录请求失败")
        }
        let text = response.text
        let json: [String: Any]
        do {
            json = try parseJSONP(text)
        } catch {
            throw AuthError.badResponse(text.isEmpty ? "服务器返回空响应" : "服务器响应解析失败")
        }
        let result = json["result"].map { ($0 as? NSNumber)?.intValue ?? Int("\($0)") ?? 1 } ?? 1
        let message = json.string("msg")
        if result == 0 || message.contains("认证成功") {
            return message.isEmpty || message.contains("认证成功") ? "认证成功" : message
        }
        throw AuthError.rejected(message.isEmpty ? "认证失败" : message)
    }
}
