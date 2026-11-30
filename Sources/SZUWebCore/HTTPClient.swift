import Foundation

/// 一次认证流程使用的 HTTP 会话：独立 Cookie、短超时、校园认证服务器放行自签名证书。
final class HTTPClient: NSObject, URLSessionTaskDelegate {
    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"

    /// 只对校园网认证主机放宽 TLS 校验（与参考实现关闭校验的行为等价，但范围更小）。
    static let trustedHosts: Set<String> = ["net.szu.edu.cn", "172.30.255.42"]

    private var session: URLSession!

    init(timeout: TimeInterval = 12) {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.waitsForConnectivity = false
        // 不走系统代理：代理（非 TUN 模式）会把认证请求转给代理软件，未登录时代理出口不通，
        // 或规则把校园网域名发往远端节点，都会导致认证失败。空字典表示直连。
        config.connectionProxyDictionary = [:]
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept": "*/*"]
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    struct Response {
        let data: Data
        let url: URL?
        let statusCode: Int

        var text: String {
            if let s = String(data: data, encoding: .utf8) { return s }
            let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            return String(data: data, encoding: String.Encoding(rawValue: gb)) ?? String(decoding: data, as: UTF8.self)
        }
    }

    func get(_ url: URL) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        return Response(data: data, url: http?.url, statusCode: http?.statusCode ?? 0)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           Self.trustedHosts.contains(challenge.protectionSpace.host),
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

/// 百分号编码：仅保留 RFC 3986 非保留字符，与 curl_easy_escape 一致。
func percentEncode(_ value: String) -> String {
    var allowed = CharacterSet()
    allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

func buildQuery(_ items: [(String, String)]) -> String {
    items.map { "\($0.0)=\(percentEncode($0.1))" }.joined(separator: "&")
}

/// 解析 `callback({...})` 形式的 JSONP，返回内层字典。
func parseJSONP(_ text: String) throws -> [String: Any] {
    guard let start = text.firstIndex(of: "("), let end = text.lastIndex(of: ")"), start < end else {
        throw AuthError.badResponse(text.isEmpty ? "服务器返回空响应" : "响应格式错误")
    }
    let inner = text[text.index(after: start)..<end]
    guard let data = inner.data(using: .utf8),
          let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw AuthError.badResponse("响应 JSON 解析失败")
    }
    return object
}

public enum AuthError: LocalizedError {
    case network(String)
    case badResponse(String)
    case rejected(String)
    case missingCredentials

    public var errorDescription: String? {
        switch self {
        case .network(let s): return s
        case .badResponse(let s): return s
        case .rejected(let s): return s
        case .missingCredentials: return "尚未配置校园网账号"
        }
    }

    /// 网络错误只给出简短原因（区域前缀由调用方统一添加，例如“教学区：连接超时”）。
    static func from(_ error: Error, stage: String) -> AuthError {
        if let e = error as? AuthError { return e }
        if let u = error as? URLError {
            switch u.code {
            case .timedOut: return .network("连接超时")
            case .cannotFindHost, .dnsLookupFailed: return .network("找不到认证服务器")
            case .cannotConnectToHost: return .network("无法连接认证服务器")
            case .notConnectedToInternet: return .network("未连接网络")
            case .networkConnectionLost: return .network("网络连接中断")
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
                return .network("安全连接失败")
            default: return .network(trimmingEndPunctuation(u.localizedDescription))
            }
        }
        return .network("\(stage)：\(trimmingEndPunctuation(error.localizedDescription))")
    }
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String {
        switch self[key] {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return ""
        }
    }

    func int64(_ key: String) -> Int64 {
        switch self[key] {
        case let n as NSNumber: return n.int64Value
        case let s as String: return Int64(s) ?? 0
        default: return 0
        }
    }
}

/// 去掉句末标点，便于拼接成“教学区：原因；宿舍区：原因”。
func trimmingEndPunctuation(_ text: String) -> String {
    var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    while let last = s.last, "。.！!；;，,".contains(last) { s.removeLast() }
    return s
}
