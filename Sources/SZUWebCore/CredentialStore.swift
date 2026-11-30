import Darwin
import Foundation
import Security

public struct Credentials: Codable, Equatable, Sendable {
    public var account: String
    public var password: String
    public init(account: String, password: String) {
        self.account = account
        self.password = password
    }
}

/// 登录配置的状态。
public enum CredentialState: Equatable, Sendable {
    /// 没有保存任何登录配置。
    case none
    /// 已保存，可直接使用。
    case available(Credentials)
    /// 只有旧版本保存在钥匙串里的记录，读取需要用户授权（系统会要求输入 Mac 登录密码）。
    case legacyNeedsMigration(account: String)
}

/// 账号密码以 JSON 保存在 `~/Library/Application Support/SZUWeb/credentials.json`。
///
/// 访问控制：
/// - 文件权限 0600、所在目录 0700，只有当前用户可读写；读取时校验属主与类型，权限被放宽会自动收紧；
/// - 不跟随符号链接，写入先建临时文件（0600）再原子替换；
/// - 标记为不进入时间机器备份。
///
/// 旧版本把账号存在“登录”钥匙串，首次启动时迁移过来并删除钥匙串记录。
public enum CredentialStore {
    /// 单元测试可替换路径。
    nonisolated(unsafe) static var fileURL = AppPaths.supportDirectory.appendingPathComponent("credentials.json")
    public static var path: String { fileURL.path }
    private static let lock = NSLock()

    // MARK: - 配置文件

    /// 读取配置文件；不存在时返回 nil。
    public static func load() throws -> Credentials? {
        lock.lock(); defer { lock.unlock() }
        return try readFile()
    }

