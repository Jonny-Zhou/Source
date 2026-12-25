// 美人图 — 站点抓取与解析（meirentu.club）
// 列表：首页/精选/合集/搜索同构，顺「下一页」链接分页。
// 详情：每页 3 张，顺「下一页」拼完整图集，按 URL 去重，凑满标题总张数即停。
import Foundation

struct ListPage {
    var items: [GalleryItem]
    var nextPath: String?
}

struct DetailPage {
    var title: String
    var intro: String
    var date: String
    var totalCount: Int?
    var imageURLs: [String]
    var nextPath: String?
}

enum SiteError: Error, LocalizedError {
    case badResponse(Int)
    case empty
    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "站点返回错误（\(code)）"
        case .empty: return "站点没有返回内容"
        }
    }
}

final class SiteClient {
    static let shared = SiteClient()
    let base = "https://meirentu.club"

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 25
        // 1.0.23: 列表/详情 HTML 不走 URLCache，坏响应不许跨版本残留
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept-Language": "zh-CN,zh;q=0.9",
        ]
        return URLSession(configuration: c)
    }()

    func absolute(_ pathOrURL: String) -> String {
        let s = pathOrURL.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return s }
        if s.hasPrefix("//") { return "https:" + s }
        if s.hasPrefix("/") { return base + s }
        return base + "/" + s
    }

    /// URL 编码：已有 %XX 必须原样保留。旧版 urlFragmentAllowed 会把 %
    /// 再编成 %25，搜索 /tag/%E6%9D%A8... 变双重编码，站点找不到标签
    /// 回首页，搜索结果全是无关列表（Jonny 2026-12-25 实测杨晨晨）。
    static func encodedURLString(_ urlString: String) -> String {
        var allowed = CharacterSet.urlFragmentAllowed
        allowed.insert(charactersIn: "%")
        return urlString.addingPercentEncoding(withAllowedCharacters: allowed) ?? urlString
    }

    func fetchHTML(_ pathOrURL: String) async throws -> String {
        let urlString = absolute(pathOrURL)
        let encoded = Self.encodedURLString(urlString)
        guard let url = URL(string: encoded) else { throw SiteError.empty }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue(base + "/", forHTTPHeaderField: "Referer")
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SiteError.badResponse(http.statusCode)
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(data: data, encoding: .gbkFallback) ?? ""
    }

    // MARK: - 列表

    func fetchList(path: String) async throws -> ListPage {
        let html = try await fetchHTML(path)
        let items = Self.parseList(html: html, base: base)
        if items.isEmpty { AppLog.shared.log("list empty path=\(path) html=\(html.count)") }
        return ListPage(items: items, nextPath: Self.nextPagePath(html: html))
    }

    /// 合集分组：首页导航「精品全集」下的机构链接（/group/<slug>.html）
    func fetchGroups() async -> [GroupRoute] {
        if let cached = Self.cachedGroups { return cached }
        var groups: [GroupRoute] = []
        if let html = try? await fetchHTML("/") {
            var seen = Set<String>()
            for a in Self.anchors(html: html) where a.href.contains("/group/") {
                let name = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !seen.contains(a.href) else { continue }
                seen.insert(a.href)
                groups.append(GroupRoute(name: name, path: a.href))
            }
        }
        if groups.isEmpty {
            groups = Self.fallbackGroups
        } else {
            Self.cachedGroups = groups
        }
        AppLog.shared.log("groups count=\(groups.count)")
        return groups
    }

    private static var cachedGroups: [GroupRoute]?
    private static var cachedTags: [HotTag]?

    /// 导航抓不到时的兜底分组（slug 按站点规律，秀人/模范/魅妍/美媛/爱蜜/兔几/尤物已实测）
    static let fallbackGroups: [GroupRoute] = [
        ("XiuRen秀人网", "/group/xiuren.html"), ("MFStar模范学院", "/group/mfstar.html"),
        ("MiStar魅妍社", "/group/mistar.html"), ("MyGirl美媛馆", "/group/mygirl.html"),
        ("Imiss爱蜜社", "/group/imiss.html"), ("BoLoli兔几盟", "/group/bololi.html"),
        ("YouWu尤物馆", "/group/youwu.html"), ("Uxing优星馆", "/group/uxing.html"),
        ("MiiTao蜜桃社", "/group/miitao.html"), ("FeiLin嗲囡囡", "/group/feilin.html"),
        ("WingS影私荟", "/group/wings.html"), ("Taste顽味生活", "/group/taste.html"),
        ("LeYuan星乐园", "/group/leyuan.html"), ("HuaYan花の颜", "/group/huayan.html"),
        ("DKGirl御女郎", "/group/dkgirl.html"), ("MintYe薄荷叶", "/group/mintye.html"),
        ("YouMi尤蜜荟", "/group/youmi.html"), ("Candy糖果画报", "/group/candy.html"),
        ("MTMeng模特联盟", "/group/mtmeng.html"), ("Micat猫萌榜", "/group/micat.html"),
        ("HuaYang花漾", "/group/huayang.html"), ("XingYan星颜社", "/group/xingyan.html"),
        ("XiaoYu画语界", "/group/xiaoyu.html"),
    ].map { GroupRoute(name: $0.0, path: $0.1) }

    /// 热门搜索：站点 tags.html 的全部标签（带站点字体颜色，点标签走 /tag/<词>.html）
    func hotTags() async -> [HotTag] {
        if let cached = Self.cachedTags { return cached }
        var tags: [HotTag] = []
        if let html = try? await fetchHTML("/tags.html") {
            var seen = Set<String>()
            for a in Self.anchors(html: html) where a.href.contains("/tag/") {
                let t = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty, t.count <= 12, !seen.contains(t) else { continue }
                seen.insert(t)
                tags.append(HotTag(word: t, colorHex: Self.colorHex(in: a.attrs + a.inner)))
            }
        }
        if !tags.isEmpty { Self.cachedTags = tags }
        AppLog.shared.log("hotTags count=\(tags.count) colored=\(tags.filter { $0.colorHex != nil }.count)")
        return tags
    }

    /// 从标签的 style 里取字体颜色（站点 tags 页每个标签自带 color）
    static func colorHex(in html: String) -> String? {
        if let c = firstMatch(#"color\s*:\s*(#[0-9a-fA-F]{3,8})"#, in: html) { return c }
        if let rgb = firstMatch(#"color\s*:\s*rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)"#,
                                in: html, groups: 3),
           let r = Int(rgb[0]), let g = Int(rgb[1]), let b = Int(rgb[2]) {
            return String(format: "#%02X%02X%02X", r, g, b)
        }
        return nil
    }

    /// 搜索相关性：标题/模特名含关键词才算结果。站点对不存在的标签
    /// 回首页列表（200），旧版「第一个出结果为准」把首页当搜索结果。
    static func relevantItems(_ items: [GalleryItem], keyword: String) -> [GalleryItem] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return items }
        let tokens = kw.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        return items.filter { item in
            item.title.contains(kw) || item.modelName.contains(kw)
                || tokens.contains { item.title.contains($0) }
        }
    }

    /// 搜索：候选接口逐个试，第一个出相关结果的为准并记住；
    /// 只出无关列表（回首页）的接口跳过，结果只留相关条目。
    func search(keyword: String) async throws -> ListPage {
        let q = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        var templates: [String] = []
        if let saved = UserDefaults.standard.string(forKey: "searchPathTemplateRaw"),
           saved.contains("{q}") {
            templates.append(saved.replacingOccurrences(of: "{q}", with: q))
        }
        templates += [
            "/tag/\(q).html",
            "/search/?q=\(q)", "/search?q=\(q)", "/?s=\(q)",
            "/search/\(q)/", "/so/?q=\(q)", "/search.html?q=\(q)",
            "/index.php?m=search&q=\(q)",
        ]
        var lastError: Error?
        for t in templates {
            do {
                let page = try await fetchList(path: t)
                let relevant = Self.relevantItems(page.items, keyword: keyword)
                if !relevant.isEmpty {
                    UserDefaults.standard.set(t.replacingOccurrences(of: q, with: "{q}"),
                                              forKey: "searchPathTemplateRaw")
                    AppLog.shared.log("search kw=\(keyword) path=\(t) got=\(page.items.count) relevant=\(relevant.count)")
                    return ListPage(items: relevant, nextPath: page.nextPath)
                }
                AppLog.shared.log("search kw=\(keyword) path=\(t) got=\(page.items.count) relevant=0 skip")
            } catch { lastError = error }
        }
        if let lastError { throw lastError }
        return ListPage(items: [], nextPath: nil)
    }

    // MARK: - 详情拼图集

    func fetchDetailFirst(path: String) async throws -> DetailPage {
        let html = try await fetchHTML(path)
        return Self.parseDetail(html: html, base: base, galleryID: Self.galleryID(in: path))
    }

    static func galleryID(in path: String) -> String? {
        firstMatch(#"/pic/(\d+)"#, in: path)
    }

    /// 拼完整图集：先回第一页，后台顺下一页并发预取（保持页序），凑满总张数停。
    /// onUpdate 在主线程回调当前已拼到的图片 URL 列表。
    func assembleGallery(path: String,
                         onUpdate: @escaping @MainActor ([String], DetailPage) -> Void) async throws {
        let first = try await fetchDetailFirst(path: path)
        var images = first.imageURLs
        await onUpdate(images, first)
        let total = first.totalCount ?? Int.max
        var next = first.nextPath
        var visited = Set<String>([path])
        while images.count < total, let n = next, !visited.contains(n) {
            visited.insert(n)
            // 一次预取后续 4 页：先顺链探一页拿到再下一页，其余并行不可知，
            // 站点页码若可推导则并行，否则串行顺链（每页仅 3 张，串行可接受）
            let page = try await fetchDetailFirst(path: n)
            for u in page.imageURLs where !images.contains(u) { images.append(u) }
            next = page.nextPath
            await onUpdate(images, first)
            if page.imageURLs.isEmpty { break }
        }
        AppLog.shared.log("assemble \(path) got=\(images.count) total=\(first.totalCount ?? -1)")
    }

    // MARK: - 解析

    struct Anchor { var href: String; var text: String; var inner: String; var attrs: String = "" }

    static func anchors(html: String) -> [Anchor] {
        var out: [Anchor] = []
        let pattern = #"<a\b([^>]*)href\s*=\s*["']([^"']+)["']([^>]*)>(.*?)</a>"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return out }
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let href = ns.substring(with: m.range(at: 2))
            let inner = ns.substring(with: m.range(at: 4))
            let attrs = ns.substring(with: m.range(at: 1)) + ns.substring(with: m.range(at: 3))
            out.append(Anchor(href: href, text: stripTags(inner).replacingOccurrences(of: "\n", with: " "), inner: inner, attrs: attrs))
        }
        return out
    }

    /// 占位/广告卡片屏蔽（Jonny 2026-12-23：模特联盟美图是占位，网站上并没有）
    static let blockedTitles = ["模特联盟美图", "Copyright"]

    static func parseList(html: String, base: String) -> [GalleryItem] {
        // 以每个图集自己的详情链接为界切段：段内取封面/标题/日期。
        // 旧版向链接前取 600 字上下文，第一张图/标题/日期全是上一张卡的，
        // 造成卡片是 A、点开是 B（Jonny 2026-12-23 实测）。
        let pattern = #"href\s*=\s*["']([^"']*?/pic/(\d+)\.html)["']"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = html as NSString
        let matches = re.matches(in: html, range: NSRange(location: 0, length: ns.length))
        // 同一图集常有封面链接 + 标题链接两个锚点，按首次出现切段
        var starts: [(id: String, loc: Int)] = []
        var seen = Set<String>()
        for m in matches {
            let id = ns.substring(with: m.range(at: 2))
            if seen.insert(id).inserted { starts.append((id, m.range.location)) }
        }
        var items: [GalleryItem] = []
        for (i, start) in starts.enumerated() {
            let end = min(i + 1 < starts.count ? starts[i + 1].loc : ns.length, start.loc + 1600)
            let seg = ns.substring(with: NSRange(location: start.loc, length: max(0, end - start.loc)))
            let cover = firstImageURL(in: seg) ?? ""
            // 标题：优先段内 class="meta-title" 的真实文本，其次链接 title 属性，
            // 再段内文本行，img alt 最后兜底。段首 href="/pic/..."> 是切段残片，
            // 绝不能当标题（1.0.6 修过、回滚版丢失，1.0.23 恢复并加固）。
            var title = ""
            if let t = firstMatch(#"class\s*=\s*["'][^"']*meta-title[^"']*["'][^>]*>(.*?)</"#,
                                  in: seg) {
                title = cleanTitle(stripTags(t))
            }
            if title.isEmpty,
               let t = firstMatch(#"<a\b[^>]*title\s*=\s*["']([^"']{4,})["']"#, in: seg) {
                title = cleanTitle(t)
            }
            if title.isEmpty {
                var candidates: [String] = []
                for line in stripTags(seg).components(separatedBy: "\n") {
                    let t = cleanTitle(line)
                    if t.count >= 4 { candidates.append(t) }
                }
                candidates.removeAll { $0.count > 90
                    || $0.range(of: #"^20\d{2}[-/]\d{1,2}[-/]\d{1,2}"#,
                                options: .regularExpression) != nil }
                title = candidates.max(by: { $0.count < $1.count }) ?? ""
            }
            if title.isEmpty,
               let t = firstMatch(#"alt\s*=\s*["']([^"']{2,})["']"#, in: seg) {
                title = cleanTitle(t)
            }
            if title.isEmpty { continue }
            if blockedTitles.contains(where: { title.contains($0) }) { continue }
            let date = firstMatch(#"(20\d{2})[-/](\d{1,2})[-/](\d{1,2})"#, in: seg, groups: 3)
                .map { "\($0[0])-\(pad($0[1]))-\(pad($0[2]))" } ?? ""
            let views = firstMatch(#"(?:浏览|阅读|人气)\s*[:：]?\s*([\d,]+)"#, in: seg)
                ?? firstMatch(#"20\d{2}[-/]\d{1,2}[-/]\d{1,2}\s+([\d,]+)"#, in: seg) ?? ""
            items.append(GalleryItem(
                id: start.id, title: title,
                coverURL: cover.isEmpty ? "" : absolutize(cover, base: base),
                date: date, views: views,
                detailPath: "/pic/\(start.id).html",
                imageCount: countFromTitle(title), intro: nil))
        }
        return items
    }

    /// 标题清洗：属性残片（href=/src=/class=/.html"> 等）一律判空，
    /// 收藏里已存的坏标题也走这里清洗。
    static func cleanTitle(_ raw: String) -> String {
        var t = decodeEntities(raw)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 残片可能黏在真标题前面，剥掉开头的属性段
        if let r = t.range(of: #"^(?:href|src|data-src|data-original|class|alt|title)\s*=\s*["'][^"']*["']\s*>?\s*"#,
                           options: [.regularExpression, .caseInsensitive]) {
            t = String(t[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let low = t.lowercased()
        if low.hasPrefix("href=") || low.hasPrefix("src=") || low.hasPrefix("data-")
            || low.hasPrefix("class=") || low.hasPrefix("alt=")
            || t.contains("/pic/") || t.contains(".html\"") || t.contains(".html'")
            || t.hasSuffix("\">") || t.hasSuffix("'>") {
            return ""
        }
        return t
    }

    static func parseDetail(html: String, base: String, galleryID: String? = nil) -> DetailPage {
        var title = firstMatch(#"<h1[^>]*>(.*?)</h1>"#, in: html) ?? ""
        if title.isEmpty { title = firstMatch(#"<title>(.*?)</title>"#, in: html) ?? "" }
        title = cleanTitle(stripTags(title))
        // 去掉站点后缀
        for sep in [" - 美人图", "_美人图", " | 美人图"] {
            if let r = title.range(of: sep) { title = String(title[..<r.lowerBound]) }
        }
        let introRaw = firstMatch(#"<meta[^>]+name\s*=\s*["']description["'][^>]+content\s*=\s*["']([^"']*)["']"#, in: html)
            ?? firstMatch(#"<meta[^>]+content\s*=\s*["']([^"']*)["'][^>]+name\s*=\s*["']description["']"#, in: html)
            ?? ""
        let date = firstMatch(#"(20\d{2})[-/](\d{1,2})[-/](\d{1,2})"#, in: html, groups: 3)
            .map { "\($0[0])-\(pad($0[1]))-\(pad($0[2]))" } ?? ""
        var images: [String] = []
        for u in allImageURLs(in: html) {
            let abs = absolutize(u, base: base)
            let low = abs.lowercased()
            if low.contains("logo") || low.contains("icon") || low.contains("avatar")
                || low.contains("banner") || low.hasSuffix(".gif") || low.hasSuffix(".svg") { continue }
            guard isValidImageURL(abs, galleryID: galleryID) else { continue }
            if !images.contains(abs) { images.append(abs) }
        }
        // 防串图：图片 CDN 路径含图集 ID，只留本图集的图，
        // 热门推荐里别的图集封面一律剔除（Jonny 2026-12-23 报串图）
        if let galleryID {
            let own = images.filter { $0.contains("/\(galleryID)/") || $0.contains(galleryID) }
            if !own.isEmpty { images = own }
        }
        // 正文图通常是最大的几张；详情每页 3 张，热门推荐封面也在页内，
        // 推荐封面多为缩略图路径（含 thumb/small/cover 标记时剔除）
        let filtered = images.filter { u in
            let low = u.lowercased()
            return !(low.contains("thumb") || low.contains("_small") || low.contains("/cover"))
        }
        // 详情每页正文 3 张，排在热门推荐封面之前；截前 3 张防推荐图混入
        let body = Array((filtered.isEmpty ? images : filtered).prefix(3))
        return DetailPage(title: title,
                          intro: decodeEntities(introRaw).trimmingCharacters(in: .whitespacesAndNewlines),
                          date: date,
                          totalCount: countFromTitle(title),
                          imageURLs: body.isEmpty ? images : body,
                          nextPath: nextPagePath(html: html))
    }

    static func nextPagePath(html: String) -> String? {
        for a in anchors(html: html) {
            let t = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.contains("下一页") || t == "下页" || t == ">" || t.lowercased() == "next" {
                if !a.href.isEmpty, a.href != "#", !a.href.hasPrefix("javascript") {
                    return a.href
                }
            }
        }
        return nil
    }

    static func countFromTitle(_ title: String) -> Int? {
        // …117P / [117P] / 共117张
        if let s = firstMatch(#"(\d{1,4})\s*P\b"#, in: title), let n = Int(s), n > 0 { return n }
        if let s = firstMatch(#"共\s*(\d{1,4})\s*张"#, in: title), let n = Int(s), n > 0 { return n }
        return nil
    }

    // MARK: - 工具

    static func absolutize(_ s: String, base: String) -> String {
        let t = decodeEntities(s).trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
        if t.hasPrefix("//") { return "https:" + t }
        if t.hasPrefix("/") { return base + t }
        return base + "/" + t
    }

    static func firstImageURL(in html: String) -> String? {
        allImageURLs(in: html).first
    }

    /// 图片 URL 提取（1.0.23 加固）：逐个 <img> 标签按属性优先级取真图——
    /// data-src/data-original/data-lazy-src/data-url > srcset 首候选 > src；
    /// 占位图（data:/blank/loading/placeholder）跳过。旧版正则取标签里
    /// 第一个出现的属性，src 占位图排在 data-src 前面时详情全黑。
    /// 另外补 <a href="...jpg"> 包图和脚本里裸露的图片 URL。
    static func allImageURLs(in html: String) -> [String] {
        var out: [String] = []
        func add(_ raw: String?) {
            guard var u = raw else { return }
            u = decodeEntities(u).trimmingCharacters(in: .whitespacesAndNewlines)
            // srcset 候选带描述符（"url 2x"），只取 URL 部分
            if let sp = u.firstIndex(of: " ") { u = String(u[..<sp]) }
            let low = u.lowercased()
            guard !u.isEmpty, !low.hasPrefix("data:"), !low.hasPrefix("javascript"),
                  !low.contains("blank"), !low.contains("loading"),
                  !low.contains("placeholder"), !low.contains("spacer"),
                  !out.contains(u) else { return }
            out.append(u)
        }
        if let re = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#,
                                             options: [.caseInsensitive]) {
            let ns = html as NSString
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let tag = ns.substring(with: m.range)
                var picked: String?
                for attr in ["data-src", "data-original", "data-lazy-src",
                             "data-lazy", "data-url", "data-img"] {
                    if let v = firstMatch(#"\#(attr)\s*=\s*["']([^"']+)["']"#, in: tag),
                       !v.lowercased().hasPrefix("data:") {
                        picked = v; break
                    }
                }
                if picked == nil,
                   let v = firstMatch(#"srcset\s*=\s*["']([^"']+)["']"#, in: tag) {
                    picked = v.components(separatedBy: ",").first
                }
                if picked == nil {
                    picked = firstMatch(#"(?<![-\w])src\s*=\s*["']([^"']+)["']"#, in: tag)
                }
                add(picked)
            }
        }
        // <a href="原图"> 包缩略图：href 本身是图片文件时也算一张
        if let re = try? NSRegularExpression(
            pattern: #"href\s*=\s*["']([^"']+\.(?:jpe?g|png|webp|avif)(?:\?[^"']*)?)["']"#,
            options: [.caseInsensitive]) {
            let ns = html as NSString
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                add(ns.substring(with: m.range(at: 1)))
            }
        }
        return out
    }

    /// 详情图片 URL 校验：必须是 http(s) 且像图片（扩展名或图床路径含图集 ID）
    static func isValidImageURL(_ u: String, galleryID: String?) -> Bool {
        let low = u.lowercased()
        guard low.hasPrefix("http://") || low.hasPrefix("https://") else { return false }
        let path = low.components(separatedBy: "?").first ?? low
        if path.hasSuffix(".jpg") || path.hasSuffix(".jpeg") || path.hasSuffix(".png")
            || path.hasSuffix(".webp") || path.hasSuffix(".avif") { return true }
        if let galleryID, u.contains(galleryID) { return true }
        return false
    }

    static func firstMatch(_ pattern: String, in s: String) -> String? {
        firstMatch(pattern, in: s, groups: 1)?.first
    }

    static func firstMatch(_ pattern: String, in s: String, groups: Int) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern,
                                                options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 1...groups {
            if i < m.numberOfRanges, m.range(at: i).location != NSNotFound {
                out.append(ns.substring(with: m.range(at: i)))
            } else { out.append("") }
        }
        return out
    }

    static func stripTags(_ s: String) -> String {
        // 标签换成换行，保留文本分段（标题候选按段取）；空格折叠
        var out = s.replacingOccurrences(of: #"<[^>]+>"#, with: "\n", options: .regularExpression)
        out = out.replacingOccurrences(of: #"[ \t\r]+"#, with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: #"\n[ \n]*"#, with: "\n", options: .regularExpression)
        return out
    }

    static func decodeEntities(_ s: String) -> String {
        var out = s
        let map = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
                   "&#39;": "'", "&apos;": "'", "&nbsp;": " "]
        for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }

    static func pad(_ s: String) -> String { s.count == 1 ? "0" + s : s }
}

extension String.Encoding {
    static var gbkFallback: String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    }
}
