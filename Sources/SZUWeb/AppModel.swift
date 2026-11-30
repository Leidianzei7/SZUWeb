import AppKit
import Network
import SwiftUI
import SZUWebCore
import UserNotifications

enum Page: String, CaseIterable, Identifiable {
    case overview, account, settings, logs, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "概览"
        case .account: return "账号"
        case .settings: return "设置"
        case .logs: return "日志"
        case .about: return "关于"
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .account: return "person.crop.circle"
        case .settings: return "gearshape"
        case .logs: return "list.bullet.rectangle"
        case .about: return "info.circle"
        }
    }
}

enum Phase: Equatable {
    case starting, noAccount, needsMigration, disconnected, checking, online, offCampus, noCampus, offline, blocked, authenticating, paused

    var title: String {
        switch self {
        case .starting: return "正在启动…"
        case .noAccount: return "未配置账号"
        case .needsMigration: return "需要迁移账号"
        case .disconnected: return "未连接网络"
        case .checking: return "正在检测…"
        case .online: return "网络正常"
        case .offCampus: return "非校园网"
        case .noCampus: return "未连接校园网"
        case .offline: return "校园网未登录"
        case .blocked: return "外网不可用"
        case .authenticating: return "正在认证…"
        case .paused: return "自动认证已暂停"
        }
    }

    /// 窗口内彩色徽标使用的符号（菜单栏图标见 MenuBarIcon）。
    var symbol: String {
        switch self {
        case .starting, .checking: return "ellipsis"
        case .noAccount: return "person.fill.questionmark"
        case .needsMigration: return "lock.fill"
        case .disconnected: return "wifi.slash"
        case .online: return "checkmark"
        case .offCampus: return "globe"
        case .noCampus: return "antenna.radiowaves.left.and.right.slash"
        case .offline: return "exclamationmark"
        case .blocked: return "wifi.exclamationmark"
        case .authenticating: return "arrow.triangle.2.circlepath"
        case .paused: return "pause.fill"
        }
    }

    var color: Color {
        switch self {
        case .online, .offCampus: return .green
        case .offline: return .red
        case .authenticating, .checking, .starting: return .blue
        case .noAccount, .needsMigration, .blocked: return .orange
        case .disconnected, .noCampus, .paused: return .gray
        }
    }
}

struct Banner: Equatable {
    var text: String
    var isError: Bool
    var date = Date()
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var phase: Phase = .starting
    @Published var settings = AppSettings.load()
    @Published private(set) var account: String?
    @Published var isOnline: Bool?
    @Published var localIP: String?
    @Published var lastCheck: Date?
    @Published var lastOutcome: AuthOutcome?
    /// 本机在校园网（教学区或宿舍区）的登录状态，决定“注销”按钮是否可用。
    @Published private(set) var sessionState: CampusSessionState = .unknown
    var session: CampusSession? { sessionState.session }
    /// “注销”不可用时显示在按钮旁的原因（常驻状态，不弹窗）。
    var logoutUnavailableReason: String? {
        switch sessionState {
        case .offline: return "未登录校园网"
        case .unreachable: return "未连接校园网"
        case .unknown, .online: return nil
        }
    }
    @Published var sessionLoading = false

    /// 校园网状态（与外网状态分开显示）。
    var campusStatus: (text: String, color: Color) {
        switch sessionState {
        case .online(let session): return ("已登录 · \(session.area.rawValue) \(session.account)", .green)
        case .offline: return ("未登录", .orange)
        case .unreachable: return ("未连接", .gray)
        case .unknown: return (sessionLoading ? "检测中…" : "—", .gray)
        }
    }

    /// 外网（互联网）状态。
    var internetStatus: (text: String, color: Color) {
        switch isOnline {
        case true?: return ("可用", .green)
        case false?: return ("不可用", .red)
        case nil: return ("检测中…", .gray)
        }
    }

    /// 服务器返回的当前登录账号与设置账号不同时的常驻提示（用户确认过的别名除外）。
    var accountMismatch: (current: String, text: String)? {
        guard let session, let saved = credentials?.account,
              let current = AccountMatch.mismatch(current: session.account, saved: saved,
                                                  aliases: settings.accountAliases) else { return nil }
        return (current, AccountMatch.mismatchText(current: current, saved: saved))
    }

