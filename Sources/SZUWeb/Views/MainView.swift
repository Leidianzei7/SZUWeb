import SwiftUI

/// 主窗口：侧边栏 + 详情页。
struct MainView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: Binding(get: { model.page }, set: { if let p = $0 { model.page = p } })) { page in
                Label(page.title, systemImage: page.symbol)
                    .tag(page)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 8) {
                    StatusBadge(phase: model.phase, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.phase.title).font(.caption.weight(.semibold))
                        Text(model.localIP ?? "—").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(10)
            }
        } detail: {
            VStack(spacing: 0) {
                BannerView()
                    .padding(.horizontal, 20)
                    .padding(.top, model.banner == nil ? 0 : 12)
                    .animation(.easeInOut(duration: 0.2), value: model.banner)
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(model.page.title)
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.page {
        case .overview: OverviewView()
        case .account: AccountView()
        case .settings: SettingsView()
        case .logs: LogsView()
        case .about: AboutView()
        }
    }
}
