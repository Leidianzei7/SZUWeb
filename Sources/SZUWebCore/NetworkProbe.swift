import Darwin
import Foundation

/// 外网连通性探测：并发对多个公共 DNS 的 TCP 53 端口发起连接，任一成功即视为在线。
/// 未认证时校园网网关会拦截外网 TCP 连接，因此可以据此判断是否需要认证。
public enum NetworkProbe {
    public static let endpoints: [(String, UInt16)] = [
        ("119.29.29.29", 53), ("223.5.5.5", 53), ("114.114.114.114", 53), ("8.8.8.8", 53),
    ]

    public static func isOnline(timeoutMs: Int = 2000) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            for (ip, port) in endpoints {
                group.addTask { await probe(ip: ip, port: port, timeoutMs: timeoutMs) }
            }
            for await ok in group where ok {
                group.cancelAll()
                return true
            }
            return false
        }
    }

    static func probe(ip: String, port: UInt16, timeoutMs: Int) async -> Bool {
        let interfaceIndex = physicalInterface()?.index
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: tcpConnect(ip: ip, port: port, timeoutMs: timeoutMs,
                                                          boundInterface: interfaceIndex))
            }
        }
    }

    /// 物理网卡（Wi-Fi / 以太网）。
    public struct Interface: Equatable, Sendable {
        public let name: String
        public let index: UInt32
        public let ipv4: String
    }

    /// 找到承载校园网的物理网卡。
    /// 代理软件（Clash / Surge 等）的 TUN 模式会接管路由并在本地直接完成 TCP 握手，
    /// 若不绑定物理网卡，探测会永远“在线”，断网后无法触发认证。
    public static func physicalInterface() -> Interface? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var candidates: [Interface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            let flags = Int32(ifa.pointee.ifa_flags)
            guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0,
                  flags & IFF_LOOPBACK == 0, flags & IFF_POINTOPOINT == 0 else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            let virtualPrefixes = ["utun", "bridge", "awdl", "llw", "vmenet", "vnic", "feth", "gif", "stf", "anpi", "ap"]
            guard !virtualPrefixes.contains(where: { name.hasPrefix($0) }) else { continue }

            var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let ip = String(cString: buffer)
            guard !ip.hasPrefix("169.254."), ip != "0.0.0.0" else { continue }
            candidates.append(Interface(name: name, index: if_nametoindex(name), ipv4: ip))
        }
        // en0 通常是 Wi-Fi；其余按名称排序（en5、en7 等为有线网卡）。
        return candidates.sorted { a, b in
            if a.name == "en0" { return true }
            if b.name == "en0" { return false }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }.first
    }

    static func tcpConnect(ip: String, port: UInt16, timeoutMs: Int, boundInterface: UInt32? = nil) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        if var index = boundInterface, index != 0 {
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size))
        }
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return false }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return false }

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, Int32(timeoutMs)) > 0 else { return false }
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else { return false }
        return error == 0
    }

    /// 本机校园网 IPv4：优先取物理网卡地址，否则回退为默认路由出口地址。
    public static func localIPv4() -> String? {
        physicalInterface()?.ipv4 ?? routedIPv4()
    }

    /// 通过 UDP connect（不发包）获取默认路由出口的本机 IPv4。
    static func routedIPv4() -> String? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var remote = sockaddr_in()
        remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        remote.sin_family = sa_family_t(AF_INET)
        remote.sin_port = UInt16(53).bigEndian
        inet_pton(AF_INET, "8.8.8.8", &remote.sin_addr)
        let ok = withUnsafePointer(to: &remote) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard ok else { return nil }
        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) == 0 }
        }
        guard got else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &local.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        let ip = String(cString: buffer)
        return ip == "0.0.0.0" ? nil : ip
    }
}
