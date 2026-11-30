import AppKit
import Foundation
import ServiceManagement
import SZUWebCore

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    static let repoURL = URL(string: "https://github.com/Leidianzei7/SZUWeb")!
    static let protocolReferenceURL = URL(string: "https://github.com/ATMLuck/AutoSZUWeb")!

    static var isGUIRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppPaths.bundleID)
            .contains { $0.processIdentifier != getpid() }
    }
}

enum Format {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static let full: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func timestamp(_ date: Date) -> String { full.string(from: date) }

    /// 今天的只显示时间，其他日期显示完整时间。
    static func smart(_ date: Date?) -> String {
        guard let date else { return "—" }
        return Calendar.current.isDateInToday(date) ? time.string(from: date) : full.string(from: date)
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "—" }
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 5 { return "刚刚" }
        if seconds < 60 { return "\(seconds) 秒前" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        return smart(date)
    }

    static func bytes(_ value: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .binary
        f.allowedUnits = [.useMB, .useGB, .useTB]
        return f.string(fromByteCount: value)
    }

    static func duration(_ seconds: Int64) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60
        if h > 0 { return "\(h) 小时 \(m) 分" }
        return "\(m) 分钟"
    }
}

/// 登录时自动启动（macOS 13+ 登录项）。
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var requiresApproval: Bool { status == .requiresApproval }

    static func set(_ enabled: Bool) throws {
        if enabled {
            if status != .enabled { try SMAppService.mainApp.register() }
        } else if status == .enabled || status == .requiresApproval {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// 命令行工具（/usr/local/bin/szuweb 符号链接）。
enum CommandLineTool {
    static let linkPath = "/usr/local/bin/szuweb"

    static var executablePath: String { Bundle.main.executablePath ?? "/Applications/SZUWeb.app/Contents/MacOS/SZUWeb" }

    static var isInstalled: Bool {
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: linkPath) else { return false }
        return dest == executablePath
    }

    static var linkExists: Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: linkPath)) != nil
    }

    static func install() throws {
        try runPrivileged("mkdir -p /usr/local/bin && ln -sf \(quote(executablePath)) \(quote(linkPath))")
    }

    static func uninstall() throws {
        try runPrivileged("rm -f \(quote(linkPath))")
    }

    private static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// 通过系统授权对话框以管理员身份执行（/usr/local/bin 通常需要管理员权限）。
    private static func runPrivileged(_ shell: String) throws {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with prompt \"SZUWeb 需要安装命令行工具\" with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { throw ToolError("无法创建授权脚本") }
        script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -128 { throw ToolError("已取消") }
            throw ToolError(error[NSAppleScript.errorMessage] as? String ?? "执行失败")
        }
    }
}

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 统一的确认对话框（菜单栏面板中 SwiftUI alert 不稳定，使用 NSAlert）。
@MainActor
enum Dialog {
    @discardableResult
    static func confirm(_ title: String, _ message: String, ok: String, destructive: Bool = false) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = destructive ? .critical : .informational
        let okButton = alert.addButton(withTitle: ok)
        if destructive { okButton.hasDestructiveAction = true }
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func info(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    /// 旧版本钥匙串记录无法删除时的说明，可一键打开“钥匙串访问”手动处理。
    static func keychainProblem(_ title: String, _ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "打开“钥匙串访问”")
        alert.addButton(withTitle: "好")
        if alert.runModal() == .alertFirstButtonReturn { openKeychainAccess() }
    }

    enum MigrationChoice { case migrate, reenter, later }

    /// 旧版本账号保存在钥匙串中：授权读取一次迁移到配置文件，或重新填写。
    static func migrateLegacy(account: String) -> MigrationChoice {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = KeychainError.migrationTitle
        let accountLine = account.isEmpty ? "" : "\n\n旧账号：\(account)"
        alert.informativeText = KeychainError.migrationMessage + accountLine + "\n\n" + KeychainError.authorizationHint
        alert.addButton(withTitle: "授权并迁移")
        alert.addButton(withTitle: "重新填写账号")
        alert.addButton(withTitle: "稍后")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .migrate
        case .alertSecondButtonReturn: return .reenter
        default: return .later
        }
    }

    /// 迁移 / 重新填写后提醒一次：旧版本的钥匙串记录无权删除，仍留在钥匙串中。
    static func leftoverKeychainItem() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "账号已保存到配置文件"
        alert.informativeText = "旧版本的钥匙串记录仍然存在，当前版本无权删除。"
            + KeychainError.manualDeletionGuide
        alert.addButton(withTitle: "打开“钥匙串访问”")
        alert.addButton(withTitle: "好")
        if alert.runModal() == .alertFirstButtonReturn { openKeychainAccess() }
    }

    static func openKeychainAccess() {
        let fallback = URL(fileURLWithPath: "/System/Library/CoreServices/Applications/Keychain Access.app")
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.keychainaccess") ?? fallback
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