    private static func readFile() throws -> Credentials? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            if errno == ELOOP { throw CredentialError("配置文件 \(path) 是符号链接，已拒绝读取。请删除后重新填写账号。") }
            throw CredentialError.posix("读取配置文件失败", errno)
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw CredentialError.posix("读取配置文件失败", errno) }
        guard (st.st_mode & S_IFMT) == S_IFREG else { throw CredentialError("配置文件 \(path) 不是普通文件，已拒绝读取。") }
        guard st.st_uid == getuid() else { throw CredentialError("配置文件 \(path) 不属于当前用户，已拒绝读取。") }
        if st.st_mode & 0o077 != 0 { fchmod(fd, 0o600) } // 权限被放宽时自动收紧

        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try handle.readToEnd() ?? Data()
        do {
            return try JSONDecoder().decode(Credentials.self, from: data)
        } catch {
            throw CredentialError("配置文件 \(path) 已损坏，请重新填写账号。")
        }
    }

    /// 保存到配置文件（原子替换，权限 0600）。
    public static func save(_ credentials: Credentials) throws {
        lock.lock(); defer { lock.unlock() }
        try writeFile(credentials)
    }

    private static func writeFile(_ credentials: Credentials) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        chmod(dir.path, 0o700)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(credentials)

        let tmp = dir.appendingPathComponent(".credentials.\(getpid()).\(UInt32.random(in: 0...UInt32.max)).tmp").path
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CredentialError.posix("写入配置文件失败", errno) }
        var ok = false
        defer { if !ok { unlink(tmp) } }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        let syncResult = fsync(fd)
        close(fd)
        guard written == data.count, syncResult == 0 else { throw CredentialError.posix("写入配置文件失败", errno) }
        guard rename(tmp, path) == 0 else { throw CredentialError.posix("写入配置文件失败", errno) }
        ok = true

        var url = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// 删除配置文件，并尽量删除旧版本的钥匙串记录。
    /// 钥匙串记录无权删除时抛出 `KeychainError`（配置文件已删除）。
    public static func delete() throws {
        lock.lock(); defer { lock.unlock() }
        if unlink(path) != 0 && errno != ENOENT { throw CredentialError.posix("删除配置文件失败", errno) }
        let status = LegacyKeychain.delete()
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    // MARK: - 旧版本钥匙串迁移

    /// 探测登录配置。配置文件不存在时检查旧版本的钥匙串记录：
    /// 能静默读取就直接迁移；需要授权则返回 `.legacyNeedsMigration`。永远不会弹出系统授权框。
    public static func probe() throws -> CredentialState {
        lock.lock(); defer { lock.unlock() }
        if let credentials = try readFile() { return .available(credentials) }
        guard let account = LegacyKeychain.account() else { return .none }
        switch LegacyKeychain.readPassword(interactive: false) {
        case .success(let password):
            let credentials = Credentials(account: account, password: password)
            try writeFile(credentials)
            _ = LegacyKeychain.delete()
            return .available(credentials)
        case .failure(let error) where error.status == errSecAuthFailed || error.status == errSecInteractionNotAllowed:
            return .legacyNeedsMigration(account: account)
        case .failure(let error):
            throw error
        }
    }

    /// 从钥匙串读取旧版本的账号（会弹出系统授权框，需输入 Mac 登录密码），写入配置文件后删除钥匙串记录。
    /// - Returns: 凭据，以及钥匙串记录是否仍残留（用户只点“允许”而非“始终允许”时无权删除）。
    public static func migrateLegacy() throws -> (credentials: Credentials, keychainLeftover: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let account = LegacyKeychain.account() else { throw KeychainError(status: errSecItemNotFound) }
        let password = try LegacyKeychain.readPassword(interactive: true).get()
        let credentials = Credentials(account: account, password: password)
        try writeFile(credentials)
        let status = LegacyKeychain.delete()
        return (credentials, status != errSecSuccess && status != errSecItemNotFound)
    }

    /// 旧版本的钥匙串记录是否还在（只读属性，不会弹窗）。
    public static var hasLegacyKeychainItem: Bool { LegacyKeychain.account() != nil }

    /// 尝试删除旧版本的钥匙串记录（不会弹窗）；返回是否已不存在。
    @discardableResult
    public static func removeLegacyKeychainItem() -> Bool {
        let status = LegacyKeychain.delete()
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// 旧版本（1.0.x）保存在“登录”钥匙串中的通用密码项。
enum LegacyKeychain {
    nonisolated(unsafe) static var service = "com.szuweb.SZUWeb"
    static let label = "SZUWeb 校园网账号"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    /// 只读属性，不需要授权。
    static func account() -> String? {
        var q = query
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let item = result as? [String: Any] else { return nil }
        return item[kSecAttrAccount as String] as? String ?? ""
    }

    /// `interactive == false` 时禁止系统弹窗：无权读取会立即返回 errSecAuthFailed。
    static func readPassword(interactive: Bool) -> Result<String, KeychainError> {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status: OSStatus
        if interactive {
            status = SecItemCopyMatching(q as CFDictionary, &result)
        } else {
            // kSecUseAuthenticationUIFail 对“登录”钥匙串无效（实测仍会弹窗），使用进程级开关。
            var previous: DarwinBoolean = true
            SecKeychainGetUserInteractionAllowed(&previous)
            SecKeychainSetUserInteractionAllowed(false)
            status = SecItemCopyMatching(q as CFDictionary, &result)
            SecKeychainSetUserInteractionAllowed(previous.boolValue)
        }
        guard status == errSecSuccess else { return .failure(KeychainError(status: status)) }
        guard let data = result as? Data, let password = String(data: data, encoding: .utf8) else {
            return .failure(KeychainError(status: errSecDecode))
        }
        return .success(password)
    }

    static func delete() -> OSStatus { SecItemDelete(query as CFDictionary) }
}

public struct CredentialError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    static func posix(_ what: String, _ code: Int32) -> CredentialError {
        CredentialError("\(what)：\(String(cString: strerror(code)))（\(code)）")
    }
    public var errorDescription: String? { message }
}

public struct KeychainError: LocalizedError, Equatable {
    public let status: OSStatus
    public init(status: OSStatus) { self.status = status }

    public static let migrationTitle = "迁移已保存的账号"
    public static let migrationMessage = "旧版本的账号保存在钥匙串中，需授权读取一次以完成迁移，也可重新填写账号。"
    public static let authorizationHint = "授权时请输入本机登录密码，并选择“始终允许”。"
    public static let manualDeletionGuide =
        "如需删除，请在“钥匙串访问”中搜索“SZUWeb”，删除“\(LegacyKeychain.label)”。"

    /// 记录由旧版本创建，当前版本无权删除。
    public var isOwnedByOtherBuild: Bool { status == errSecInvalidOwnerEdit }
    /// 用户在系统授权框中拒绝或取消。
    public var isDenied: Bool { status == errSecAuthFailed || status == errSecUserCanceled }

    public var errorDescription: String? {
        if isOwnedByOtherBuild { return "钥匙串中仍有旧版本保存的账号记录，当前版本无权删除。" + Self.manualDeletionGuide }
        if isDenied { return "未获得钥匙串授权。" }
        if status == errSecItemNotFound { return "钥匙串中没有旧版本保存的账号。" }
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "未知错误"
        return "钥匙串操作失败：\(text)（\(status)）"
    }
}
