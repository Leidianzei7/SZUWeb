import Foundation

public struct LogEntry: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case success = "成功"
        case failure = "失败"
        case info = "信息"
    }

    public let id = UUID()
    public var date: Date
    public var kind: Kind
    public var action: String
    public var ip: String
    public var message: String

    public init(date: Date = Date(), kind: Kind, action: String, ip: String = "", message: String) {
        self.date = date
        self.kind = kind
        self.action = action
        self.ip = ip
        self.message = message
    }

    public static func == (a: LogEntry, b: LogEntry) -> Bool { a.id == b.id }
}

/// 按日期写入 logs/auth_YYYY-MM-DD.log，每行以 Tab 分隔，保留 30 天。
public enum AuthLog {
    static let queue = DispatchQueue(label: "com.szuweb.log")
    public static let retentionDays = 30

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func file(for date: Date) -> URL {
        AppPaths.logsDirectory.appendingPathComponent("auth_\(dayFormatter.string(from: date)).log")
    }

    public static func append(_ entry: LogEntry) {
        queue.sync {
            AppPaths.ensureDirectories()
            let clean: (String) -> String = {
                $0.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
            }
            let line = [timeFormatter.string(from: entry.date), entry.kind.rawValue,
                        clean(entry.action), clean(entry.ip), clean(entry.message)]
                .joined(separator: "\t") + "\n"
            let url = file(for: entry.date)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }

    /// 读取最近若干天的日志（新的在前）。
    public static func recent(days: Int = 7, limit: Int = 500) -> [LogEntry] {
        queue.sync {
            var entries: [LogEntry] = []
            let calendar = Calendar.current
            for offset in 0..<days {
                guard let day = calendar.date(byAdding: .day, value: -offset, to: Date()),
                      let text = try? String(contentsOf: file(for: day), encoding: .utf8) else { continue }
                let lines = text.split(separator: "\n").reversed()
                for line in lines {
                    let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                    guard parts.count >= 5, let date = timeFormatter.date(from: parts[0]) else { continue }
                    entries.append(LogEntry(date: date, kind: LogEntry.Kind(rawValue: parts[1]) ?? .info,
                                            action: parts[2], ip: parts[3],
                                            message: parts[4...].joined(separator: " ")))
                    if entries.count >= limit { return entries }
                }
            }
            return entries
        }
    }

    public static func prune() {
        queue.async {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: AppPaths.logsDirectory,
                                                          includingPropertiesForKeys: nil) else { return }
            let cutoff = Calendar.current.date(byAdding: .day, value: -retentionDays, to: Date())!
            for url in files where url.lastPathComponent.hasPrefix("auth_") {
                let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "auth_", with: "")
                if let day = dayFormatter.date(from: name), day < cutoff {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }

    public static func clear() {
        queue.sync {
            try? FileManager.default.removeItem(at: AppPaths.logsDirectory)
            AppPaths.ensureDirectories()
        }
    }
}
