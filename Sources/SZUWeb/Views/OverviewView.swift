import SwiftUI
import SZUWebCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                stats
                HStack(alignment: .top, spacing: 16) {
                    campusCard
                    lastAuthCard
                }
            }
            .padding(20)
        }
        .toolbar {
            ToolbarItem {
                Button {
                    model.kick()
                    model.refreshSession()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("检测网络并刷新在线信息")
            }
        }
    }

    private var hero: some View {
        Card {
            HStack(spacing: 16) {
                StatusBadge(phase: model.phase, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.phase.title)
                        .font(.title2.weight(.semibold))
                    if !model.subtitle.isEmpty {
                        Text(model.subtitle)
                            .foregroundStyle(.secondary)
                    }
                    NetworkStatusRows(font: .callout)
                        .padding(.vertical, 2)
                    Text("上次检测：\(Format.relative(model.lastCheck))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    if model.hasAccount {
                        Button {
                            model.authenticateNow()
                        } label: {
                            Label(model.busy == "正在认证…" ? "认证中…" : "立即认证", systemImage: "arrow.triangle.2.circlepath")
                                .frame(minWidth: 96)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.busy != nil)

                        Button {
                            model.logout()
                        } label: {
                            Label(LogoutLabel.title(model.busy), systemImage: "rectangle.portrait.and.arrow.right")
                                .frame(minWidth: 96)
                        }
                        .disabled(model.busy != nil || model.logoutUnavailableReason != nil)
                        .help(model.logoutUnavailableReason ?? "注销校园网登录")

                        if let reason = model.logoutUnavailableReason {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if model.legacyAccount != nil {
                        Button {
                            model.migrateLegacy()
                        } label: {
                            Label(model.busy ?? "授权并迁移", systemImage: "lock.open")
                                .frame(minWidth: 96)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.busy != nil)
                        .help(KeychainError.authorizationHint)

                        Button("重新填写账号") { model.reenterAccount() }
                            .disabled(model.busy != nil)
                    } else if !model.loadingCredentials {
                        Button("填写账号") { model.page = .account }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.large)
            }
        }
    }

    private var stats: some View {
        let today = model.todayStats
        return HStack(spacing: 12) {
            StatTile(title: "今日成功", value: "\(today.success)", symbol: "checkmark.circle", tint: .green)
            StatTile(title: "今日失败", value: "\(today.failure)", symbol: "xmark.circle",
                     tint: today.failure > 0 ? .red : .secondary)
            StatTile(title: "自动认证", value: model.settings.autoAuth ? "开启" : "暂停",
                     symbol: "bolt.horizontal.circle", tint: model.settings.autoAuth ? .accentColor : .secondary)
            StatTile(title: "检测间隔", value: "\(model.settings.intervalSeconds) 秒", symbol: "timer", tint: .primary)
        }
    }

    private var campusCard: some View {
        Card(title: "校园网在线信息", systemImage: "building.columns") {
            if let session = model.session {
                VStack(spacing: 8) {
                    InfoRow(label: "登录区域", value: session.area.rawValue)
                    InfoRow(label: "账号", value: session.account)
                    InfoRow(label: "在线 IP", value: session.onlineIP, monospaced: true)
                    InfoRow(label: "累计流量", value: Format.bytes(session.usedBytes), monospaced: true)
                    InfoRow(label: "累计时长", value: Format.duration(session.usedSeconds))
                    if case .srun(let info) = session {
                        InfoRow(label: "套餐", value: info.productName.isEmpty ? "—" : info.productName)
                        InfoRow(label: "本次登录", value: Format.smart(info.loginTime))
                        InfoRow(label: "在线设备", value: "\(info.deviceCount) 台")
                    }
                    AccountMismatchNote()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(sessionText)
                        .foregroundStyle(.secondary)
                    Button("重新查询") { model.refreshSession() }
                        .disabled(model.sessionLoading)
                }
            }
        }
    }

    private var sessionText: String {
        switch model.sessionState {
        case .unreachable: return "未连接校园网。"
        case .offline: return "未登录校园网。"
        case .unknown, .online: return model.sessionLoading ? "正在查询…" : "尚未查询。"
        }
    }

    private var lastAuthCard: some View {
        Card(title: "最近一次认证", systemImage: "clock.arrow.circlepath") {
            if let outcome = model.lastOutcome {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow(label: "时间", value: Format.smart(outcome.date), monospaced: true)
                    InfoRow(label: "结果", value: outcome.success ? "成功" : "失败")
                    InfoRow(label: "方式", value: outcome.method.rawValue)
                    InfoRow(label: "本机 IP", value: outcome.localIP.isEmpty ? "—" : outcome.localIP, monospaced: true)
                    Text(outcome.message)
                        .font(.callout)
                        .foregroundStyle(outcome.success ? Color.secondary : Color.red)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("尚未认证。")
                        .foregroundStyle(.secondary)
                    Text("网络正常时不会主动认证。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}
