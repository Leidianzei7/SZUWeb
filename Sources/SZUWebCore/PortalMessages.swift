import Foundation

/// 将深澜服务器返回的错误字段翻译为中文，规则与网页端 Portal.js 的 translate 一致。
public enum PortalMessages {
    public static func describe(_ json: [String: Any], fallback: String) -> String {
        let ploy = json.string("ploy_msg")
        let ecode = json.string("ecode")
        let errorMsg = json.string("error_msg")
        let error = json.string("error")

        var candidates: [String] = []
        if !ploy.isEmpty && !ploy.hasPrefix("E0000") { candidates.append(ploy) }
        if ecode == "E2901" && !errorMsg.isEmpty { candidates.append(errorMsg) }
        if !ecode.isEmpty && ecode != "0" && ecode != "E0000" { candidates.append(ecode) }
        if !errorMsg.isEmpty { candidates.append(errorMsg) }
        if !error.isEmpty && error != "ok" { candidates.append(error) }

        for raw in candidates {
            if let text = translate(raw) { return text }
        }
        return candidates.first ?? fallback
    }

    /// 返回中文翻译；无法翻译时返回 nil。
    public static func translate(_ raw: String) -> String? {
        var key = raw
        // 以 E + 四位数字开头（且不是 E2901）时只取错误码
        if key.hasPrefix("E"), !key.hasPrefix("E2901"), key.count >= 5,
           Int(key.dropFirst().prefix(4)) != nil {
            key = String(key.prefix(5))
        }
        if let hit = table[key] { return hit }
        let converted = formatConversion(key)
        return table[converted]
    }

    /// snake_case / 空格分隔 → PascalCase，并去掉 '.'，对应 Portal.js formatConversion。
    static func formatConversion(_ message: String) -> String {
        var out = ""
        var capitalizeNext = true
        var chars = Array(message)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "_" || c == " " {
                capitalizeNext = true
            } else if c == ",", i + 1 < chars.count, chars[i + 1] == " " {
                capitalizeNext = true
                i += 1
            } else {
                out.append(capitalizeNext ? Character(c.uppercased()) : c)
                capitalizeNext = false
            }
            i += 1
        }
        chars = Array(out)
        return String(chars.filter { $0 != "." })
    }
}
