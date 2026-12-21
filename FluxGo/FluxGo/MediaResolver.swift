import Foundation
import CryptoKit
import WebKit
import AVFoundation
import VideoToolbox
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// MARK: - Multi-platform media resolver (1.4.7)
//
// Local parsing only — no third-party parse services.
// Each platform follows the route its own web client
// uses: public APIs where they exist (Bilibili WBI,
// Weibo ajax, X syndication, YouTube InnerTube),
// SSR page state where that is the stable surface
// (Kuaishou, Xiaohongshu, Xigua, Weishi), and the
// in-app browser's login cookies where a platform
// requires them (Instagram, Bilibili HD).
// Mechanisms informed by yt-dlp's public extractor
// behaviour; code written independently.

enum MediaPlatform: String, CaseIterable {
    case douyin, tiktok, kuaishou, xiaohongshu, bilibili, weibo, twitter, instagram, youtube, xigua, weishi, wechatChannels

    var label: String {
        switch self {
        case .douyin: return "抖音"
        case .tiktok: return "TikTok"
        case .kuaishou: return "快手"
        case .xiaohongshu: return "小红书"
        case .bilibili: return "哔哩哔哩"
        case .weibo: return "微博"
        case .twitter: return "X"
        case .instagram: return "Instagram"
        case .youtube: return "YouTube"
        case .xigua: return "西瓜视频"
        case .weishi: return "微视"
        case .wechatChannels: return "视频号"
        }
    }

    static func detect(_ url: URL) -> MediaPlatform? {
        let host = (url.host ?? "").lowercased()
        // WeChat Channels: the share short link lives
        // on weixin.qq.com/sph/<id> — match the path,
        // not the whole host (weixin.qq.com serves
        // plenty of non-Channels pages).
        if host == "channels.weixin.qq.com"
            || (host == "weixin.qq.com" && url.path.hasPrefix("/sph/")) {
            return .wechatChannels
        }
        // Remote rules win: a platform's host list in
        // parser-rules.json replaces the built-in list.
        for platform in MediaPlatform.allCases {
            if let hosts = ParserRulesStore.shared.hosts(platform.rawValue),
               hosts.map({ $0.lowercased() }).contains(host) {
                return platform
            }
        }
        switch host {
        case "v.douyin.com", "www.douyin.com", "douyin.com", "www.iesdouyin.com", "iesdouyin.com":
            return .douyin
        case "tiktok.com", "www.tiktok.com", "m.tiktok.com", "vm.tiktok.com", "vt.tiktok.com":
            return .tiktok
        case "v.kuaishou.com", "www.kuaishou.com", "kuaishou.com", "m.gifshow.com", "www.gifshow.com":
            return .kuaishou
        case "xhslink.cn", "xhslink.com", "www.xiaohongshu.com", "xiaohongshu.com":
            return .xiaohongshu
        case "b23.tv", "www.bilibili.com", "bilibili.com", "m.bilibili.com", "space.bilibili.com":
            return .bilibili
        case "weibo.com", "www.weibo.com", "m.weibo.cn", "video.weibo.com", "h5.video.weibo.com", "t.cn":
            return .weibo
        case "x.com", "www.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com", "t.co":
            return .twitter
        case "instagram.com", "www.instagram.com":
            return .instagram
        case "youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be", "music.youtube.com":
            return .youtube
        case "www.ixigua.com", "ixigua.com", "m.ixigua.com", "v.ixigua.com":
            return .xigua
        case "h5.weishi.qq.com", "video.weishi.qq.com", "m.weishi.qq.com", "isee.weishi.qq.com", "weishi.qq.com":
            return .weishi
        default:
            return nil
        }
    }
}

struct MediaOption: Identifiable, Sendable {
    let id = UUID()
    var label: String          // e.g. "1080P · MP4", "原图 1"
    var kind: Kind
    var url: URL               // video/image direct link (video track for DASH)
    var audioURL: URL?         // DASH audio track, merged after download
    var fileExtension: String
    var sizeHint: Int64?       // bytes when known
    /// Thumbnail for the multi-select page (X media
    /// poster / album image). Nil falls back to the
    /// image URL itself or a kind icon.
    var previewURL: URL? = nil
    /// Where the item came from in a multi-item
    /// resolve: "主帖", "评论 @name", "引用 @name".
    /// Empty for single-post media and albums.
    var source: String = ""
    /// .gif: the URL serves an MP4 (X animated_gif);
    /// the download is converted to a real .gif file
    /// after it lands.
    enum Kind { case video, image, audio, gif }
    /// Author-batch item whose URL is a work page,
    /// not a direct link: on confirm, the work is
    /// resolved silently (highest quality / all its
    /// media) and downloaded without a picker.
    var needsResolve: Bool = false
    /// Per-item filename stem (author works carry
    /// their own titles); nil uses the media title.
    var fileStem: String? = nil
    /// WeChat Channels ISAAC64 seed for the encrypted
    /// 128 KiB file head; nil/0 means plaintext.
    var decodeKey: UInt64? = nil
    /// The CDN refuses Range requests (Channels):
    /// download as one plain stream, no chunking.
    var singleStream: Bool = false
}

struct ResolvedMedia: Sendable {
    var platform: MediaPlatform
    var title: String
    var author: String
    var options: [MediaOption]
    var headers: [String: String]
    /// Options are distinct media items (post + reply
    /// media, albums) rather than quality tiers of one
    /// video: the user picks which ones to download
    /// on the multi-select page instead of everything
    /// downloading automatically.
    var multiItem: Bool = false
    /// Author-homepage batch: selection page
    /// defaults to everything selected.
    var authorBatch: Bool = false
    var isAlbum: Bool { options.count > 1 && options.allSatisfy { $0.kind == .image } }
}

enum MediaResolveError: LocalizedError {
    case unsupported(String)
    case notFound(String)
    case needsLogin(String)
    case network(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let m), .notFound(let m), .needsLogin(let m), .network(let m): return m
        }
    }
}

// MARK: - HTTP helpers

enum MediaHTTP {
    /// Parse requests run on a short-fuse session:
    /// a platform page that stalls must fail in
    /// seconds (with retry), not spin 解析中 for
    /// the 60s URLSession default. Downloads keep
    /// their own long-lived engine session.
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// Retries transient failures (timeout, dropped
    /// connection, 5xx/412 risk pages) with backoff.
    /// Deterministic errors (4xx other than 412/429)
    /// surface immediately.
    static func withRetry<T>(attempts: Int = 3, _ work: () async throws -> T) async throws -> T {
        var lastError: Error?
        for attempt in 0..<attempts {
            do {
                return try await work()
            } catch {
                lastError = error
                guard attempt + 1 < attempts, isTransient(error) else { throw error }
                try? await Task.sleep(nanoseconds: UInt64(600_000_000 * (attempt + 1)))
            }
        }
        throw lastError ?? MediaResolveError.network("请求失败")
    }

    static func isTransient(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost,
                 .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed:
                return true
            default:
                return false
            }
        }
        if let resolveError = error as? MediaResolveError,
           case .network(let message) = resolveError {
            return message.contains("412") || message.contains("429")
                || message.contains("500") || message.contains("502")
                || message.contains("503") || message.contains("504")
        }
        return false
    }

    static var desktopUA: String {
        ParserRulesStore.shared.userAgent("desktop", fallback: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
    }
    static var mobileUA: String {
        ParserRulesStore.shared.userAgent("mobile", fallback: "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1")
    }

    /// Follows redirects manually so short links resolve
    /// to their landing URL with share tokens intact.
    static func expand(_ url: URL, ua: String = desktopUA) async throws -> URL {
        var current = url
        for _ in 0..<8 {
            var req = URLRequest(url: current)
            req.httpMethod = "HEAD"
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 15
            let session = URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return current }
            if (300..<400).contains(http.statusCode),
               let loc = http.value(forHTTPHeaderField: "Location"),
               let next = URL(string: loc, relativeTo: current) {
                current = next
                continue
            }
            return http.url ?? current
        }
        return current
    }

    static func get(_ url: URL, ua: String = desktopUA, headers: [String: String] = [:]) async throws -> Data {
        try await withRetry {
            var req = URLRequest(url: url)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                throw MediaResolveError.network("请求失败（\((response as? HTTPURLResponse)?.statusCode ?? -1)）")
            }
            return data
        }
    }

    static func getJSON(_ url: URL, ua: String = desktopUA, headers: [String: String] = [:]) async throws -> Any {
        let data = try await get(url, ua: ua, headers: headers)
        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            // Platforms answer risk/login HTML pages
            // with 200: surface that, not a raw
            // "格式不正确" Cocoa error.
            throw MediaResolveError.network("平台返回异常（可能被风控或需登录），请稍后重试")
        }
    }

    static func postJSON(_ url: URL, body: [String: Any], ua: String = desktopUA, headers: [String: String] = [:]) async throws -> Any {
        try await withRetry {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                throw MediaResolveError.network("请求失败（\((response as? HTTPURLResponse)?.statusCode ?? -1)）")
            }
            do {
                return try JSONSerialization.jsonObject(with: data)
            } catch {
                throw MediaResolveError.network("平台返回异常（可能被风控或需登录），请稍后重试")
            }
        }
    }

    /// Bare POST (X guest activation sends no body).
    static func post(_ url: URL, ua: String = desktopUA, headers: [String: String] = [:]) async throws -> Data {
        try await withRetry {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                throw MediaResolveError.network("请求失败（\((response as? HTTPURLResponse)?.statusCode ?? -1)）")
            }
            return data
        }
    }

    /// Cookies the in-app browser holds for a domain
    /// (login sessions the user created there).
    @MainActor
    static func browserCookies(for domainSuffix: String) async -> [String: String] {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        var out: [String: String] = [:]
        for c in cookies where c.domain.hasSuffix(domainSuffix) {
            out[c.name] = c.value
        }
        return out
    }

    static func cookieHeader(_ cookies: [String: String]) -> String {
        cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }
}

private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// MARK: - JSON helpers

enum JSONWalk {
    static func dict(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
    static func arr(_ v: Any?) -> [Any] { v as? [Any] ?? [] }
    static func str(_ v: Any?) -> String? {
        if let s = v as? String, !s.isEmpty { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
    static func int(_ v: Any?) -> Int64? {
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String { return Int64(s) }
        return nil
    }

    /// First string value found for any of `keys`, depth-first.
    static func deepFind(_ root: Any, keys: Set<String>) -> String? {
        if let d = root as? [String: Any] {
            for (k, v) in d where keys.contains(k) {
                if let s = str(v), s.hasPrefix("http") { return s }
            }
            for v in d.values { if let hit = deepFind(v, keys: keys) { return hit } }
        } else if let a = root as? [Any] {
            for v in a { if let hit = deepFind(v, keys: keys) { return hit } }
        }
        return nil
    }

    /// All dicts anywhere in the tree that contain `key`.
    static func deepCollect(_ root: Any, key: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                if d[key] != nil { out.append(d) }
                for x in d.values { walk(x) }
            } else if let a = v as? [Any] {
                for x in a { walk(x) }
            }
        }
        walk(root)
        return out
    }

    /// Balanced `[...]` array following a `"key":`
    /// marker inside a larger JSON blob (Instagram's
    /// Relay payloads embed video_versions etc.).
    static func extractArray(from html: String, marker: String) -> [Any]? {
        guard let range = html.range(of: marker) else { return nil }
        let rest = html[range.upperBound...]
        guard let start = rest.firstIndex(of: "[") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < rest.endIndex {
            let ch = rest[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "[" { depth += 1 }
                else if ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        let slice = String(rest[start...idx])
                        return try? JSONSerialization.jsonObject(with: Data(slice.utf8)) as? [Any]
                    }
                }
            }
            idx = rest.index(after: idx)
        }
        return nil
    }

    /// Extracts the balanced `{...}` object following a
    /// marker (e.g. `window.__INITIAL_STATE__=`), tolerant
    /// of nested strings and escapes. Replaces JS-only
    /// literals so JSONSerialization can parse it.
    static func extractObject(from html: String, marker: String) -> Any? {
        guard let range = html.range(of: marker) else { return nil }
        let rest = html[range.upperBound...]
        guard let start = rest.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < rest.endIndex {
            let ch = rest[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        var slice = String(rest[start...idx])
                        slice = slice.replacingOccurrences(of: ":undefined", with: ":null")
                            .replacingOccurrences(of: "new Map([])", with: "{}")
                            .replacingOccurrences(of: "new Set([])", with: "[]")
                        return try? JSONSerialization.jsonObject(with: Data(slice.utf8))
                    }
                }
            }
            idx = rest.index(after: idx)
        }
        return nil
    }
}

// MARK: - Resolver

enum MediaResolver {
    static func resolve(_ url: URL) async throws -> ResolvedMedia {
        await ParserRulesStore.shared.refreshIfNeeded()
        guard let platform = MediaPlatform.detect(url) else {
            throw MediaResolveError.unsupported("不支持的平台链接")
        }
        guard ParserRulesStore.shared.isEnabled(platform.rawValue) else {
            throw MediaResolveError.unsupported("\(platform.label)解析已暂停（规则 v\(ParserRulesStore.shared.version)）")
        }
        switch platform {
        case .douyin:
            throw MediaResolveError.unsupported("抖音链接走抖音解析通道")
        case .kuaishou: return try await resolveKuaishou(url)
        case .xiaohongshu: return try await resolveXiaohongshu(url)
        case .bilibili: return try await resolveBilibili(url)
        case .weibo: return try await resolveWeibo(url)
        case .twitter: return try await resolveTwitter(url)
        case .instagram: return try await resolveInstagram(url)
        case .youtube: return try await resolveYouTube(url)
        case .xigua: return try await resolveXigua(url)
        case .weishi: return try await resolveWeishi(url)
        case .wechatChannels: return try await resolveWechatChannels(url)
        case .tiktok: return try await resolveTikTok(url)
        }
    }

    // MARK: Author homepages (batch download)

    /// Author-homepage listing: when `url` is an
    /// author's page, returns every work as a
    /// multi-item ResolvedMedia for the selection
    /// page (direct options where the listing API
    /// serves direct links, `needsResolve` page
    /// options where each work still needs its own
    /// resolve). Returns nil for ordinary post
    /// links so single-post resolving proceeds.
    /// Throws only when an author page was detected
    /// but its listing failed.
    static func authorMedia(_ url: URL) async throws -> ResolvedMedia? {
        await ParserRulesStore.shared.refreshIfNeeded()
        guard let platform = MediaPlatform.detect(url) else { return nil }
        guard ParserRulesStore.shared.isEnabled(platform.rawValue) else { return nil }
        var target = url
        if isShortLinkHost((url.host ?? "").lowercased()) {
            target = (try? await MediaHTTP.expand(url)) ?? url
        }
        guard isAuthorURL(target, platform: platform) else { return nil }
        var batch = try await authorBatch(target, platform: platform)
        batch.authorBatch = true
        return batch
    }

    private static func authorBatch(_ target: URL, platform: MediaPlatform) async throws -> ResolvedMedia {
        switch platform {
        case .douyin:
            return try await DouyinResolver.authorMedia(target)
        case .bilibili:
            return try await bilibiliAuthorMedia(target)
        case .twitter:
            return try await twitterAuthorMedia(target)
        case .weibo:
            return try await weiboAuthorMedia(target)
        case .kuaishou:
            return try await kuaishouAuthorMedia(target)
        case .xiaohongshu:
            return try await xiaohongshuAuthorMedia(target)
        case .instagram:
            return try await instagramAuthorMedia(target)
        case .youtube:
            return try await youtubeAuthorMedia(target)
        case .xigua, .weishi, .wechatChannels, .tiktok:
            throw MediaResolveError.unsupported("\(platform.label)作者主页批量下载暂不支持，请粘贴单个作品链接")
        }
    }

    private static func isShortLinkHost(_ host: String) -> Bool {
        ["b23.tv", "t.co", "xhslink.cn", "xhslink.com", "v.kuaishou.com", "v.douyin.com", "m.gifshow.com", "vm.tiktok.com", "vt.tiktok.com"].contains(host)
    }