    /// 用户确认当前登录账号是自己的另一个号码（学号 / 卡号），以后不再提示。
    func markAsSameAccount(_ current: String) {
        guard !settings.accountAliases.contains(current) else { return }
        settings.accountAliases.append(current)
        saveSettings()
        AuthLog.append(LogEntry(kind: .info, action: "记住账号别名", message: "\(current) 与 \(credentials?.account ?? "") 为同一账号"))
        reloadLogs()
    }
    @Published var consecutiveFailures = 0
    @Published var busy: String?
    @Published var banner: Banner?
    @Published var logs: [LogEntry] = []
    @Published var page: Page = .overview
    @Published var launchAtLogin = LoginItem.isEnabled
    @Published var launchRequiresApproval = LoginItem.requiresApproval
    @Published var cliInstalled = CommandLineTool.isInstalled
    @Published var notificationsDenied = false
    @Published var loadingCredentials = false
    /// 旧版本保存在钥匙串里、尚未迁移的账号（学号或卡号）。
    @Published private(set) var legacyAccount: String?

    private var credentials: Credentials?
    private var loopTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var kickPending = false
    private var cycleCount = 0
    private var hasNetworkPath = true
    private let pathMonitor = NWPathMonitor()
    private var pathDebounce: Task<Void, Never>?
    private var started = false

    var hasAccount: Bool { credentials != nil }

    // MARK: - 启动

    func start() {
        guard !started else { return }
        started = true
        AppPaths.ensureDirectories()
        AuthLog.prune()
        reloadLogs()
        observeSystem()
        Notifier.requestAuthorization { [weak self] granted in
            Task { @MainActor in self?.notificationsDenied = !granted }
        }
        Task {
            // 读取放在后台，避免卡住界面。
            await reloadCredentials()
            if legacyAccount != nil {
                phase = .needsMigration
                promptMigration()
            } else if !settings.onboarded || credentials == nil {
                phase = .noAccount
                page = .account
                MainWindowController.shared.show()
            }
            startLoop()
        }
    }

    private func reloadCredentials() async {
        loadingCredentials = true
        defer { loadingCredentials = false }
        // 读取配置文件；不存在时静默检查旧版本的钥匙串记录，不会弹出系统授权框。
        let result = await Task.detached(priority: .userInitiated) {
            Result { try CredentialStore.probe() }
        }.value
        credentials = nil
        legacyAccount = nil
        switch result {
        case .success(.available(let creds)):
            credentials = creds
        case .success(.legacyNeedsMigration(let legacy)):
            legacyAccount = legacy
        case .success(.none):
            break
        case .failure(let error):
            banner = Banner(text: error.localizedDescription, isError: true)
        }
        account = credentials?.account ?? legacyAccount
        if credentials == nil, phase != .starting {
            phase = legacyAccount != nil ? .needsMigration : .noAccount
        }
    }

    // MARK: - 从旧版本钥匙串迁移

    /// 提示：迁移旧版本保存在钥匙串里的账号，或重新填写。
    func promptMigration() {
        guard legacyAccount != nil else { return }
        switch Dialog.migrateLegacy(account: legacyAccount ?? "") {
        case .migrate: migrateLegacy()
        case .reenter: reenterAccount()
        case .later: break
        }
    }

