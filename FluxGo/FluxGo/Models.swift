import Foundation
import SwiftUI

/// File category for icons / filters / storage stats.
/// Colors follow the FluxDown kind palette; IPA uses
/// FluxGo's icon-K teal.
enum FileKind: String, CaseIterable, Identifiable {
    case ipa
    case video
    case audio
    case image
    case archive
    case document
    case program
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ipa: return "IPA"
        case .video: return "视频"
        case .audio: return "音频"
        case .image: return "图片"
        case .archive: return "压缩包"
        case .document: return "文档"
        case .program: return "程序"
        case .other: return "其他"
        }
    }

    var color: Color {
        switch self {
        case .ipa: return Color(red: 0.07, green: 0.68, blue: 0.65)
        case .video: return Color(red: 0.69, green: 0.32, blue: 0.87)
        case .audio: return Color(red: 1.0, green: 0.18, blue: 0.33)
        case .image: return Color(red: 1.0, green: 0.58, blue: 0.0)
        case .archive: return Color(red: 0.64, green: 0.52, blue: 0.37)
        case .document: return Color(red: 0.23, green: 0.51, blue: 0.96)
        case .program: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .other: return Color(red: 0.56, green: 0.56, blue: 0.58)
        }
    }

    var iconName: String {
        switch self {
        case .ipa: return "app.badge"
        case .video: return "film"
        case .audio: return "music.note"
        case .image: return "photo"
        case .archive: return "archivebox"
        case .document: return "doc.text"
        case .program: return "terminal"
        case .other: return "doc"
        }
    }

    static func of(fileName: String) -> FileKind {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "ipa": return .ipa
        case "mp4", "mov", "mkv", "avi", "m4v", "webm", "flv", "ts": return .video
        case "mp3", "m4a", "wav", "flac", "aac", "ogg": return .audio
        case "jpg", "jpeg", "png", "gif", "heic", "webp", "bmp": return .image
        case "zip", "rar", "7z", "tar", "gz", "xz", "bz2": return .archive
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "epub", "csv": return .document
        case "apk", "dmg", "pkg", "exe", "msi", "deb", "iso": return .program
        default: return .other
        }
    }
}

/// Accent presets (FluxDown-style). Default teal matches
/// icon K; blue is the FluxDown blue.
enum AccentPreset: String, CaseIterable, Identifiable {
    case teal, blue, green, purple, pink, orange, indigo

    var id: String { rawValue }

    var label: String {
        switch self {
        case .teal: return "青"
        case .blue: return "蓝"
        case .green: return "绿"
        case .purple: return "紫"
        case .pink: return "粉"
        case .orange: return "橙"
        case .indigo: return "靛"
        }
    }

    var color: Color {
        switch self {
        case .teal: return Color(red: 0.07, green: 0.68, blue: 0.65)
        case .blue: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .green: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .purple: return Color(red: 0.69, green: 0.32, blue: 0.87)
        case .pink: return Color(red: 1.0, green: 0.18, blue: 0.33)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.0)
        case .indigo: return Color(red: 0.35, green: 0.34, blue: 0.84)
        }
    }
}

/// The one app accent, injected by RootView from the
/// accent setting. Every accent-tinted surface (Dock,
/// chips, menus, charts, buttons) reads this instead of
/// Color.accentColor, which resolves to the system blue
/// and split the UI into blue + teal. Category hues
/// (FileKind.color) stay on category surfaces only:
/// kind icon, kind badge, storage segment + legend dot.
private struct AppAccentKey: EnvironmentKey {
    static let defaultValue: Color = AccentPreset.teal.color
}

extension EnvironmentValues {
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}

/// Unified corner-radius scale: cards 16, inner tiles 12,
/// small tiles 8; pills and the Dock stay capsules.
enum Radius {
    static let card: CGFloat = 16
    static let inner: CGFloat = 12
    static let small: CGFloat = 8
}

/// One menu row, unified across every menu in the app:
/// outline SF Symbol in a fixed-width slot (equal row
/// height and icon–text alignment), normal rows accent
/// icon + primary text, destructive rows red icon AND
/// red text. The system Label let the destructive icon
/// keep the accent tint while its text went red.
struct MenuRowLabel: View {
    let title: String
    let systemImage: String
    var destructive = false
    @Environment(\.appAccent) private var accent

    var body: some View {
        Label {
            Text(title)
                .foregroundStyle(destructive ? Color.red : Color.primary)
        } icon: {
            Image(systemName: systemImage)
                .font(.body.weight(.regular))
                .foregroundStyle(destructive ? Color.red : accent)
                .frame(width: 24, alignment: .center)
        }
    }
}

enum DownloadState: String, Codable {
    case waiting
    case downloading
    case paused
    case completed
    case failed
    /// 抖音链接解析中：占位任务，解析成功后换成直链开下。
    case resolving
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
    static let accentKey = "fluxgo.accent"

    static var accent: AccentPreset {
        AccentPreset(rawValue: UserDefaults.standard.string(forKey: accentKey) ?? "") ?? .teal
    }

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
