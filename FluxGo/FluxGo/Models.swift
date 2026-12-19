import Foundation

enum DownloadState: String, Codable {
    case waiting
    case downloading
    case paused
    case completed
    case failed
}

struct DownloadTask: Identifiable, Codable, Equatable {
    var id: UUID
    var urlString: String
    var fileName: String
    var state: DownloadState
    var bytesWritten: Int64
    var totalBytes: Int64
    var createdAt: Date
    var finishedAt: Date?
    var errorMessage: String?
    /// 浏览器拦截下载时带的请求头（UA/Referer/Cookie），
    /// 续传时一并带上；普通粘贴链接为空。
    var headers: [String: String]?

    var url: URL? { URL(string: urlString) }
    var fraction: Double {
        totalBytes > 0 ? min(1, Double(bytesWritten) / Double(totalBytes)) : 0
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        guard value >= 0 else { return "未知大小" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "0 KB/s" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    static func eta(remaining: Int64, speed: Double) -> String {
        guard speed > 0, remaining > 0 else { return "计算中" }
        let seconds = Int(Double(remaining) / speed)
        if seconds < 60 { return "约 \(seconds) 秒" }
        if seconds < 3600 { return "约 \(seconds / 60) 分 \(seconds % 60) 秒" }
        return "约 \(seconds / 3600) 小时 \((seconds % 3600) / 60) 分"
    }

    static func date(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }
}

enum AppSettings {
    static let maxConnectionsKey = "fluxgo.maxConnections"
    static let wifiOnlyKey = "fluxgo.wifiOnly"
    static let notificationsKey = "fluxgo.notifications"
    static let appearanceKey = "fluxgo.appearance"
    static let browserUAKey = "fluxgo.browserUA"

    static var maxConnections: Int {
        let value = UserDefaults.standard.integer(forKey: maxConnectionsKey)
        return value == 0 ? 16 : min(32, max(4, value))
    }
    static var wifiOnly: Bool { UserDefaults.standard.bool(forKey: wifiOnlyKey) }
    static var notifications: Bool {
        UserDefaults.standard.object(forKey: notificationsKey) as? Bool ?? true
    }
}

extension Notification.Name {
    /// fluxgo://browse?url= 深链：切到浏览器页打开。
    static let fluxGoBrowseURL = Notification.Name("fluxgo.browseURL")
}

enum LinkParser {
    /// Pulls the first http(s) URL out of arbitrary text
    /// (clipboard, share sheet payloads, pasted share text).
    static func extractURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return url
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = detector?.firstMatch(in: trimmed, range: range),
              let url = match.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    static func suggestedFileName(for url: URL) -> String {
        var name = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        if name.isEmpty || name == "/" {
            name = "download"
        }
        if !name.contains(".") {
            name += ".bin"
        }
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        name = name.components(separatedBy: illegal).joined(separator: "_")
        return name
    }
}
