import Foundation

extension PortalMessages {
    /// 桌面版与 macOS 读取同一份深大 Portal 中文错误码表。
    static let table: [String: String] = {
        let resource = Bundle.main.url(forResource: "PortalMessages", withExtension: "json")
            ?? Bundle.module.url(forResource: "PortalMessages", withExtension: "json")
        guard let resource, let data = try? Data(contentsOf: resource),
              let table = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return table
    }()
}
