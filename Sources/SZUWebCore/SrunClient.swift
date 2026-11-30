import Foundation

/// 当前设备在深澜系统中的在线信息（/cgi-bin/rad_user_info）。
public struct SrunOnlineInfo: Equatable, Sendable {
    public var username: String
    public var onlineIP: String
    public var productName: String
    public var usedBytes: Int64
    public var usedSeconds: Int64
    public var loginTime: Date?
    public var deviceCount: Int
    public var balance: String
}

/// 教学区（SRun / 深澜）认证：net.szu.edu.cn
public struct SrunClient: Sendable {
    public static let baseURL = URL(string: "https://net.szu.edu.cn")!

    public init() {}

    private func url(_ path: String, _ query: [(String, String)] = []) -> URL {
        var s = Self.baseURL.absoluteString + path
        if !query.isEmpty { s += "?" + buildQuery(query) }
        return URL(string: s)!
    }

    /// 从首页（含重定向后的地址）提取 ac_id，失败回退 "1"。
    func discoverAcId(_ http: HTTPClient) async -> String {
        guard let response = try? await http.get(url("/")) else { return "1" }
        if let final = response.url,
           let id = URLComponents(url: final, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "ac_id" })?.value, !id.isEmpty {
            return id
        }
        let body = response.text
        var search = body[...]
        while let range = search.range(of: "ac_id=") {
            let digits = search[range.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
            if !digits.isEmpty { return String(digits) }
            search = search[range.upperBound...]
        }
        return "1"
    }

    struct Challenge { let token: String; let clientIP: String }

    func getChallenge(_ http: HTTPClient, username: String) async throws -> Challenge {
        let response: HTTPClient.Response
        do {
            response = try await http.get(url("/cgi-bin/get_challenge",
                                              [("callback", "_"), ("username", username), ("ip", "")]))
        } catch {
            throw AuthError.from(error, stage: "获取认证挑战失败")
        }
        let json = try parseJSONP(response.text)
        let err = json.string("error")
        if !err.isEmpty && err != "ok" {
            throw AuthError.rejected(PortalMessages.describe(json, fallback: "获取认证挑战失败"))
        }
        let token = json.string("challenge")
        let ip = json.string("client_ip").isEmpty ? json.string("online_ip") : json.string("client_ip")
        guard !token.isEmpty, !ip.isEmpty else {
            throw AuthError.badResponse("认证服务器未返回 challenge 或客户端 IP")
        }
        return Challenge(token: token, clientIP: ip)
    }

    /// 教学区登录。成功返回服务器消息。
    public func login(account: String, password: String) async throws -> String {
        let http = HTTPClient()
        let acid = await discoverAcId(http)
        let challenge = try await getChallenge(http, username: account)
        let token = challenge.token
        let ip = challenge.clientIP

        let hmd5 = SrunCrypto.hmacMD5Hex(key: token, message: password)
        let info = SrunCrypto.encodedInfo(username: account, password: password, ip: ip,
                                          acid: acid, challenge: token)
        let n = "200", type = "1"
        let chksum = SrunCrypto.checksum(challenge: token, username: account, hmd5: hmd5,
                                         acid: acid, ip: ip, n: n, type: type, info: info)
        let query: [(String, String)] = [
            ("callback", "_"), ("action", "login"),
            ("username", account), ("password", "{MD5}" + hmd5),
            ("os", "Mac OS"), ("name", "Macintosh"), ("double_stack", "0"),
            ("info", info), ("chksum", chksum), ("ac_id", acid), ("ip", ip),
            ("n", n), ("type", type),
        ]
        let response: HTTPClient.Response
        do {
            response = try await http.get(url("/cgi-bin/srun_portal", query))
        } catch {
            throw AuthError.from(error, stage: "登录请求失败")
        }
        let json = try parseJSONP(response.text)
        if Self.isSuccess(json) {
            let suc = json.string("suc_msg")
            if suc == "ip_already_online_error" { return "该设备已在线" }
            return "认证成功"
        }
        throw AuthError.rejected(PortalMessages.describe(json, fallback: "认证失败"))
    }

    static func isSuccess(_ json: [String: Any]) -> Bool {
        if json.string("error") == "ok" || json.string("res") == "ok" { return true }
        if let st = json["st"] {
            if let n = st as? NSNumber { return n.intValue == 1 }
            if let s = st as? String { return s == "1" }
        }
        return false
    }

    /// 查询当前设备在线信息；未在线返回 nil。
    public func onlineInfo() async throws -> SrunOnlineInfo? {
        let http = HTTPClient(timeout: 6)
        let response: HTTPClient.Response
        do {
            response = try await http.get(url("/cgi-bin/rad_user_info", [("callback", "_")]))
        } catch {
            throw AuthError.from(error, stage: "查询在线信息失败")
        }
        let json = try parseJSONP(response.text)
        guard json.string("error") == "ok" else { return nil }
        let addTime = json.int64("add_time")
        return SrunOnlineInfo(
            username: json.string("user_name"),
            onlineIP: json.string("online_ip"),
            productName: json.string("products_name"),
            usedBytes: json.int64("sum_bytes"),
            usedSeconds: json.int64("sum_seconds"),
            loginTime: addTime > 0 ? Date(timeIntervalSince1970: TimeInterval(addTime)) : nil,
            deviceCount: Int(json.string("online_device_total")) ?? 0,
            balance: json.string("user_balance"))
    }

    /// 注销当前设备。深大 Portal 开启了 MacAuth，网页端走 rad_user_dm（带签名）；
    /// 若失败再回退到普通 srun_portal?action=logout。
    /// - Parameter info: 已查询到的在线信息；为 nil 时先查询一次。
    /// - Returns: 服务器消息；当前设备本来就不在线时返回 nil（这是状态，不是错误）。
    public func logout(info known: SrunOnlineInfo? = nil) async throws -> String? {
        var info = known
        if info == nil { info = try await onlineInfo() }
        guard let info else { return nil }
        let http = HTTPClient()
        let username = info.username
        let ip = info.onlineIP
        let time = String(Int(Date().timeIntervalSince1970))
        let unbind = "1"
        let sign = SrunCrypto.sha1Hex(time + username + ip + unbind + time)

        var firstError = ""
        do {
            let response = try await http.get(url("/cgi-bin/rad_user_dm", [
                ("callback", "_"), ("ip", ip), ("username", username),
                ("time", time), ("unbind", unbind), ("sign", sign),
            ]))
            let json = try parseJSONP(response.text)
            if Self.isSuccess(json) { return "已注销教学区登录" }
            firstError = PortalMessages.describe(json, fallback: "注销失败")
        } catch {
            firstError = AuthError.from(error, stage: "注销请求失败").localizedDescription
        }

        let acid = await discoverAcId(http)
        do {
            let response = try await http.get(url("/cgi-bin/srun_portal", [
                ("callback", "_"), ("action", "logout"),
                ("username", username), ("ip", ip), ("ac_id", acid),
            ]))
            let json = try parseJSONP(response.text)
            if Self.isSuccess(json) { return "已注销教学区登录" }
            throw AuthError.rejected(PortalMessages.describe(json, fallback: firstError))
        } catch let e as AuthError {
            throw e
        } catch {
            throw AuthError.from(error, stage: "注销请求失败")
        }
    }
}
