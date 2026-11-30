import SwiftUI
import SZUWebCore

struct LogsView: View {
    @EnvironmentObject var model: AppModel
    @ViewState private var filter: Filter = .all
    @ViewState private var search = ""
    @ViewState private var selection = Set<LogEntry.ID>()

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部", success = "成功", failure = "失败"
        var id: String { rawValue }
    }

    private var entries: [LogEntry] {
        model.logs.filter { entry in
            switch filter {
            case .all: break
            case .success: if entry.kind != .success { return false }
            case .failure: if entry.kind != .failure { return false }
            }
            if search.isEmpty { return true }
            return entry.message.localizedCaseInsensitiveContains(search)
                || entry.action.localizedCaseInsensitiveContains(search)
                || entry.ip.contains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("筛选", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Spacer()
                Text("最近 7 天 · \(entries.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 36))
                        .foregroundStyle(.tertiary)
                    Text("暂无日志").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(entries, selection: $selection) {
                    TableColumn("时间") { e in
                        Text(Format.timestamp(e.date)).monospacedDigit()
                    }
                    .width(min: 140, ideal: 150, max: 170)
                    TableColumn("结果") { e in
                        switch e.kind {
                        case .success: Label("成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        case .failure: Label("失败", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                        case .info: Label("信息", systemImage: "info.circle").foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 60, ideal: 70, max: 80)
                    TableColumn("操作") { e in Text(e.action) }
                        .width(min: 90, ideal: 130, max: 200)
                    TableColumn("IP") { e in Text(e.ip).monospacedDigit() }
                        .width(min: 80, ideal: 110, max: 140)
                    // 表格单元格不能用 textSelection：macOS 上滚动 / 刷新时文字会被画成上下颠倒。改用右键复制。
                    TableColumn("信息") { e in
                        Text(e.message).help(e.message)
                    }
                }
                .contextMenu(forSelectionType: LogEntry.ID.self) { ids in
                    Button("复制") { copy(ids) }.disabled(ids.isEmpty)
                }
                .onCopyCommand { [NSItemProvider(object: text(for: selection) as NSString)] }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "搜索日志")
        .toolbar {
            ToolbarItemGroup {
                Button { model.reloadLogs() } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    .help("重新读取日志")
                Button {
                    AppPaths.ensureDirectories()
                    NSWorkspace.shared.open(AppPaths.logsDirectory)
                } label: { Label("打开日志文件夹", systemImage: "folder") }
                    .help("在 Finder 中打开日志文件夹")
                Button { model.clearLogs() } label: { Label("清空日志", systemImage: "trash") }
                    .help("清空全部日志")
            }
        }
        .onAppear { model.reloadLogs() }
    }

    private func copy(_ ids: Set<LogEntry.ID>) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text(for: ids), forType: .string)
    }

    private func text(for ids: Set<LogEntry.ID>) -> String {
        entries.filter { ids.contains($0.id) }.map { e in
            [Format.timestamp(e.date), e.kind.rawValue, e.action, e.ip, e.message].filter { !$0.isEmpty }.joined(separator: "  ")
        }.joined(separator: "\n")
    }
}
