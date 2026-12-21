import Foundation
import SwiftUI
import UIKit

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

/// Completed-files layout: list rows or icon grid.
enum FileDisplayMode: String {
    case list
    case grid
}

/// Extension-labelled file thumbnail style: the badge
/// shows the file's own suffix, each format on its own
/// color (Jonny 2026-12-21: 是什么后缀名就标什么，
/// 每种格式颜色不同). Unknown extensions fall back to
/// the kind color; names without a usable extension
/// keep the kind glyph instead of a text badge.
enum FileFormatStyle {
    /// Uppercase suffix for the badge, or nil when the
    /// name has no short alphanumeric extension.
    static func badgeText(fileName: String) -> String? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard (1...5).contains(ext.count),
              ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return ext.uppercased()
    }

    static func color(fileName: String) -> Color {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "ipa": return Color(red: 0.07, green: 0.68, blue: 0.65)
        case "apk": return Color(red: 0.22, green: 0.72, blue: 0.28)
        case "mp4": return Color(red: 0.69, green: 0.32, blue: 0.87)
        case "mov", "m4v": return Color(red: 0.35, green: 0.34, blue: 0.84)
        case "mkv": return Color(red: 0.80, green: 0.25, blue: 0.65)
        case "avi", "flv", "webm", "ts": return Color(red: 0.55, green: 0.30, blue: 0.75)
        case "mp3": return Color(red: 1.0, green: 0.18, blue: 0.33)
        case "m4a", "aac": return Color(red: 0.95, green: 0.35, blue: 0.45)
        case "wav", "flac", "ogg": return Color(red: 0.85, green: 0.30, blue: 0.25)
        case "jpg", "jpeg": return Color(red: 1.0, green: 0.58, blue: 0.0)
        case "png": return Color(red: 0.0, green: 0.62, blue: 0.85)
        case "gif": return Color(red: 0.95, green: 0.35, blue: 0.65)
        case "heic", "webp", "bmp": return Color(red: 0.45, green: 0.65, blue: 0.20)
        case "zip": return Color(red: 0.85, green: 0.60, blue: 0.15)
        case "rar": return Color(red: 0.55, green: 0.35, blue: 0.75)
        case "7z": return Color(red: 0.25, green: 0.55, blue: 0.75)
        case "tar", "gz", "xz", "bz2": return Color(red: 0.64, green: 0.52, blue: 0.37)
        case "pdf": return Color(red: 0.92, green: 0.26, blue: 0.21)
        case "doc", "docx": return Color(red: 0.23, green: 0.51, blue: 0.96)
        case "xls", "xlsx", "csv": return Color(red: 0.16, green: 0.65, blue: 0.38)
        case "ppt", "pptx": return Color(red: 0.90, green: 0.45, blue: 0.20)
        case "txt", "md": return Color(red: 0.45, green: 0.55, blue: 0.65)
        case "epub": return Color(red: 0.60, green: 0.40, blue: 0.25)
        case "dmg", "pkg": return Color(red: 0.40, green: 0.45, blue: 0.55)
        case "exe", "msi": return Color(red: 0.30, green: 0.55, blue: 0.85)
        case "deb", "iso": return Color(red: 0.50, green: 0.45, blue: 0.40)
        case "mobileconfig": return Color(red: 0.35, green: 0.60, blue: 0.60)
        default: return FileKind.of(fileName: fileName).color
        }
    }
}

/// Smart intake routing for the one entry box:
/// Douyin links parse + download, direct file links
/// download, webpages open in the browser tab.
/// Extensionless links get a HEAD probe (Content-Type /
/// Content-Disposition decide); an inconclusive probe
/// opens the browser so nothing is lost.
enum LinkRoute {
    case douyin
    case media
    case download
    case browse
    case probe
}

enum SmartRouter {
    static let directExtensions: Set<String> = [
        "ipa", "zip", "rar", "7z", "tar", "gz", "xz", "bz2",
        "apk", "dmg", "pkg", "exe", "msi", "deb", "iso",
        "mp4", "mov", "mkv", "avi", "m4v", "webm", "flv", "ts",
        "mp3", "m4a", "wav", "flac", "aac", "ogg",
        "jpg", "jpeg", "png", "gif", "heic", "webp", "bmp",
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "txt", "md", "epub", "csv", "mobileconfig",
    ]

