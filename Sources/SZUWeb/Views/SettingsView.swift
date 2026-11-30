import SwiftUI
import SZUWebCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    private func binding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: keyPath] },
                set: { model.settings[keyPath: keyPath] = $0; model.saveSettings() })
    }

    var body: some View {
        Form {
            Section("自动认证") {
                Toggle(isOn: Binding(get: { model.settings.autoAuth }, set: { model.setAutoAuth($0) })) {
                    Text("断网时自动认证")
                    Text("关闭后仅显示网络状态，不自动登录。")
                }
                Picker("认证方式", selection: Binding(get: { model.settings.mode },
                                                      set: { model.settings.mode = $0; model.saveSettings(); model.kick() })) {
                    ForEach(AuthMode.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent {
                    HStack {
                        Slider(value: Binding(get: { Double(model.settings.intervalSeconds) },
                                              set: { model.settings.intervalSeconds = Int($0); model.saveSettings() }),
                               in: 5...60, step: 5)
                            .frame(maxWidth: 220)
                        Text("\(model.settings.intervalSeconds) 秒")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                } label: {
                    Text("检测间隔")
                    Text("连续失败 3 次后改为每 60 秒重试；切换网络或唤醒后立即检测。")
                }
            }

            Section("通知") {
                Toggle("自动重连成功时通知", isOn: binding(\.notifyOnSuccess))
                Toggle("认证失败时通知", isOn: binding(\.notifyOnFailure))
                if model.notificationsDenied {
                    HStack {
                        Label("系统已关闭 SZUWeb 的通知权限", systemImage: "bell.slash")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("打开通知设置") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
            }

            Section("启动") {
                Toggle(isOn: Binding(get: { model.launchAtLogin || model.launchRequiresApproval },
                                     set: { model.setLaunchAtLogin($0) })) {
                    Text("登录 Mac 时自动启动")
                    if model.launchRequiresApproval {
                        Text("需要在“系统设置 › 通用 › 登录项”中允许 SZUWeb。")
                            .foregroundStyle(.orange)
                    }
                }
                if model.launchRequiresApproval {
                    Button("打开登录项设置") { LoginItem.openSystemSettings() }
                }
            }

            Section {
                LabeledContent {
                    Button(model.cliInstalled ? "移除" : "安装…") { model.toggleCLI() }
                } label: {
                    Text("命令行工具 szuweb")
                    Text(model.cliInstalled ? "已安装到 \(CommandLineTool.linkPath)"
                                            : "将在 \(CommandLineTool.linkPath) 创建链接，需要管理员密码")
                }
                Text("szuweb status · szuweb login · szuweb logout · szuweb auto on|off · szuweb help")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } header: {
                Text("命令行")
            }

            Section("数据与卸载") {
                LabeledContent("数据目录") {
                    Button("在 Finder 中显示") {
                        AppPaths.ensureDirectories()
                        NSWorkspace.shared.activateFileViewerSelecting([AppPaths.supportDirectory])
                    }
                }
                LabeledContent {
                    Button("重置…", role: .destructive) { model.resetAll() }
                } label: {
                    Text("重置所有数据")
                    Text("删除账号、设置与日志，恢复初始状态。")
                }
                LabeledContent {
                    Button("卸载…", role: .destructive) { model.uninstall() }
                } label: {
                    Text("卸载 SZUWeb")
                    Text("清除全部数据与登录项，并将应用移到废纸篓。")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshSystemState() }
    }
}
