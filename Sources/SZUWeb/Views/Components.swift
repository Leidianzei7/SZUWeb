import SwiftUI

/// 彩色圆形状态徽标。
struct StatusBadge: View {
    let phase: Phase
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            Circle().fill(phase.color.opacity(0.16))
            if phase == .authenticating {
                // 旋转角度直接由时间计算，不使用 repeatForever 动画：
                // 后者一旦开始就无法可靠停止，切换状态后其他符号会继续旋转。
                TimelineView(.animation) { context in
                    symbol.rotationEffect(.degrees(Self.angle(at: context.date)))
                }
            } else {
                symbol
            }
        }
        .frame(width: size, height: size)
        .transaction { $0.animation = nil } // 状态切换不继承任何外部动画
    }

    private var symbol: some View {
        Image(systemName: phase.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(phase.color)
    }

    /// 每 1.2 秒转一圈。
    private static func angle(at date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2 * 360
    }
}

/// “注销”按钮标题：随查询 / 注销进度变化。
enum LogoutLabel {
    static func title(_ busy: String?) -> String {
        switch busy {
        case "正在查询在线状态…": return "查询中…"
        case "正在注销…": return "注销中…"
        default: return "注销"
        }
    }
}

/// 校园网、外网两行独立状态。
struct NetworkStatusRows: View {
    @EnvironmentObject var model: AppModel
    var font: Font = .caption

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            row("校园网", model.campusStatus)
            row("外网", model.internetStatus)
        }
        .font(font)
    }

    private func row(_ label: String, _ status: (text: String, color: Color)) -> some View {
        HStack(spacing: 6) {
            Circle().fill(status.color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
                .frame(minWidth: 40, alignment: .leading)
            Text(status.text)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// 当前登录账号与设置账号不同时的常驻提示。
struct AccountMismatchNote: View {
    @EnvironmentObject var model: AppModel
    var compact = false

    var body: some View {
        if let mismatch = model.accountMismatch {
            VStack(alignment: .leading, spacing: 4) {
                Label(mismatch.text, systemImage: "person.2.badge.gearshape")
                    .font(compact ? .caption : .callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("两者为同一账号，不再提示") {
                    model.markAsSameAccount(mismatch.current)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
    }
}

/// 卡片容器。
struct Card<Content: View>: View {
    var title: String?
    var systemImage: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Label(title, systemImage: systemImage ?? "square")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var monospaced = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
                .fixedSize()
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .body.monospacedDigit() : .body)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
                .textSelection(.enabled)
                .help(value)
        }
    }
}

/// 小型统计块。
struct StatTile: View {
    let title: String
    let value: String
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// 操作结果横幅，8 秒后自动消失。
struct BannerView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let banner = model.banner {
            HStack(spacing: 8) {
                Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(banner.isError ? .orange : .green)
                // 不启用 textSelection：可选中文本由 AppKit 视图承载，配合动画时可能被画成上下颠倒。
                Text(banner.text).lineLimit(3).help(banner.text)
                Spacer()
                Button {
                    model.banner = nil
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                }
                .buttonStyle(.borderless)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill((banner.isError ? Color.orange : Color.green).opacity(0.12)))
            .transition(.opacity)
            .task(id: banner.date) {
                // 任务被取消（视图消失或重建）时 sleep 会立即抛错，此时不能当作“到时间了”去清除横幅。
                guard (try? await Task.sleep(nanoseconds: 8_000_000_000)) != nil else { return }
                if model.banner?.date == banner.date {
                    withAnimation { model.banner = nil }
                }
            }
        }
    }
}

/// macOS 27 SDK 将 `@State` 改为宏实现，而宏插件只随完整 Xcode 提供；
/// 仅装有 Command Line Tools 时用类型别名直接使用属性包装器 `State`。
typealias ViewState<Value> = SwiftUI.State<Value>
