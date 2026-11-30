import SwiftUI
import SZUWebCore

/// 菜单栏下拉面板。
struct MenuPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(14)

            Divider()

            VStack(alignment: .leading, spacing: 7) {
                PanelRow(label: "账号", value: model.legacyAccount.map { "\($0)（待迁移）" } ?? model.account ?? "未配置",
                         tint: model.legacyAccount != nil ? .orange : nil)
                PanelRow(label: "上次检测", value: Format.relative(model.lastCheck))
                if let outcome = model.lastOutcome {
                    PanelRow(label: "上次认证",
                             value: "\(Format.smart(outcome.date)) \(outcome.success ? "成功" : "失败")\(outcome.success ? "（\(outcome.method.rawValue)）" : "")",
                             tint: outcome.success ? nil : .red)
                }
                if let session = model.session {
                    PanelRow(label: "累计流量", value: Format.bytes(session.usedBytes))
                }
                AccountMismatchNote(compact: true)
                if let outcome = model.lastOutcome, !outcome.success {
                    Text(outcome.message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let banner = model.banner {
                    Text(banner.text)
                        .font(.caption)
                        .foregroundStyle(banner.isError ? .orange : .green)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            Toggle(isOn: Binding(get: { model.settings.autoAuth }, set: { model.setAutoAuth($0) })) {
                Label("自动认证", systemImage: "bolt.horizontal.circle")
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(!model.hasAccount)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if model.legacyAccount != nil {
                Button {
                    model.promptMigration()
                } label: {
                    Label("迁移已保存的账号…", systemImage: "lock.open")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.busy != nil)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            HStack(alignment: .top, spacing: 8) {
                Button {
                    model.authenticateNow()
                } label: {
                    Label(model.busy == "正在认证…" ? "认证中…" : "立即认证", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy != nil || !model.hasAccount)

                VStack(spacing: 4) {
                    Button {
                        model.logout()
                    } label: {
                        Label(LogoutLabel.title(model.busy), systemImage: "rectangle.portrait.and.arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.busy != nil || model.logoutUnavailableReason != nil)
                    .help(model.logoutUnavailableReason ?? "注销校园网登录")

                    if let reason = model.logoutUnavailableReason {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
            .controlSize(.large)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            Divider()

            VStack(spacing: 0) {
                MenuButton(title: "打开 SZUWeb…", symbol: "macwindow") {
                    MainWindowController.shared.show(page: .overview)
                }
                MenuButton(title: "查看日志", symbol: "list.bullet.rectangle") {
                    MainWindowController.shared.show(page: .logs)
                }
                MenuButton(title: "设置…", symbol: "gearshape") {
                    MainWindowController.shared.show(page: .settings)
                }
                Divider().padding(.vertical, 4)
                MenuButton(title: "退出 SZUWeb", symbol: "power") {
                    NSApp.terminate(nil)
                }
            }
            .padding(6)
        }
        .frame(width: 320)
        .onAppear { model.refreshSession() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            StatusBadge(phase: model.phase, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.phase.title)
                    .font(.headline)
                if !model.subtitle.isEmpty {
                    Text(model.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                NetworkStatusRows()
                    .padding(.top, 3)
            }
            Spacer()
        }
    }
}

private struct PanelRow: View {
    let label: String
    let value: String
    var tint: Color?

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .foregroundStyle(tint ?? .primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.callout)
    }
}

/// 模仿系统菜单项的悬停高亮按钮。
private struct MenuButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .foregroundStyle(hovering ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Color.accentColor : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