    /// Pure path-shape author detection (no network):
    /// profile/homepage URLs only, never post URLs.
    static func isAuthorURL(_ url: URL, platform: MediaPlatform) -> Bool {
        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }
        switch platform {
        case .douyin:
            return DouyinLink.isAuthorURL(url)
        case .bilibili:
            if host == "space.bilibili.com" { return parts.first.map { Int64($0) != nil } ?? false }
            return parts.first == "space"
        case .twitter:
            guard let first = parts.first, first != "i" else { return false }
            let reserved: Set<String> = ["home", "explore", "notifications", "messages", "search", "settings", "login", "signup", "compose", "bookmarks", "lists", "communities", "jobs", "tos", "privacy", "about", "download", "intent", "share", "hashtag", "safety", "account", "password"]
            guard !reserved.contains(first.lowercased()) else { return false }
            let validName = first.count >= 1 && first.count <= 15
                && first.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
            guard validName else { return false }
            if parts.count == 1 { return true }
            let tabs: Set<String> = ["media", "with_replies", "highlights", "articles", "likes", "following", "followers", "lists", "subs"]
            return tabs.contains(parts[1].lowercased())
        case .weibo:
            if parts.first == "u" { return parts.count >= 2 }
            if host == "m.weibo.cn" { return parts.first == "u" }
            return parts.count == 1 && parts[0] != "detail"
        case .kuaishou:
            return parts.first == "profile"
        case .xiaohongshu:
            return parts.count >= 3 && parts[0] == "user" && parts[1] == "profile"
        case .instagram:
            guard parts.count == 1 else { return false }
            let reserved: Set<String> = ["p", "reel", "reels", "stories", "explore", "accounts", "direct", "tv"]
            return !reserved.contains(parts[0].lowercased())
        case .youtube:
            guard let first = parts.first else { return false }
            return first.hasPrefix("@") || first == "channel" || first == "c" || first == "user"
        case .tiktok:
            return parts.count == 1 && (parts.first?.hasPrefix("@") ?? false)
        case .xigua, .weishi, .wechatChannels:
            return false
        }
    }

    /// Filename-safe stem for an author work title.
    static func workStem(_ title: String, fallback: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        var stem = title.components(separatedBy: illegal).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.count > 50 { stem = String(stem.prefix(50)) }
        return stem.isEmpty ? fallback : stem
    }

    /// "2026-12-20" from a unix timestamp (seconds).
    static func dateLabel(_ seconds: Int64) -> String {
        guard seconds > 0 else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }

    // MARK: Kuaishou

    private static func resolveKuaishou(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
        // The detail page shell carries no photo data
        // for cookieless requests; browser cookies
        // (when the user logged in there) unlock the
        // server-rendered state and the GraphQL route.
        var pageHeaders: [String: String] = [:]
        var ksCookies = await MediaHTTP.browserCookies(for: "kuaishou.com")
        for (k, v) in await MediaHTTP.browserCookies(for: "gifshow.com") { ksCookies[k] = v }
        if !ksCookies.isEmpty { pageHeaders["Cookie"] = MediaHTTP.cookieHeader(ksCookies) }
        let html = String(decoding: try await MediaHTTP.get(landing, headers: pageHeaders), as: UTF8.self)
        var options: [MediaOption] = []
        var title = "快手作品"
        var author = ""
        let rule = ParserRulesStore.shared.rule(for: "kuaishou")
        let markers = ParserRulesStore.shared.markers("kuaishou", fallback: ["window.__APOLLO_STATE__=", "window.__APOLLO_STATE__ =", "window.__INITIAL_STATE__=", "window.__INITIAL_STATE__ ="])
        for marker in markers {
            guard let state = JSONWalk.extractObject(from: html, marker: marker) else { continue }
            if let video = JSONWalk.deepFind(state, keys: Set(rule?.videoKeys ?? ["photoUrl", "mainUrl", "videoUrl", "playUrl"])),
               let videoURL = URL(string: video) {
                options.append(MediaOption(label: "MP4 · 原画", kind: .video, url: videoURL, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
            }
            if let caption = JSONWalk.deepFind(state, keys: Set(rule?.titleKeys ?? ["caption", "title"])) { title = caption }
            if let name = JSONWalk.deepFind(state, keys: Set(rule?.authorKeys ?? ["userName", "name", "nickName"])) { author = name }
            if !options.isEmpty { break }
        }
        if options.isEmpty {
            // Fallback: any .mp4 URL anywhere in the
            // state blob (key names drift between
            // Kuaishou page versions).
            for marker in markers {
                guard let state = JSONWalk.extractObject(from: html, marker: marker) else { continue }
                var mp4s: [String] = []
                func walk(_ v: Any) {
                    if let s = v as? String {
                        if s.hasPrefix("http"), s.contains(".mp4") { mp4s.append(s) }
                    } else if let d = v as? [String: Any] {
                        for x in d.values { walk(x) }
                    } else if let a = v as? [Any] {
                        for x in a { walk(x) }
                    }
                }
                walk(state)
                if let first = Array(Set(mp4s)).sorted().first, let u = URL(string: first) {
                    options.append(MediaOption(label: "MP4 · 原画", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
                    break
                }
            }
        }
        if options.isEmpty {
            // Album: collect image URLs from the state blob.
            if let state = JSONWalk.extractObject(from: html, marker: markers.first ?? "window.__APOLLO_STATE__=") {
                let imgs = JSONWalk.deepCollect(state, key: "url").compactMap { JSONWalk.str($0["url"]) }
                    .filter { $0.contains(".jpg") || $0.contains(".png") || $0.contains(".webp") }
                for (i, s) in Array(Set(imgs)).sorted().enumerated() {
                    if let u = URL(string: s) {
                        options.append(MediaOption(label: "原图 \(i + 1)", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil))
                    }
                }
            }
        }
        if options.isEmpty {
            // GraphQL detail route (same session the
            // web player uses). 400002 = captcha wall:
            // guide the user to the browser instead of
            // a bare failure.
            let photoID = landing.pathComponents.last(where: { !$0.isEmpty && $0 != "/" }) ?? ""
            if !photoID.isEmpty {
                let query = """
                query visionVideoDetail($photoId: String, $page: String) {
                  visionVideoDetail(photoId: $photoId, page: $page) {
                    status type
                    author { id name }
                    photo { id duration caption coverUrl photoUrl mainUrl width height photoType }
                  } }
                """
                var gqlHeaders = pageHeaders
                gqlHeaders["Referer"] = landing.absoluteString
                if let json = try? await MediaHTTP.postJSON(
                    ParserRulesStore.shared.endpointURL("kuaishou", "graphql", fallback: "https://www.kuaishou.com/graphql"),
                    body: ["operationName": "visionVideoDetail",
                           "variables": ["photoId": photoID, "page": "detail"],
                           "query": query],
                    headers: gqlHeaders) {
                    let detail = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(json)["data"])["visionVideoDetail"])
                    if JSONWalk.int(detail["status"]) == 400002 {
                        throw MediaResolveError.needsLogin("快手触发验证：先在浏览器打开该作品完成验证（或登录快手）后重试")
                    }
                    let photo = JSONWalk.dict(detail["photo"])
                    if let s = JSONWalk.str(photo["photoUrl"]) ?? JSONWalk.str(photo["mainUrl"]),
                       let u = URL(string: s) {
                        options.append(MediaOption(label: "MP4 · 原画", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
                        title = JSONWalk.str(photo["caption"]) ?? title
                        author = JSONWalk.str(JSONWalk.dict(detail["author"])["name"]) ?? author
                    }
                }
            }
        }
        guard !options.isEmpty else { throw MediaResolveError.notFound("快手解析失败：页面未返回作品数据（可在浏览器打开作品后重试）") }
        return ResolvedMedia(platform: .kuaishou, title: title, author: author, options: options,
                             headers: ParserRulesStore.shared.headers("kuaishou", fallback: ["Referer": "https://www.kuaishou.com/"]))
    }

    /// 快手主页批量：桌面 GraphQL
    /// visionProfilePhotoList + pcursor 分页。
    /// 未登录必吃验证码（沙箱实测 400002），
    /// 需浏览器登录 cookie；条目走 needsResolve，
    /// 下载时逐条单解析拿新鲜直链。
    private static func kuaishouAuthorMedia(_ url: URL) async throws -> ResolvedMedia {
        let comps = url.pathComponents.filter { $0 != "/" }
        var eid: String?
        if let i = comps.firstIndex(of: "profile"), i + 1 < comps.count { eid = comps[i + 1] }
        else if let i = comps.firstIndex(of: "user"), i + 1 < comps.count { eid = comps[i + 1] }
        guard let eid, !eid.isEmpty else {
            throw MediaResolveError.unsupported("无法识别的快手主页链接")
        }
        var cookies = await MediaHTTP.browserCookies(for: "kuaishou.com")
        for (k, v) in await MediaHTTP.browserCookies(for: "gifshow.com") { cookies[k] = v }
        guard cookies["kuaishou.server.webday7_st"] != nil || cookies["userId"] != nil else {
            throw MediaResolveError.needsLogin("快手主页批量需登录：在浏览器页登录快手后重试")
        }
        let headers = ["Referer": "https://www.kuaishou.com/profile/\(eid)",
                       "Cookie": MediaHTTP.cookieHeader(cookies)]
        let query = """
        query visionProfilePhotoList($pcursor: String, $userId: String, $page: String) {
          visionProfilePhotoList(pcursor: $pcursor, userId: $userId, page: $page) {
            result pcursor
            feeds { type author { id name headerUrl }
                    photo { id caption timestamp coverUrl photoUrl mainUrl duration photoType } }
          } }
        """
        var options: [MediaOption] = []
        var seen = Set<String>()
        var author = ""
        var pcursor = ""
        var partial = false
        while options.count < 300 {
            let body: [String: Any] = ["operationName": "visionProfilePhotoList",
                "variables": ["page": "profile", "pcursor": pcursor, "userId": eid], "query": query]
            let json = try await MediaHTTP.postJSON(URL(string: "https://www.kuaishou.com/graphql")!,
                                                    body: body, headers: headers)
            let data = JSONWalk.dict(JSONWalk.dict(json)["data"])
            if JSONWalk.int(data["result"]) == 400002 {
                if options.isEmpty {
                    throw MediaResolveError.needsLogin("快手触发验证：先在浏览器打开该主页完成验证后重试")
                }
                partial = true
                break
            }
            let list = JSONWalk.dict(data["visionProfilePhotoList"])
            guard JSONWalk.int(list["result"]) == 1 else {
                if options.isEmpty {
                    throw MediaResolveError.needsLogin("快手主页获取失败（\(JSONWalk.int(list["result"]) ?? -1)）：请在浏览器登录快手后重试")
                }
                partial = true
                break
            }
            let before = options.count
            for feed in JSONWalk.arr(list["feeds"]).map({ JSONWalk.dict($0) }) {
                let photo = JSONWalk.dict(feed["photo"])
                guard let pid = JSONWalk.str(photo["id"]), seen.insert(pid).inserted,
                      let pageURL = URL(string: "https://www.kuaishou.com/short-video/\(pid)") else { continue }
                if author.isEmpty { author = JSONWalk.str(JSONWalk.dict(feed["author"])["name"]) ?? "" }
                let title = JSONWalk.str(photo["caption"]) ?? "快手作品"
                let ts = JSONWalk.int(photo["timestamp"]).map { $0 / 1000 } ?? 0
                var option = MediaOption(
                    label: title, kind: .video, url: pageURL, audioURL: nil,
                    fileExtension: "mp4", sizeHint: nil,
                    previewURL: JSONWalk.str(photo["coverUrl"]).flatMap(URL.init(string:)),
                    source: dateLabel(ts))
                option.needsResolve = true
                option.fileStem = workStem(title, fallback: pid)
                options.append(option)
                if options.count >= 300 { break }
            }
            pcursor = JSONWalk.str(list["pcursor"]) ?? ""
            if options.count == before || pcursor.isEmpty || pcursor == "no_more" { break }
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("快手主页未返回作品（账号可能无公开作品）")
        }
        let name = author.isEmpty ? "快手作者" : author
        let title = partial
            ? "\(name) 的作品（已加载 \(options.count) 条）"
            : "\(name) 的作品（\(options.count)）"
        return ResolvedMedia(platform: .kuaishou, title: title, author: name,
                             options: options, headers: [:], multiItem: true)
    }

    // MARK: Xiaohongshu

    private static func resolveXiaohongshu(_ url: URL) async throws -> ResolvedMedia {
        // Token URLs must not be HEAD-expanded: the
        // cookieless probe 302s to a security page
        // and drops the xsec_token.
        let landing = url.absoluteString.contains("xsec_token") ? url : try await MediaHTTP.expand(url)
        var headers: [String: String] = [:]
        let cookies = await MediaHTTP.browserCookies(for: ParserRulesStore.shared.cookieDomain("xiaohongshu", fallback: "xiaohongshu.com"))
        if !cookies.isEmpty { headers["Cookie"] = MediaHTTP.cookieHeader(cookies) }
        let html = String(decoding: try await MediaHTTP.get(landing, headers: headers), as: UTF8.self)
        let xhsMarker = ParserRulesStore.shared.markers("xiaohongshu", fallback: ["window.__INITIAL_STATE__="]).first ?? "window.__INITIAL_STATE__="
        guard let state = JSONWalk.extractObject(from: html, marker: xhsMarker) else {
            throw MediaResolveError.notFound("小红书解析失败：笔记数据为空（链接可能已失效）")
        }
        let note = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(state)["note"])["noteDetailMap"])
        guard let entry = note.values.first, let n = JSONWalk.dict(entry)["note"] as? [String: Any] else {
            throw MediaResolveError.notFound("小红书解析失败：未找到笔记内容")
        }
        let title = JSONWalk.str(n["title"]) ?? JSONWalk.str(n["desc"]) ?? "小红书笔记"
        let author = JSONWalk.str(JSONWalk.dict(n["user"])["nickname"]) ?? ""
        var options: [MediaOption] = []
        if let video = n["video"] as? [String: Any] {
            var streams: [[String: Any]] = []
            let media = JSONWalk.dict(video["media"])
            let streamDict = JSONWalk.dict(media["stream"])
            for (_, v) in streamDict { streams.append(contentsOf: JSONWalk.arr(v).map { JSONWalk.dict($0) }) }
            if streams.isEmpty, let mediaV2 = JSONWalk.str(video["mediaV2"]),
               let parsed = try? JSONSerialization.jsonObject(with: Data(mediaV2.utf8)) {
                let sd = JSONWalk.dict(JSONWalk.dict(parsed)["stream"])
                for (_, v) in sd { streams.append(contentsOf: JSONWalk.arr(v).map { JSONWalk.dict($0) }) }
            }
            let sorted = streams.sorted {
                (JSONWalk.int($0["height"]) ?? 0) > (JSONWalk.int($1["height"]) ?? 0)
            }
            for s in sorted {
                guard let master = JSONWalk.str(s["masterUrl"]), let u = URL(string: master.replacingOccurrences(of: "http://", with: "https://")) else { continue }
                let h = JSONWalk.int(s["height"]) ?? 0
                let codec = (JSONWalk.str(s["videoCodec"]) ?? "").lowercased()
                let codecLabel = codec.contains("265") || codec.contains("hevc") ? "HEVC" : (codec.contains("av1") ? "AV1" : "H.264")
                options.append(MediaOption(label: "\(h > 0 ? "\(h)P" : "视频") · \(codecLabel)", kind: .video,
                                           url: u, audioURL: nil, fileExtension: "mp4", sizeHint: JSONWalk.int(s["size"])))
            }
        }
        if options.isEmpty {
            for (i, item) in JSONWalk.arr(n["imageList"]).enumerated() {
                let d = JSONWalk.dict(item)
                if let s = JSONWalk.str(d["urlDefault"]) ?? JSONWalk.str(d["urlPre"]),
                   let u = URL(string: s.replacingOccurrences(of: "http://", with: "https://")) {
                    options.append(MediaOption(label: "原图 \(i + 1)", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil))
                }
            }
        }
        guard !options.isEmpty else { throw MediaResolveError.notFound("小红书解析失败：未找到可下载的媒体") }
        return ResolvedMedia(platform: .xiaohongshu, title: title, author: author, options: options,
                             headers: ParserRulesStore.shared.headers("xiaohongshu", fallback: ["Referer": "https://www.xiaohongshu.com/"]))
    }

    /// 小红书主页批量：登录态 SSR 首屏
    /// （__INITIAL_STATE__ 约 30 条，含置顶）。
    /// 分页接口需 x-s 签名、纯 Swift 不可复刻，
    /// 只交付首屏并明示。条目保留 xsec_token，
    /// 下载时逐条单解析。
    private static func xiaohongshuAuthorMedia(_ url: URL) async throws -> ResolvedMedia {
        let cookies = await MediaHTTP.browserCookies(for: "xiaohongshu.com")
        guard cookies["web_session"] != nil else {
            throw MediaResolveError.needsLogin("小红书主页批量需登录：在浏览器页登录小红书后重试")
        }
        var req = URLRequest(url: url)
        req.setValue(MediaHTTP.desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue(MediaHTTP.cookieHeader(cookies), forHTTPHeaderField: "Cookie")
        let (data, response) = try await URLSession.shared.data(for: req)
        if (response as? HTTPURLResponse)?.url?.path.contains("/login") == true {
            throw MediaResolveError.needsLogin("小红书登录已失效：请在浏览器重新登录后重试")
        }
        let html = String(decoding: data, as: UTF8.self)
        guard let state = JSONWalk.extractObject(from: html, marker: "window.__INITIAL_STATE__=") else {
            throw MediaResolveError.notFound("小红书主页解析失败：页面未返回数据")
        }
        let user = JSONWalk.dict(JSONWalk.dict(state)["user"])
        let author = JSONWalk.str(JSONWalk.dict(JSONWalk.dict(user["userPageData"])["basicInfo"])["nickname"]) ?? ""
        var cards: [[String: Any]] = []
        let columns = JSONWalk.arr(user["notes"]).map { JSONWalk.arr($0).map { JSONWalk.dict($0) } }
        if columns.contains(where: { !$0.isEmpty }) {
            var row = 0
            while cards.count < columns.reduce(0, { $0 + $1.count }) {
                var progressed = false
                for col in columns where row < col.count { cards.append(col[row]); progressed = true }
                if !progressed { break }
                row += 1
            }
        } else {
            cards = JSONWalk.deepCollect(user, key: "noteCard")
        }
        var options: [MediaOption] = []
        var seen = Set<String>()
        for card in cards {
            let noteCard = JSONWalk.dict(card["noteCard"])
            guard let nid = JSONWalk.str(card["id"]) ?? JSONWalk.str(noteCard["id"]),
                  seen.insert(nid).inserted else { continue }
            let token = JSONWalk.str(card["xsecToken"]) ?? JSONWalk.str(noteCard["xsecToken"]) ?? ""
            var page = "https://www.xiaohongshu.com/explore/\(nid)"
            if !token.isEmpty {
                page += "?xsec_token=\(token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token)&xsec_source=pc_user"
            }
            guard let pageURL = URL(string: page) else { continue }
            let title = JSONWalk.str(noteCard["displayTitle"]) ?? "小红书笔记"
            let cover = JSONWalk.str(JSONWalk.dict(noteCard["cover"])["urlDefault"])
                ?? JSONWalk.str(JSONWalk.dict(noteCard["cover"])["urlPre"])
            var option = MediaOption(
                label: title, kind: .image, url: pageURL, audioURL: nil,
                fileExtension: "jpg", sizeHint: nil,
                previewURL: cover.flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) })
            option.needsResolve = true
            option.fileStem = workStem(title, fallback: nid)
            options.append(option)
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("小红书主页未返回笔记（登录态可能已失效）")
        }
        let name = author.isEmpty ? "小红书作者" : author
        return ResolvedMedia(platform: .xiaohongshu,
                             title: "\(name) 的笔记（首屏 \(options.count) 条）",
                             author: name, options: options,
                             headers: [:], multiItem: true)
    }

    // MARK: Bilibili

    private static let wbiTabBuiltin = [46,47,18,2,53,8,23,32,15,50,10,31,58,3,45,35,27,43,5,49,33,9,42,19,29,28,14,39,12,38,41,13,37,48,7,16,24,55,40,61,26,17,0,1,60,51,30,4,22,25,54,21,56,59,6,63,57,62,11,36,20,34,44,52]

    private static var wbiTab: [Int] {
        if let tab = ParserRulesStore.shared.rule(for: "bilibili")?.wbiTab, tab.count == 64 { return tab }
        return wbiTabBuiltin
    }

    private static func wbiMixinKey(imgKey: String, subKey: String) -> String {
        let raw = Array(imgKey + subKey)
        return String(wbiTab.compactMap { $0 < raw.count ? raw[$0] : nil }.prefix(32))
    }

    private static func wbiSign(_ params: [String: String], mixin: String) -> [String: String] {
        var p = params
        p["wts"] = String(Int(Date().timeIntervalSince1970))
        let query = p.keys.sorted().map { k in
            let v = p[k]!.filter { !"!'()*".contains($0) }
            return "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v)"
        }.joined(separator: "&")
        let digest = Insecure.MD5.hash(data: Data((query + mixin).utf8))
        p["w_rid"] = digest.map { String(format: "%02x", $0) }.joined()
        return p
    }

    private static func resolveBilibili(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
        let text = landing.absoluteString
        guard let bvid = text.range(of: #"BV[0-9A-Za-z]{10}"#, options: .regularExpression).map({ String(text[$0]) }) else {
            throw MediaResolveError.unsupported("B站暂只支持普通稿件（BV 号）")
        }
        let part = URLComponents(url: landing, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "p" })?.value.flatMap(Int.init) ?? 1
        var headers = ParserRulesStore.shared.headers("bilibili", fallback: ["Referer": "https://www.bilibili.com/"])
        var cookies = await MediaHTTP.browserCookies(for: ParserRulesStore.shared.cookieDomain("bilibili", fallback: "bilibili.com"))
        // Without buvid cookies the API answers a 412
        // risk page (HTML), which used to hang or fail
        // the parse. finger/spi mints them cookieless.
        func refreshBuvid() async {
            if let spi = try? await MediaHTTP.getJSON(
                ParserRulesStore.shared.endpointURL("bilibili", "spi", fallback: "https://api.bilibili.com/x/frontend/finger/spi"),
                headers: headers) {
                let data = JSONWalk.dict(JSONWalk.dict(spi)["data"])
                if let b3 = JSONWalk.str(data["b_3"]) { cookies["buvid3"] = b3 }
                if let b4 = JSONWalk.str(data["b_4"]) { cookies["buvid4"] = b4 }
                cookies["b_nut"] = "100"
                headers["Cookie"] = MediaHTTP.cookieHeader(cookies)
            }
        }
        if cookies["buvid3"] == nil { await refreshBuvid() }
        if !cookies.isEmpty { headers["Cookie"] = MediaHTTP.cookieHeader(cookies) }

        // One risk-control retry: refresh buvid and
        // re-sign (playurl needs a fresh wts anyway).
        func biliJSON(_ makeURL: () -> URL) async throws -> Any {
            for attempt in 0..<2 {
                do {
                    let json = try await MediaHTTP.getJSON(makeURL(), headers: headers)
                    let code = JSONWalk.int(JSONWalk.dict(json)["code"]) ?? 0
                    if code == 0 { return json }
                    if [-352, -412, -799].contains(code), attempt == 0 {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        await refreshBuvid()
                        continue
                    }
                    throw MediaResolveError.network("B站接口返回错误（\(code)）：\(JSONWalk.str(JSONWalk.dict(json)["message"]) ?? "请稍后重试")")
                } catch let e as MediaResolveError {
                    if attempt == 0, e.errorDescription?.contains("412") == true {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        await refreshBuvid()
                        continue
                    }
                    throw e
                }
            }
            throw MediaResolveError.network("B站风控拦截：可先在浏览器打开B站（或登录）后再重试")
        }

        let viewBase = ParserRulesStore.shared.endpoint("bilibili", "view", fallback: "https://api.bilibili.com/x/web-interface/view")
        let view = try await biliJSON { URL(string: "\(viewBase)?bvid=\(bvid)")! }
        let vdata = JSONWalk.dict(JSONWalk.dict(view)["data"])
        let pages = JSONWalk.arr(vdata["pages"]).map { JSONWalk.dict($0) }
        guard let page = pages.first(where: { JSONWalk.int($0["page"]) == Int64(part) }) ?? pages.first,
              let cid = JSONWalk.int(page["cid"]) else {
            throw MediaResolveError.notFound("B站解析失败：未找到分P信息")
        }
        let title = JSONWalk.str(vdata["title"]) ?? "哔哩哔哩视频"
        let author = JSONWalk.str(JSONWalk.dict(vdata["owner"])["name"]) ?? ""

        let nav = try await biliJSON { ParserRulesStore.shared.endpointURL("bilibili", "nav", fallback: "https://api.bilibili.com/x/web-interface/nav") }
        let wbi = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(nav)["data"])["wbi_img"])
        func keyOf(_ u: String?) -> String {
            guard let u, let name = u.split(separator: "/").last else { return "" }
            return String(name.split(separator: ".").first ?? "")
        }
        let mixin = wbiMixinKey(imgKey: keyOf(JSONWalk.str(wbi["img_url"])), subKey: keyOf(JSONWalk.str(wbi["sub_url"])))
        guard !mixin.isEmpty else {
            throw MediaResolveError.network("B站签名密钥获取失败，请稍后重试")
        }
        let store = ParserRulesStore.shared
        let play = try await biliJSON {
            let signed = wbiSign(["bvid": bvid, "cid": String(cid),
                                  "qn": store.param("bilibili", "qn", fallback: "127"),
                                  "fnval": store.param("bilibili", "fnval", fallback: "4048"),
                                  "fnver": store.param("bilibili", "fnver", fallback: "0"),
                                  "fourk": store.param("bilibili", "fourk", fallback: "1")], mixin: mixin)
            var comps = URLComponents(string: store.endpoint("bilibili", "playurl", fallback: "https://api.bilibili.com/x/player/wbi/playurl"))!
            comps.queryItems = signed.map { URLQueryItem(name: $0.key, value: $0.value) }
            return comps.url!
        }
        let pdata = JSONWalk.dict(JSONWalk.dict(play)["data"])
        var options: [MediaOption] = []
        let qnLabelBuiltin: [Int64: String] = [16: "360P", 32: "480P", 64: "720P", 80: "1080P", 112: "1080P+", 116: "1080P60", 120: "4K", 125: "HDR", 126: "杜比视界", 127: "8K"]
        var qnLabel = qnLabelBuiltin
        for (k, v) in store.rule(for: "bilibili")?.qualityLabels ?? [:] {
            if let q = Int64(k) { qnLabel[q] = v }
        }
        if let dash = pdata["dash"] as? [String: Any] {
            let audios = JSONWalk.arr(dash["audio"]).map { JSONWalk.dict($0) }
                .sorted { (JSONWalk.int($0["bandwidth"]) ?? 0) > (JSONWalk.int($1["bandwidth"]) ?? 0) }
            let bestAudio = audios.first.flatMap { JSONWalk.str($0["baseUrl"]) }.flatMap(URL.init(string:))
            let videos = JSONWalk.arr(dash["video"]).map { JSONWalk.dict($0) }
                .sorted {
                    let qa = JSONWalk.int($0["id"]) ?? 0, qb = JSONWalk.int($1["id"]) ?? 0
                    if qa != qb { return qa > qb }
                    return (JSONWalk.int($0["codecid"]) == 7) && (JSONWalk.int($1["codecid"]) != 7)
                }
            for v in videos {
                guard let base = JSONWalk.str(v["baseUrl"]), let u = URL(string: base) else { continue }
                let qn = JSONWalk.int(v["id"]) ?? 0
                let codec = JSONWalk.int(v["codecid"]) == 12 ? "HEVC" : (JSONWalk.int(v["codecid"]) == 13 ? "AV1" : "H.264")
                options.append(MediaOption(label: "\(qnLabel[qn] ?? "\(qn)") · \(codec)", kind: .video,
                                           url: u, audioURL: bestAudio, fileExtension: "mp4", sizeHint: nil))
            }
        }
        if options.isEmpty {
            for d in JSONWalk.arr(pdata["durl"]).map({ JSONWalk.dict($0) }) {
                if let s = JSONWalk.str(d["url"]), let u = URL(string: s) {
                    options.append(MediaOption(label: "MP4 · 流畅", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: JSONWalk.int(d["size"])))
                }
            }
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("B站解析失败：未返回播放地址（高清需在浏览器登录B站）")
        }
        return ResolvedMedia(platform: .bilibili, title: title, author: author, options: options, headers: headers)
    }

    // MARK: Bilibili author

    /// UP主主页投稿列表：/x/space/wbi/arc/search
    /// 分页拉全部（上限 300）。该接口有风控：
    /// 先取 finger/spi 的 buvid3/buvid4 作 cookie
    /// （沙箱实测，无 buvid 直接 412），浏览器已
    /// 登录的 cookie 一并带上。条目是作品页选项
    /// （needsResolve），确认后逐个静默解析。
    private static func bilibiliAuthorMedia(_ url: URL) async throws -> ResolvedMedia {
        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }
        let mid: String?
        if host == "space.bilibili.com" {
            mid = parts.first.flatMap { Int64($0) != nil ? $0 : nil }
        } else if parts.first == "space", parts.count >= 2 {
            mid = Int64(parts[1]) != nil ? parts[1] : nil
        } else {
            mid = nil
        }
        guard let mid else {
            throw MediaResolveError.unsupported("无法识别的B站主页链接")
        }
        let store = ParserRulesStore.shared
        var headers = store.headers("bilibili", fallback: ["Referer": "https://space.bilibili.com/\(mid)"])
        headers["Referer"] = "https://space.bilibili.com/\(mid)"
        headers["Origin"] = "https://space.bilibili.com"

        // Browser cookies first (logged-in sessions hit
        // risk control far less); spi only fills buvid.
        var cookies = await MediaHTTP.browserCookies(for: store.cookieDomain("bilibili", fallback: "bilibili.com"))
        func applyCookies() {
            if !cookies.isEmpty { headers["Cookie"] = MediaHTTP.cookieHeader(cookies) }
        }
        func refreshBuvid() async {
            if let spi = try? await MediaHTTP.getJSON(
                store.endpointURL("bilibili", "spi", fallback: "https://api.bilibili.com/x/frontend/finger/spi"),
                headers: headers) {
                let data = JSONWalk.dict(JSONWalk.dict(spi)["data"])
                if let b3 = JSONWalk.str(data["b_3"]) { cookies["buvid3"] = b3 }
                if let b4 = JSONWalk.str(data["b_4"]) { cookies["buvid4"] = b4 }
                cookies["b_nut"] = "100"
                applyCookies()
            }
        }
        if cookies["buvid3"] == nil { await refreshBuvid() } else { applyCookies() }

        let nav = try await MediaHTTP.getJSON(store.endpointURL("bilibili", "nav", fallback: "https://api.bilibili.com/x/web-interface/nav"), headers: headers)
        let wbi = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(nav)["data"])["wbi_img"])
        func keyOf(_ u: String?) -> String {
            guard let u, let name = u.split(separator: "/").last else { return "" }
            return String(name.split(separator: ".").first ?? "")
        }
        let mixin = wbiMixinKey(imgKey: keyOf(JSONWalk.str(wbi["img_url"])), subKey: keyOf(JSONWalk.str(wbi["sub_url"])))
        guard !mixin.isEmpty else {
            throw MediaResolveError.network("B站主页读取失败：签名密钥获取失败，请稍后重试")
        }

        var author = ""
        var cardMissing = false
        if let card = try? await MediaHTTP.getJSON(URL(string: "\(store.endpoint("bilibili", "card", fallback: "https://api.bilibili.com/x/web-interface/card"))?mid=\(mid)")!, headers: headers) {
            let root = JSONWalk.dict(card)
            if JSONWalk.int(root["code"]) == 0 {
                author = JSONWalk.str(JSONWalk.dict(JSONWalk.dict(root["data"])["card"])["name"]) ?? ""
            } else if JSONWalk.int(root["code"]) == -404 {
                cardMissing = true
            }
        }

        // nil = risk-control stop after one retry.
        func pageJSON(_ pn: Int) async throws -> [String: Any]? {
            for attempt in 0..<2 {
                let signed = wbiSign(["mid": mid, "ps": "30", "tid": "0", "pn": String(pn),
                                      "order": "pubdate", "keyword": "", "platform": "web",
                                      "web_location": "1550101", "order_avoided": "true"], mixin: mixin)
                var comps = URLComponents(string: store.endpoint("bilibili", "arcSearch", fallback: "https://api.bilibili.com/x/space/wbi/arc/search"))!
                comps.queryItems = signed.map { URLQueryItem(name: $0.key, value: $0.value) }
                do {
                    let root = JSONWalk.dict(try await MediaHTTP.getJSON(comps.url!, headers: headers))
                    let code = JSONWalk.int(root["code"]) ?? -1
                    if code == 0 { return root }
                    if [-352, -412, -799].contains(code) {
                        if attempt == 0 {
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            await refreshBuvid()
                            continue
                        }
                        return nil
                    }
                    throw MediaResolveError.network("B站主页读取失败：\(JSONWalk.str(root["message"]) ?? "接口返回错误（\(code)）")")
                } catch let e as MediaResolveError {
                    if e.errorDescription?.contains("412") == true {
                        if attempt == 0 {
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            await refreshBuvid()
                            continue
                        }
                        return nil
                    }
                    throw e
                }
            }
            return nil
        }

        var options: [MediaOption] = []
        var seen = Set<String>()
        var total = Int.max
        var pn = 1
        var partial = false
        while options.count < 300 && options.count < total {
            if pn > 1 { try? await Task.sleep(nanoseconds: 900_000_000) }
            guard let root = try await pageJSON(pn) else {
                if options.isEmpty {
                    throw MediaResolveError.network("B站风控拦截：可先在浏览器打开该UP主主页（或登录B站）后再重试")
                }
                partial = true
                break
            }
            let data = JSONWalk.dict(root["data"])
            total = Int(JSONWalk.int(JSONWalk.dict(data["page"])["count"]) ?? 0)
            let vlist = JSONWalk.arr(JSONWalk.dict(data["list"])["vlist"]).map { JSONWalk.dict($0) }
            if vlist.isEmpty { break }
            for v in vlist {
                guard let bvid = JSONWalk.str(v["bvid"]), seen.insert(bvid).inserted,
                      let pageURL = URL(string: "https://www.bilibili.com/video/\(bvid)") else { continue }
                let title = JSONWalk.str(v["title"]) ?? "哔哩哔哩视频"
                if author.isEmpty { author = JSONWalk.str(v["author"]) ?? "" }
                var pic = JSONWalk.str(v["pic"])
                if pic?.hasPrefix("//") == true { pic = "https:" + pic! }
                else if pic?.hasPrefix("http://") == true { pic = "https://" + pic!.dropFirst(7) }
                var option = MediaOption(
                    label: title, kind: .video, url: pageURL, audioURL: nil,
                    fileExtension: "mp4", sizeHint: nil,
                    previewURL: pic.flatMap(URL.init(string:)),
                    source: dateLabel(JSONWalk.int(v["created"]) ?? 0))
                option.needsResolve = true
                option.fileStem = workStem(title, fallback: bvid)
                options.append(option)
                if options.count >= 300 { break }
            }
            pn += 1
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound(cardMissing
                ? "未找到该UP主，请检查链接"
                : "该UP主没有公开投稿（投稿列表可能已隐藏）")
        }
        let name = author.isEmpty ? "UP主 \(mid)" : author
        let title = partial
            ? "\(name) 的投稿（已加载 \(options.count) 条，后续被风控拦截）"
            : "\(name) 的投稿（\(options.count)）"
        return ResolvedMedia(platform: .bilibili, title: title,
                             author: name, options: options,
                             headers: headers, multiItem: true)
    }

    // MARK: Weibo

    private static func resolveWeibo(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
        let text = landing.absoluteString
        var headers = ParserRulesStore.shared.headers("weibo", fallback: ["Referer": "https://weibo.com/", "Origin": "https://weibo.com"])
        let cookies = await MediaHTTP.browserCookies(for: ParserRulesStore.shared.cookieDomain("weibo", fallback: "weibo.com"))
        if !cookies.isEmpty { headers["Cookie"] = MediaHTTP.cookieHeader(cookies) }

        if let oidRange = text.range(of: #"1034:\d+"#, options: .regularExpression) {
            let oid = String(text[oidRange])
            let tvBase = ParserRulesStore.shared.endpoint("weibo", "tv", fallback: "https://weibo.com/tv/api/component")
            var req = URLRequest(url: URL(string: "\(tvBase)?page=/tv/show/\(oid)")!)
            req.httpMethod = "POST"
            req.httpBody = "data={\"Component_Play_Playinfo\":{\"oid\":\"\(oid)\"}}".data(using: .utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.setValue(ParserRulesStore.shared.param("weibo", "tvReferer", fallback: "https://weibo.com/tv/home"), forHTTPHeaderField: "Referer")
            req.setValue(MediaHTTP.desktopUA, forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: req)
            let json = try JSONSerialization.jsonObject(with: data)
            let info = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(json)["data"])["Component_Play_Playinfo"])
            var options: [MediaOption] = []
            for (k, v) in JSONWalk.dict(info["urls"]) {
                if let s = JSONWalk.str(v), let u = URL(string: s.hasPrefix("http") ? s : "https:\(s)") {
                    options.append(MediaOption(label: "MP4 · \(k)", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
                }
            }
            guard !options.isEmpty else { throw MediaResolveError.notFound("微博视频解析失败") }
            return ResolvedMedia(platform: .weibo, title: JSONWalk.str(info["title"]) ?? "微博视频", author: "", options: options, headers: headers)
        }

        let id = landing.pathComponents.last ?? ""
        guard !id.isEmpty else { throw MediaResolveError.unsupported("无法识别的微博链接") }
        // Cookieless requests bounce to the visitor
        // passport (HTML), which used to surface as
        // "格式不正确". Mint visitor SUB/SUBP when
        // the browser holds no login, and fall back
        // to the m.weibo.cn API (same mblog shape).
        var showHeaders = headers
        if cookies["SUB"] == nil {
            let visitor = await weiboVisitorCookies()
            if !visitor.isEmpty { showHeaders["Cookie"] = MediaHTTP.cookieHeader(visitor) }
        }
        let showBase = ParserRulesStore.shared.endpoint("weibo", "show", fallback: "https://weibo.com/ajax/statuses/show")
        var status: [String: Any] = [:]
        if let json = try? await MediaHTTP.getJSON(URL(string: "\(showBase)?id=\(id)&isGetLongText=true")!, headers: showHeaders),
           JSONWalk.str(JSONWalk.dict(json)["idstr"]) != nil || JSONWalk.dict(json)["page_info"] != nil || JSONWalk.dict(json)["pic_infos"] != nil {
            status = JSONWalk.dict(json)
        } else {
            let mBase = ParserRulesStore.shared.endpoint("weibo", "mshow", fallback: "https://m.weibo.cn/api/statuses/show")
            var mHeaders = showHeaders
            mHeaders["Referer"] = "https://m.weibo.cn/"
            mHeaders["X-Requested-With"] = "XMLHttpRequest"
            let mjson = try await MediaHTTP.getJSON(URL(string: "\(mBase)?id=\(id)")!, ua: MediaHTTP.mobileUA, headers: mHeaders)
            status = JSONWalk.dict(mjson)
            if status["page_info"] == nil, status["pics"] == nil {
                // m.weibo.cn nests the mblog under data
                // on some routes.
                let nested = JSONWalk.dict(status["data"])
                if nested["page_info"] != nil || nested["pics"] != nil { status = nested }
            }
        }
        guard status["page_info"] != nil || status["pic_infos"] != nil || status["pics"] != nil
                || JSONWalk.deepFind(status, keys: ["stream_url_hd", "stream_url", "mp4_hd_url", "mp4_sd_url"]) != nil else {
            throw MediaResolveError.notFound("微博解析失败：未找到媒体（微博可能已删除或需登录）")
        }
        let rawTitle = JSONWalk.str(status["text_raw"])
            ?? JSONWalk.str(status["text"])?.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let title = (rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : String($0.prefix(60)) } ?? "微博作品"
        let author = JSONWalk.str(JSONWalk.dict(status["user"])["screen_name"]) ?? ""
        var options: [MediaOption] = []
        let pageInfo = JSONWalk.dict(status["page_info"])
        let mediaInfo = JSONWalk.dict(pageInfo["media_info"])
        for entry in JSONWalk.arr(mediaInfo["playback_list"]) {
            let play = JSONWalk.dict(JSONWalk.dict(entry)["play_info"])
            if let s = JSONWalk.str(play["url"]), let u = URL(string: s) {
                let h = JSONWalk.int(play["height"]) ?? 0
                options.append(MediaOption(label: h > 0 ? "\(h)P · MP4" : "MP4", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
            }
        }
        if options.isEmpty {
            for key in ParserRulesStore.shared.rule(for: "weibo")?.videoKeys ?? ["mp4_720p_mp4", "mp4_hd_url", "stream_url_hd", "mp4_sd_url", "stream_url"] {
                if let s = JSONWalk.str(mediaInfo[key]), let u = URL(string: s) {
                    options.append(MediaOption(label: "MP4", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
                    break
                }
            }
        }
        if options.isEmpty,
           let s = JSONWalk.deepFind(status, keys: ["stream_url_hd", "stream_url", "mp4_hd_url", "mp4_sd_url"]),
           let u = URL(string: s) {
            options.append(MediaOption(label: "MP4", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
        }
        if options.isEmpty {
            // m.weibo.cn shape: pics[] with large.url.
            options = weiboMediaOptions(status).filter { $0.kind == .image }
        }
        if options.isEmpty {
            let pics = JSONWalk.dict(status["pic_infos"])
            for (i, pid) in JSONWalk.arr(status["pic_ids"]).compactMap({ JSONWalk.str($0) }).enumerated() {
                let info = JSONWalk.dict(pics[pid])
                if let s = JSONWalk.str(JSONWalk.dict(info["largest"])["url"]), let u = URL(string: s) {
                    options.append(MediaOption(label: "原图 \(i + 1)", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil))
                }
            }
        }
        guard !options.isEmpty else { throw MediaResolveError.notFound("微博解析失败：未找到媒体") }
        return ResolvedMedia(platform: .weibo, title: title, author: author, options: options, headers: headers)
    }

    // MARK: Weibo author

    private static var weiboVisitorCache: (cookies: [String: String], date: Date)?

    /// Visitor SUB/SUBP via passport genvisitor +
    /// incarnate (pure HTTP, sandbox-verified):
    /// unlocks m.weibo.cn getIndex page 1 without
    /// login; deeper pages may need a real login.
    private static func weiboVisitorCookies() async -> [String: String] {
        if let c = weiboVisitorCache, Date().timeIntervalSince(c.date) < 6 * 3600 { return c.cookies }
        let fp = #"{\"os\":\"1\",\"browser\":\"Chrome131,0,0,0\",\"fonts\":\"undefined\",\"screenInfo\":\"1920*1080*24\",\"plugins\":\"Portable Document Format::internal-pdf-viewer::Chrome PDF Plugin\"}"#
        var genReq = URLRequest(url: URL(string: "https://passport.weibo.com/visitor/genvisitor")!)
        genReq.httpMethod = "POST"
        genReq.httpBody = "cb=gen_callback&fp=\(fp.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? fp)".data(using: .utf8)
        genReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        genReq.setValue(MediaHTTP.desktopUA, forHTTPHeaderField: "User-Agent")
        guard let (genData, _) = try? await URLSession.shared.data(for: genReq) else { return [:] }
        let genBody = String(decoding: genData, as: UTF8.self)
        func grab(_ key: String, in body: String) -> String? {
            guard let range = body.range(of: "\"\(key)\":\"([^\"]+)\"", options: .regularExpression) else { return nil }
            let parts = String(body[range]).split(separator: "\"")
            return parts.count > 3 ? String(parts[3]) : nil
        }
        guard let tid = grab("tid", in: genBody) else { return [:] }
        let inc = URL(string: "https://visitor.passport.weibo.cn/visitor/visitor?a=incarnate&t=\(tid)&w=2&c=095&gc=&cb=cross_domain&from=weibo&domain=.weibo.cn")!
        guard let (incData, _) = try? await URLSession.shared.data(for: URLRequest(url: inc)) else { return [:] }
        let body = String(decoding: incData, as: UTF8.self)
        guard let sub = grab("sub", in: body) else { return [:] }
        var cookies = ["SUB": sub]
        if let subp = grab("subp", in: body) { cookies["SUBP"] = subp }
        weiboVisitorCache = (cookies, Date())
        return cookies
    }

    private static func weiboUID(from landing: URL, cookies: [String: String]) async -> String? {
        let parts = landing.pathComponents.filter { $0 != "/" }
        if let i = parts.firstIndex(of: "u"), i + 1 < parts.count, parts[i + 1].allSatisfy(\.isNumber) {
            return parts[i + 1]
        }
        if parts.count == 1, parts[0].allSatisfy(\.isNumber) { return parts[0] }
        if parts.count == 1 {
            let name = parts[0].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[0]
            var req = URLRequest(url: URL(string: "https://m.weibo.cn/n/\(name)")!)
            req.setValue(MediaHTTP.mobileUA, forHTTPHeaderField: "User-Agent")
            if !cookies.isEmpty { req.setValue(MediaHTTP.cookieHeader(cookies), forHTTPHeaderField: "Cookie") }
            if let (_, resp) = try? await URLSession.shared.data(for: req),
               let final = resp.url, final.pathComponents.contains("u") {
                return final.pathComponents.last
            }
        }
        return nil
    }

    /// One mblog's media: video stream, else pics
    /// at the API's largest size.
    private static func weiboMediaOptions(_ mblog: [String: Any]) -> [MediaOption] {
        let pageInfo = JSONWalk.dict(mblog["page_info"])
        let mediaInfo = JSONWalk.dict(pageInfo["media_info"])
        if let s = JSONWalk.str(mediaInfo["stream_url_hd"]) ?? JSONWalk.str(mediaInfo["stream_url"]),
           let u = URL(string: s) {
            let cover = JSONWalk.str(JSONWalk.dict(pageInfo["page_pic"])["url"]).flatMap(URL.init(string:))
            return [MediaOption(label: "视频 · MP4", kind: .video, url: u, audioURL: nil,
                                fileExtension: "mp4", sizeHint: nil, previewURL: cover)]
        }
        var out: [MediaOption] = []
        let pics = JSONWalk.arr(mblog["pics"]).map { JSONWalk.dict($0) }
        for (i, pic) in pics.enumerated() {
            guard let s = JSONWalk.str(JSONWalk.dict(pic["large"])["url"]) ?? JSONWalk.str(pic["url"]),
                  let u = URL(string: s) else { continue }
            out.append(MediaOption(label: "原图 \(i + 1)/\(pics.count)", kind: .image, url: u,
                                   audioURL: nil, fileExtension: "jpg", sizeHint: nil, previewURL: u))
        }
        return out
    }

    /// 微博主页批量：m.weibo.cn container 分页拉
    /// 全部微博的媒体（上限 300 条作品）。登录
    /// cookie 优先（翻页靠它）；无登录时访客
    /// cookie 至少第一页，翻页被挡则标记 partial。
    private static func weiboAuthorMedia(_ url: URL) async throws -> ResolvedMedia {
        var cookies = await MediaHTTP.browserCookies(for: "weibo.com")
        for (k, v) in await MediaHTTP.browserCookies(for: "weibo.cn") { cookies[k] = v }
        let loggedIn = cookies["SUB"] != nil
        if !loggedIn { cookies = await weiboVisitorCookies() }
        guard let uid = await weiboUID(from: url, cookies: cookies) else {
            throw MediaResolveError.unsupported("没识别到微博主页，请粘贴 weibo.com/u/… 或主页链接")
        }
        let headers: [String: String] = [
            "Referer": "https://m.weibo.cn/u/\(uid)",
            "X-Requested-With": "XMLHttpRequest",
            "Cookie": MediaHTTP.cookieHeader(cookies),
        ]
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "en_US_POSIX")
        dateFmt.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        var options: [MediaOption] = []
        var seen = Set<String>()
        var author = ""
        var workCount = 0
        var partial = false
        pageLoop: for page in 1...40 {
            if workCount >= 300 { break }
            let api = URL(string: "https://m.weibo.cn/api/container/getIndex?type=uid&value=\(uid)&containerid=107603\(uid)&page=\(page)")!
            let json = try await MediaHTTP.getJSON(api, ua: MediaHTTP.mobileUA, headers: headers)
            let root = JSONWalk.dict(json)
            guard (root["ok"] as? NSNumber)?.intValue == 1 else {
                if workCount == 0 {
                    throw MediaResolveError.needsLogin("微博需要登录，请先在浏览器打开微博登录后再试")
                }
                partial = true
                break pageLoop
            }
            let cards = JSONWalk.arr(JSONWalk.dict(root["data"])["cards"]).map { JSONWalk.dict($0) }
            let mblogs = cards.compactMap { $0["mblog"] as? [String: Any] }
            if mblogs.isEmpty { break }
            for mblog in mblogs {
                guard let id = JSONWalk.str(mblog["id"]), seen.insert(id).inserted else { continue }
                if author.isEmpty {
                    author = JSONWalk.str(JSONWalk.dict(mblog["user"])["screen_name"]) ?? ""
                }
                let own = weiboMediaOptions(mblog)
                let retweeted = JSONWalk.dict(mblog["retweeted_status"])
                let chosen = own.isEmpty && !retweeted.isEmpty ? weiboMediaOptions(retweeted) : own
                if chosen.isEmpty { continue }
                workCount += 1
                let rawText = (JSONWalk.str(mblog["text"]) ?? "")
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let title = rawText.isEmpty ? "微博作品" : String(rawText.prefix(40))
                let stem = workStem(title, fallback: "微博作品")
                let day = JSONWalk.str(mblog["created_at"]).flatMap { dateFmt.date(from: $0) }
                    .map { dateLabel(Int64($0.timeIntervalSince1970)) } ?? ""
                for (i, var opt) in chosen.enumerated() {
                    opt.label = chosen.count > 1 ? "\(title) · \(opt.label)" : title
                    opt.source = day + (own.isEmpty ? "（转发）" : "")
                    opt.fileStem = chosen.count > 1 ? "\(stem)-\(i + 1)" : stem
                    options.append(opt)
                }
                if workCount >= 300 { break }
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        guard workCount > 0 else {
            throw MediaResolveError.notFound("该账号暂无可下载的公开微博（可能全是纯文字，或主页不公开）")
        }
        let name = author.isEmpty ? "微博用户 \(uid)" : author
        let title = partial
            ? "\(name) 的微博（已加载 \(workCount) 条，登录微博可加载全部）"
            : "\(name) 的微博（\(workCount)）"
        return ResolvedMedia(platform: .weibo, title: title, author: name,
                             options: options,
                             headers: ["Referer": "https://m.weibo.cn/", "User-Agent": MediaHTTP.mobileUA],
                             multiItem: true)
    }

    // MARK: X / Twitter

    private static func xToken(for id: String) -> String {
        let value = (Double(id) ?? 0) / 1e15 * Double.pi
        // JS Number.toString(36): integer + fractional digits.
        var intPart = Int(value)
        var frac = value - Double(intPart)
        let digits = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var intStr = ""
        if intPart == 0 { intStr = "0" }
        while intPart > 0 { intStr = String(digits[intPart % 36]) + intStr; intPart /= 36 }
        var fracStr = ""
        for _ in 0..<12 {
            frac *= 36
            let d = Int(frac)
            fracStr += String(digits[d])
            frac -= Double(d)
            if frac == 0 { break }
        }
        let full = fracStr.isEmpty ? intStr : "\(intStr).\(fracStr)"
        return full.filter { $0 != "0" && $0 != "." }
    }

    /// X resolution (1.4.13): the web client's
    /// TweetDetail conversation (guest token, no login)
    /// returns the focal tweet plus its replies, so
    /// GIFs posted in the comments are collectable too.
    /// X serves GIFs as MP4 (animated_gif); those become
    /// .gif options and are converted to real GIF files
    /// after download. The syndication endpoint stays
    /// as a main-tweet-only fallback.
    private static func resolveTwitter(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
        let comps = landing.pathComponents
        guard let idx = comps.firstIndex(of: "status"), idx + 1 < comps.count else {
            throw MediaResolveError.unsupported("无法识别的 X 链接")
        }
        let id = comps[idx + 1].filter { $0.isNumber }
        guard !id.isEmpty else { throw MediaResolveError.unsupported("无法识别的 X 链接") }
        do {
            return try await resolveTwitterConversation(id: id)
        } catch {
            FluxLog.write("x conversation failed, syndication fallback: \(error.localizedDescription)")
            return try await resolveTwitterSyndication(id: id)
        }
    }

    private struct XTweet {
        var id: String
        var conversationID: String
        var replyToID: String?
        var authorName: String
        var screenName: String
        var text: String
        var createdAt: String
        var quoted: Bool
        var media: [[String: Any]]
    }

    private static func xCollectTweets(_ node: Any, quoted: Bool, into tweets: inout [XTweet], seen: inout Set<String>) {
        if let dict = node as? [String: Any] {
            let typename = JSONWalk.str(dict["__typename"]) ?? ""
            if typename == "Tweet" || typename == "TweetWithVisibilityResults" {
                let tweetDict = typename == "TweetWithVisibilityResults" ? JSONWalk.dict(dict["tweet"]) : dict
                if let tweet = xParseTweet(tweetDict, quoted: quoted), seen.insert(tweet.id).inserted {
                    tweets.append(tweet)
                }
            }
            for (key, value) in dict {
                xCollectTweets(value, quoted: quoted || key == "quoted_status_result", into: &tweets, seen: &seen)
            }
        } else if let arr = node as? [Any] {
            for value in arr { xCollectTweets(value, quoted: quoted, into: &tweets, seen: &seen) }
        }
    }

    private static func xParseTweet(_ dict: [String: Any], quoted: Bool) -> XTweet? {
        let legacy = JSONWalk.dict(dict["legacy"])
        guard let id = JSONWalk.str(legacy["id_str"]) ?? JSONWalk.str(dict["rest_id"]) else { return nil }
        let user = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(dict["core"])["user_results"])["result"])
        let userCore = JSONWalk.dict(user["core"])
        let userLegacy = JSONWalk.dict(user["legacy"])
        let authorName = JSONWalk.str(userCore["name"]) ?? JSONWalk.str(userLegacy["name"]) ?? ""
        let screenName = JSONWalk.str(userCore["screen_name"]) ?? JSONWalk.str(userLegacy["screen_name"]) ?? ""
        var media = JSONWalk.arr(JSONWalk.dict(legacy["extended_entities"])["media"]).map { JSONWalk.dict($0) }
        if media.isEmpty {
            media = JSONWalk.arr(JSONWalk.dict(legacy["entities"])["media"]).map { JSONWalk.dict($0) }
        }
        return XTweet(
            id: id,
            conversationID: JSONWalk.str(legacy["conversation_id_str"]) ?? id,
            replyToID: JSONWalk.str(legacy["in_reply_to_status_id_str"]),
            authorName: authorName,
            screenName: screenName,
            text: JSONWalk.str(legacy["full_text"]) ?? "",
            createdAt: JSONWalk.str(legacy["created_at"]) ?? "",
            quoted: quoted,
            media: media
        )
    }

    private static func xBottomCursor(_ node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if JSONWalk.str(dict["entryType"]) == "TimelineTimelineCursor",
               JSONWalk.str(dict["cursorType"]) == "Bottom",
               let value = JSONWalk.str(dict["value"]) {
                return value
            }
            for value in dict.values {
                if let hit = xBottomCursor(value) { return hit }
            }
        } else if let arr = node as? [Any] {
            for value in arr {
                if let hit = xBottomCursor(value) { return hit }
            }
        }
        return nil
    }

    private static func xBestVariant(_ media: [String: Any]) -> (url: URL, resolution: String)? {
        let variants = JSONWalk.arr(JSONWalk.dict(media["video_info"])["variants"]).map { JSONWalk.dict($0) }
            .filter { JSONWalk.str($0["content_type"]) == "video/mp4" }
            .sorted { (JSONWalk.int($0["bitrate"]) ?? 0) > (JSONWalk.int($1["bitrate"]) ?? 0) }
        guard let first = variants.first, let s = JSONWalk.str(first["url"]), let u = URL(string: s) else { return nil }
        let res = s.range(of: #"\d+x\d+"#, options: .regularExpression).map { String(s[$0]) } ?? ""
        return (u, res)
    }

    private static func resolveTwitterConversation(id: String) async throws -> ResolvedMedia {
        let store = ParserRulesStore.shared
        let bearer = store.param("twitter", "bearer", fallback: "AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA")
        let activateURL = store.endpointURL("twitter", "guestActivate", fallback: "https://api.twitter.com/1.1/guest/activate.json")
        let activateData = try await MediaHTTP.post(activateURL, headers: ["Authorization": "Bearer \(bearer)"])
        let activateJSON = try JSONSerialization.jsonObject(with: activateData)
        guard let guestToken = JSONWalk.str(JSONWalk.dict(activateJSON)["guest_token"]) else {
            throw MediaResolveError.network("X 访客令牌获取失败")
        }
        let headers = [
            "Authorization": "Bearer \(bearer)",
            "x-guest-token": guestToken,
            "x-twitter-active-user": "yes",
            "x-twitter-client-language": store.param("twitter", "lang", fallback: "en"),
            "Referer": "https://x.com/",
        ]
        let graphqlBase = store.endpoint("twitter", "graphqlBase", fallback: "https://x.com/i/api/graphql")
        let queryIDs = [store.param("twitter", "tweetDetailQueryId", fallback: "dQDdKtt882nl-Km98FJGSQ"), "meGUdoK_ryVZ0daBK-HJ2g"]

        var tweets: [XTweet] = []
        var seen = Set<String>()
        var cursor: String?
        var pages = 0
        var lastError: Error?
        pageLoop: while pages < 4 {
            pages += 1
            var variables: [String: Any] = [
                "focalTweetId": id,
                "referrer": "tweet",
                "with_rux_injections": false,
                "includePromotedContent": true,
                "withCommunity": true,
                "withQuickPromoteEligibilityTweetFields": true,
                "withBirdwatchNotes": true,
                "withVoice": true,
            ]
            if let cursor { variables["cursor"] = cursor }
            let features: [String: Any] = [
                "rweb_tipjar_consumption_enabled": true,
                "responsive_web_graphql_exclude_directive_enabled": true,
                "verified_phone_label_enabled": false,
                "creator_subscriptions_tweet_preview_api_enabled": true,
                "responsive_web_graphql_timeline_navigation_enabled": true,
                "responsive_web_graphql_skip_user_profile_image_extensions_enabled": false,
                "communities_web_enable_tweet_community_results_fetch": true,
                "c9s_tweet_anatomy_moderator_badge_enabled": true,
                "articles_preview_enabled": true,
                "responsive_web_edit_tweet_api_enabled": true,
                "graphql_is_translatable_rweb_tweet_is_translatable_enabled": true,
                "view_counts_everywhere_api_enabled": true,
                "longform_notetweets_consumption_enabled": true,
                "responsive_web_twitter_article_tweet_consumption_enabled": true,
                "tweet_awards_web_tipping_enabled": false,
                "creator_subscriptions_quote_tweet_preview_enabled": false,
                "freedom_of_speech_not_reach_fetch_enabled": true,
                "standardized_nudges_misinfo": true,
                "tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled": true,
                "rweb_video_timestamps_enabled": true,
                "longform_notetweets_rich_text_read_enabled": true,
                "longform_notetweets_inline_media_enabled": true,
                "responsive_web_enhance_cards_enabled": false,
            ]
            let fieldToggles: [String: Any] = [
                "withArticleRichContentState": true,
                "withArticlePlainText": false,
                "withGrokAnalyze": false,
                "withDisallowedReplyControls": false,
            ]
            func encoded(_ object: [String: Any]) -> String {
                let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
                let json = String(decoding: data, as: UTF8.self)
                // Full percent-encoding: URLComponents
                // leaves JSON punctuation raw, which some
                // GraphQL frontends reject.
                var allowed = CharacterSet.alphanumerics
                allowed.insert(charactersIn: "-._~")
                return json.addingPercentEncoding(withAllowedCharacters: allowed) ?? json
            }
            var pageJSON: Any?
            for queryID in queryIDs {
                let query = "variables=\(encoded(variables))&features=\(encoded(features))&fieldToggles=\(encoded(fieldToggles))"
                guard let api = URL(string: "\(graphqlBase)/\(queryID)/TweetDetail?\(query)") else { continue }
                do {
                    pageJSON = try await MediaHTTP.getJSON(api, headers: headers)
                    break
                } catch {
                    lastError = error
                }
            }
            guard let pageJSON else { break pageLoop }
            let before = tweets.count
            xCollectTweets(pageJSON, quoted: false, into: &tweets, seen: &seen)
            let nextCursor = xBottomCursor(pageJSON)
            if tweets.count == before || nextCursor == nil || nextCursor == cursor { break }
            cursor = nextCursor
        }
        if tweets.isEmpty {
            throw lastError ?? MediaResolveError.notFound("X 解析失败：未取到帖子内容")
        }

        let focal = tweets.first { $0.id == id }
        let title = focal.map { $0.text.replacingOccurrences(of: #"https://t\.co/\S+"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "X 帖子"
        let author = focal?.authorName ?? ""

        func sourceLabel(_ tweet: XTweet) -> String {
            if tweet.id == id { return "主帖" }
            let who = tweet.screenName.isEmpty ? tweet.authorName : "@\(tweet.screenName)"
            if tweet.quoted { return who.isEmpty ? "引用" : "引用 \(who)" }
            return who.isEmpty ? "评论" : "评论 \(who)"
        }
        // Focal media first, then replies, then quoted.
        let ordered = tweets.sorted { a, b in
            func rank(_ t: XTweet) -> Int { t.id == id ? 0 : (t.quoted ? 2 : 1) }
            return rank(a) < rank(b)
        }
        // Distinct media items across the conversation
        // decide the flow: one lone focal video keeps
        // the quality-tier picker; anything else is a
        // multi-item pick list (best tier per video).
        let itemCount = ordered.reduce(0) { $0 + $1.media.count }
        let multiItem = itemCount > 1
        func preview(_ media: [String: Any]) -> URL? {
            guard let s = JSONWalk.str(media["media_url_https"]) else { return nil }
            return URL(string: "\(s)?format=jpg&name=small")
        }
        var options: [MediaOption] = []
        var gifCount = 0
        var replyMediaCount = 0
        for tweet in ordered {
            let isFocal = tweet.id == id
            let source = sourceLabel(tweet)
            for media in tweet.media {
                let type = JSONWalk.str(media["type"]) ?? ""
                if type == "animated_gif" {
                    guard let best = xBestVariant(media) else { continue }
                    gifCount += 1
                    if !isFocal { replyMediaCount += 1 }
                    options.append(MediaOption(label: "GIF · \(source)", kind: .gif, url: best.url, audioURL: nil, fileExtension: "gif", sizeHint: nil, previewURL: preview(media), source: source))
                } else if type == "video" {
                    if isFocal && !multiItem {
                        let variants = JSONWalk.arr(JSONWalk.dict(media["video_info"])["variants"]).map { JSONWalk.dict($0) }
                            .filter { JSONWalk.str($0["content_type"]) == "video/mp4" }
                            .sorted { (JSONWalk.int($0["bitrate"]) ?? 0) > (JSONWalk.int($1["bitrate"]) ?? 0) }
                        for v in variants.prefix(3) {
                            guard let s = JSONWalk.str(v["url"]), let u = URL(string: s) else { continue }
                            let res = s.range(of: #"\d+x\d+"#, options: .regularExpression).map { String(s[$0]) } ?? ""
                            options.append(MediaOption(label: res.isEmpty ? "MP4 · 主帖" : "MP4 · \(res)", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil, previewURL: preview(media), source: source))
                        }
                    } else if let best = xBestVariant(media) {
                        if !isFocal { replyMediaCount += 1 }
                        options.append(MediaOption(label: "视频 · \(source)", kind: .video, url: best.url, audioURL: nil, fileExtension: "mp4", sizeHint: nil, previewURL: preview(media), source: source))
                    }
                } else if type == "photo" {
                    guard let s = JSONWalk.str(media["media_url_https"]), let u = URL(string: "\(s)?format=jpg&name=orig") else { continue }
                    if !isFocal { replyMediaCount += 1 }
                    options.append(MediaOption(label: isFocal ? "原图" : "图片 · \(source)", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil, previewURL: preview(media), source: source))
                }
            }
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("X 解析失败：帖子与评论均无可下载媒体")
        }
        FluxLog.write("x resolved: tweets=\(tweets.count) options=\(options.count) gifs=\(gifCount) replyMedia=\(replyMediaCount) multi=\(multiItem)")
        return ResolvedMedia(platform: .twitter, title: title.isEmpty ? "X 帖子" : title, author: author, options: options, headers: [:], multiItem: multiItem)
    }

    /// X author batch: UserByScreenName resolves
    /// the account, UserTweets pages the timeline
    /// and media is filtered out (sandbox-verified:
    /// guest pagination works; the media-tab
    /// operations 404 for guests). A logged-in
    /// browser session is used when present so
    /// followed protected accounts read too.
    private static func twitterAuthorMedia(_ url: URL) async throws -> ResolvedMedia {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let username = parts.first, !username.isEmpty else {
            throw MediaResolveError.unsupported("无法识别的 X 主页链接")
        }
        let store = ParserRulesStore.shared
        let bearer = store.param("twitter", "bearer", fallback: "AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA")
        let cookies = await MediaHTTP.browserCookies(for: "x.com")
        let loggedIn = cookies["auth_token"] != nil && cookies["ct0"] != nil
        var headers: [String: String] = [
            "Authorization": "Bearer \(bearer)",
            "x-twitter-active-user": "yes",
            "x-twitter-client-language": store.param("twitter", "lang", fallback: "en"),
            "Referer": "https://x.com/",
        ]
        if loggedIn {
            headers["Cookie"] = MediaHTTP.cookieHeader(cookies)
            headers["x-csrf-token"] = cookies["ct0"]
            headers["x-twitter-auth-type"] = "OAuth2Session"
        } else {
            let activateURL = store.endpointURL("twitter", "guestActivate", fallback: "https://api.twitter.com/1.1/guest/activate.json")
            let activateData = try await MediaHTTP.post(activateURL, headers: ["Authorization": "Bearer \(bearer)"])
            let activateJSON = try JSONSerialization.jsonObject(with: activateData)
            guard let guestToken = JSONWalk.str(JSONWalk.dict(activateJSON)["guest_token"]) else {
                throw MediaResolveError.network("X 访客令牌获取失败")
            }
            headers["x-guest-token"] = guestToken
        }
        func encoded(_ object: [String: Any]) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
            let json = String(decoding: data, as: UTF8.self)
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            return json.addingPercentEncoding(withAllowedCharacters: allowed) ?? json
        }
        func graphql(queryIDs: [String], op: String, variables: [String: Any],
                     features: [String: Any], fieldToggles: [String: Any] = [:]) async throws -> Any {
            let base = store.endpoint("twitter", "graphqlBase", fallback: "https://x.com/i/api/graphql")
            var lastError: Error?
            for qid in queryIDs {
                var query = "variables=\(encoded(variables))&features=\(encoded(features))"
                if !fieldToggles.isEmpty { query += "&fieldToggles=\(encoded(fieldToggles))" }
                guard let api = URL(string: "\(base)/\(qid)/\(op)?\(query)") else { continue }
                do { return try await MediaHTTP.getJSON(api, headers: headers) }
                catch { lastError = error }
            }
            throw lastError ?? MediaResolveError.network("X 接口请求失败")
        }
        let userFeatures: [String: Any] = [
            "hidden_profile_subscriptions_enabled": true,
            "rweb_tipjar_consumption_enabled": true,
            "responsive_web_graphql_exclude_directive_enabled": true,
            "verified_phone_label_enabled": false,
            "subscriptions_verification_info_is_identity_verified_enabled": true,
            "subscriptions_verification_info_verified_since_enabled": true,
            "highlights_tweets_tab_ui_enabled": true,
            "responsive_web_twitter_article_notes_tab_enabled": true,
            "subscriptions_feature_can_gift_premium": true,
            "creator_subscriptions_tweet_preview_api_enabled": true,
            "responsive_web_graphql_skip_user_profile_image_extensions_enabled": false,
            "responsive_web_graphql_timeline_navigation_enabled": true,
        ]
        func parseUser(_ json: Any) throws -> (restID: String, name: String, screenName: String, isProtected: Bool) {
            let data = JSONWalk.dict(JSONWalk.dict(json)["data"])
            var result = JSONWalk.dict(JSONWalk.dict(data["user"])["result"])
            if result.isEmpty { result = JSONWalk.dict(JSONWalk.dict(data["user_result_by_screen_name"])["result"]) }
            if JSONWalk.str(result["__typename"]) == "UserUnavailable" {
                throw MediaResolveError.notFound("该 X 账号不存在或已被停用")
            }
            guard let restID = JSONWalk.str(result["rest_id"]) else {
                throw MediaResolveError.notFound("未找到该 X 账号，请检查链接")
            }
            let core = JSONWalk.dict(result["core"])
            let legacy = JSONWalk.dict(result["legacy"])
            let isProtected = (legacy["protected"] as? NSNumber)?.boolValue
                ?? (JSONWalk.dict(result["privacy"])["protected"] as? NSNumber)?.boolValue ?? false
            return (restID,
                    JSONWalk.str(core["name"]) ?? JSONWalk.str(legacy["name"]) ?? username,
                    JSONWalk.str(core["screen_name"]) ?? JSONWalk.str(legacy["screen_name"]) ?? username,
                    isProtected)
        }
        let user: (restID: String, name: String, screenName: String, isProtected: Bool)
        do {
            let json = try await graphql(
                queryIDs: [store.param("twitter", "userByScreenNameQueryId", fallback: "IGgvgiOx4QZndDHuD3x9TQ"), "AWbeRIdkLtqTRN7yL_H8yw"],
                op: "UserByScreenName",
                variables: ["screen_name": username, "withGrokTranslatedBio": false],
                features: userFeatures,
                fieldToggles: ["withPayments": false, "withAuxiliaryUserLabels": true])
            user = try parseUser(json)
        } catch let e as MediaResolveError {
            if case .notFound = e { throw e }
            let json = try await graphql(
                queryIDs: ["GKel4CWaF_QgTXfO5guBEA"],
                op: "UserByScreenName",
                variables: ["screenName": username, "withIdentity": true,
                            "__relay_internal__pv__xclientsfeaturesappviewercansendmoneyrelayprovider": false,
                            "__relay_internal__pv__xclientsfeaturesappviewerisloggedinrelayprovider": false],
                features: userFeatures)
            user = try parseUser(json)
        }
        if user.isProtected && !loggedIn {
            throw MediaResolveError.needsLogin("该账号已锁定（受保护），请先在浏览器登录 X 并关注后再试")
        }
        let tweetFeatures: [String: Any] = [
            "rweb_tipjar_consumption_enabled": true,
            "responsive_web_graphql_exclude_directive_enabled": true,
            "verified_phone_label_enabled": false,
            "creator_subscriptions_tweet_preview_api_enabled": true,
            "responsive_web_graphql_timeline_navigation_enabled": true,
            "responsive_web_graphql_skip_user_profile_image_extensions_enabled": false,
            "communities_web_enable_tweet_community_results_fetch": true,
            "c9s_tweet_anatomy_moderator_badge_enabled": true,
            "articles_preview_enabled": true,
            "responsive_web_edit_tweet_api_enabled": true,
            "graphql_is_translatable_rweb_tweet_is_translatable_enabled": true,
            "view_counts_everywhere_api_enabled": true,
            "longform_notetweets_consumption_enabled": true,
            "responsive_web_twitter_article_tweet_consumption_enabled": true,
            "tweet_awards_web_tipping_enabled": false,
            "creator_subscriptions_quote_tweet_preview_enabled": false,
            "freedom_of_speech_not_reach_fetch_enabled": true,
            "standardized_nudges_misinfo": true,
            "tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled": true,
            "rweb_video_timestamps_enabled": true,
            "longform_notetweets_rich_text_read_enabled": true,
            "longform_notetweets_inline_media_enabled": true,
            "responsive_web_enhance_cards_enabled": false,
        ]
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "en_US_POSIX")
        dateFmt.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        func tweetDate(_ s: String) -> String {
            guard let d = dateFmt.date(from: s) else { return "" }
            return dateLabel(Int64(d.timeIntervalSince1970))
        }

        var options: [MediaOption] = []
        var seenTweets = Set<String>()
        var seenMedia = Set<String>()
        var cursor: String?
        var pages = 0
        var partial = false
        while options.count < 300 && pages < 30 {
            pages += 1
            var variables: [String: Any] = [
                "userId": user.restID, "count": 20,
                "includePromotedContent": true,
                "withQuickPromoteEligibilityTweetFields": true,
                "withVoice": true,
            ]
            if let cursor { variables["cursor"] = cursor }
            let json: Any
            do {
                json = try await graphql(
                    queryIDs: [store.param("twitter", "userTweetsQueryId", fallback: "E3opETHurmVJflFsUBVuUQ")],
                    op: "UserTweets", variables: variables, features: tweetFeatures,
                    fieldToggles: ["withArticleRichContentState": true, "withArticlePlainText": false,
                                   "withGrokAnalyze": false, "withDisallowedReplyControls": false])
            } catch {
                if options.isEmpty {
                    throw MediaResolveError.network("X 主页读取失败：\(error.localizedDescription)")
                }
                partial = true
                break
            }
            var tweets: [XTweet] = []
            var pageSeen = Set<String>()
            xCollectTweets(json, quoted: false, into: &tweets, seen: &pageSeen)
            var newTweets = 0
            for tweet in tweets where !tweet.quoted
                && tweet.screenName.lowercased() == user.screenName.lowercased()
                && seenTweets.insert(tweet.id).inserted {
                newTweets += 1
                let date = tweetDate(tweet.createdAt)
                let text = tweet.text
                    .replacingOccurrences(of: #"https://t\.co/\S+"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let title = text.isEmpty ? "X 帖子" : String(text.prefix(40))
                let stem = workStem(title, fallback: tweet.id)
                for (i, media) in tweet.media.enumerated() {
                    let mediaKey = JSONWalk.str(media["id_str"]) ?? JSONWalk.str(media["media_url_https"]) ?? ""
                    guard !mediaKey.isEmpty, seenMedia.insert(mediaKey).inserted else { continue }
                    let preview = JSONWalk.str(media["media_url_https"]).flatMap { URL(string: "\($0)?format=jpg&name=small") }
                    var option: MediaOption?
                    switch JSONWalk.str(media["type"]) ?? "" {
                    case "photo":
                        if let s = JSONWalk.str(media["media_url_https"]),
                           let u = URL(string: "\(s)?format=jpg&name=orig") {
                            option = MediaOption(label: "\(title) · 原图", kind: .image, url: u, audioURL: nil,
                                                 fileExtension: "jpg", sizeHint: nil, previewURL: preview, source: date)
                        }
                    case "video":
                        if let best = xBestVariant(media) {
                            option = MediaOption(label: "\(title) · 视频", kind: .video, url: best.url, audioURL: nil,
                                                 fileExtension: "mp4", sizeHint: nil, previewURL: preview, source: date)
                        }
                    case "animated_gif":
                        if let best = xBestVariant(media) {
                            option = MediaOption(label: "\(title) · GIF", kind: .gif, url: best.url, audioURL: nil,
                                                 fileExtension: "gif", sizeHint: nil, previewURL: preview, source: date)
                        }
                    default: break
                    }
                    if var option {
                        option.fileStem = tweet.media.count > 1 ? "\(stem)-\(i + 1)" : stem
                        options.append(option)
                        if options.count >= 300 { break }
                    }
                }
            }
            let next = xBottomCursor(json)
            if newTweets == 0 || next == nil || next == cursor { break }
            cursor = next
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("该账号没有可下载的媒体（或媒体均需登录查看）")
        }
        let title = partial
            ? "\(user.name) 的媒体（已加载 \(options.count) 项）"
            : "\(user.name) 的媒体（\(options.count)）"
        return ResolvedMedia(platform: .twitter, title: title, author: user.name,
                             options: options, headers: [:], multiItem: true)
    }

    private static func resolveTwitterSyndication(id: String) async throws -> ResolvedMedia {
        let synBase = ParserRulesStore.shared.endpoint("twitter", "syndication", fallback: "https://cdn.syndication.twimg.com/tweet-result")
        let lang = ParserRulesStore.shared.param("twitter", "lang", fallback: "en")
        let api = URL(string: "\(synBase)?id=\(id)&lang=\(lang)&token=\(xToken(for: id))")!
        let json = try await MediaHTTP.getJSON(api)
        let root = JSONWalk.dict(json)
        let title = JSONWalk.str(root["text"]) ?? "X 帖子"
        let author = JSONWalk.str(JSONWalk.dict(root["user"])["name"]) ?? ""
        let mediaList = JSONWalk.arr(root["mediaDetails"]).map { JSONWalk.dict($0) }
        let multiItem = mediaList.count > 1
        func preview(_ media: [String: Any]) -> URL? {
            guard let s = JSONWalk.str(media["media_url_https"]) else { return nil }
            return URL(string: "\(s)?format=jpg&name=small")
        }
        var options: [MediaOption] = []
        for media in mediaList {
            if JSONWalk.str(media["type"]) == "photo" {
                if let s = JSONWalk.str(media["media_url_https"]), let u = URL(string: "\(s)?format=jpg&name=orig") {
                    options.append(MediaOption(label: "原图", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil, previewURL: preview(media), source: "主帖"))
                }
            } else if JSONWalk.str(media["type"]) == "animated_gif" {
                if let best = xBestVariant(media) {
                    options.append(MediaOption(label: "GIF · 主帖", kind: .gif, url: best.url, audioURL: nil, fileExtension: "gif", sizeHint: nil, previewURL: preview(media), source: "主帖"))
                }
            } else if let info = media["video_info"] as? [String: Any] {
                let variants = JSONWalk.arr(info["variants"]).map { JSONWalk.dict($0) }
                    .filter { JSONWalk.str($0["content_type"]) == "video/mp4" }
                    .sorted { (JSONWalk.int($0["bitrate"]) ?? 0) > (JSONWalk.int($1["bitrate"]) ?? 0) }
                for v in (multiItem ? Array(variants.prefix(1)) : variants) {
                    guard let s = JSONWalk.str(v["url"]), let u = URL(string: s) else { continue }
                    let res = s.range(of: #"\d+x\d+"#, options: .regularExpression).map { String(s[$0]) } ?? ""
                    options.append(MediaOption(label: multiItem ? "视频 · 主帖" : (res.isEmpty ? "MP4" : "MP4 · \(res)"), kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil, previewURL: preview(media), source: "主帖"))
                }
            }
        }
        guard !options.isEmpty else { throw MediaResolveError.notFound("X 解析失败：帖子无可下载媒体或需登录") }
        return ResolvedMedia(platform: .twitter, title: title, author: author, options: options, headers: [:], multiItem: multiItem)
    }

    // MARK: Instagram

    private static func shortcodeToPK(_ code: String) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var value: UInt64 = 0
        for ch in code {
            guard let i = alphabet.firstIndex(of: ch) else { return "" }
            value = value &* 64 &+ UInt64(i)
        }
        return String(value)
    }

    private static func resolveInstagram(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
        let comps = landing.pathComponents
        let pathMarkers = ParserRulesStore.shared.rule(for: "instagram")?.pathMarkers ?? ["p", "reel", "reels", "tv"]
        guard let idx = comps.firstIndex(where: { pathMarkers.contains($0) }), idx + 1 < comps.count else {
            throw MediaResolveError.unsupported("无法识别的 Instagram 链接")
        }
        let code = comps[idx + 1]
        var options: [MediaOption] = []
        var title = "Instagram 作品"
        var author = ""

        // Channel A: embed page (public posts, no login).
        let embedURL = ParserRulesStore.shared.endpointURL("instagram", "embed", fallback: "https://www.instagram.com/p/{code}/embed/captioned/", replacing: ["code": code])
        let igMarkers = ParserRulesStore.shared.markers("instagram", fallback: ["\"contextJSON\":", "contextJSON"])
        if let data = try? await MediaHTTP.get(embedURL),
           let html = String(data: data, encoding: .utf8),
           let ctx = igMarkers.lazy.compactMap({ JSONWalk.extractObject(from: html, marker: $0) }).first {
            let media = JSONWalk.deepCollect(ctx, key: "shortcode_media").first
                .flatMap { JSONWalk.dict($0["shortcode_media"]) } ?? [:]
            if let v = JSONWalk.str(media["video_url"]), let u = URL(string: v) {
                options.append(MediaOption(label: "MP4 · 原画", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
            }
            let sidecarEdges = JSONWalk.arr(JSONWalk.dict(media["edge_sidecar_to_children"])["edges"])
            for edge in sidecarEdges.map({ JSONWalk.dict($0) }) {
                let node = JSONWalk.dict(edge["node"])
                if let v = JSONWalk.str(node["video_url"]), let u = URL(string: v) {
                    options.append(MediaOption(label: "MP4", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
                } else if let s = JSONWalk.str(node["display_url"]), let u = URL(string: s) {
                    options.append(MediaOption(label: "原图", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil))
                }
            }
            if options.isEmpty, let s = JSONWalk.str(media["display_url"]), let u = URL(string: s) {
                options.append(MediaOption(label: "原图", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil))
            }
            author = JSONWalk.str(JSONWalk.dict(media["owner"])["username"]) ?? ""
        }

        // Channel A2: post page with a crawler UA.
        // The embed page no longer embeds media data;
        // the crawler-rendered page still carries
        // video_versions / carousel_media / image
        // candidates in its Relay payload.
        if options.isEmpty {
            let postURL = ParserRulesStore.shared.endpointURL("instagram", "post", fallback: "https://www.instagram.com/p/{code}/", replacing: ["code": code])
            let crawlerUA = ParserRulesStore.shared.param("instagram", "crawlerUA", fallback: "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)")
            if let data = try? await MediaHTTP.get(postURL, ua: crawlerUA),
               let html = String(data: data, encoding: .utf8) {
                func videoOption(from versions: [Any]) -> MediaOption? {
                    let sorted = versions.map { JSONWalk.dict($0) }
                        .sorted { (JSONWalk.int($0["width"]) ?? 0) > (JSONWalk.int($1["width"]) ?? 0) }
                    guard let v = sorted.first, let s = JSONWalk.str(v["url"]),
                          let u = URL(string: s.replacingOccurrences(of: "\\/", with: "/")) else { return nil }
                    let w = JSONWalk.int(v["width"]) ?? 0, h = JSONWalk.int(v["height"]) ?? 0
                    return MediaOption(label: w > 0 ? "MP4 · \(w)×\(h)" : "MP4 · 原画", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil)
                }
                func imageOption(from candidates: [Any]) -> MediaOption? {
                    let sorted = candidates.map { JSONWalk.dict($0) }
                        .sorted { (JSONWalk.int($0["width"]) ?? 0) > (JSONWalk.int($1["width"]) ?? 0) }
                    guard let c = sorted.first, let s = JSONWalk.str(c["url"]),
                          let u = URL(string: s.replacingOccurrences(of: "\\/", with: "/")) else { return nil }
                    return MediaOption(label: "原图", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil)
                }
                if let carousel = JSONWalk.extractArray(from: html, marker: "\"carousel_media\":") {
                    for item in carousel.map({ JSONWalk.dict($0) }) {
                        if let v = videoOption(from: JSONWalk.arr(item["video_versions"])) { options.append(v) }
                        else if let img = imageOption(from: JSONWalk.arr(JSONWalk.dict(item["image_versions2"])["candidates"])) { options.append(img) }
                    }
                }
                if options.isEmpty, let versions = JSONWalk.extractArray(from: html, marker: "\"video_versions\":") {
                    if let v = videoOption(from: versions) { options.append(v) }
                }
                if options.isEmpty, let candidates = JSONWalk.extractArray(from: html, marker: "\"candidates\":") {
                    if let img = imageOption(from: candidates) { options.append(img) }
                }
                if author.isEmpty,
                   let r = html.range(of: "\"owner\":{"),
                   let u = html[r.upperBound...].range(of: "\"username\":\"") {
                    author = String(html[u.upperBound...].prefix(while: { $0 != "\"" }))
                }
            }
        }

        // Channel B: private media API with browser login.
        if options.isEmpty {
            let cookies = await MediaHTTP.browserCookies(for: ParserRulesStore.shared.cookieDomain("instagram", fallback: "instagram.com"))
            guard cookies["sessionid"] != nil else {
                throw MediaResolveError.needsLogin("Instagram 需登录：点下方浏览器，登录 Instagram 后回来点重试")
            }
            let pk = shortcodeToPK(code)
            let api = ParserRulesStore.shared.endpointURL("instagram", "api", fallback: "https://i.instagram.com/api/v1/media/{pk}/info/", replacing: ["pk": pk])
            var headers = ParserRulesStore.shared.headers("instagram", fallback: ["X-IG-App-ID": "936619743392459", "X-ASBD-ID": "198387",
                           "Origin": "https://www.instagram.com", "X-Requested-With": "XMLHttpRequest"])
            headers["Cookie"] = MediaHTTP.cookieHeader(cookies)
            if let csrf = cookies["csrftoken"] { headers["X-CSRFToken"] = csrf }
            let json = try await MediaHTTP.getJSON(api, headers: headers)
            guard let item = JSONWalk.arr(JSONWalk.dict(json)["items"]).first.map({ JSONWalk.dict($0) }) else {
                throw MediaResolveError.notFound("Instagram 解析失败：接口未返回媒体")
            }
            author = JSONWalk.str(JSONWalk.dict(item["user"])["username"]) ?? ""
            title = JSONWalk.str(JSONWalk.dict(item["caption"])["text"]) ?? title
            func collect(_ node: [String: Any]) {
                let versions = JSONWalk.arr(node["video_versions"]).map { JSONWalk.dict($0) }
                    .sorted { (JSONWalk.int($0["width"]) ?? 0) > (JSONWalk.int($1["width"]) ?? 0) }
                if let v = versions.first, let s = JSONWalk.str(v["url"]), let u = URL(string: s) {
                    let w = JSONWalk.int(v["width"]) ?? 0, h = JSONWalk.int(v["height"]) ?? 0
                    options.append(MediaOption(label: "MP4 · \(w)×\(h)", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
                    return
                }
                let cands = JSONWalk.arr(JSONWalk.dict(node["image_versions2"])["candidates"]).map { JSONWalk.dict($0) }
                    .sorted { (JSONWalk.int($0["width"]) ?? 0) > (JSONWalk.int($1["width"]) ?? 0) }
                if let c = cands.first, let s = JSONWalk.str(c["url"]), let u = URL(string: s) {
                    options.append(MediaOption(label: "原图", kind: .image, url: u, audioURL: nil, fileExtension: "jpg", sizeHint: nil))
                }
            }
            let carousel = JSONWalk.arr(item["carousel_media"]).map { JSONWalk.dict($0) }
            if carousel.isEmpty { collect(item) } else { carousel.forEach(collect) }
        }
        guard !options.isEmpty else { throw MediaResolveError.notFound("Instagram 解析失败") }
        return ResolvedMedia(platform: .instagram, title: title, author: author, options: options,
                             headers: ["Referer": ParserRulesStore.shared.headers("instagram")["Referer"] ?? "https://www.instagram.com/"])
    }

    /// Instagram 主页批量：web_profile_info
    /// 换 id + feed/user 分页（与单条 Channel B
    /// 同一登录机制）。条目走 needsResolve，
    /// 轮播与直链过期都由单解析兜底；分页
    /// 保留延迟与上限防 checkpoint。
    private static func instagramAuthorMedia(_ url: URL) async throws -> ResolvedMedia {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let username = parts.first, !username.isEmpty else {
            throw MediaResolveError.unsupported("无法识别的 Instagram 主页链接")
        }
        let cookies = await MediaHTTP.browserCookies(for: "instagram.com")
        guard cookies["sessionid"] != nil else {
            throw MediaResolveError.needsLogin("Instagram 需登录：在浏览器页登录 Instagram 后再解析")
        }
        var headers = ["X-IG-App-ID": "936619743392459", "X-ASBD-ID": "198387",
                       "Origin": "https://www.instagram.com", "X-Requested-With": "XMLHttpRequest",
                       "Referer": "https://www.instagram.com/\(username)/",
                       "Cookie": MediaHTTP.cookieHeader(cookies)]
        if let csrf = cookies["csrftoken"] { headers["X-CSRFToken"] = csrf }
        let profile = try await MediaHTTP.getJSON(
            URL(string: "https://www.instagram.com/api/v1/users/web_profile_info/?username=\(username)")!,
            headers: headers)
        let user = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(profile)["data"])["user"])
        guard let uid = JSONWalk.str(user["id"]) else {
            throw MediaResolveError.notFound("Instagram 主页解析失败：未取到用户 id（登录态可能已失效）")
        }
        let author = JSONWalk.str(user["username"]) ?? username
        var options: [MediaOption] = []
        var seen = Set<String>()
        var maxID: String?
        var partial = false
        while options.count < 300 {
            var feedURL = "https://i.instagram.com/api/v1/feed/user/\(uid)/?count=12"
            if let maxID { feedURL += "&max_id=\(maxID)" }
            let json: Any
            do {
                json = try await MediaHTTP.getJSON(URL(string: feedURL)!, headers: headers)
            } catch {
                if options.isEmpty { throw error }
                partial = true
                break
            }
            let root = JSONWalk.dict(json)
            guard JSONWalk.str(root["status"]) == "ok" else {
                if options.isEmpty {
                    throw MediaResolveError.needsLogin("Instagram 接口拒绝（\(JSONWalk.str(root["message"]) ?? "未知")）：请稍后重试或重新登录")
                }
                partial = true
                break
            }
            let before = options.count
            for item in JSONWalk.arr(root["items"]).map({ JSONWalk.dict($0) }) {
                guard let code = JSONWalk.str(item["code"]), seen.insert(code).inserted,
                      let pageURL = URL(string: "https://www.instagram.com/p/\(code)/") else { continue }
                let cover = JSONWalk.arr(JSONWalk.dict(item["image_versions2"])["candidates"])
                    .map { JSONWalk.dict($0) }
                    .sorted { (JSONWalk.int($0["width"]) ?? 0) > (JSONWalk.int($1["width"]) ?? 0) }
                    .first.flatMap { JSONWalk.str($0["url"]) }.flatMap(URL.init(string:))
                let caption = (JSONWalk.str(JSONWalk.dict(item["caption"])["text"]) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let title = caption.isEmpty ? "Instagram 作品" : String(caption.prefix(40))
                let isVideo = !JSONWalk.arr(item["video_versions"]).isEmpty
                var option = MediaOption(
                    label: title, kind: isVideo ? .video : .image, url: pageURL, audioURL: nil,
                    fileExtension: isVideo ? "mp4" : "jpg", sizeHint: nil,
                    previewURL: cover,
                    source: dateLabel(JSONWalk.int(item["taken_at"]) ?? 0))
                option.needsResolve = true
                option.fileStem = workStem(title, fallback: code)
                options.append(option)
                if options.count >= 300 { break }
            }
            let more = (root["more_available"] as? Bool) == true
            maxID = JSONWalk.str(root["next_max_id"])
            if options.count == before || !more || maxID == nil { break }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("Instagram 主页未返回作品（私密账号需先关注）")
        }
        let title = partial
            ? "\(author) 的作品（已加载 \(options.count) 条）"
            : "\(author) 的作品（\(options.count)）"
        return ResolvedMedia(platform: .instagram, title: title, author: author,
                             options: options, headers: [:], multiItem: true)
    }

    // MARK: YouTube (experimental)

    private struct YTClient { let name: String; let version: String; let ua: String; let extra: [String: Any] }

    private static func resolveYouTube(_ url: URL) async throws -> ResolvedMedia {
        var videoID: String?
        if url.host?.contains("youtu.be") == true {
            videoID = url.pathComponents.dropFirst().first
        } else if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value {
            videoID = v
        } else {
            videoID = url.pathComponents.last(where: { $0.count == 11 })
        }
        guard let videoID, videoID.count == 11 else {
            throw MediaResolveError.unsupported("无法识别的 YouTube 链接")
        }
        var visitorData: String?
        let watchURL = ParserRulesStore.shared.endpointURL("youtube", "watch", fallback: "https://www.youtube.com/watch?v={videoId}", replacing: ["videoId": videoID])
        if let watch = try? await MediaHTTP.get(watchURL),
           let html = String(data: watch, encoding: .utf8),
           let r = html.range(of: "\"visitorData\":\"") {
            visitorData = String(html[r.upperBound...].prefix(while: { $0 != "\"" }))
        }
        let clientsBuiltin: [YTClient] = [
            YTClient(name: "IOS", version: "20.10.4", ua: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 17_5 like Mac OS X)",
                     extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iOS", "osVersion": "17.5.1.21F90"]),
            YTClient(name: "ANDROID_VR", version: "1.65.10", ua: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
                     extra: ["deviceMake": "Oculus", "deviceModel": "Quest 3", "osName": "Android", "osVersion": "12L"]),
            YTClient(name: "VISIONOS", version: "1.02", ua: "com.google.VisionPro/1.02 (Vision Pro; U; CPU OS 1_0 like Mac OS X)",
                     extra: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "1.0.0.22N301"]),
            YTClient(name: "TVHTML5_SIMPLY_EMBEDDED_PLAYER", version: "2.0", ua: MediaHTTP.desktopUA, extra: [:]),
        ]
        var clients = clientsBuiltin
        if let ruleClients = ParserRulesStore.shared.rule(for: "youtube")?.clients {
            clients = ruleClients.map { rule in
                YTClient(name: rule.name, version: rule.version,
                         ua: rule.ua.isEmpty ? MediaHTTP.desktopUA : rule.ua,
                         extra: (rule.extra ?? [:]).mapValues { $0 as Any })
            }
        }
        var lastError = "YouTube 解析失败"
        var botBlocked = false
        for client in clients {
            var clientDict: [String: Any] = ["clientName": client.name, "clientVersion": client.version,
                                             "hl": "zh-CN", "gl": "CN"]
            for (k, v) in client.extra { clientDict[k] = v }
            if let visitorData { clientDict["visitorData"] = visitorData }
            let body: [String: Any] = [
                "context": ["client": clientDict],
                "videoId": videoID,
                "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
                "contentCheckOk": true, "racyCheckOk": true,
            ]
            guard let json = try? await MediaHTTP.postJSON(
                ParserRulesStore.shared.endpointURL("youtube", "player", fallback: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"),
                body: body, ua: client.ua) else { continue }
            let root = JSONWalk.dict(json)
            let status = JSONWalk.str(JSONWalk.dict(root["playabilityStatus"])["status"]) ?? ""
            guard status == "OK", let streaming = root["streamingData"] as? [String: Any] else {
                let reason = JSONWalk.str(JSONWalk.dict(root["playabilityStatus"])["reason"]) ?? status
                if status == "LOGIN_REQUIRED" || reason.contains("机器人") || reason.lowercased().contains("bot") || reason.contains("登录") {
                    botBlocked = true
                }
                lastError = "YouTube 解析失败：\(reason)"
                continue
            }
            let details = JSONWalk.dict(root["videoDetails"])
            let title = JSONWalk.str(details["title"]) ?? "YouTube 视频"
            let author = JSONWalk.str(details["author"]) ?? ""
            var options: [MediaOption] = []
            for f in JSONWalk.arr(streaming["formats"]).map({ JSONWalk.dict($0) }) {
                guard let s = JSONWalk.str(f["url"]), let u = URL(string: s) else { continue }
                let q = JSONWalk.str(f["qualityLabel"]) ?? "MP4"
                options.append(MediaOption(label: "\(q) · MP4", kind: .video, url: u, audioURL: nil,
                                           fileExtension: "mp4", sizeHint: JSONWalk.int(f["contentLength"])))
            }
            let adaptive = JSONWalk.arr(streaming["adaptiveFormats"]).map { JSONWalk.dict($0) }
            let bestAudio = adaptive.filter { (JSONWalk.str($0["mimeType"]) ?? "").contains("audio/mp4") }
                .sorted { (JSONWalk.int($0["bitrate"]) ?? 0) > (JSONWalk.int($1["bitrate"]) ?? 0) }
                .first.flatMap { JSONWalk.str($0["url"]) }.flatMap(URL.init(string:))
            let videos = adaptive.filter {
                let m = JSONWalk.str($0["mimeType"]) ?? ""
                return m.contains("video/mp4") && JSONWalk.str($0["url"]) != nil
            }.sorted { (JSONWalk.int($0["height"]) ?? 0) > (JSONWalk.int($1["height"]) ?? 0) }
            for v in videos {
                guard let s = JSONWalk.str(v["url"]), let u = URL(string: s) else { continue }
                let q = JSONWalk.str(v["qualityLabel"]) ?? "\(JSONWalk.int(v["height"]) ?? 0)P"
                options.append(MediaOption(label: "\(q) · MP4 高清", kind: .video, url: u, audioURL: bestAudio,
                                           fileExtension: "mp4", sizeHint: JSONWalk.int(v["contentLength"])))
            }
            if !options.isEmpty {
                return ResolvedMedia(platform: .youtube, title: title, author: author, options: options,
                                     headers: ["User-Agent": client.ua])
            }
            lastError = "YouTube 解析失败：该客户端未返回直链"
        }
        // Bot wall: a logged-in WEB request (browser
        // cookies + SAPISIDHASH) usually passes where
        // anonymous clients are rejected.
        if botBlocked {
            if let authed = try? await youtubeAuthedResolve(videoID: videoID, visitorData: visitorData) {
                return authed
            }
            throw MediaResolveError.needsLogin("YouTube 判定为机器人：请在浏览器页打开 YouTube 登录后，回来重试")
        }
        throw MediaResolveError.notFound("\(lastError)（YouTube 解析为实验性，可换网络或登录后重试）")
    }

    /// WEB player request carrying the in-app
    /// browser's YouTube login (SAPISIDHASH auth).
    private static func youtubeAuthedResolve(videoID: String, visitorData: String?) async throws -> ResolvedMedia {
        let cookies = await MediaHTTP.browserCookies(for: "youtube.com")
        guard let sapisid = cookies["SAPISID"] ?? cookies["__Secure-3PAPISID"] else {
            throw MediaResolveError.needsLogin("YouTube 需登录")
        }
        let ts = Int(Date().timeIntervalSince1970)
        let hashInput = "\(ts) \(sapisid) https://www.youtube.com"
        let digest = Insecure.SHA1.hash(data: Data(hashInput.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        var clientDict: [String: Any] = ["clientName": "WEB", "clientVersion": "2.20241201.00.00", "hl": "zh-CN", "gl": "CN"]
        if let visitorData { clientDict["visitorData"] = visitorData }
        let body: [String: Any] = [
            "context": ["client": clientDict],
            "videoId": videoID,
            "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
            "contentCheckOk": true, "racyCheckOk": true,
        ]
        let headers = [
            "Cookie": MediaHTTP.cookieHeader(cookies),
            "Authorization": "SAPISIDHASH \(ts)_\(hash)",
            "X-Origin": "https://www.youtube.com",
            "Origin": "https://www.youtube.com",
        ]
        let json = try await MediaHTTP.postJSON(
            ParserRulesStore.shared.endpointURL("youtube", "player", fallback: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"),
            body: body, headers: headers)
        let root = JSONWalk.dict(json)
        let status = JSONWalk.str(JSONWalk.dict(root["playabilityStatus"])["status"]) ?? ""
        guard status == "OK", let streaming = root["streamingData"] as? [String: Any] else {
            throw MediaResolveError.needsLogin("YouTube 登录态未通过：请在浏览器重新登录 YouTube 后重试")
        }
        let details = JSONWalk.dict(root["videoDetails"])
        var options: [MediaOption] = []
        for f in JSONWalk.arr(streaming["formats"]).map({ JSONWalk.dict($0) }) {
            guard let s = JSONWalk.str(f["url"]), let u = URL(string: s) else { continue }
            options.append(MediaOption(label: "\(JSONWalk.str(f["qualityLabel"]) ?? "MP4") · MP4", kind: .video, url: u, audioURL: nil,
                                       fileExtension: "mp4", sizeHint: JSONWalk.int(f["contentLength"])))
        }
        let adaptive = JSONWalk.arr(streaming["adaptiveFormats"]).map { JSONWalk.dict($0) }
        let bestAudio = adaptive.filter { (JSONWalk.str($0["mimeType"]) ?? "").contains("audio/mp4") }
            .sorted { (JSONWalk.int($0["bitrate"]) ?? 0) > (JSONWalk.int($1["bitrate"]) ?? 0) }
            .first.flatMap { JSONWalk.str($0["url"]) }.flatMap(URL.init(string:))
        for v in adaptive.filter({ (JSONWalk.str($0["mimeType"]) ?? "").contains("video/mp4") && JSONWalk.str($0["url"]) != nil })
            .sorted(by: { (JSONWalk.int($0["height"]) ?? 0) > (JSONWalk.int($1["height"]) ?? 0) }) {
            guard let s = JSONWalk.str(v["url"]), let u = URL(string: s) else { continue }
            options.append(MediaOption(label: "\(JSONWalk.str(v["qualityLabel"]) ?? "\(JSONWalk.int(v["height"]) ?? 0)P") · MP4 高清", kind: .video, url: u, audioURL: bestAudio,
                                       fileExtension: "mp4", sizeHint: JSONWalk.int(v["contentLength"])))
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("YouTube 解析失败：登录态未返回直链")
        }
        return ResolvedMedia(platform: .youtube,
                             title: JSONWalk.str(details["title"]) ?? "YouTube 视频",
                             author: JSONWalk.str(details["author"]) ?? "",
                             options: options, headers: headers)
    }

    /// YouTube 频道批量：ytInitialData 首屏 +
    /// InnerTube browse continuation 分页
    /// （videos + shorts 两 tab，沙箱全链路验证）。
    /// 条目走 needsResolve，下载时逐条 player 解析。
    private static func youtubeAuthorMedia(_ url: URL) async throws -> ResolvedMedia {
        var comps = url.pathComponents.filter { $0 != "/" }
        let tabs: Set<String> = ["videos", "shorts", "streams", "live", "playlists", "community", "featured", "about"]
        while let last = comps.last, tabs.contains(last) { comps.removeLast() }
        guard !comps.isEmpty else {
            throw MediaResolveError.unsupported("无法识别的 YouTube 频道链接")
        }
        let root = "https://www.youtube.com/" + comps.joined(separator: "/")
        func pageValue(_ html: String, _ key: String) -> String? {
            guard let r = html.range(of: "\"\(key)\":\"") else { return nil }
            return String(html[r.upperBound...].prefix(while: { $0 != "\"" }))
        }
        var options: [MediaOption] = []
        var seen = Set<String>()
        var author = ""
        func collect(_ node: Any) {
            for lv in JSONWalk.deepCollect(node, key: "lockupViewModel").map({ JSONWalk.dict($0["lockupViewModel"]) }) {
                guard let vid = JSONWalk.str(lv["contentId"]), vid.count == 11, seen.insert(vid).inserted,
                      let pageURL = URL(string: "https://www.youtube.com/watch?v=\(vid)") else { continue }
                let meta = JSONWalk.dict(JSONWalk.dict(lv["metadata"])["lockupMetadataViewModel"])
                let rows = JSONWalk.arr(JSONWalk.dict(JSONWalk.dict(meta["metadata"])["contentMetadataViewModel"])["metadataRows"])
                let rowParts = JSONWalk.arr(JSONWalk.dict(rows.first)["metadataParts"]).map { JSONWalk.dict($0) }
                let image = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(lv["contentImage"])["thumbnailViewModel"])["image"])
                let thumb = JSONWalk.arr(image["sources"]).map { JSONWalk.dict($0) }
                    .last.flatMap { JSONWalk.str($0["url"]) }.flatMap(URL.init(string:))
                let title = JSONWalk.str(JSONWalk.dict(meta["title"])["content"]) ?? "YouTube 视频"
                var option = MediaOption(
                    label: title, kind: .video, url: pageURL, audioURL: nil,
                    fileExtension: "mp4", sizeHint: nil, previewURL: thumb,
                    source: rowParts.count > 1 ? (JSONWalk.str(rowParts[1]["text"]) ?? "") : "")
                option.needsResolve = true
                option.fileStem = workStem(title, fallback: vid)
                options.append(option)
            }
            for sl in JSONWalk.deepCollect(node, key: "shortsLockupViewModel").map({ JSONWalk.dict($0["shortsLockupViewModel"]) }) {
                let ep = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(sl["onTap"])["innertubeCommand"])["reelWatchEndpoint"])
                guard let vid = JSONWalk.str(ep["videoId"]), seen.insert(vid).inserted,
                      let pageURL = URL(string: "https://www.youtube.com/shorts/\(vid)") else { continue }
                let a11y = JSONWalk.str(sl["accessibilityText"]) ?? ""
                let title = a11y.components(separatedBy: ", ").first ?? "YouTube Short"
                var option = MediaOption(
                    label: title, kind: .video, url: pageURL, audioURL: nil,
                    fileExtension: "mp4", sizeHint: nil,
                    previewURL: URL(string: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"),
                    source: "Shorts")
                option.needsResolve = true
                option.fileStem = workStem(title, fallback: vid)
                options.append(option)
            }
            for vr in JSONWalk.deepCollect(node, key: "videoRenderer").map({ JSONWalk.dict($0["videoRenderer"]) }) {
                guard let vid = JSONWalk.str(vr["videoId"]), seen.insert(vid).inserted,
                      let pageURL = URL(string: "https://www.youtube.com/watch?v=\(vid)") else { continue }
                let title = JSONWalk.str(JSONWalk.dict(vr["title"])["simpleText"])
                    ?? JSONWalk.str(JSONWalk.dict(JSONWalk.arr(JSONWalk.dict(vr["title"])["runs"]).first)["text"]) ?? "YouTube 视频"
                let thumb = JSONWalk.arr(JSONWalk.dict(vr["thumbnail"])["thumbnails"]).map { JSONWalk.dict($0) }
                    .last.flatMap { JSONWalk.str($0["url"]) }.flatMap(URL.init(string:))
                var option = MediaOption(
                    label: title, kind: .video, url: pageURL, audioURL: nil,
                    fileExtension: "mp4", sizeHint: nil, previewURL: thumb,
                    source: JSONWalk.str(JSONWalk.dict(vr["publishedTimeText"])["simpleText"]) ?? "")
                option.needsResolve = true
                option.fileStem = workStem(title, fallback: vid)
                options.append(option)
            }
        }
        func continuationToken(_ node: Any) -> String? {
            JSONWalk.deepCollect(node, key: "continuationItemRenderer")
                .compactMap { JSONWalk.str(JSONWalk.dict(JSONWalk.dict(JSONWalk.dict($0["continuationItemRenderer"])["continuationEndpoint"])["continuationCommand"])["token"]) }
                .first
        }
        for tab in ["videos", "shorts"] where options.count < 300 {
            let html = String(decoding: try await MediaHTTP.get(URL(string: "\(root)/\(tab)")!), as: UTF8.self)
            guard let initial = JSONWalk.extractObject(from: html, marker: "var ytInitialData =") else { continue }
            if author.isEmpty,
               let header = JSONWalk.deepCollect(initial, key: "pageHeaderViewModel").first {
                let dyn = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(header["pageHeaderViewModel"])["title"])["dynamicTextViewModel"])
                author = JSONWalk.str(JSONWalk.dict(dyn["text"])["content"]) ?? ""
            }
            collect(initial)
            let apiKey = pageValue(html, "INNERTUBE_API_KEY")
            let clientVersion = pageValue(html, "INNERTUBE_CLIENT_VERSION") ?? "2.20241201.00.00"
            let visitorData = pageValue(html, "visitorData")
            var token = continuationToken(initial)
            var usedTokens = Set<String>()
            while options.count < 300, let t = token, usedTokens.insert(t).inserted {
                var client: [String: Any] = ["clientName": "WEB", "clientVersion": clientVersion, "hl": "zh-CN", "gl": "CN"]
                if let visitorData { client["visitorData"] = visitorData }
                let browseURL = "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false" + (apiKey.map { "&key=\($0)" } ?? "")
                guard let json = try? await MediaHTTP.postJSON(URL(string: browseURL)!,
                    body: ["context": ["client": client], "continuation": t]) else { break }
                let before = options.count
                collect(json)
                token = continuationToken(json)
                if options.count == before { break }
            }
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("YouTube 频道未返回视频")
        }
        let name = author.isEmpty ? "YouTube 频道" : author
        return ResolvedMedia(platform: .youtube,
                             title: "\(name) 的视频（\(options.count)）",
                             author: name, options: options,
                             headers: [:], multiItem: true)
    }

    // MARK: Xigua

    private static func resolveXigua(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
        let id = landing.pathComponents.reversed().first(where: { !$0.isEmpty && $0.allSatisfy(\.isNumber) })
        guard let id else { throw MediaResolveError.unsupported("无法识别的西瓜视频链接") }
        let articleURL = ParserRulesStore.shared.endpointURL("xigua", "article", fallback: "https://m.toutiao.com/article/{id}/", replacing: ["id": id])
        let html = String(decoding: try await MediaHTTP.get(articleURL, ua: MediaHTTP.mobileUA), as: UTF8.self)
        let renderMarker = ParserRulesStore.shared.markers("xigua", fallback: ["id=\"RENDER_DATA\""]).first ?? "id=\"RENDER_DATA\""
        guard let renderRange = html.range(of: renderMarker),
              let gt = html[renderRange.upperBound...].firstIndex(of: ">"),
              let lt = html[gt...].range(of: "</script>") else {
            throw MediaResolveError.notFound("西瓜解析失败：页面无作品数据")
        }
        let encoded = String(html[html.index(after: gt)..<lt.lowerBound])
        let decoded = encoded.removingPercentEncoding ?? encoded
        guard let root = try? JSONSerialization.jsonObject(with: Data(decoded.utf8)) else {
            throw MediaResolveError.notFound("西瓜解析失败：数据格式异常")
        }
        let info = JSONWalk.dict(JSONWalk.dict(root)["articleInfo"])
        let title = JSONWalk.str(info["title"]) ?? "西瓜视频"
        guard let tokenB64 = JSONWalk.str(info["playAuthTokenV2"]), !tokenB64.isEmpty,
              let tokenData = Data(base64Encoded: tokenB64),
              let tokenJSON = try? JSONSerialization.jsonObject(with: tokenData),
              let token = JSONWalk.str(JSONWalk.dict(tokenJSON)["GetPlayInfoToken"]) else {
            throw MediaResolveError.notFound("西瓜解析失败：未取得播放令牌")
        }
        let vodBase = ParserRulesStore.shared.endpoint("xigua", "vod", fallback: "https://vod.bytedanceapi.com/")
        let vod = try await MediaHTTP.getJSON(URL(string: "\(vodBase)?\(token)")!)
        let vodData = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(vod)["Result"])["Data"])
        let playList = JSONWalk.arr(vodData["PlayInfoList"])
        var options: [MediaOption] = []
        for p in playList.map({ JSONWalk.dict($0) }).sorted(by: { (JSONWalk.int($0["Height"]) ?? 0) > (JSONWalk.int($1["Height"]) ?? 0) }) {
            if let s = JSONWalk.str(p["MainPlayUrl"]), let u = URL(string: s) {
                let h = JSONWalk.int(p["Height"]) ?? 0
                options.append(MediaOption(label: h > 0 ? "\(h)P · MP4" : "MP4", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
            }
        }
        guard !options.isEmpty else { throw MediaResolveError.notFound("西瓜解析失败：未返回播放地址") }
        return ResolvedMedia(platform: .xigua, title: title, author: "", options: options,
                             headers: ParserRulesStore.shared.headers("xigua", fallback: ["Referer": "https://www.ixigua.com/"]))
    }

    // MARK: Weishi

    private static func resolveWeishi(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url, ua: MediaHTTP.mobileUA)
        let html = String(decoding: try await MediaHTTP.get(landing, ua: MediaHTTP.mobileUA), as: UTF8.self)
        let weishiMarker = ParserRulesStore.shared.markers("weishi", fallback: ["window.Vise.initState"]).first ?? "window.Vise.initState"
        guard let state = JSONWalk.extractObject(from: html, marker: weishiMarker) else {
            throw MediaResolveError.notFound("微视解析失败：页面无作品数据")
        }
        let feeds = JSONWalk.deepCollect(state, key: "videoSpecUrls")
        guard let feed = feeds.first else { throw MediaResolveError.notFound("微视解析失败：未找到作品") }
        // videoSpecUrls is a dict keyed by spec index
        // ({"0": {...}, "1": {...}}), not an array —
        // reading it as an array yielded zero specs
        // and a bogus "无无水印档".
        var specs = JSONWalk.arr(feed["videoSpecUrls"]).map { JSONWalk.dict($0) }
        if specs.isEmpty {
            specs = JSONWalk.dict(feed["videoSpecUrls"]).values.map { JSONWalk.dict($0) }
        }
        var options: [MediaOption] = []
        var watermarked: [MediaOption] = []
        var seen = Set<String>()
        for spec in specs.sorted(by: { (JSONWalk.int($0["height"]) ?? 0) > (JSONWalk.int($1["height"]) ?? 0) }) {
            guard let s = JSONWalk.str(spec["url"]) ?? JSONWalk.str(spec["videoUrl"]),
                  let u = URL(string: s.hasPrefix("http://") ? "https://" + s.dropFirst(7) : s) else { continue }
            let key = u.path
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let h = JSONWalk.int(spec["height"]) ?? 0
            let clean = JSONWalk.int(spec["haveWatermark"]) == 0
            let option = MediaOption(label: h > 0 ? "\(h)P · MP4\(clean ? " 无水印" : " 带水印")" : "MP4\(clean ? " 无水印" : " 带水印")",
                                     kind: .video, url: u, audioURL: nil, fileExtension: "mp4",
                                     sizeHint: JSONWalk.int(spec["size"]))
            if clean { options.append(option) } else { watermarked.append(option) }
        }
        // No clean tier: fall back to the watermarked
        // stream (labeled) instead of failing.
        if options.isEmpty { options = watermarked }
        guard !options.isEmpty else { throw MediaResolveError.notFound("微视解析失败：未找到可下载的视频档") }
        let title = JSONWalk.str(feed["feedDesc"]) ?? "微视作品"
        let author = JSONWalk.str(JSONWalk.dict(feed["poster"])["nick"]) ?? ""
        return ResolvedMedia(platform: .weishi, title: title, author: author, options: options,
                             headers: ParserRulesStore.shared.headers("weishi", fallback: ["Referer": "https://h5.weishi.qq.com/"]))
    }


    // MARK: TikTok

    /// TikTok local parse (1.4.32): the web page's
    /// embedded universal-data JSON carries the
    /// itemStruct with watermark-free playAddr tiers
    /// (bitrateInfo) and photo-post images. The
    /// aweme feed API is the fallback when the page
    /// ships no item data (region/login walls).
    /// Browser login cookies are reused when present.
    /// Endpoints, hosts and markers ride
    /// parser-rules.json ("tiktok" section).
    private static func resolveTikTok(_ url: URL) async throws -> ResolvedMedia {
        let store = ParserRulesStore.shared
        var landing = url
        let host = (url.host ?? "").lowercased()
        if host == "vm.tiktok.com" || host == "vt.tiktok.com" || url.path.hasPrefix("/t/") {
            landing = (try? await MediaHTTP.expand(url)) ?? url
        }
        let awemeId = tiktokAwemeId(landing)
        var pageHeaders = store.headers("tiktok", fallback: ["Referer": "https://www.tiktok.com/"])
        let cookies = await MediaHTTP.browserCookies(
            for: store.cookieDomain("tiktok", fallback: "tiktok.com"))
        if !cookies.isEmpty { pageHeaders["Cookie"] = MediaHTTP.cookieHeader(cookies) }
        // TikTok's CDN checks UA/cookie consistency
        // with the page fetch; downloads carry the
        // same header set.
        var downloadHeaders = pageHeaders
        downloadHeaders["User-Agent"] = MediaHTTP.desktopUA

        // Route 1: video/photo page embedded JSON.
        // Photo posts embed their itemStruct on the
        // /video/<id> page too (the /photo/ page ships
        // no video-detail scope) — always fetch the
        // video page shape. Locally verified 1.4.32.
        let pageURL: URL
        if let awemeId {
            pageURL = store.endpointURL("tiktok", "videoPage",
                                        fallback: "https://www.tiktok.com/video/{id}",
                                        replacing: ["id": awemeId])
        } else {
            pageURL = landing
        }
        if let htmlData = try? await MediaHTTP.get(pageURL, headers: pageHeaders) {
            let html = String(decoding: htmlData, as: UTF8.self)
            if let media = tiktokMediaFromPage(html, awemeId: awemeId, headers: downloadHeaders) {
                FluxLog.write("tiktok resolved via page id=\(awemeId ?? "-") options=\(media.options.count)")
                return media
            }
            if tiktokLooksBlocked(html) {
                throw MediaResolveError.needsLogin("TikTok 当前网络不可用或需登录：可在浏览器打开 TikTok 登录后重试")
            }
        }
        // Route 2: aweme feed API by id.
        guard let awemeId else {
            throw MediaResolveError.unsupported("无法识别的 TikTok 链接：请粘贴作品分享链接")
        }
        let api = store.endpointURL("tiktok", "awemeFeed",
                                    fallback: "https://api16-normal-c-useast1a.tiktokv.com/aweme/v1/feed/?aweme_id={id}&aid={aid}&version_code=290100&device_platform=web",
                                    replacing: ["id": awemeId,
                                                "aid": store.param("tiktok", "aid", fallback: "1988")])
        let json = try await MediaHTTP.getJSON(api, headers: pageHeaders)
        if let media = tiktokMediaFromAweme(json, headers: downloadHeaders) {
            FluxLog.write("tiktok resolved via api id=\(awemeId) options=\(media.options.count)")
            return media
        }
        throw MediaResolveError.notFound("TikTok 解析失败：未找到可下载的媒体（可能被风控或需登录）")
    }

    private static func tiktokAwemeId(_ url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        for (i, part) in parts.enumerated() where (part == "video" || part == "photo") && i + 1 < parts.count {
            let id = parts[i + 1]
            if !id.isEmpty, id.allSatisfy(\.isNumber) { return id }
        }
        // Bare numeric tail (redirect remnants).
        if let last = parts.last, last.count >= 15, last.allSatisfy(\.isNumber) { return last }
        return nil
    }

    private static func tiktokLooksBlocked(_ html: String) -> Bool {
        html.contains("verifyFp") && !html.contains("itemStruct")
            || html.contains("not available in your region")
            || html.contains("Please log in")
    }

    /// Parses __UNIVERSAL_DATA_FOR_REHYDRATION__
    /// (fallback SIGI_STATE) into a ResolvedMedia.
    private static func tiktokMediaFromPage(_ html: String, awemeId: String?, headers: [String: String]) -> ResolvedMedia? {
        let markers = ParserRulesStore.shared.markers(
            "tiktok", fallback: ["__UNIVERSAL_DATA_FOR_REHYDRATION__", "SIGI_STATE"])
        var item: [String: Any]?
        for marker in markers {
            guard let root = JSONWalk.extractObject(from: html, marker: marker) else { continue }
            let structs = JSONWalk.deepCollect(root, key: "itemStruct")
                .map { JSONWalk.dict($0["itemStruct"]) }
                .filter { !$0.isEmpty }
            item = structs.first(where: { JSONWalk.str($0["id"]) == awemeId }) ?? structs.first
            if item != nil { break }
        }
        guard let item else { return nil }
        return tiktokMedia(fromItemStruct: item, headers: headers)
    }

    private static func tiktokMedia(fromItemStruct item: [String: Any], headers: [String: String]) -> ResolvedMedia? {
        let title = JSONWalk.str(item["desc"]) ?? "TikTok 作品"
        let author = JSONWalk.str(JSONWalk.dict(item["author"])["nickname"])
            ?? JSONWalk.str(JSONWalk.dict(item["author"])["uniqueId"]) ?? ""
        // Photo post: image set (+ soundtrack).
        let imagePost = JSONWalk.dict(item["imagePost"])
        let images = JSONWalk.arr(imagePost["images"]).map { JSONWalk.dict($0) }
        if !images.isEmpty {
            var options: [MediaOption] = []
            for (i, image) in images.enumerated() {
                let urls = JSONWalk.arr(JSONWalk.dict(image["imageURL"])["urlList"])
                    .compactMap { JSONWalk.str($0) }
                guard let s = urls.first(where: { $0.hasPrefix("https://") }) ?? urls.first,
                      let u = URL(string: s) else { continue }
                options.append(MediaOption(label: "原图 \(i + 1)", kind: .image, url: u,
                                           audioURL: nil, fileExtension: "jpg", sizeHint: nil,
                                           previewURL: u))
            }
            if let music = JSONWalk.str(JSONWalk.dict(item["music"])["playUrl"]),
               let u = URL(string: music) {
                options.append(MediaOption(label: "配乐 · MP3", kind: .audio, url: u,
                                           audioURL: nil, fileExtension: "mp3", sizeHint: nil))
            }
            guard !options.isEmpty else { return nil }
            return ResolvedMedia(platform: .tiktok, title: title, author: author,
                                 options: options, headers: headers,
                                 multiItem: options.count > 1)
        }

        // Video: bitrateInfo tiers are watermark-free
        // playAddr streams; downloadAddr (watermarked)
        // is only a last resort.
        let video = JSONWalk.dict(item["video"])
        var options: [MediaOption] = []
        var seen = Set<String>()
        let tiers = JSONWalk.arr(video["bitrateInfo"]).map { JSONWalk.dict($0) }
            .sorted { (JSONWalk.int($0["Bitrate"]) ?? 0) > (JSONWalk.int($1["Bitrate"]) ?? 0) }
        for tier in tiers {
            let play = JSONWalk.dict(tier["PlayAddr"])
            let urls = JSONWalk.arr(play["UrlList"]).compactMap { JSONWalk.str($0) }
            guard let s = urls.first(where: { $0.hasPrefix("https://") }) ?? urls.first,
                  let u = URL(string: s), !seen.contains(u.path) else { continue }
            seen.insert(u.path)
            let h = JSONWalk.int(play["Height"]) ?? JSONWalk.int(video["height"]) ?? 0
            options.append(MediaOption(label: h > 0 ? "\(h)P · MP4 无水印" : "MP4 无水印",
                                       kind: .video, url: u, audioURL: nil,
                                       fileExtension: "mp4",
                                       sizeHint: JSONWalk.int(play["DataSize"])))
        }
        if options.isEmpty, let s = JSONWalk.str(video["playAddr"]), let u = URL(string: s) {
            let h = JSONWalk.int(video["height"]) ?? 0
            options.append(MediaOption(label: h > 0 ? "\(h)P · MP4 无水印" : "MP4 无水印",
                                       kind: .video, url: u, audioURL: nil,
                                       fileExtension: "mp4",
                                       sizeHint: JSONWalk.int(video["size"])))
        }
        if options.isEmpty, let s = JSONWalk.str(video["downloadAddr"]), let u = URL(string: s) {
            options.append(MediaOption(label: "MP4 带水印", kind: .video, url: u,
                                       audioURL: nil, fileExtension: "mp4", sizeHint: nil))
        }
        guard !options.isEmpty else { return nil }
        return ResolvedMedia(platform: .tiktok, title: title, author: author,
                             options: options, headers: headers)
    }

    /// aweme/v1/feed fallback shape.
    private static func tiktokMediaFromAweme(_ json: Any, headers: [String: String]) -> ResolvedMedia? {
        let aweme = JSONWalk.arr(JSONWalk.dict(json)["aweme_list"]).map { JSONWalk.dict($0) }.first ?? [:]
        guard !aweme.isEmpty else { return nil }
        let title = JSONWalk.str(aweme["desc"]) ?? "TikTok 作品"
        let author = JSONWalk.str(JSONWalk.dict(aweme["author"])["nickname"]) ?? ""
        let video = JSONWalk.dict(aweme["video"])
        var options: [MediaOption] = []
        var seen = Set<String>()
        let tiers = JSONWalk.arr(video["bit_rate"]).map { JSONWalk.dict($0) }
            .sorted { (JSONWalk.int($0["bit_rate"]) ?? 0) > (JSONWalk.int($1["bit_rate"]) ?? 0) }
        for tier in tiers {
            let play = JSONWalk.dict(tier["play_addr"])
            let urls = JSONWalk.arr(play["url_list"]).compactMap { JSONWalk.str($0) }
            guard let s = urls.first(where: { $0.hasPrefix("https://") }) ?? urls.first,
                  let u = URL(string: s), !seen.contains(u.path) else { continue }
            seen.insert(u.path)
            let h = JSONWalk.int(play["height"]) ?? 0
            options.append(MediaOption(label: h > 0 ? "\(h)P · MP4 无水印" : "MP4 无水印",
                                       kind: .video, url: u, audioURL: nil,
                                       fileExtension: "mp4",
                                       sizeHint: JSONWalk.int(play["data_size"])))
        }
        if options.isEmpty {
            let play = JSONWalk.dict(video["play_addr"])
            let urls = JSONWalk.arr(play["url_list"]).compactMap { JSONWalk.str($0) }
            if let s = urls.first, let u = URL(string: s) {
                options.append(MediaOption(label: "MP4 无水印", kind: .video, url: u,
                                           audioURL: nil, fileExtension: "mp4", sizeHint: nil))
            }
        }
        // Photo post via API: images[].url_list.
        if options.isEmpty {
            let images = JSONWalk.arr(aweme["images"]).map { JSONWalk.dict($0) }
            for (i, image) in images.enumerated() {
                let urls = JSONWalk.arr(image["url_list"]).compactMap { JSONWalk.str($0) }
                guard let s = urls.first, let u = URL(string: s) else { continue }
                options.append(MediaOption(label: "原图 \(i + 1)", kind: .image, url: u,
                                           audioURL: nil, fileExtension: "jpg",
                                           sizeHint: nil, previewURL: u))
            }
            if !options.isEmpty {
                return ResolvedMedia(platform: .tiktok, title: title, author: author,
                                     options: options, headers: headers, multiItem: options.count > 1)
            }
        }
        guard !options.isEmpty else { return nil }
        return ResolvedMedia(platform: .tiktok, title: title, author: author,
                             options: options, headers: headers)
    }

    // MARK: WeChat Channels （视频号）

    /// Two-step local parse (study 2026-12-21):
    /// Yuanbao `get_parse_result` (browser login
    /// cookies) trades the sph share link for a
    /// paired token+eid, then `get_feed_info`
    /// returns the signed CDN URL and the ISAAC64
    /// decode key. No third-party parse service;
    /// the user's own Yuanbao login is the only
    /// credential source. Endpoints, headers and
    /// field names ride parser-rules.json.
    private static func resolveWechatChannels(_ url: URL) async throws -> ResolvedMedia {
        let store = ParserRulesStore.shared
        var token = queryValue(url, "token")
        var eid = queryValue(url, "eid")
        if token == nil || eid == nil {
            guard let share = channelsShareURL(url) else {
                throw MediaResolveError.unsupported("无法识别的视频号链接：请在微信里点「… → 复制链接」后粘贴")
            }
            (token, eid) = try await channelsParseStep(share)
        }
        guard let token, let eid else {
            throw MediaResolveError.notFound("视频号解析失败：未取得播放凭证")
        }
        return try await channelsFeedStep(token: token, eid: eid)
    }

    private static func queryValue(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == name })?.value
    }

    /// Canonical sph share URL from any Channels
    /// link shape (short link, preview page, bare
    /// id in the path).
    private static func channelsShareURL(_ url: URL) -> URL? {
        let store = ParserRulesStore.shared
        var id = queryValue(url, "id")
        if id == nil {
            let parts = url.pathComponents.filter { $0 != "/" }
            if let sph = parts.firstIndex(of: "sph"), sph + 1 < parts.count {
                id = parts[sph + 1]
            }
        }
        guard let id, !id.isEmpty else { return nil }
        return store.endpointURL("wechatChannels", "shareURL",
                                 fallback: "https://weixin.qq.com/sph/{id}",
                                 replacing: ["id": id])
    }

    /// Step 1: Yuanbao trades the share link for
    /// playable credentials. Tries the browser's
    /// cookies as-is first (a visitor session may
    /// pass); an auth refusal becomes needsLogin so
    /// the UI can open Yuanbao for a real login.
    private static func channelsParseStep(_ share: URL) async throws -> (String, String) {
        let store = ParserRulesStore.shared
        let cookies = await MediaHTTP.browserCookies(
            for: store.cookieDomain("wechatChannels", fallback: "tencent.com"))
        var headers = store.headers("wechatChannels", fallback: [
            "Origin": "https://yuanbao.tencent.com",
            "Referer": "https://yuanbao.tencent.com/chat/naQivTmsDa/",
            "x-language": "zh-CN",
            "x-platform": "mac",
            "x-source": "web",
            "x-webversion": "2.69.0",
        ])
        if !cookies.isEmpty {
            headers["Cookie"] = MediaHTTP.cookieHeader(cookies)
        }
        let body: [String: Any] = [
            "type": store.param("wechatChannels", "parseType", fallback: "video_channel_url"),
            "url": share.absoluteString,
            "scene": Int(store.param("wechatChannels", "parseScene", fallback: "1")) ?? 1,
        ]
        let endpoint = store.endpointURL("wechatChannels", "parseResult",
                                         fallback: "https://yuanbao.tencent.com/api/weixin/get_parse_result")
        let json: Any
        do {
            json = try await MediaHTTP.postJSON(endpoint, body: body, headers: headers)
        } catch let error as MediaResolveError {
            if case .network(let message) = error,
               message.contains("401") || message.contains("403") {
                throw MediaResolveError.needsLogin("视频号解析需元宝登录：已打开浏览器，登录元宝后回来点重试（建议用小号）")
            }
            throw error
        }
        let data = JSONWalk.dict(JSONWalk.dict(json)["data"])
        let playable = JSONWalk.str(data["playable_url"]) ?? JSONWalk.str(data["playableUrl"])
            ?? JSONWalk.deepFind(json, keys: ["playable_url", "playableUrl"])
        if let playable, let playableURL = URL(string: playable),
           let token = queryValue(playableURL, "token"),
           let eid = queryValue(playableURL, "eid") {
            return (token, eid)
        }
        if cookies["hy_token"] == nil {
            throw MediaResolveError.needsLogin("视频号解析需元宝登录：已打开浏览器，登录元宝后回来点重试（建议用小号）")
        }
        throw MediaResolveError.notFound("视频号解析失败：元宝未返回播放凭证（内容可能已删除、不可见或作者关闭了外链分享）")
    }

    /// Step 2: feed info carries the signed CDN
    /// URL(s), metadata and the decode key. The
    /// URL's signature parameters must ride along
    /// untouched or the CDN answers 400.
    private static func channelsFeedStep(token: String, eid: String) async throws -> ResolvedMedia {
        let store = ParserRulesStore.shared
        let rid = "\(String(Int64(Date().timeIntervalSince1970 * 1000), radix: 16))-\(String(UInt64.random(in: 0...UInt64.max), radix: 16))"
        let endpoint = store.endpointURL(
            "wechatChannels", "feedInfo",
            fallback: "https://channels.weixin.qq.com/finder-preview/api/feed/get_feed_info?_rid={rid}&_pageUrl=https%3A%2F%2Fchannels.weixin.qq.com%2Ffinder-preview%2Fpages%2Ffeed",
            replacing: ["rid": rid])
        let referer = store.param("wechatChannels", "feedReferer",
                                  fallback: "https://channels.weixin.qq.com/finder-preview/pages/feed?entry_card_type=48&comment_scene=39&appid=0&token={token}&entry_scene=0&eid={eid}")
            .replacingOccurrences(of: "{token}", with: token)
            .replacingOccurrences(of: "{eid}", with: eid)
        let headers = [
            "Origin": "https://channels.weixin.qq.com",
            "Referer": referer,
        ]
        let body: [String: Any] = [
            "baseReq": ["generalToken": token],
            "exportId": eid,
        ]
        let json = try await MediaHTTP.postJSON(endpoint, body: body, headers: headers)
        let root = JSONWalk.dict(json)
        let data = JSONWalk.dict(root["data"])
        var feed = JSONWalk.dict(data["feedInfo"])
        if feed.isEmpty {
            feed = JSONWalk.deepCollect(json, key: "feedInfo").first.map { JSONWalk.dict($0["feedInfo"]) } ?? [:]
        }
        guard !feed.isEmpty else {
            throw MediaResolveError.notFound("视频号解析失败：内容不可见（可能已删除、私密、需付费或凭证已过期，请重试）")
        }
        let decodeKey = channelsDecodeKey(in: feed, data: data)
        let cover = JSONWalk.str(feed["coverUrl"]).flatMap(URL.init(string:))
        var options: [MediaOption] = []
        func addOption(_ info: [String: Any], codec: String) {
            guard let s = JSONWalk.str(info["videoUrl"]) ?? JSONWalk.str(info["url"]),
                  let u = URL(string: s) else { return }
            let h = JSONWalk.int(info["height"]) ?? JSONWalk.int(info["videoHeight"]) ?? 0
            options.append(MediaOption(
                label: h > 0 ? "\(h)P · MP4（\(codec)）" : "MP4（\(codec)）",
                kind: .video, url: u, audioURL: nil, fileExtension: "mp4",
                sizeHint: JSONWalk.int(info["fileSize"]) ?? JSONWalk.int(info["videoSize"]),
                previewURL: cover, decodeKey: decodeKey, singleStream: true))
        }
        addOption(JSONWalk.dict(feed["h264VideoInfo"]), codec: "H.264")
        addOption(JSONWalk.dict(feed["h265VideoInfo"]), codec: "H.265")
        if options.isEmpty {
            addOption(feed, codec: "H.264")
        }
        guard !options.isEmpty else {
            throw MediaResolveError.notFound("视频号解析失败：未返回播放地址（直播/付费/会员内容不支持）")
        }
        let titleKeys = store.rule(for: "wechatChannels")?.titleKeys ?? ["description", "title", "desc"]
        let title = titleKeys.lazy.compactMap { JSONWalk.str(feed[$0]) }.first ?? "视频号作品"
        let authorInfo = JSONWalk.dict(data["authorInfo"])
        let authorKeys = store.rule(for: "wechatChannels")?.authorKeys ?? ["nickname", "nickName", "author"]
        let author = authorKeys.lazy.compactMap { JSONWalk.str(authorInfo[$0]) ?? JSONWalk.str(feed[$0]) }.first ?? ""
        FluxLog.write("wechatChannels resolved: options=\(options.count) decodeKey=\(decodeKey != nil && decodeKey != 0)")
        return ResolvedMedia(
            platform: .wechatChannels, title: title, author: author, options: options,
            headers: [
                "Referer": store.param("wechatChannels", "downloadReferer", fallback: "https://channels.weixin.qq.com/"),
                "User-Agent": MediaHTTP.desktopUA,
            ])
    }

    /// The ISAAC64 seed rides the feed payload
    /// (field name varies by surface; the rule
    /// table lists candidates). Values may arrive
    /// as JSON numbers or decimal strings.
    private static func channelsDecodeKey(in feed: [String: Any], data: [String: Any]) -> UInt64? {
        let names = ParserRulesStore.shared
            .param("wechatChannels", "decodeKeyNames", fallback: "decodeKey,decode_key,encKey")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        for container in [feed, data] {
            for name in names {
                if let key = uint64Value(container[name]) { return key }
            }
        }
        // Nested media dicts carry it on some surfaces.
        for dict in JSONWalk.deepCollect(feed, key: names.first ?? "decodeKey") {
            for name in names {
                if let key = uint64Value(dict[name]) { return key }
            }
        }
        return nil
    }

    private static func uint64Value(_ value: Any?) -> UInt64? {
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            if let v = UInt64(trimmed) { return v }
            if trimmed.hasPrefix("0x"), let v = UInt64(trimmed.dropFirst(2), radix: 16) { return v }
            return nil
        }
        if let n = value as? NSNumber { return n.uint64Value }
        return nil
    }
}

// MARK: - WeChat Channels file restore (ISAAC64)

/// Channels encrypts the first 128 KiB of some
/// MP4s with an ISAAC64 keystream seeded by the
/// per-video decodeKey; the rest is plaintext.
/// Restore = XOR the head with the keystream,
/// then prove the result is a well-formed MP4
/// (ftyp head + top-level atom sizes summing to
/// the file size). A failed proof keeps the
/// original file and reports failure — never a
/// fake success. Algorithm ported from the
/// public wx_channels_download Go reference.
enum ChannelsDecrypt {
    static let encryptedLimit = 131072

    static func isMP4(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return false }
        return head[4..<8] == Data("ftyp".utf8)
    }

    /// Top-level MP4 atoms must tile the file
    /// exactly (a size-0 atom runs to EOF).
    static func atomsTileFile(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size >= 8 else { return false }
        var offset: UInt64 = 0
        while offset < size {
            guard size - offset >= 8 else { return false }
            do { try handle.seek(toOffset: offset) } catch { return false }
            guard let head = try? handle.read(upToCount: 8), head.count == 8 else { return false }
            var atomSize = UInt64(head[0]) << 24 | UInt64(head[1]) << 16 | UInt64(head[2]) << 8 | UInt64(head[3])
            if atomSize == 1 {
                guard size - offset >= 16,
                      let ext = try? handle.read(upToCount: 8), ext.count == 8 else { return false }
                atomSize = ext.reduce(0) { ($0 << 8) | UInt64($1) }
                guard atomSize >= 16 else { return false }
            } else if atomSize == 0 {
                return true // extends to EOF
            } else if atomSize < 8 {
                return false
            }
            offset += atomSize
        }
        return offset == size
    }

    /// XORs the encrypted head back to plaintext
    /// in place and verifies the MP4 structure.
    /// Returns false (file restored untouched is
    /// NOT guaranteed — the head is rewritten only
    /// after the keystream is fully generated, and
    /// a failed verify re-XORs it back) so callers
    /// can keep the original bytes.
    static func restore(_ file: URL, key: UInt64) -> Bool {
        guard key != 0, let handle = try? FileHandle(forUpdating: file) else { return false }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let count = Int(min(UInt64(encryptedLimit), fileSize))
        guard count > 0 else { return false }
        do { try handle.seek(toOffset: 0) } catch { return false }
        guard var head = try? handle.read(upToCount: count), head.count == count else { return false }
        let original = head
        let keystream = Isaac64.keystream(key: key, count: count)
        for i in 0..<count { head[i] ^= keystream[i] }
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: head)
            try handle.synchronize()
        } catch { return false }
        if isMP4(file) && atomsTileFile(file) { return true }
        // Proof failed: put the original bytes back
        // so the kept file is exactly what arrived.
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: original)
            try handle.synchronize()
        } catch {}
        return false
    }
}

/// ISAAC64 (Jenkins) seeded the Channels way:
/// seed[0] = decodeKey, rest zero; output words
/// taken big-endian, result block consumed from
/// index 255 down.
struct Isaac64 {
    private var randCnt = 255
    private var seed = [UInt64](repeating: 0, count: 256)
    private var mm = [UInt64](repeating: 0, count: 256)
    private var aa: UInt64 = 0
    private var bb: UInt64 = 0
    private var cc: UInt64 = 0

    init(key: UInt64) {
        let golden: UInt64 = 0x9e3779b97f4a7c13
        var s = [UInt64](repeating: golden, count: 8)
        seed[0] = key
        for _ in 0..<4 { s = Self.mix(s) }
        func fill(_ src: [UInt64]) {
            for i in stride(from: 0, to: 256, by: 8) {
                for j in 0..<8 { s[j] = s[j] &+ src[i + j] }
                s = Self.mix(s)
                for j in 0..<8 { mm[i + j] = s[j] }
            }
        }
        fill(seed)
        fill(mm)
        isaac()
    }

    private static func mix(_ s: [UInt64]) -> [UInt64] {
        var a = s[0], b = s[1], c = s[2], d = s[3], e = s[4], f = s[5], g = s[6], h = s[7]
        a = a &- e; f ^= h >> 9; h = h &+ a
        b = b &- f; g ^= a << 9; a = a &+ b
        c = c &- g; h ^= b >> 23; b = b &+ c
        d = d &- h; a ^= c << 15; c = c &+ d
        e = e &- a; b ^= d >> 14; d = d &+ e
        f = f &- b; c ^= e << 20; e = e &+ f
        g = g &- c; d ^= f >> 17; f = f &+ g
        h = h &- d; e ^= g << 14; g = g &+ h
        return [a, b, c, d, e, f, g, h]
    }

    private mutating func isaac() {
        cc = cc &+ 1
        bb = bb &+ cc
        for i in 0..<256 {
            switch i % 4 {
            case 0: aa = ~(aa ^ (aa << 21))
            case 1: aa ^= aa >> 5
            case 2: aa ^= aa << 12
            default: aa ^= aa >> 33
            }
            aa = aa &+ mm[(i + 128) % 256]
            let x = mm[i]
            let y = mm[Int((x >> 3) % 256)] &+ aa &+ bb
            mm[i] = y
            bb = mm[Int((y >> 11) % 256)] &+ x
            seed[i] = bb
        }
    }

    mutating func next() -> UInt64 {
        let result = seed[randCnt]
        if randCnt == 0 {
            isaac()
            randCnt = 255
        } else {
            randCnt -= 1
        }
        return result
    }

    static func keystream(key: UInt64, count: Int) -> [UInt8] {
        var generator = Isaac64(key: key)
        var out = [UInt8]()
        out.reserveCapacity(count)
        while out.count < count {
            let word = generator.next()
            for shift in stride(from: 56, through: 0, by: -8) {
                if out.count >= count { break }
                out.append(UInt8((word >> shift) & 0xff))
            }
        }
        return out
    }
}

// MARK: - MP4 → GIF conversion (X animated_gif, 1.4.13)

enum GifConverter {
    /// True when the file starts with the GIF magic
    /// bytes ("GIF8") — used to verify conversion
    /// output and to spot .gif-named MP4 leftovers.
    static func isGIFFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4)) ?? nil
        return head == Data("GIF8".utf8)
    }

    /// Converts a downloaded X GIF (served as MP4) into
    /// a real animated GIF: frames sampled at up to
    /// 15 fps, width capped at 480, frame count capped
    /// so a long clip cannot balloon the file.
    ///
    /// Root cause of the on-device failures through
    /// 1.4.15: GIF downloads land as MP4 bytes in a
    /// .gif-named file, and AVFoundation picks the
    /// asset parser from the URL extension — a .gif
    /// file is never opened as video, so duration,
    /// tracks and every frame request fail before the
    /// tolerant extraction added in 1.4.14 can help.
    /// The input is therefore handed over under a
    /// .mp4 name, and
    /// frames are pulled sequentially with
    /// AVAssetReader — no seeking, per-frame delays
    /// from real presentation timestamps. The image
    /// generator stays as a fallback, and the output
    /// is verified as a multi-frame GIF.
    static func convert(video: URL, to gif: URL) async throws {
        let work = try normalizedVideoURL(for: video)
        defer {
            if work != video { try? FileManager.default.removeItem(at: work) }
        }
        let asset = AVURLAsset(url: work)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            FluxLog.write("gif convert failed stage=track file=\(video.lastPathComponent)")
            throw MediaResolveError.network("GIF 转换失败：无法读取视频轨道")
        }
        var seconds = CMTimeGetSeconds(try await asset.load(.duration))
        if !seconds.isFinite || seconds <= 0 {
            seconds = CMTimeGetSeconds(try await track.load(.timeRange).duration)
        }
        guard seconds.isFinite, seconds > 0 else {
            FluxLog.write("gif convert failed stage=duration file=\(video.lastPathComponent)")
            throw MediaResolveError.network("GIF 转换失败：无法读取视频时长")
        }
        var fps = 12.0
        let rate = try await track.load(.nominalFrameRate)
        if rate > 0 { fps = min(max(Double(rate), 5), 15) }
        // Sampling interval keeps the frame count at
        // or under the cap even for longer clips.
        let interval = max(1.0 / fps, seconds / 240.0)
        let transform = try await track.load(.preferredTransform)
        FluxLog.write("gif convert start: file=\(video.lastPathComponent) duration=\(String(format: "%.2f", seconds)) fps=\(String(format: "%.1f", fps))")

        var frames: [TimedFrame] = []
        do {
            frames = try readFrames(asset: asset, track: track, interval: interval, transform: transform)
        } catch {
            FluxLog.write("gif reader error: \(error.localizedDescription), generator fallback")
        }
        if frames.count < 2 {
            FluxLog.write("gif reader frames=\(frames.count), generator fallback")
            frames = await generatedFrames(asset: asset, seconds: seconds, interval: interval)
        }
        guard frames.count >= 2 else {
            FluxLog.write("gif convert failed stage=frames file=\(video.lastPathComponent)")
            throw MediaResolveError.network("GIF 转换失败：无法抽取画面帧")
        }
        FluxLog.write("gif frames ready: \(frames.count)")

        try? FileManager.default.removeItem(at: gif)
        guard let destination = CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else {
            throw MediaResolveError.network("GIF 转换失败：无法创建文件")
        }
        let gifProperties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0],
        ]
        CGImageDestinationSetProperties(destination, gifProperties as CFDictionary)
        for (index, frame) in frames.enumerated() {
            // Delay until the next frame's timestamp;
            // the last frame holds for one interval.
            let next = index + 1 < frames.count ? frames[index + 1].time : frame.time + interval
            let delay = min(max(next - frame.time, 0.02), 1.0)
            let frameProperties: [String: Any] = [
                kCGImagePropertyGIFDictionary as String: [
                    kCGImagePropertyGIFDelayTime as String: delay,
                    kCGImagePropertyGIFUnclampedDelayTime as String: delay,
                ],
            ]
            CGImageDestinationAddImage(destination, frame.image, frameProperties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination), isGIFFile(gif), gifFrameCount(gif) >= 2 else {
            FluxLog.write("gif convert failed stage=write file=\(video.lastPathComponent)")
            throw MediaResolveError.network("GIF 转换失败：写出失败")
        }
    }

    /// AVFoundation decides how to parse an asset from
    /// the URL extension, so MP4 bytes under a .gif
    /// name cannot be opened as video. Returns the
    /// file itself when it already carries a video
    /// extension, otherwise a temporary .mp4 copy
    /// (hard link when possible — GIF clips are
    /// small, a copy is cheap either way).
    private static func normalizedVideoURL(for video: URL) throws -> URL {
        let ext = video.pathExtension.lowercased()
        if ["mp4", "mov", "m4v"].contains(ext) { return video }
        let copy = FileManager.default.temporaryDirectory
            .appending(path: "fluxgo-gif-src-\(UUID().uuidString).mp4")
        do {
            try FileManager.default.linkItem(at: video, to: copy)
        } catch {
            try FileManager.default.copyItem(at: video, to: copy)
        }
        return copy
    }

    private struct TimedFrame {
        var image: CGImage
        var time: Double
    }

    /// Sequential decode with AVAssetReader: every
    /// sample buffer is visited in presentation order
    /// and kept when its timestamp reaches the next
    /// sampling point. No seeking, so short clips
    /// with sparse keyframes cannot miss frames.
    private static func readFrames(asset: AVAsset, track: AVAssetTrack, interval: Double, transform: CGAffineTransform) throws -> [TimedFrame] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw MediaResolveError.network("GIF 转换失败：无法读取视频帧")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw MediaResolveError.network("GIF 转换失败：\(reader.error?.localizedDescription ?? "读取失败")")
        }
        var frames: [TimedFrame] = []
        // Nearest-slot sampling: each frame maps to
        // the sampling slot nearest its timestamp and
        // the first frame per slot is kept. Comparing
        // accumulated Double timestamps instead would
        // drift (0.2 + 0.1 > 0.3 in binary floating
        // point) and silently drop frames; slot
        // rounding is immune, and jittered source
        // timestamps (X GIFs alternate 60/70 ms) still
        // land one frame per slot.
        var origin: Double?
        var lastSlot = -1
        while let buffer = output.copyNextSampleBuffer() {
            let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
            guard pts.isFinite, frames.count < 240 else { continue }
            let t0 = origin ?? pts
            origin = t0
            let slot = Int(((pts - t0) / interval).rounded())
            guard slot > lastSlot,
                  let pixelBuffer = CMSampleBufferGetImageBuffer(buffer),
                  let image = orientedImage(from: pixelBuffer, transform: transform) else { continue }
            frames.append(TimedFrame(image: downscaled(image, maxWidth: 480), time: pts))
            lastSlot = slot
        }
        if reader.status == .failed {
            FluxLog.write("gif reader failed: \(reader.error?.localizedDescription ?? "unknown") frames=\(frames.count)")
        }
        return frames
    }

    /// Fallback extraction via AVAssetImageGenerator
    /// with tolerant timestamps, used only when the
    /// sequential reader yields too few frames.
    private static func generatedFrames(asset: AVAsset, seconds: Double, interval: Double) async -> [TimedFrame] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        let tolerance = CMTime(seconds: interval / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var frames: [TimedFrame] = []
        var t = 0.0
        while t < seconds, frames.count < 240 {
            let time = CMTime(seconds: min(t, max(0, seconds - interval / 2)), preferredTimescale: 600)
            if let image = try? await generator.image(at: time).image {
                frames.append(TimedFrame(image: image, time: t))
            }
            t += interval
        }
        return frames
    }

    private static func orientedImage(from pixelBuffer: CVPixelBuffer, transform: CGAffineTransform) -> CGImage? {
        var out: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &out)
        guard let image = out else { return nil }
        guard transform != .identity else { return image }
        let ci = CIImage(cgImage: image).transformed(by: transform)
        return CIContext().createCGImage(ci, from: ci.extent) ?? image
    }

    private static func downscaled(_ image: CGImage, maxWidth: Int) -> CGImage {
        guard image.width > maxWidth else { return image }
        let scale = Double(maxWidth) / Double(image.width)
        let height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: maxWidth, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: maxWidth, height: height))
        return context.makeImage() ?? image
    }

    private static func gifFrameCount(_ url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
        return CGImageSourceGetCount(source)
    }
}

// MARK: - DASH merge

enum DashMerger {
    /// Passthrough-muxes a downloaded video track with
    /// its audio track into one MP4 (Bilibili / YouTube
    /// DASH). Returns the merged file URL.
    static func merge(video: URL, audio: URL, output: URL) async throws {
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        let composition = AVMutableComposition()
        guard let vTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
              let aTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
            throw MediaResolveError.network("音视频合并失败：轨道缺失")
        }
        let duration = try await videoAsset.load(.duration)
        guard let cv = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MediaResolveError.network("音视频合并失败")
        }
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: vTrack, at: .zero)
        let aDuration = try await audioAsset.load(.duration)
        try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(duration, aDuration)), of: aTrack, at: .zero)
        cv.preferredTransform = try await vTrack.load(.preferredTransform)
        try? FileManager.default.removeItem(at: output)
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw MediaResolveError.network("音视频合并失败")
        }
        export.outputURL = output
        export.outputFileType = .mp4
        await export.export()
        guard export.status == .completed else {
            throw MediaResolveError.network("音视频合并失败：\(export.error?.localizedDescription ?? "未知")")
        }
    }
}
