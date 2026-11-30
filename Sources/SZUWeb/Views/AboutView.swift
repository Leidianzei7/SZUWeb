import SwiftUI

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                VStack(spacing: 4) {
                    Text("SZUWeb").font(.largeTitle.weight(.semibold))
                    Text("版本 \(AppInfo.version)").foregroundStyle(.secondary)
                    Link("GitHub 项目主页", destination: AppInfo.repoURL)
                }
                Text("深圳大学校园网自动认证工具。常驻菜单栏，定时检测网络，断网时自动完成教学区或宿舍区认证，并支持查询在线信息与注销。")
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .foregroundStyle(.secondary)

                Card(title: "工作方式", systemImage: "gearshape.2") {
                    VStack(alignment: .leading, spacing: 6) {
                        bullet("外网检测：并发连接 119.29.29.29、223.5.5.5、114.114.114.114、8.8.8.8 的 53 端口")
                        bullet("教学区：net.szu.edu.cn，深澜 SRun 协议")
                        bullet("宿舍区：172.30.255.42，Dr.COM ePortal 协议")
                        bullet("数据目录：~/Library/Application Support/SZUWeb，仅当前用户可访问")
                    }
                }
                .frame(maxWidth: 520)

                Card(title: "致谢", systemImage: "heart") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("认证协议参考开源项目 AutoSZUWeb（MIT 许可）。")
                        Link("github.com/ATMLuck/AutoSZUWeb", destination: AppInfo.protocolReferenceURL)
                    }
                }
                .frame(maxWidth: 520)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}
