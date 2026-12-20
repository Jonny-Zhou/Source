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
    case kuaishou, xiaohongshu, bilibili, weibo, twitter, instagram, youtube, xigua, weishi

    var label: String {
        switch self {
        case .kuaishou: return "快手"
        case .xiaohongshu: return "小红书"
        case .bilibili: return "哔哩哔哩"
        case .weibo: return "微博"
        case .twitter: return "X"
        case .instagram: return "Instagram"
        case .youtube: return "YouTube"
        case .xigua: return "西瓜视频"
        case .weishi: return "微视"
        }
    }

    static func detect(_ url: URL) -> MediaPlatform? {
        let host = (url.host ?? "").lowercased()
        // Remote rules win: a platform's host list in
        // parser-rules.json replaces the built-in list.
        for platform in MediaPlatform.allCases {
            if let hosts = ParserRulesStore.shared.hosts(platform.rawValue),
               hosts.map({ $0.lowercased() }).contains(host) {
                return platform
            }
        }
        switch host {
        case "v.kuaishou.com", "www.kuaishou.com", "kuaishou.com", "m.gifshow.com", "www.gifshow.com":
            return .kuaishou
        case "xhslink.cn", "xhslink.com", "www.xiaohongshu.com", "xiaohongshu.com":
            return .xiaohongshu
        case "b23.tv", "www.bilibili.com", "bilibili.com", "m.bilibili.com":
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

struct MediaOption: Identifiable {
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
}

struct ResolvedMedia {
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
            let session = URLSession(configuration: .ephemeral, delegate: RedirectBlocker(), delegateQueue: nil)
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
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
            throw MediaResolveError.network("请求失败（\((response as? HTTPURLResponse)?.statusCode ?? -1)）")
        }
        return data
    }

    static func getJSON(_ url: URL, ua: String = desktopUA, headers: [String: String] = [:]) async throws -> Any {
        let data = try await get(url, ua: ua, headers: headers)
        return try JSONSerialization.jsonObject(with: data)
    }

    static func postJSON(_ url: URL, body: [String: Any], ua: String = desktopUA, headers: [String: String] = [:]) async throws -> Any {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
            throw MediaResolveError.network("请求失败（\((response as? HTTPURLResponse)?.statusCode ?? -1)）")
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// Bare POST (X guest activation sends no body).
    static func post(_ url: URL, ua: String = desktopUA, headers: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
            throw MediaResolveError.network("请求失败（\((response as? HTTPURLResponse)?.statusCode ?? -1)）")
        }
        return data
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
        case .kuaishou: return try await resolveKuaishou(url)
        case .xiaohongshu: return try await resolveXiaohongshu(url)
        case .bilibili: return try await resolveBilibili(url)
        case .weibo: return try await resolveWeibo(url)
        case .twitter: return try await resolveTwitter(url)
        case .instagram: return try await resolveInstagram(url)
        case .youtube: return try await resolveYouTube(url)
        case .xigua: return try await resolveXigua(url)
        case .weishi: return try await resolveWeishi(url)
        }
    }

    // MARK: Kuaishou

    private static func resolveKuaishou(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
        let html = String(decoding: try await MediaHTTP.get(landing), as: UTF8.self)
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
        guard !options.isEmpty else { throw MediaResolveError.notFound("快手解析失败：页面未返回作品数据") }
        return ResolvedMedia(platform: .kuaishou, title: title, author: author, options: options,
                             headers: ParserRulesStore.shared.headers("kuaishou", fallback: ["Referer": "https://www.kuaishou.com/"]))
    }

    // MARK: Xiaohongshu

    private static func resolveXiaohongshu(_ url: URL) async throws -> ResolvedMedia {
        let landing = try await MediaHTTP.expand(url)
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
        let cookies = await MediaHTTP.browserCookies(for: ParserRulesStore.shared.cookieDomain("bilibili", fallback: "bilibili.com"))
        if !cookies.isEmpty { headers["Cookie"] = MediaHTTP.cookieHeader(cookies) }

        let viewBase = ParserRulesStore.shared.endpoint("bilibili", "view", fallback: "https://api.bilibili.com/x/web-interface/view")
        let view = try await MediaHTTP.getJSON(URL(string: "\(viewBase)?bvid=\(bvid)")!, headers: headers)
        let vdata = JSONWalk.dict(JSONWalk.dict(view)["data"])
        let pages = JSONWalk.arr(vdata["pages"]).map { JSONWalk.dict($0) }
        guard let page = pages.first(where: { JSONWalk.int($0["page"]) == Int64(part) }) ?? pages.first,
              let cid = JSONWalk.int(page["cid"]) else {
            throw MediaResolveError.notFound("B站解析失败：未找到分P信息")
        }
        let title = JSONWalk.str(vdata["title"]) ?? "哔哩哔哩视频"
        let author = JSONWalk.str(JSONWalk.dict(vdata["owner"])["name"]) ?? ""

        let nav = try await MediaHTTP.getJSON(ParserRulesStore.shared.endpointURL("bilibili", "nav", fallback: "https://api.bilibili.com/x/web-interface/nav"), headers: headers)
        let wbi = JSONWalk.dict(JSONWalk.dict(JSONWalk.dict(nav)["data"])["wbi_img"])
        func keyOf(_ u: String?) -> String {
            guard let u, let name = u.split(separator: "/").last else { return "" }
            return String(name.split(separator: ".").first ?? "")
        }
        let mixin = wbiMixinKey(imgKey: keyOf(JSONWalk.str(wbi["img_url"])), subKey: keyOf(JSONWalk.str(wbi["sub_url"])))
        let store = ParserRulesStore.shared
        let signed = wbiSign(["bvid": bvid, "cid": String(cid),
                              "qn": store.param("bilibili", "qn", fallback: "127"),
                              "fnval": store.param("bilibili", "fnval", fallback: "4048"),
                              "fnver": store.param("bilibili", "fnver", fallback: "0"),
                              "fourk": store.param("bilibili", "fourk", fallback: "1")], mixin: mixin)
        var comps = URLComponents(string: store.endpoint("bilibili", "playurl", fallback: "https://api.bilibili.com/x/player/wbi/playurl"))!
        comps.queryItems = signed.map { URLQueryItem(name: $0.key, value: $0.value) }
        let play = try await MediaHTTP.getJSON(comps.url!, headers: headers)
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
        let showBase = ParserRulesStore.shared.endpoint("weibo", "show", fallback: "https://weibo.com/ajax/statuses/show")
        let json = try await MediaHTTP.getJSON(URL(string: "\(showBase)?id=\(id)&isGetLongText=true")!, headers: headers)
        let status = JSONWalk.dict(json)
        let title = JSONWalk.str(status["text_raw"]) ?? "微博作品"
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

        // Channel B: private media API with browser login.
        if options.isEmpty {
            let cookies = await MediaHTTP.browserCookies(for: ParserRulesStore.shared.cookieDomain("instagram", fallback: "instagram.com"))
            guard cookies["sessionid"] != nil else {
                throw MediaResolveError.needsLogin("Instagram 需登录：在浏览器页登录 Instagram 后再解析")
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
            YTClient(name: "VISIONOS", version: "1.02", ua: "com.google.VisionPro/1.02 (Vision Pro; U; CPU OS 1_0 like Mac OS X)",
                     extra: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "1.0.0.22N301"]),
            YTClient(name: "IOS", version: "20.10.4", ua: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 17_5 like Mac OS X)",
                     extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iOS", "osVersion": "17.5.1.21F90"]),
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
                lastError = "YouTube 解析失败：\(JSONWalk.str(JSONWalk.dict(root["playabilityStatus"])["reason"]) ?? status)"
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
        throw MediaResolveError.notFound("\(lastError)（YouTube 解析为实验性，可换网络或登录后重试）")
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
        var options: [MediaOption] = []
        var seen = Set<String>()
        for spec in JSONWalk.arr(feed["videoSpecUrls"]).map({ JSONWalk.dict($0) }) {
            guard JSONWalk.int(spec["haveWatermark"]) == 0,
                  let s = JSONWalk.str(spec["url"]) ?? JSONWalk.str(spec["videoUrl"]),
                  let u = URL(string: s) else { continue }
            let key = u.path
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let h = JSONWalk.int(spec["height"]) ?? 0
            options.append(MediaOption(label: h > 0 ? "\(h)P · MP4 无水印" : "MP4 无水印", kind: .video, url: u, audioURL: nil, fileExtension: "mp4", sizeHint: nil))
        }
        guard !options.isEmpty else { throw MediaResolveError.notFound("微视解析失败：无无水印档") }
        let title = JSONWalk.str(feed["feedDesc"]) ?? "微视作品"
        let author = JSONWalk.str(JSONWalk.dict(feed["poster"])["nick"]) ?? ""
        return ResolvedMedia(platform: .weishi, title: title, author: author, options: options,
                             headers: ParserRulesStore.shared.headers("weishi", fallback: ["Referer": "https://h5.weishi.qq.com/"]))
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
    /// .mp4 name (with an out-of-band MIME hint), and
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
        let asset = AVURLAsset(url: work, options: [AVURLAssetOutOfBandMIMETypeKey: "video/mp4"])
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
