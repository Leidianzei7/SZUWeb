import SwiftUI
import SZUWebCore

struct AccountView: View {
    @EnvironmentObject var model: AppModel
    @ViewState private var account = ""
    @ViewState private var password = ""
    @ViewState private var revealPassword = false
    @ViewState private var launchAtLogin = true
    @ViewState private var loaded = false

    private var isLocked: Bool { !model.hasAccount && model.legacyAccount != nil }
    private var isOnboarding: Bool { !model.hasAccount && !isLocked }

    var body: some View {
        Form {
            if isLocked {
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(KeychainError.migrationTitle).font(.title3.weight(.semibold))
                            Text(KeychainError.migrationMessage)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(KeychainError.authorizationHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button("授权并迁移") { model.migrateLegacy() }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(model.busy != nil)
                                Text("或在下方重新填写。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if isOnboarding {
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "hand.wave.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("欢迎使用 SZUWeb").font(.title3.weight(.semibold))
                            Text("填写学号或卡号与统一身份认证密码后，SZUWeb 将常驻菜单栏，并在断网时自动认证。")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                TextField("学号或卡号", text: $account, prompt: Text("两者均可登录"))
                    .textContentType(.username)
                HStack {
                    Group {
                        if revealPassword {
                            TextField("密码", text: $password, prompt: Text("统一身份认证密码"))
                        } else {
                            SecureField("密码", text: $password, prompt: Text("统一身份认证密码"))
                        }
                    }
                    .textContentType(.password)
                    Button {
                        revealPassword.toggle()
                    } label: {
                        Image(systemName: revealPassword ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(revealPassword ? "隐藏密码" : "显示密码")
                }
                if isOnboarding {
                    Toggle("登录 Mac 时自动启动 SZUWeb", isOn: $launchAtLogin)
                }
            } header: {
                Text("校园网账号")
            } footer: {
                Label("账号与密码仅保存在本机，且只发送至校园网认证服务器。", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    if model.hasAccount {
                        Button("删除账号", role: .destructive) {
                            model.deleteCredentials()
                            account = ""
                            password = ""
                        }
                    }
                    Spacer()
                    if let busy = model.busy {
                        ProgressView().controlSize(.small)
                        Text(busy).foregroundStyle(.secondary)
                    }
                    Button("仅保存") { save(test: false) }
                        .disabled(!canSave)
                    Button(isLocked ? "保存并登录" : isOnboarding ? "保存并登录" : "保存并测试登录") { save(test: true) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSave)
                }
            } footer: {
                Text(isOnboarding || isLocked ? "保存后将立即登录一次。" : "测试登录将立即进行一次真实登录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        .onChange(of: model.account) { _ in loaded = false; load() }
    }

    private var canSave: Bool {
        model.busy == nil && !account.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let saved = model.account {
            account = saved
            password = model.storedPassword
        }
    }

    private func save(test: Bool) {
        let onboarding = isOnboarding
        Task {
            let ok = await model.saveCredentials(account: account, password: password, test: test,
                                                 enableLaunchAtLogin: onboarding ? launchAtLogin : nil)
            if ok && onboarding { model.page = .overview }
        }
    }
}