    static func classify(_ url: URL) -> LinkRoute {
        if DouyinLink.isDouyin(url) { return .douyin }
        if MediaPlatform.detect(url) != nil { return .media }
        let scheme = url.scheme?.lowercased() ?? ""
        // itms-services must go through the browser's OTA
        // interception to become a real download.
        if scheme == "itms-services" || scheme == "itms" { return .browse }
        let ext = url.pathExtension.lowercased()
        if directExtensions.contains(ext) { return .download }
        if ["html", "htm", "php", "asp", "aspx", "jsp", "shtml"].contains(ext) { return .browse }
        return .probe
    }

    /// HEAD probe for extensionless links. Follows
    /// redirects; the final URL's extension wins first,
    /// then Content-Disposition / Content-Type decide.
    /// Any failure falls back to the browser.
    static func probe(_ url: URL) async -> LinkRoute {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .browse }
            if let final = http.url, directExtensions.contains(final.pathExtension.lowercased()) {
                return .download
            }
            if let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
               disposition.contains("attachment") {
                return .download
            }
            let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if type.contains("text/html") || type.contains("application/xhtml") {
                return .browse
            }
            if http.statusCode == 405 || http.statusCode == 501 || type.isEmpty {
                return .browse
            }
            return .download
        } catch {
            return .browse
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

/// One menu row with unified format: outline SF Symbol
/// in a fixed-width slot; normal rows accent icon +
/// primary text, destructive rows red icon AND red text
/// (the system Label kept the accent icon on 删除 while
/// its text went red).
struct MenuRowLabel: View {
    let title: String
    let systemImage: String
    var destructive = false

    var body: some View {
        Label {
            Text(title)
                .foregroundStyle(destructive ? Color.red : Color.primary)
        } icon: {
            Image(systemName: systemImage)
                .font(.body.weight(.regular))
                .foregroundStyle(destructive ? Color.red : Color.accentColor)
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
    /// X 动图下载落地后需转成真 GIF。持久化保存，
    /// App 被杀/续传后仍会转换（1.4.13 只存内存，
    /// 丢标记后下完是视频）。
    var gifPending: Bool?
    /// GIF 转换失败（已保留 MP4）：文件菜单可重试转换。
    var gifFailed: Bool?
    /// 作者批量下载的作品任务：重试时静默重新解析
    /// 作品页（最高画质/全部媒体），不弹选择页。
    var silentResolve: Bool?
    /// 批量导入的任务：按默认画质直接下载，
    /// 不逐个弹画质选择页。
    var batchResolve: Bool?
    /// 视频号 ISAAC64 解密种子（十进制字符串存，
    /// 防 JSON 数值精度丢失）；下载完成校验
    /// ftyp 失败时用它还原文件头。
    var channelsDecodeKey: String?
    /// 视频号解密失败（原文件保留）：重试只重解密。
    var channelsDecryptFailed: Bool?
    /// CDN 不支持 Range（视频号）：引擎单流下载。
    var singleStreamOnly: Bool?

    var needsGifConversion: Bool { gifPending == true }
    var needsChannelsDecrypt: Bool { channelsDecodeKey != nil }
    var url: URL? { URL(string: urlString) }
    var fraction: Double {
        totalBytes > 0 ? min(1, Double(bytesWritten) / Double(totalBytes)) : 0
    }
}

enum Format {
    // Shared formatters: allocating a
    // ByteCountFormatter/DateFormatter per row per
    // render pass was a measurable scroll hitch.
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    static func bytes(_ value: Int64) -> String {
        guard value >= 0 else { return "未知大小" }
        return byteFormatter.string(fromByteCount: value)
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

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    static func date(_ date: Date) -> String {
        dateFormatter.string(from: date)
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

    static let defaultQualityKey = "fluxgo.defaultQuality"
    static var defaultQuality: DefaultQuality {
        DefaultQuality(rawValue: UserDefaults.standard.string(forKey: defaultQualityKey) ?? "") ?? .ask
    }
}

/// 默认画质：批量导入按此直接下载，不逐个弹
/// 选择页；单条链接保留选择页（「每次询问」
/// 时批量按最高画质）。
enum DefaultQuality: String, CaseIterable {
    case ask, highest, p1080, p720

    var label: String {
        switch self {
        case .ask: return "每次询问"
        case .highest: return "最高画质"
        case .p1080: return "1080P"
        case .p720: return "720P"
        }
    }

    /// Height cap for tier picking; nil = highest.
    var heightCap: Int? {
        switch self {
        case .ask, .highest: return nil
        case .p1080: return 1080
        case .p720: return 720
        }
    }

    /// Picks the tier for a batch/silent download:
    /// highest at or under the cap, else the lowest
    /// available. Non-tier option sets (albums,
    /// mixed media) return nil — caller downloads
    /// all items instead.
    static func pick(from options: [MediaOption], quality: DefaultQuality) -> MediaOption? {
        let videos = options.filter { $0.kind == .video }
        guard !videos.isEmpty, videos.count == options.count else { return nil }
        func height(of option: MediaOption) -> Int {
            let label = option.label
            if label.contains("8K") { return 4320 }
            if label.contains("4K") { return 2160 }
            if let range = label.range(of: #"(\d{3,4})[Pp]"#, options: .regularExpression) {
                return Int(label[range].dropLast()) ?? 0
            }
            if let range = label.range(of: #"(\d{3,4})×(\d{3,4})"#, options: .regularExpression) {
                let parts = label[range].split(separator: "×")
                return min(Int(parts.first ?? "0") ?? 0, Int(parts.last ?? "0") ?? 0)
            }
            return 0
        }
        let sorted = videos.sorted { height(of: $0) > height(of: $1) }
        guard let cap = quality.heightCap else { return sorted.first }
        return sorted.first(where: { height(of: $0) <= cap }) ?? sorted.last
    }
}

extension Notification.Name {
    /// fluxgo://browse?url= 深链：切到浏览器页打开。
    static let fluxGoBrowseURL = Notification.Name("fluxgo.browseURL")
    static let fluxGoClearHistory = Notification.Name("fluxgo.clearHistory")
}

enum LinkParser {
    /// Pulls the first link out of arbitrary text
    /// (clipboard, share sheet payloads, pasted share text).
    static func extractURL(from text: String) -> URL? {
        extractURLs(from: text).first
    }

    /// Every http(s)/itms link in the text, in order,
    /// deduped. Share text from video apps wraps the
    /// link in prose, and install links use
    /// itms-services, which NSDataDetector does not
    /// know — both must survive extraction so the
    /// router can send them to parse / browser-OTA.
    static func extractURLs(from text: String) -> [URL] {
        var results: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL?) {
            guard let url, seen.insert(url.absoluteString).inserted else { return }
            results.append(url)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           ["http", "https", "itms-services", "itms"].contains(scheme) {
            add(url)
        }
        if let regex = try? NSRegularExpression(pattern: #"itms(?:-services)?://[^\s"'<>]+"#, options: [.caseInsensitive]) {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            for match in regex.matches(in: trimmed, range: range) {
                if let r = Range(match.range, in: trimmed) {
                    add(URL(string: String(trimmed[r])))
                }
            }
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            for match in detector.matches(in: trimmed, range: range) {
                guard let url = match.url,
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else { continue }
                add(url)
            }
        }
        return results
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

// MARK: - iOS 17 compatibility (1.4.15)

/// SF Symbol with a runtime fallback: symbols added
/// after iOS 17 render blank on iOS 17, so icon-only
/// buttons resolve to a long-standing symbol there
/// instead of an empty tap target.
enum FluxSymbol {
    static func name(_ preferred: String, fallback: String) -> String {
        UIImage(systemName: preferred) != nil ? preferred : fallback
    }
}

@available(iOS 26, *)
private func fluxGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

extension View {
    /// Liquid-glass capsule on iOS 26; material capsule
    /// on iOS 16-25 (`glassEffect` is iOS 26-only). The
    /// fallback keeps the same capsule shape, tint and
    /// tap target, so layout and hit area do not move.
    @ViewBuilder
    func fluxGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(fluxGlass(tint: tint, interactive: interactive), in: Capsule())
        } else {
            background {
                Capsule().fill(.ultraThinMaterial)
                if let tint { Capsule().fill(tint) }
            }
            .overlay {
                Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
    }

    /// Plain system liquid glass capsule: no tint
    /// fill, no drawn ring — the material alone
    /// (Jonny 2026-12-21, settings button). Systems
    /// before liquid glass get the plain material.
    @ViewBuilder
    func fluxPlainGlassCapsule() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background {
                Capsule().fill(.ultraThinMaterial)
            }
        }
    }
}
