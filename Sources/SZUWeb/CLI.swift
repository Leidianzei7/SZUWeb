import Darwin
import Foundation
import SZUWebCore

/// 命令行入口：szuweb <命令>
enum CLI {
    static let commands: Set<String> = [
        "status", "login", "logout", "auto", "account", "logs", "reset", "help", "version",
        "--help", "-h", "--version", "-v",
    ]

    static func shouldHandle(_ args: [String]) -> Bool {
        guard let first = args.first else { return false }
        return commands.contains(first)
    }

    static let usage = """
    SZUWeb 深圳大学校园网自动认证 — 命令行

    用法: szuweb <命令> [参数]

      status                     查看网络、认证与在线状态
      login                      使用已保存账号立即认证一次
      login <账号> <密码>         使用指定账号认证一次（不保存）
      logout                     注销校园网登录，并暂停自动认证
      auto on|off                开启或关闭自动认证
      account show               显示已保存的账号
      account set <账号> [密码]   保存账号（省略密码时交互输入）
      account clear              删除已保存的账号
      account migrate            迁移旧版本保存在钥匙串中的账号
      logs [条数]                 显示最近的认证日志（默认 20 条）
      reset --yes                清除全部账号、设置与日志
      help                       显示本帮助

    账号可为学号或卡号，密码为统一身份认证密码。
    退出码: 0 成功，1 失败，2 参数错误
    提示: 直接在命令行中输入的密码会留在 shell 历史中，建议用 account set 交互输入。
    """

