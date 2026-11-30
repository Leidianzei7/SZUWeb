import Foundation

public enum AppPaths {
    public static let bundleID = "com.szuweb.SZUWeb"
    /// 应用与命令行共享状态时使用的分布式通知名。
    public static let changedNotification = Notification.Name("com.szuweb.SZUWeb.changed")

    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SZUWeb", isDirectory: true)
    }

    public static var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
    public static var logsDirectory: URL { supportDirectory.appendingPathComponent("logs", isDirectory: true) }

    public static func ensureDirectories() {
        try? FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        chmod(supportDirectory.path, 0o700) // 目录内有账号配置文件，只允许当前用户访问
    }
}

/// 持久化设置。保存为 JSON 文件，菜单栏应用与命令行共用。
public struct AppSettings: Codable, Equatable, Sendable {
    public var autoAuth = true
    public var intervalSeconds = 10
    public var mode: AuthMode = .auto
    public var notifyOnSuccess = true
    public var notifyOnFailure = true
    public var onboarded = false
    /// 用户确认过“这是我的另一个账号”的号码（例如学号与卡号互为别名），不再提示账号不一致。
    public var accountAliases: [String] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        autoAuth = try c.decodeIfPresent(Bool.self, forKey: .autoAuth) ?? d.autoAuth
        intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? d.intervalSeconds
        mode = (try? c.decodeIfPresent(AuthMode.self, forKey: .mode)) ?? d.mode
        notifyOnSuccess = try c.decodeIfPresent(Bool.self, forKey: .notifyOnSuccess) ?? d.notifyOnSuccess
        notifyOnFailure = try c.decodeIfPresent(Bool.self, forKey: .notifyOnFailure) ?? d.notifyOnFailure
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? d.onboarded
        accountAliases = try c.decodeIfPresent([String].self, forKey: .accountAliases) ?? d.accountAliases
        intervalSeconds = min(max(intervalSeconds, 5), 300)
    }

    public static func load() -> AppSettings {
        guard let data = try? Data(contentsOf: AppPaths.settingsFile),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func save() throws {
        AppPaths.ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: AppPaths.settingsFile, options: .atomic)
    }
}