    /// 弹出系统授权框读取旧账号，写入配置文件并删除钥匙串记录。
    func migrateLegacy() {
        guard busy == nil else { return }
        busy = "等待钥匙串授权…"
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CredentialStore.migrateLegacy() }
            }.value
            busy = nil
            switch result {
            case .success(let (creds, leftover)):
                credentials = creds
                account = creds.account
                legacyAccount = nil
                consecutiveFailures = 0
                phase = .checking
                banner = Banner(text: "已迁移账号 \(creds.account)", isError: false)
                AuthLog.append(LogEntry(kind: .info, action: "迁移账号", message: creds.account))
                reloadLogs()
                kick()
                if leftover { Dialog.leftoverKeychainItem() }
            case .failure(let error):
                banner = Banner(text: error.localizedDescription, isError: true)
                if (error as? KeychainError)?.isDenied != true {
                    AuthLog.append(LogEntry(kind: .failure, action: "迁移账号", message: error.localizedDescription))
                    reloadLogs()
                }
                await reloadCredentials()
            }
        }
    }

    /// 放弃旧账号记录，在账号页重新填写。
    func reenterAccount() {
        page = .account
        MainWindowController.shared.show(page: .account)
    }

    /// 账号页编辑用。
    var storedPassword: String { credentials?.password ?? "" }

    func reloadLogs() { logs = AuthLog.recent() }

    func refreshSystemState() {
        launchAtLogin = LoginItem.isEnabled
        launchRequiresApproval = LoginItem.requiresApproval
        cliInstalled = CommandLineTool.isInstalled
        Notifier.checkAuthorization { [weak self] granted in
            Task { @MainActor in self?.notificationsDenied = !granted }
        }
    }

    private func observeSystem() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.networkPathChanged(satisfied: satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.szuweb.path"))

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.consecutiveFailures = 0
                self?.kick(after: 3)
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: AppPaths.changedNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.settings = AppSettings.load()
                await self.reloadCredentials()
                self.reloadLogs()
                self.kick()
            }
        }
    }

    private func networkPathChanged(satisfied: Bool) {
        let changed = satisfied != hasNetworkPath
        hasNetworkPath = satisfied
        // 网络切换（换 Wi-Fi、插拔网线）时防抖 2 秒后立即检测。
        pathDebounce?.cancel()
        pathDebounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if changed || satisfied { self.consecutiveFailures = 0 }
            self.kick()
        }
    }

    // MARK: - 监控循环

    private func startLoop() {
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.cycle()
                if self.kickPending {
                    self.kickPending = false
                    continue
                }
                let seconds = self.nextInterval()
                let sleeper = Task<Void, Never> { _ = try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000) }
                self.sleepTask = sleeper
                await sleeper.value
                self.sleepTask = nil
            }
        }
    }

    /// 立即触发一次检测（可延迟）。
    func kick(after delay: TimeInterval = 0) {
        if delay > 0 {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                self?.kick()
            }
            return
        }
        if let sleepTask {
            sleepTask.cancel()
        } else {
            kickPending = true
        }
    }

    private func nextInterval() -> Int {
        let base = settings.intervalSeconds
        // 连续失败 3 次后降低重试频率，避免密码错误时频繁请求认证服务器。
        if consecutiveFailures >= 3 { return max(base, 60) }
        return base
    }

    private var isCycling = false

    private func cycle() async {
        guard !isCycling else { return }
        isCycling = true
        defer { isCycling = false }
        cycleCount += 1

        let disk = AppSettings.load()
        if disk != settings { settings = disk }

        guard let credentials else {
            phase = legacyAccount != nil ? .needsMigration : .noAccount
            return
        }
        guard hasNetworkPath else {
            phase = .disconnected
            isOnline = false
            sessionState = .unreachable
            localIP = nil
            lastCheck = Date()
            return
        }

        if phase == .starting || phase == .noAccount || phase == .disconnected { phase = .checking }
        let online = await NetworkProbe.isOnline()
        isOnline = online
        let newIP = NetworkProbe.localIPv4()
        if let old = localIP, let newIP, old != newIP {
            // 换了网络（例如从宿舍区到教学区）：上次认证与校园网登录信息都属于旧网络，清空后重新检测。
            lastOutcome = nil
            sessionState = .unknown
        }
        localIP = newIP
        lastCheck = Date()
        // 等待检测期间用户可能手动认证 / 注销 / 删除了账号：此时由那些操作负责更新状态，避免旧结果覆盖。
        guard busy == nil, self.credentials != nil else { return }

        if online {
            let wasOnline = phase == .online || phase == .offCampus
            consecutiveFailures = 0
            // 外网可用时校园网状态变化不频繁：刚恢复时与每 6 轮确认一次。
            if !wasOnline || cycleCount % 6 == 0 || sessionState == .unknown { await updateSession() }
            guard busy == nil else { return }
            phase = settings.autoAuth ? onlinePhase : .paused
            return
        }

        // 外网不可用：先确认校园网状态，再决定是否认证。
        await updateSession()
        guard busy == nil, self.credentials != nil else { return }
        guard settings.autoAuth else {
            phase = .paused
            return
        }
        switch sessionState {
        case .unreachable:
            // 不在校园网内（认证服务器都连不上）：认证没有意义，不尝试、不计失败、不通知。
            phase = .noCampus
            consecutiveFailures = 0
            return
        case .online:
            // 已登录校园网但外网不通（欠费、被限制上网等）：重新登录也没用，按失败退避，只通知一次。
            consecutiveFailures += 1
            phase = .blocked
            if settings.notifyOnFailure && consecutiveFailures == 1 {
                Notifier.post(title: "外网不可用", body: "已登录校园网，但无法访问外网，可能已欠费或被限制访问。")
            }
            return
        case .offline, .unknown:
            break
        }
        phase = .authenticating
        let outcome = await Authenticator.loginVerified(account: credentials.account, password: credentials.password,
                                                        mode: settings.mode)
        record(outcome, action: "自动认证")
        if outcome.success {
            consecutiveFailures = 0
            phase = settings.autoAuth ? .online : .paused // 认证期间可能被暂停
            isOnline = true
            if settings.notifyOnSuccess {
                Notifier.post(title: "校园网已重新连接", body: "\(outcome.method.rawValue)认证成功")
            }
            refreshSession(after: 1)
        } else {
            // “已认证但无法访问外网”同样计为失败：连续 3 次后降到每 60 秒尝试一次，通知只发一次。
            consecutiveFailures += 1
            isOnline = false
            phase = !settings.autoAuth ? .paused : outcome.blockedAfterLogin ? .blocked : .offline
            if settings.notifyOnFailure && consecutiveFailures == 1 {
                Notifier.post(title: outcome.blockedAfterLogin ? "外网不可用" : "校园网认证失败",
                              body: outcome.message)
            }
        }
    }

    private func record(_ outcome: AuthOutcome, action: String) {
        lastOutcome = outcome
        if !outcome.localIP.isEmpty { localIP = outcome.localIP }
        let entry = LogEntry(date: outcome.date, kind: outcome.success ? .success : .failure,
                             action: "\(action) · \(outcome.method.rawValue)", ip: outcome.localIP,
                             message: outcome.message)
        AuthLog.append(entry)
        logs.insert(entry, at: 0)
    }

    func refreshSession(after delay: TimeInterval = 0) {
        Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard let self else { return }
            await self.updateSession()
            // 外网可用时，校园网状态决定显示“已连接互联网”还是“（非校园网）”。
            if self.phase == .online || self.phase == .offCampus { self.phase = self.onlinePhase }
        }
    }

    /// 同时查询教学区与宿舍区的登录状态。
    private func updateSession() async {
        guard !sessionLoading else { return }
        sessionLoading = true
        sessionState = await CampusSessionState.query()
        sessionLoading = false
    }

    /// 外网可用时的状态：认证服务器都连不上说明当前不是校园网。
    private var onlinePhase: Phase { sessionState == .unreachable ? .offCampus : .online }

    // MARK: - 用户操作

    func authenticateNow() {
        guard let credentials else {
            if legacyAccount != nil { promptMigration(); return }
            page = .account
            MainWindowController.shared.show()
            return
        }
        guard busy == nil, phase != .authenticating else { return }
        busy = "正在认证…"
        let previous = phase
        phase = .authenticating
        Task {
            let outcome = await Authenticator.loginVerified(account: credentials.account, password: credentials.password,
                                                            mode: settings.mode)
            record(outcome, action: "手动认证")
            busy = nil
            if outcome.success {
                consecutiveFailures = 0
                phase = settings.autoAuth ? .online : .paused
                banner = Banner(text: "\(outcome.method.rawValue)认证成功", isError: false)
                refreshSession(after: 1)
            } else {
                if outcome.blockedAfterLogin {
                    isOnline = false
                    phase = settings.autoAuth ? .blocked : .paused
                    banner = Banner(text: outcome.message, isError: true)
                } else {
                    phase = previous == .authenticating ? .offline : previous
                    banner = Banner(text: "认证失败：\(outcome.message)", isError: true)
                }
            }
            kick(after: 1)
        }
    }

    func logout() {
        guard busy == nil else { return }
        busy = "正在查询在线状态…"
        Task {
            // 先确认是否在线：不在线是一种状态，显示在“注销”按钮旁，不弹窗、不记日志、也不暂停自动认证。
            let state = await CampusSessionState.query()
            sessionState = state
            busy = nil
            guard let session = state.session else { return }

            var message = "账号 \(session.account)，在线 IP \(session.onlineIP)。"
            if settings.autoAuth {
                message += "\n\n注销后将暂停自动认证，可在菜单中重新开启。"
            }
            if let local = NetworkProbe.localIPv4(), local != session.onlineIP {
                message += "\n\n在线 IP 与本机 IP（\(local)）不同，表明经由路由器上网，注销后该路由器下的所有设备都将断网。"
            }
            guard Dialog.confirm("注销\(session.area.rawValue)登录？", message, ok: "注销") else { return }
            if settings.autoAuth { setAutoAuth(false) }
            busy = "正在注销…"
            do {
                if let text = try await session.logout() {
                    AuthLog.append(LogEntry(kind: .success, action: "注销 · \(session.area.rawValue)", ip: localIP ?? "", message: text))
                    banner = Banner(text: text, isError: false)
                }
                sessionState = .offline
            } catch {
                AuthLog.append(LogEntry(kind: .failure, action: "注销 · \(session.area.rawValue)", ip: localIP ?? "", message: error.localizedDescription))
                banner = Banner(text: "注销\(session.area.rawValue)登录失败：\(error.localizedDescription)", isError: true)
            }
            busy = nil
            reloadLogs()
            kick(after: 1)
        }
    }

    func setAutoAuth(_ enabled: Bool) {
        settings.autoAuth = enabled
        saveSettings()
        if enabled { consecutiveFailures = 0 }
        AuthLog.append(LogEntry(kind: .info, action: enabled ? "开启自动认证" : "暂停自动认证", message: ""))
        reloadLogs()
        kick()
    }

    func saveSettings() {
        do { try settings.save() } catch {
            banner = Banner(text: "保存设置失败：\(error.localizedDescription)", isError: true)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            banner = Banner(text: "设置登录项失败：\(error.localizedDescription)", isError: true)
        }
        refreshSystemState()
    }

    /// 保存账号；可选立即测试登录。
    func saveCredentials(account: String, password: String, test: Bool, enableLaunchAtLogin: Bool?) async -> Bool {
        let account = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !password.isEmpty else {
            banner = Banner(text: "请填写账号和密码", isError: true)
            return false
        }
        let creds = Credentials(account: account, password: password)
        if let old = credentials?.account, AccountMatch.normalize(old) != AccountMatch.normalize(account) {
            settings.accountAliases = [] // 换了账号，旧账号的别名不再适用
        }
        do {
            try await Task.detached(priority: .userInitiated) { try CredentialStore.save(creds) }.value
        } catch {
            banner = Banner(text: error.localizedDescription, isError: true)
            Dialog.info("无法保存账号", error.localizedDescription)
            return false
        }
        credentials = creds
        self.account = account
        if legacyAccount != nil {
            // 重新填写代替迁移：尽量删除旧版本的钥匙串记录，删不掉就提醒一次。
            legacyAccount = nil
            let removed = await Task.detached { CredentialStore.removeLegacyKeychainItem() }.value
            if !removed { Dialog.leftoverKeychainItem() }
        }
        let firstTime = !settings.onboarded
        settings.onboarded = true
        saveSettings()
        if let enableLaunchAtLogin { setLaunchAtLogin(enableLaunchAtLogin) }
        AuthLog.append(LogEntry(kind: .info, action: "保存账号", message: account))
        reloadLogs()

        if test {
            busy = "正在测试登录…"
            let outcome = await Authenticator.login(account: account, password: password, mode: settings.mode)
            record(outcome, action: "测试登录")
            busy = nil
            banner = outcome.success
                ? Banner(text: "账号已保存，\(outcome.method.rawValue)认证成功", isError: false)
                : Banner(text: "账号已保存，但登录失败：\(outcome.message)", isError: true)
            if outcome.success { refreshSession(after: 1) }
        } else {
            banner = Banner(text: "账号已保存", isError: false)
        }
        consecutiveFailures = 0
        if firstTime || phase == .noAccount || phase == .needsMigration { phase = .checking }
        kick()
        return true
    }

    func deleteCredentials() {
        guard Dialog.confirm("删除保存的账号？", "将删除已保存的账号和密码，并停止自动认证。", ok: "删除", destructive: true) else { return }
        var leftover: Error?
        do {
            try CredentialStore.delete()
        } catch let error as KeychainError {
            leftover = error // 配置文件已删除，只是旧版本钥匙串记录删不掉
        } catch {
            AuthLog.append(LogEntry(kind: .failure, action: "删除账号", message: error.localizedDescription))
            reloadLogs()
            banner = Banner(text: "账号未能删除：\(error.localizedDescription)", isError: true)
            Dialog.info("账号未能删除", error.localizedDescription)
            return
        }
        credentials = nil
        account = nil
        legacyAccount = nil
        phase = .noAccount
        AuthLog.append(LogEntry(kind: .info, action: "删除账号", message: ""))
        reloadLogs()
        if let leftover { Dialog.keychainProblem("账号已删除，但旧版本的钥匙串记录仍在", leftover) }
    }

    func clearLogs() {
        guard Dialog.confirm("清空全部日志？", "该操作不可撤销。", ok: "清空", destructive: true) else { return }
        AuthLog.clear()
        reloadLogs()
    }

    func toggleCLI() {
        do {
            if cliInstalled { try CommandLineTool.uninstall() } else { try CommandLineTool.install() }
            banner = Banner(text: cliInstalled ? "已移除命令行工具" : "命令行工具已安装，可在终端运行 szuweb help", isError: false)
        } catch {
            if (error as? ToolError)?.message != "已取消" {
                banner = Banner(text: "操作失败：\(error.localizedDescription)", isError: true)
            }
        }
        refreshSystemState()
    }

    // MARK: - 重置 / 卸载

    /// 清除全部数据；返回旧版本钥匙串记录删除失败的错误（其他项目尽力清除）。
    @discardableResult
    private func wipeData() -> Error? {
        try? LoginItem.set(false)
        var keychainError: Error?
        do { try CredentialStore.delete() } catch let error as KeychainError { keychainError = error } catch {}
        try? FileManager.default.removeItem(at: AppPaths.supportDirectory)
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        return keychainError
    }

    func resetAll() {
        guard Dialog.confirm("重置 SZUWeb？",
                             "将删除账号、设置与日志，并关闭登录时启动。",
                             ok: "重置", destructive: true) else { return }
        let keychainError = wipeData()
        settings = AppSettings()
        legacyAccount = nil
        credentials = nil
        account = nil
        lastOutcome = nil
        sessionState = .unknown
        consecutiveFailures = 0
        phase = .noAccount
        page = .account
        reloadLogs()
        refreshSystemState()
        if let keychainError {
            banner = Banner(text: "已重置，但旧版本的钥匙串记录未能删除", isError: true)
            Dialog.keychainProblem("重置完成，但旧版本的钥匙串记录仍在", keychainError)
        } else {
            banner = Banner(text: "已重置，请重新填写账号", isError: false)
        }
    }

    func uninstall() {
        guard Dialog.confirm("卸载 SZUWeb？",
                             "将删除账号、设置、日志与登录项\(cliInstalled || CommandLineTool.linkExists ? "，移除命令行工具" : "")，并将应用移到废纸篓。",
                             ok: "卸载", destructive: true) else { return }
        if CommandLineTool.linkExists { try? CommandLineTool.uninstall() }
        if let keychainError = wipeData() {
            Dialog.keychainProblem("数据已清除，但旧版本的钥匙串记录仍在", keychainError)
        }
        let bundleURL = Bundle.main.bundleURL
        if bundleURL.pathExtension == "app" {
            NSWorkspace.shared.recycle([bundleURL]) { _, error in
                Task { @MainActor in
                    if let error {
                        Dialog.info("数据已清除", "未能将应用移到废纸篓：\(error.localizedDescription)\n请手动删除 \(bundleURL.path)。")
                    }
                    NSApp.terminate(nil)
                }
            }
        } else {
            NSApp.terminate(nil)
        }
    }

    // MARK: - 派生数据

    var todayStats: (success: Int, failure: Int) {
        let today = logs.filter { $0.kind != .info && Calendar.current.isDateInToday($0.date) }
        return (today.filter { $0.kind == .success }.count, today.filter { $0.kind == .failure }.count)
    }

    private var retryText: String {
        "\(consecutiveFailures >= 3 ? 60 : settings.intervalSeconds) 秒后重试"
    }

    var subtitle: String {
        switch phase {
        case .online, .paused, .offCampus:
            return localIP.map { "本机 IP \($0)" } ?? ""
        case .noCampus: return "请连接校园网"
        case .blocked:
            return "可能已欠费或被限制访问 · \(retryText)"
        case .offline:
            return consecutiveFailures >= 3 ? "已连续失败 \(consecutiveFailures) 次 · \(retryText)" : retryText
        case .noAccount: return "请填写账号和密码"
        case .needsMigration: return "请迁移或重新填写账号"
        case .disconnected: return "请连接 Wi-Fi 或有线网络"
        case .authenticating: return settings.mode.title
        case .checking, .starting:
            return loadingCredentials ? "正在读取账号" : "正在检测网络"
        }
    }
}