    static func run(_ args: [String]) -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        let command = args[0]
        let rest = Array(args.dropFirst())
        switch command {
        case "help", "--help", "-h":
            print(usage); return 0
        case "version", "--version", "-v":
            print("SZUWeb \(AppInfo.version)"); return 0
        case "status": return blocking { await status() }
        case "login": return blocking { await login(rest) }
        case "logout": return blocking { await logout() }
        case "auto": return auto(rest)
        case "account": return account(rest)
        case "logs": return logs(rest)
        case "reset": return reset(rest)
        default:
            printErr("未知命令：\(command)\n\n\(usage)"); return 2
        }
    }

    // MARK: - 命令

    static func status() async -> Int32 {
        let settings = AppSettings.load()
        let state = try? CredentialStore.probe()
        async let onlineTask = NetworkProbe.isOnline()
        async let sessionTask = CampusSessionState.query()
        let online = await onlineTask
        let sessionState = await sessionTask

        print("外网：\(online ? "✅ 可用" : "❌ 不可用")")
        if let iface = NetworkProbe.physicalInterface() {
            print("本机 IP：\(iface.ipv4)（\(iface.name)）")
        } else {
            print("本机 IP：\(NetworkProbe.localIPv4() ?? "—")")
        }
        switch state {
        case .available(let c): print("已保存账号：\(c.account)")
        case .legacyNeedsMigration(let a): print("已保存账号：\(a)（待迁移，运行 szuweb account migrate）")
        default: print("已保存账号：未配置")
        }
        print("自动认证：\(settings.autoAuth ? "开启" : "关闭") · 每 \(settings.intervalSeconds) 秒 · \(settings.mode.title)")
        print("菜单栏应用：\(AppInfo.isGUIRunning ? "运行中" : "未运行")")
        switch sessionState {
        case .online(let session):
            print("校园网：✅ 已登录 · \(session.area.rawValue) \(session.account) · \(session.onlineIP)")
            var detail = "  累计流量 \(Format.bytes(session.usedBytes))，累计时长 \(Format.duration(session.usedSeconds))"
            if case .srun(let info) = session {
                detail += "，套餐 \(info.productName.isEmpty ? "—" : info.productName)，在线设备 \(info.deviceCount) 台"
            }
            print(detail)
            if case .available(let c) = state,
               let current = AccountMatch.mismatch(current: session.account, saved: c.account, aliases: settings.accountAliases) {
                print("  ⚠️ " + AccountMatch.mismatchText(current: current, saved: c.account))
            }
        case .offline, .unknown:
            print("校园网：⚠️ 未登录")
        case .unreachable:
            print("校园网：➖ 未连接")
        }
        return online ? 0 : 1
    }

    static func login(_ rest: [String]) async -> Int32 {
        let credentials: Credentials
        if rest.count >= 2 {
            credentials = Credentials(account: rest[0], password: rest[1])
        } else if rest.isEmpty {
            do {
                switch try CredentialStore.probe() {
                case .available(let saved):
                    credentials = saved
                case .legacyNeedsMigration:
                    printErr(migrationHint); return 1
                case .none:
                    printErr("尚未保存账号。请先运行：szuweb account set <账号>"); return 1
                }
            } catch {
                printErr(error.localizedDescription); return 1
            }
        } else {
            printErr("用法：szuweb login [<账号> <密码>]"); return 2
        }
        print("正在认证 \(credentials.account)…")
        let outcome = await Authenticator.loginVerified(account: credentials.account, password: credentials.password,
                                                        mode: AppSettings.load().mode)
        AuthLog.append(LogEntry(kind: outcome.success ? .success : .failure,
                                action: "命令行认证 · \(outcome.method.rawValue)",
                                ip: outcome.localIP, message: outcome.message))
        notifyApp()
        if outcome.success {
            print("✅ \(outcome.method.rawValue)认证成功"); return 0
        }
        if outcome.blockedAfterLogin { printErr("⚠️ \(outcome.message)"); return 1 }
        printErr("❌ 认证失败：\(outcome.message)"); return 1
    }

    static func logout() async -> Int32 {
        let session: CampusSession
        switch await CampusSessionState.query() {
        case .online(let current): session = current
        case .offline, .unknown: print("未登录校园网，无需注销。"); return 0
        case .unreachable: print("未连接校园网，无需注销。"); return 0
        }
        print("正在注销\(session.area.rawValue)登录：账号 \(session.account)，在线 IP \(session.onlineIP)")
        if let local = NetworkProbe.localIPv4(), local != session.onlineIP {
            print("注意：在线 IP 与本机 IP（\(local)）不同，表明经由路由器上网，注销后该路由器下的所有设备都将断网。")
        }
        var settings = AppSettings.load()
        if settings.autoAuth {
            settings.autoAuth = false
            try? settings.save()
            print("已暂停自动认证，可运行 szuweb auto on 恢复。")
        }
        notifyApp()
        do {
            guard let message = try await session.logout() else {
                print("未登录校园网，无需注销。"); return 0
            }
            AuthLog.append(LogEntry(kind: .success, action: "命令行注销", ip: NetworkProbe.localIPv4() ?? "", message: message))
            notifyApp()
            print("✅ \(message)"); return 0
        } catch {
            AuthLog.append(LogEntry(kind: .failure, action: "命令行注销", message: error.localizedDescription))
            printErr("❌ 注销\(session.area.rawValue)登录失败：\(error.localizedDescription)"); return 1
        }
    }

    static func auto(_ rest: [String]) -> Int32 {
        guard let value = rest.first?.lowercased(),
              let enabled = ["on": true, "true": true, "1": true, "off": false, "false": false, "0": false][value] else {
            printErr("用法：szuweb auto on|off"); return 2
        }
        var settings = AppSettings.load()
        settings.autoAuth = enabled
        do { try settings.save() } catch { printErr("保存设置失败：\(error.localizedDescription)"); return 1 }
        notifyApp()
        print(enabled ? "已开启自动认证。" : "已关闭自动认证。")
        if AppInfo.isGUIRunning { print("菜单栏应用已同步。") }
        return 0
    }

    static func account(_ rest: [String]) -> Int32 {
        switch rest.first {
        case "show", nil:
            do {
                switch try CredentialStore.probe() {
                case .available(let c): print(c.account)
                case .legacyNeedsMigration(let a): print("\(a)（待迁移，运行 szuweb account migrate）")
                case .none: print("未配置")
                }
                return 0
            } catch { printErr(error.localizedDescription); return 1 }
        case "set":
            guard rest.count >= 2, !rest[1].isEmpty else { printErr("用法：szuweb account set <账号> [密码]"); return 2 }
            var password = rest.count >= 3 ? rest[2] : ""
            if password.isEmpty {
                guard let input = getpass("统一身份认证密码："), case let s = String(cString: input), !s.isEmpty else {
                    printErr("密码不能为空"); return 2
                }
                password = s
            }
            do {
                try CredentialStore.save(Credentials(account: rest[1], password: password))
                var settings = AppSettings.load()
                settings.onboarded = true
                try settings.save()
            } catch { printErr(error.localizedDescription); return 1 }
            notifyApp()
            print("已保存账号 \(rest[1])。")
            if CredentialStore.hasLegacyKeychainItem && !CredentialStore.removeLegacyKeychainItem() {
                print("旧版本的钥匙串记录仍然存在，当前版本无权删除。" + KeychainError.manualDeletionGuide)
            }
            return 0
        case "migrate":
            do {
                switch try CredentialStore.probe() {
                case .available(let c): print("账号 \(c.account) 已在配置文件中，无需迁移。"); return 0
                case .none: print("没有需要迁移的账号。"); return 0
                case .legacyNeedsMigration: break
                }
                print("请在系统授权框中输入本机登录密码，并选择“始终允许”。")
                let (creds, leftover) = try CredentialStore.migrateLegacy()
                notifyApp()
                print("✅ 已迁移账号 \(creds.account)。")
                if leftover {
                    print("旧版本的钥匙串记录仍然存在，当前版本无权删除。" + KeychainError.manualDeletionGuide)
                }
                return 0
            } catch { printErr(error.localizedDescription); return 1 }
        case "clear":
            do {
                try CredentialStore.delete()
            } catch let error as KeychainError {
                notifyApp()
                print("已删除保存的账号。")
                printErr("⚠️ \(error.localizedDescription)"); return 1
            } catch { printErr(error.localizedDescription); return 1 }
            notifyApp()
            print("已删除保存的账号。"); return 0
        default:
            printErr("用法：szuweb account show|set|clear|migrate"); return 2
        }
    }

    static func logs(_ rest: [String]) -> Int32 {
        let count = rest.first.flatMap(Int.init) ?? 20
        let entries = AuthLog.recent(days: 30, limit: max(1, count))
        if entries.isEmpty { print("暂无日志。"); return 0 }
        for e in entries.reversed() {
            let mark = e.kind == .success ? "✅" : (e.kind == .failure ? "❌" : "ℹ️")
            print("\(Format.timestamp(e.date))  \(mark) \(e.action)  \(e.ip.isEmpty ? "" : e.ip + "  ")\(e.message)")
        }
        print("\n日志目录：\(AppPaths.logsDirectory.path)")
        return 0
    }

    static func reset(_ rest: [String]) -> Int32 {
        guard rest.contains("--yes") else {
            printErr("此操作将删除账号、设置与日志。确认请运行：szuweb reset --yes"); return 2
        }
        var keychainError: Error?
        do { try CredentialStore.delete() } catch let error as KeychainError { keychainError = error } catch {}
        try? FileManager.default.removeItem(at: AppPaths.supportDirectory)
        notifyApp()
        if let keychainError {
            print("已清除设置与日志。")
            printErr("⚠️ \(keychainError.localizedDescription)")
            return 1
        }
        print("已清除全部数据。登录项可在“系统设置 › 通用 › 登录项”中移除。")
        return 0
    }

    // MARK: - 工具

    static let migrationHint = """
    旧版本的账号保存在钥匙串中，需要迁移到配置文件：
      授权迁移：szuweb account migrate（或在菜单栏应用中点“授权并迁移”）
      重新填写：szuweb account set <账号>
    """

    static func notifyApp() {
        DistributedNotificationCenter.default().postNotificationName(
            AppPaths.changedNotification, object: nil, userInfo: nil, deliverImmediately: true)
    }

    static func printErr(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    /// 在命令行里同步等待异步任务。
    static func blocking(_ body: @escaping () async -> Int32) -> Int32 {
        var result: Int32 = 1
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            result = await body()
            semaphore.signal()
        }
        semaphore.wait()
        return result
    }
}
