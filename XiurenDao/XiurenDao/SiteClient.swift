// 秀人岛 — 站点客户端：线路选择（MirrorManager）+ 列表/详情/分类解析（SiteClient）
// 全部 URL 只存相对路径，运行时用 currentHost 拼接。
import Foundation
import Combine

// MARK: - 日志（Documents/Logs/XiurenDao.log，append 带时间戳）

enum XRDLog {
    private static let queue = DispatchQueue(label: "xrd.log", qos: .utility)
    private static let maxBytes: UInt64 = 5 * 1024 * 1024

    static var logFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("XiurenDao.log")
    }

    static func write(_ message: String) {
        queue.async {
            append(message)
        }
    }

    private static func append(_ message: String) {
        let fm = FileManager.default
        let fileURL = logFileURL
        do {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
               let size = (attrs[.size] as? NSNumber)?.uint64Value, size > maxBytes {
                try? fm.removeItem(at: fileURL)
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
            let line = "[\(formatter.string(from: Date()))] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            if fm.fileExists(atPath: fileURL.path) {
                if let handle = try? FileHandle(forWritingTo: fileURL) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                }
            } else {
                try data.write(to: fileURL, options: .atomic)
            }
        } catch {
            // 日志失败不影响主流程
        }
    }
}

// MARK: - 线程工具

extension NSLock {
    /// 在同步闭包内持锁（避免在 async 上下文里直接 lock/unlock）
    func xrdLocked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

extension Array {
    func xrdChunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var chunks: [[Element]] = []
        var index = 0
        while index < count {
            let end = Swift.min(index + size, count)
            chunks.append(Array(self[index..<end]))
            index = end
        }
        return chunks
    }
}

// MARK: - 请求常量

enum SiteConstants {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

    static func applyHeaders(to request: inout URLRequest, host: String) {
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://\(host)/", forHTTPHeaderField: "Referer")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
    }
}

// MARK: - 错误

enum SiteError: Error, LocalizedError {
    case http(status: Int)
    case network(Error)
    case parseFailed(String)
    case noMirrorAvailable
    case invalidPath(String)

    var errorDescription: String? {
        switch self {
        case .http(let status): return "服务器返回 HTTP \(status)"
        case .network(let error): return "网络请求失败：\(error.localizedDescription)"
        case .parseFailed(let message): return "页面解析失败：\(message)"
        case .noMirrorAvailable: return "没有可用的线路"
        case .invalidPath(let path): return "无效路径：\(path)"
        }
    }
}

// MARK: - 正则工具

private enum RX {
    static func matches(_ pattern: String, in text: String,
                        options: NSRegularExpression.Options = [.caseInsensitive]) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            XRDLog.write("正则编译失败: \(pattern)")
            return []
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.matches(in: text, options: [], range: range)
    }

    static func firstMatch(_ pattern: String, in text: String,
                           options: NSRegularExpression.Options = [.caseInsensitive]) -> NSTextCheckingResult? {
        matches(pattern, in: text, options: options).first
    }

    static func group(_ result: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        guard index < result.numberOfRanges else { return nil }
        let range = result.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return (text as NSString).substring(with: range)
    }

    static func substring(_ text: String, _ range: NSRange) -> String {
        let ns = text as NSString
        guard range.location != NSNotFound, range.location + range.length <= ns.length else { return "" }
        return ns.substring(with: range)
    }

    /// 取匹配位置前后 radius 个字符的窗口（用于关联附近的 img / 日期文本）
    static func window(_ text: String, around range: NSRange, radius: Int) -> String {
        let ns = text as NSString
        guard range.location != NSNotFound else { return "" }
        let start = max(0, range.location - radius)
        let end = min(ns.length, range.location + range.length + radius)
        guard end > start else { return "" }
        return ns.substring(with: NSRange(location: start, length: end - start))
    }

    static func replace(_ pattern: String, in text: String, with template: String,
                        options: NSRegularExpression.Options = [.caseInsensitive]) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    static func decodeEntities(_ s: String) -> String {
        var result = s
        // 数字实体 &#12345;
        let numeric = matches("&#(\\d+);", in: result)
        for match in numeric.reversed() {
            if let codeText = group(match, 1, in: result), let code = UInt32(codeText),
               let scalar = UnicodeScalar(code) {
                result = (result as NSString).replacingCharacters(in: match.range, with: String(Character(scalar)))
            }
        }
        result = result.replacingOccurrences(of: "&nbsp;", with: " ")
        result = result.replacingOccurrences(of: "&quot;", with: "\"")
        result = result.replacingOccurrences(of: "&#39;", with: "'")
        result = result.replacingOccurrences(of: "&apos;", with: "'")
        result = result.replacingOccurrences(of: "&lt;", with: "<")
        result = result.replacingOccurrences(of: "&gt;", with: ">")
        result = result.replacingOccurrences(of: "&amp;", with: "&")
        return result
    }

    /// 去标签 + 解实体 + 折叠空白（保留大小写，供标题使用）
    static func stripTags(_ html: String) -> String {
        var text = replace("<[^>]+>", in: html, with: " ")
        text = decodeEntities(text)
        text = replace("\\s+", in: text, with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 归一化文本（去全部空白 + 小写，供分类名匹配）
    static func normalizeText(_ s: String) -> String {
        let stripped = replace("\\s+", in: decodeEntities(s), with: "")
        return stripped.lowercased()
    }
}

// MARK: - 线路管理

/// 发布页拉域名 → 并发探针 → 选最快；结果缓存 UserDefaults，发布页失败回退缓存/种子。
final class MirrorManager {
    static let publishURLString = "https://www.xiurendao.com/"
    static let seedHosts = ["www.xiurendao.net", "www.xiurendao.us", "www.xiurend01.com"]

    static let hostsKey = "xrd.mirror.hosts"
    static let currentHostKey = "xrd.mirror.currentHost"
    static let probesKey = "xrd.mirror.probes"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: 缓存

    func cachedHosts() -> [String] {
        defaults.stringArray(forKey: MirrorManager.hostsKey) ?? []
    }

    func cachedCurrentHost() -> String? {
        defaults.string(forKey: MirrorManager.currentHostKey)
    }

    func cachedProbes() -> [MirrorProbe] {
        guard let data = defaults.data(forKey: MirrorManager.probesKey),
              let probes = try? JSONDecoder().decode([MirrorProbe].self, from: data) else {
            return []
        }
        return probes
    }

    func save(hosts: [String], probes: [MirrorProbe], currentHost: String) {
        defaults.set(hosts, forKey: MirrorManager.hostsKey)
        defaults.set(currentHost, forKey: MirrorManager.currentHostKey)
        if let data = try? JSONEncoder().encode(probes) {
            defaults.set(data, forKey: MirrorManager.probesKey)
        }
    }

    /// 供 ImagePipeline 等无 SiteClient 引用的模块读取当前线路
    static func storedCurrentHost() -> String {
        UserDefaults.standard.string(forKey: currentHostKey) ?? seedHosts[0]
    }

    // MARK: 发布页

    /// 拉发布页提取域名；失败返回空数组（调用方回退缓存/种子）
    func fetchPublishHosts(session: URLSession) async -> [String] {
        guard let url = URL(string: MirrorManager.publishURLString) else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 10)
        SiteConstants.applyHeaders(to: &request, host: "www.xiurendao.com")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
                XRDLog.write("发布页 HTTP \(http.statusCode)，回退缓存线路")
                return []
            }
            let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let hosts = MirrorManager.extractHosts(fromPublishHTML: html)
            XRDLog.write("发布页提取域名: \(hosts.joined(separator: ", "))")
            return hosts
        } catch {
            XRDLog.write("发布页拉取失败，回退缓存线路: \(error.localizedDescription)")
            return []
        }
    }

    static func extractHosts(fromPublishHTML html: String) -> [String] {
        var hosts: [String] = []
        func addHost(_ raw: String) {
            let host = raw.lowercased().trimmingCharacters(in: .whitespaces)
            guard host.contains("xiuren"), !hosts.contains(host) else { return }
            hosts.append(host)
        }
        // href="https://www.xxx/" 形式
        for match in RX.matches("href\\s*=\\s*[\"']https://(www\\.[A-Za-z0-9.\\-]+)(?:/|[\"'])", in: html) {
            if let host = RX.group(match, 1, in: html) { addHost(host) }
        }
        // 兜底：任意含 xiuren 的 https 域名
        for match in RX.matches("https://([A-Za-z0-9.\\-]*xiuren[A-Za-z0-9.\\-]*)", in: html) {
            if let host = RX.group(match, 1, in: html) { addHost(host) }
        }
        return hosts
    }

    // MARK: 探针

    /// 并发探针：GET 首页测耗时（5s 超时），可用线路按耗时升序在前
    func probe(hosts: [String], session: URLSession) async -> [MirrorProbe] {
        let results: [MirrorProbe] = await withTaskGroup(of: MirrorProbe.self) { group in
            for host in hosts {
                group.addTask {
                    await self.probeOne(host: host, session: session)
                }
            }
            var collected: [MirrorProbe] = []
            for await probe in group {
                collected.append(probe)
            }
            return collected
        }
        let available = results.filter { $0.latencyMs != nil }
            .sorted { ($0.latencyMs ?? Int.max) < ($1.latencyMs ?? Int.max) }
        let unavailable = results.filter { $0.latencyMs == nil }
            .sorted { $0.host < $1.host }
        return available + unavailable
    }

    private func probeOne(host: String, session: URLSession) async -> MirrorProbe {
        guard let url = URL(string: "https://\(host)/") else {
            return MirrorProbe(host: host, latencyMs: nil, isCurrent: false)
        }
        var request = URLRequest(url: url, timeoutInterval: 5)
        SiteConstants.applyHeaders(to: &request, host: host)
        let start = Date()
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<400).contains(http.statusCode), data.count > 200 else {
                return MirrorProbe(host: host, latencyMs: nil, isCurrent: false)
            }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return MirrorProbe(host: host, latencyMs: ms, isCurrent: false)
        } catch {
            return MirrorProbe(host: host, latencyMs: nil, isCurrent: false)
        }
    }
}

// MARK: - 站点客户端

final class SiteClient: ObservableObject {
    @Published private(set) var currentHost: String
    @Published private(set) var probes: [MirrorProbe]
    @Published private(set) var categories: [CategoryDef]
    @Published private(set) var isBootstrapped: Bool = false

    /// 本地索引（分类解析结果持久化到它）；App 注入或 bootstrap(store:) 时设置
    weak var store: Store?

    private let mirrors: MirrorManager
    private let session: URLSession
    private let lock = NSLock()

    private var hostValue: String
    private var probesValue: [MirrorProbe]
    private var categoriesValue: [CategoryDef]
    private var failureCount = 0
    private var retesting = false
    private var bootstrapTask: Task<Void, Never>?
    private var bootstrappedFlag = false

    init() {
        let mirrorManager = MirrorManager()
        let initialHost = mirrorManager.cachedCurrentHost() ?? MirrorManager.seedHosts[0]
        let initialProbes = mirrorManager.cachedProbes()

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpMaximumConnectionsPerHost = 8
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpAdditionalHeaders = ["User-Agent": SiteConstants.userAgent]

        mirrors = mirrorManager
        session = URLSession(configuration: config)
        hostValue = initialHost
        probesValue = initialProbes
        categoriesValue = CategoryCatalog.all
        currentHost = initialHost
        probes = initialProbes
        categories = CategoryCatalog.all
    }

    // MARK: URL 拼接

    func url(for path: String) -> URL {
        let host = lock.xrdLocked { hostValue }
        if path.hasPrefix("https://") || path.hasPrefix("http://") {
            if let absolute = URL(string: path) { return absolute }
        }
        var normalized = path
        if normalized.hasPrefix("//"), let stripped = relativePath(from: normalized) {
            normalized = stripped
        }
        if !normalized.hasPrefix("/") { normalized = "/" + normalized }
        let encoded = normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? normalized
        return URL(string: "https://\(host)\(encoded)") ?? URL(string: "https://\(host)/")!
    }

    /// 把 img src 等可能是绝对 URL 的地址归一化为相对路径
    private func relativePath(from raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value.hasPrefix("data:") { return nil }
        if value.hasPrefix("https://") || value.hasPrefix("http://") {
            if let url = URL(string: value) {
                value = url.path
            }
        } else if value.hasPrefix("//") {
            // 协议相对/被正则截断的绝对 URL（//host/path）：只留 path，
            // 否则拼成 https://当前线路//host/path 必 404（1.0.19 详情网格黑格根源）
            if let url = URL(string: "https:" + value) {
                value = url.path
            }
        }
        if let queryIndex = value.firstIndex(of: "?") {
            value = String(value[..<queryIndex])
        }
        if !value.hasPrefix("/") { value = "/" + value }
        return value
    }

    // MARK: 启动与线路

    /// 选链 + 分类解析；重复调用只执行一次（并发调用等待同一次执行）
    func bootstrap(store: Store? = nil) async {
        if let store = store {
            self.store = store
        }
        let targetStore = store ?? self.store
        let task: Task<Void, Never> = lock.xrdLocked {
            if let existing = bootstrapTask {
                return existing
            }
            let created = Task { [weak self] in
                guard let self = self else { return }
                await self.performBootstrap(store: targetStore)
            }
            bootstrapTask = created
            return created
        }
        await task.value
    }

    private func performBootstrap(store: Store?) async {
        if let store = store {
            applyResolvedPaths(store.resolvedCategories())
            applyStoredSummaries(store.allCategorySummaries())
            publishState()
        }
        await performRetest()
        await resolveCategories(store: store)
        lock.xrdLocked { bootstrappedFlag = true }
        publishState()
        XRDLog.write("bootstrap 完成 host=\(lock.xrdLocked { hostValue })")
    }

    /// 重新拉发布页并探针选链
    func retestMirrors() async {
        await performRetest()
    }

    private func performRetest() async {
        let shouldRun: Bool = lock.xrdLocked {
            if retesting { return false }
            retesting = true
            return true
        }
        guard shouldRun else { return }
        defer { lock.xrdLocked { retesting = false } }

        let publishHosts = await mirrors.fetchPublishHosts(session: session)
        var candidates = publishHosts
        for host in mirrors.cachedHosts() + MirrorManager.seedHosts where !candidates.contains(host) {
            candidates.append(host)
        }
        let probed = await mirrors.probe(hosts: candidates, session: session)
        let chosen = probed.first(where: { $0.latencyMs != nil })?.host
            ?? mirrors.cachedCurrentHost()
            ?? MirrorManager.seedHosts[0]
        applyProbes(probed, chosenHost: chosen)
        let summary = probed.map { probe -> String in
            if let ms = probe.latencyMs { return "\(probe.host)=\(ms)ms" }
            return "\(probe.host)=不可用"
        }.joined(separator: ", ")
        XRDLog.write("选链结果 current=\(chosen) [\(summary)]")
    }

    /// 手动选择线路（设置页用）
    func selectMirror(host: String) {
        let normalized = host.lowercased().trimmingCharacters(in: .whitespaces)
        guard !normalized.isEmpty else { return }
        lock.xrdLocked {
            hostValue = normalized
            failureCount = 0
            if probesValue.contains(where: { $0.host == normalized }) {
                probesValue = probesValue.map { probe in
                    var copy = probe
                    copy.isCurrent = (probe.host == normalized)
                    return copy
                }
            } else {
                probesValue = probesValue.map { probe in
                    var copy = probe
                    copy.isCurrent = false
                    return copy
                }
                probesValue.append(MirrorProbe(host: normalized, latencyMs: nil, isCurrent: true))
            }
        }
        let snapshot = lock.xrdLocked { (probes: probesValue, host: hostValue) }
        mirrors.save(hosts: snapshot.probes.map { $0.host }, probes: snapshot.probes, currentHost: snapshot.host)
        publishState()
        XRDLog.write("手动选择线路: \(normalized)")
    }

    private func applyProbes(_ probed: [MirrorProbe], chosenHost: String) {
        let marked = probed.map { probe -> MirrorProbe in
            var copy = probe
            copy.isCurrent = (probe.host == chosenHost)
            return copy
        }
        lock.xrdLocked {
            hostValue = chosenHost
            probesValue = marked
            failureCount = 0
        }
        mirrors.save(hosts: marked.map { $0.host }, probes: marked, currentHost: chosenHost)
        publishState()
    }

    private func publishState() {
        let snapshot = lock.xrdLocked {
            (host: hostValue, probes: probesValue, categories: categoriesValue, bootstrapped: bootstrappedFlag)
        }
        let apply = { [weak self] in
            guard let self = self else { return }
            self.currentHost = snapshot.host
            self.probes = snapshot.probes
            self.categories = snapshot.categories
            self.isBootstrapped = snapshot.bootstrapped
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    // MARK: 失败计数（连续 3 次自动重选线路）

    private func noteSuccess() {
        lock.xrdLocked { failureCount = 0 }
    }

    private func noteFailure() {
        let shouldRetest: Bool = lock.xrdLocked {
            failureCount += 1
            if failureCount >= 3 && !retesting {
                failureCount = 0
                return true
            }
            return false
        }
        if shouldRetest {
            XRDLog.write("连续请求失败 3 次，自动重选线路")
            Task { [weak self] in
                guard let self = self else { return }
                await self.performRetest()
            }
        }
    }

    // MARK: 基础请求

    /// 请求带自动重试：失败先测速切最快镜像再重试（加载中途也能切线）；慢速成功也触发后台重选
    func fetchData(path: String) async throws -> Data {
        var lastError: Error = SiteError.noMirrorAvailable
        for attempt in 0..<3 {
            let host = lock.xrdLocked { hostValue }
            var request = URLRequest(url: url(for: path), timeoutInterval: 20)
            SiteConstants.applyHeaders(to: &request, host: host)
            let started = Date()
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw SiteError.http(status: http.statusCode)
                }
                noteSuccess()
                if Date().timeIntervalSince(started) > 8 {
                    XRDLog.write("线路 \(host) 响应慢（>8s），后台重选")
                    Task { [weak self] in await self?.performRetest() }
                }
                return data
            } catch {
                lastError = (error as? SiteError) ?? SiteError.network(error)
                noteFailure()
                XRDLog.write("请求失败 \(path) attempt=\(attempt) host=\(host): \(error.localizedDescription)")
                if attempt < 2 {
                    await performRetest()
                    try? await Task.sleep(nanoseconds: UInt64(400_000_000 * (attempt + 1)))
                }
            }
        }
        throw lastError
    }

    func fetchHTML(path: String) async throws -> String {
        let data = try await fetchData(path: path)
        return decodeHTML(data)
    }

    private func decodeHTML(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding("GB18030" as CFString)
        if cfEncoding != kCFStringEncodingInvalidId {
            let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
            if let gb = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) {
                return gb
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: 列表

    /// 首页信息流（最新更新）
    func fetchFeed(page: Int) async throws -> (items: [GalleryItem], totalPages: Int) {
        try await fetchList(path: "/", page: page)
    }

    func fetchList(category: CategoryDef, page: Int) async throws -> (items: [GalleryItem], totalPages: Int) {
        guard let path = listPath(for: category) else {
            throw SiteError.invalidPath("分类 \(category.name) 尚无列表路径")
        }
        return try await fetchList(path: path, page: page)
    }

    func fetchList(path: String, page: Int) async throws -> (items: [GalleryItem], totalPages: Int) {
        let requestPath: String
        if page <= 1 {
            requestPath = path
        } else {
            let base = path.hasSuffix("/") ? path : path + "/"
            requestPath = base + "index_\(page).html"
        }
        let html = try await fetchHTML(path: requestPath)
        return try parseList(html: html, page: page)
    }

    // MARK: 详情

    func fetchDetail(_ item: GalleryItem) async throws -> GalleryItem {
        try await fetchDetail(item: item)
    }

    func fetchDetail(item: GalleryItem) async throws -> GalleryItem {
        let html = try await fetchHTML(path: item.detailPath)

        var count: Int? = nil
        let countPatterns = ["共计\\s*(\\d+)\\s*P", "共\\s*(\\d+)\\s*P", "共\\s*(\\d+)\\s*张",
                             "共计\\s*(\\d+)", "（\\s*(\\d+)\\s*P\\s*）", "\\[(\\d+)P\\]", "(\\d+)\\s*P\\b", "(\\d+)\\s*张"]
        for pattern in countPatterns {
            if let match = RX.firstMatch(pattern, in: html),
               let text = RX.group(match, 1, in: html), let value = Int(text), value > 0, value <= 500 {
                count = value
                break
            }
        }

        // 图片直链放宽：任意目录 + webp/jpg/jpeg/png，文件名纯数字序号（各系列图床规律不一）
        var paths: [String] = []
        var seen = Set<String>()
        for match in RX.matches("(/[^\"'\\s]+?\\.(?:webp|jpe?g|png))", in: html) {
            // 详情页 img src 是绝对 URL，正则只截到 //host/path，必须归一化为相对路径
            guard let captured = RX.group(match, 1, in: html),
                  let raw = relativePath(from: captured) else { continue }
            let fileName = (raw as NSString).lastPathComponent
            guard RX.firstMatch("^\\d+\\.(?:webp|jpe?g|png)$", in: fileName) != nil else { continue }
            if seen.insert(raw).inserted {
                paths.append(raw)
            }
        }
        // 只保留与本套封面同目录的图片（防混入推荐位其他图集的图）
        let coverDirectory = (item.coverPath as NSString).deletingLastPathComponent
        if !coverDirectory.isEmpty {
            let sameDirectory = paths.filter {
                ($0 as NSString).deletingLastPathComponent == coverDirectory
            }
            if !sameDirectory.isEmpty { paths = sameDirectory }
        }
        paths.sort { lhs, rhs in
            let leftIndex = imageIndex(of: lhs)
            let rightIndex = imageIndex(of: rhs)
            if leftIndex != rightIndex { return leftIndex < rightIndex }
            return lhs < rhs
        }

        if paths.isEmpty {
            // 直链兜底：按封面目录规律生成；张数未知时逐张探活定张数
            let directory = imageDirectory(for: item)
            let ext = (item.coverPath as NSString).pathExtension.lowercased()
            let fileExtension = ["webp", "jpg", "jpeg", "png"].contains(ext) ? ext : "webp"
            var total = count ?? 0
            if total <= 0 {
                total = await probeImageCount(directory: directory, fileExtension: fileExtension)
            }
            guard total > 0 else {
                XRDLog.write("详情解析失败 \(item.detailPath)：未找到图片路径、张数与直链探活均为空")
                throw SiteError.parseFailed("详情页未解析到图片")
            }
            paths = (1...total).map { directory + "/" + String(format: "%04d.\(fileExtension)", $0) }
        } else {
            // 按目录规律补齐缺号：张数取解析值与已见最大序号的大者
            let directory = (paths[0] as NSString).deletingLastPathComponent
            let ext = (paths[0] as NSString).pathExtension.lowercased()
            let maxSeen = paths.map { imageIndex(of: $0) }.max() ?? paths.count
            let total = max(count ?? 0, maxSeen)
            if total > paths.count {
                let generated = (1...total).map { directory + "/" + String(format: "%04d.\(ext)", $0) }
                paths = Array(Set(paths).union(generated)).sorted { lhs, rhs in
                    let leftIndex = imageIndex(of: lhs)
                    let rightIndex = imageIndex(of: rhs)
                    if leftIndex != rightIndex { return leftIndex < rightIndex }
                    return lhs < rhs
                }
            }
        }

        // 封面作为图集第一张（详情头图/网格/查看器都含封面）
        if !item.coverPath.isEmpty, !paths.contains(item.coverPath) {
            paths.insert(item.coverPath, at: 0)
        }

        var result = item
        result.imagePaths = paths
        result.imageCount = paths.count
        return result
    }

    private func imageIndex(of path: String) -> Int {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return Int(name) ?? 0
    }

    /// 直链探活定张数：指数探边界 + 二分（上限 300 张）
    private func probeImageCount(directory: String, fileExtension: String) async -> Int {
        func exists(_ index: Int) async -> Bool {
            let path = directory + "/" + String(format: "%04d.\(fileExtension)", index)
            var request = URLRequest(url: url(for: path), timeoutInterval: 12)
            request.httpMethod = "HEAD"
            SiteConstants.applyHeaders(to: &request, host: lock.xrdLocked { hostValue })
            if let (_, response) = try? await session.data(for: request),
               let http = response as? HTTPURLResponse {
                if (200..<300).contains(http.statusCode) { return true }
                if http.statusCode != 405 { return false }
            }
            // HEAD 不被支持时用 Range GET 探一字节
            var rangeRequest = URLRequest(url: url(for: path), timeoutInterval: 12)
            rangeRequest.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            SiteConstants.applyHeaders(to: &rangeRequest, host: lock.xrdLocked { hostValue })
            if let (_, response) = try? await session.data(for: rangeRequest),
               let http = response as? HTTPURLResponse {
                return (200..<300).contains(http.statusCode)
            }
            return false
        }
        guard await exists(1) else { return 0 }
        var low = 1
        var high = 2
        while high <= 300 {
            if await exists(high) {
                low = high
                high *= 2
            } else {
                break
            }
        }
        high = min(high, 301)
        while low + 1 < high {
            let mid = (low + high) / 2
            if await exists(mid) {
                low = mid
            } else {
                high = mid
            }
        }
        XRDLog.write("直链探活 \(directory) 共 \(low) 张")
        return low
    }

    private func imageDirectory(for item: GalleryItem) -> String {
        let directory = (item.coverPath as NSString).deletingLastPathComponent
        if !directory.isEmpty && directory != "/" {
            return directory
        }
        return coverDirectory(forSlug: item.categorySlug, number: item.number)
    }

    // MARK: 搜索

    private static let searchTemplateKey = "xrd.search.template"

    /// 站点搜索：候选搜索 URL 模板逐个试（命中后缓存模板），结果按列表解析
    func searchSite(keyword: String, page: Int) async throws -> (items: [GalleryItem], totalPages: Int) {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return (items: [], totalPages: 0) }
        let encoded = kw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? kw
        let templates = [
            "/search/?keyword={kw}",
            "/search/?q={kw}",
            "/search/?s={kw}",
            "/?s={kw}",
            "/search/{kw}/",
            "/search.html?keyword={kw}"
        ]
        var ordered = templates
        if let cached = UserDefaults.standard.string(forKey: SiteClient.searchTemplateKey),
           templates.contains(cached) {
            ordered = [cached] + templates.filter { $0 != cached }
        }
        var lastError: Error = SiteError.parseFailed("站点搜索无结果")
        for template in ordered {
            var path = template.replacingOccurrences(of: "{kw}", with: encoded)
            if page > 1 {
                path += path.contains("?") ? "&page=\(page)" : "index_\(page).html"
            }
            do {
                let html = try await fetchHTML(path: path)
                let result = try parseList(html: html, page: page)
                let kwLower = kw.lowercased()
                let relevant = result.items.contains {
                    $0.model.lowercased().contains(kwLower)
                        || $0.title.lowercased().contains(kwLower)
                        || "\($0.number)" == kw
                }
                guard relevant else { continue }
                UserDefaults.standard.set(template, forKey: SiteClient.searchTemplateKey)
                XRDLog.write("站点搜索命中模板 \(template) 结果 \(result.items.count) 套")
                return result
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError
    }

    /// 期号直达：按各分类详情路径规律逐个探活，命中即组装图集
    func searchByNumber(_ number: Int) async -> [GalleryItem] {
        guard number > 0 else { return [] }
        var slugs: [(slug: String, name: String)] = []
        for cat in CategoryCatalog.all {
            if let seed = cat.seedSlug { slugs.append((seed, cat.name)) }
        }
        slugs.append(("girlt-tg", "果团网"))
        slugs.append(("girlt-xcjx", "果团网"))
        var hits: [GalleryItem] = []
        for chunk in slugs.xrdChunked(into: 6) {
            await withTaskGroup(of: GalleryItem?.self) { group in
                for entry in chunk {
                    group.addTask { [weak self] in
                        guard let self = self else { return nil }
                        let detailPath = "/meitu/\(entry.slug.lowercased())-\(number).html"
                        guard let html = try? await self.fetchHTML(path: detailPath) else { return nil }
                        guard html.contains("/\(number)/") else { return nil }
                        var title: String? = nil
                        if let match = RX.firstMatch("<title>([^<]+)</title>", in: html) {
                            title = RX.group(match, 1, in: html)
                        }
                        let fields = self.parseTitleFields(title: title, fallbackNumber: number, window: html)
                        let cleanTitle = (title ?? "")
                            .replacingOccurrences(of: "-秀人岛", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        return GalleryItem(
                            categorySlug: entry.slug,
                            categoryName: entry.name,
                            number: number,
                            title: cleanTitle.isEmpty ? "\(entry.name) No.\(number)" : cleanTitle,
                            model: fields.model,
                            date: fields.date,
                            coverPath: self.coverDirectory(forSlug: entry.slug, number: number) + "/cover.webp",
                            detailPath: detailPath,
                            imageCount: nil,
                            imagePaths: nil
                        )
                    }
                }
                for await hit in group {
                    if let hit { hits.append(hit) }
                }
            }
        }
        return hits
    }

    // MARK: 分类

    func category(named name: String) -> CategoryDef? {
        lock.xrdLocked { categoriesValue.first(where: { $0.name == name }) }
    }

    func listPath(for cat: CategoryDef) -> String? {
        if let resolved = category(named: cat.name)?.resolvedPath {
            return resolved
        }
        return cat.listPath
    }

    /// 抓首页导航解析分类路径，回填 Store，并逐分类抓第 1 页补最新封面/期号/套数
    func resolveCategories(store: Store? = nil) async {
        let targetStore = store ?? self.store
        if let targetStore = targetStore {
            applyResolvedPaths(targetStore.resolvedCategories())
        }

        // 首页导航只挂秀人系列；丝袜美腿/知名机构的分类锚点在各自板块页，逐页兜底抓取
        var anchors: [(path: String, text: String)] = []
        var seenAnchors = Set<String>()
        let anchorPattern = "<a\\b[^>]*?href=\"(/[^\"#]+?/)\"[^>]*?>(.*?)</a>"
        for pagePath in ["/", "/xiu-ren/", "/mei-tui/", "/zhi-ming/"] {
            let html: String
            do {
                html = try await fetchHTML(path: pagePath)
            } catch {
                XRDLog.write("分类解析：\(pagePath) 抓取失败 \(error.localizedDescription)")
                continue
            }
            for match in RX.matches(anchorPattern, in: html, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                guard let path = RX.group(match, 1, in: html),
                      let inner = RX.group(match, 2, in: html) else { continue }
                if path == "/" || path.contains("/meitu/") || path.hasSuffix(".html") { continue }
                let text = RX.normalizeText(RX.stripTags(inner))
                if text.isEmpty { continue }
                if seenAnchors.insert(path + "|" + text).inserted {
                    anchors.append((path: path, text: text))
                }
            }
        }
        if anchors.isEmpty {
            XRDLog.write("分类解析：全部页面抓取失败，保留种子路径")
            publishState()
            return
        }

        var found: [String: String] = [:]
        // 先精确匹配
        for category in CategoryCatalog.all {
            let name = RX.normalizeText(category.name)
            if let hit = anchors.first(where: { $0.text == name }) {
                found[category.name] = hit.path
            }
        }
        // 再包含匹配（长名优先，避免短名抢占）
        for category in CategoryCatalog.all.sorted(by: { $0.name.count > $1.name.count }) where found[category.name] == nil {
            let name = RX.normalizeText(category.name)
            if let hit = anchors.first(where: { $0.text.contains(name) || (name.contains($0.text) && $0.text.count >= 2) }) {
                found[category.name] = hit.path
            }
        }

        if found.isEmpty {
            XRDLog.write("分类解析：导航未命中任何分类（锚点 \(anchors.count) 个），保留种子路径")
        } else {
            XRDLog.write("分类解析命中 \(found.count) 个：\(found.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        }
        applyResolvedPaths(found)
        targetStore?.applyResolvedCategories(found)
        publishState()

        // 逐分类抓第 1 页回填最新信息（失败不阻塞）
        let targets = lock.xrdLocked { categoriesValue.filter { $0.listPath != nil } }
        for chunk in targets.xrdChunked(into: 2) {
            await withTaskGroup(of: Void.self) { group in
                for category in chunk {
                    group.addTask { [weak self] in
                        guard let self = self, let path = category.listPath else { return }
                        await self.fillCategorySummary(name: category.name, path: path)
                    }
                }
            }
            publishState()
        }
    }

    private func fillCategorySummary(name: String, path: String) async {
        do {
            let first = try await fetchList(path: path, page: 1)
            guard let latest = first.items.first else { return }
            var totalSets = first.totalPages * 20
            if first.totalPages > 1, let last = try? await fetchList(path: path, page: first.totalPages) {
                let pageSize = max(first.items.count, 1)
                totalSets = (first.totalPages - 1) * pageSize + last.items.count
            }
            lock.xrdLocked {
                if let index = categoriesValue.firstIndex(where: { $0.name == name }) {
                    categoriesValue[index].totalSets = totalSets
                    categoriesValue[index].latestCoverPath = latest.coverPath
                    categoriesValue[index].latestNumber = latest.number
                }
            }
            store?.saveCategorySummary(
                name: name,
                summary: CategorySummary(coverPath: latest.coverPath, number: latest.number,
                                         totalSets: totalSets, updatedAt: Date()))
            // 预热封面缓存：分类卡渲染时直接命中，不等网络
            _ = await ImagePipeline.shared.image(
                for: latest.coverPath, targetSize: CGSize(width: 600, height: 800))
        } catch {
            XRDLog.write("分类摘要回填失败 \(name) \(path): \(error.localizedDescription)")
        }
    }

    private func applyStoredSummaries(_ summaries: [String: CategorySummary]) {
        guard !summaries.isEmpty else { return }
        lock.xrdLocked {
            for index in categoriesValue.indices {
                if let summary = summaries[categoriesValue[index].name] {
                    categoriesValue[index].totalSets = summary.totalSets
                    categoriesValue[index].latestCoverPath = summary.coverPath
                    categoriesValue[index].latestNumber = summary.number
                }
            }
        }
    }

    /// 分类页预取：刷新指定分类的最新封面/期号/总套数（4 并发，逐批发布）
    func refreshCategorySummaries(names: [String]) async {
        let nameSet = Set(names)
        let targets = lock.xrdLocked {
            categoriesValue.filter { nameSet.contains($0.name) && $0.listPath != nil }
        }
        guard !targets.isEmpty else { return }
        for chunk in targets.xrdChunked(into: 4) {
            await withTaskGroup(of: Void.self) { group in
                for category in chunk {
                    group.addTask { [weak self] in
                        guard let self = self, let path = category.listPath else { return }
                        await self.fillCategorySummary(name: category.name, path: path)
                    }
                }
            }
            publishState()
        }
    }

    private func applyResolvedPaths(_ mapping: [String: String]) {
        guard !mapping.isEmpty else { return }
        lock.xrdLocked {
            for index in categoriesValue.indices {
                if let path = mapping[categoriesValue[index].name] {
                    categoriesValue[index].resolvedPath = path
                }
            }
        }
    }

    // MARK: 列表解析

    private struct PartialItem {
        var slug: String
        var number: Int
        var detailPath: String
        var coverPath: String?
        var title: String?
        var window: String
    }

    private func parseList(html: String, page: Int) throws -> (items: [GalleryItem], totalPages: Int) {
        var partials: [String: PartialItem] = [:]
        var order: [String] = []

        func upsert(detailPath: String, slug: String, number: Int, cover: String?, title: String?, window: String) {
            if var existing = partials[detailPath] {
                if existing.coverPath == nil { existing.coverPath = cover }
                if existing.title == nil { existing.title = title }
                if existing.window.isEmpty { existing.window = window }
                partials[detailPath] = existing
            } else {
                partials[detailPath] = PartialItem(slug: slug, number: number, detailPath: detailPath,
                                                   coverPath: cover, title: title, window: window)
                order.append(detailPath)
            }
        }

        // A：完整的 <a href="/meitu/...">...</a> 块，块内找 img 与标题
        let anchorPattern = "<a\\b[^>]*?href=\"(/meitu/([A-Za-z0-9]+)-(\\d+)\\.html)\"[^>]*?>(.*?)</a>"
        for match in RX.matches(anchorPattern, in: html, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            guard let detailPath = RX.group(match, 1, in: html),
                  let slug = RX.group(match, 2, in: html),
                  let numberText = RX.group(match, 3, in: html),
                  let number = Int(numberText) else { continue }
            let inner = RX.group(match, 4, in: html) ?? ""
            let matchText = RX.substring(html, match.range)
            let openingTag = String(matchText.prefix(while: { $0 != ">" }))

            var cover: String? = nil
            if let imgMatch = RX.firstMatch("<img\\b[^>]*?src=\"([^\"]+)\"", in: inner) {
                cover = RX.group(imgMatch, 1, in: inner)
            }
            if cover == nil, let lazyMatch = RX.firstMatch("<img\\b[^>]*?data-src=\"([^\"]+)\"", in: inner) {
                cover = RX.group(lazyMatch, 1, in: inner)
            }

            let title = pickTitle(candidates: [
                attributeValue(named: "title", in: openingTag),
                attributeValue(named: "alt", in: inner),
                RX.stripTags(inner)
            ])

            let window = RX.window(html, around: match.range, radius: 700)
            if cover == nil {
                cover = findCover(in: window, number: number)
            }
            upsert(detailPath: detailPath, slug: slug, number: number,
                   cover: cover, title: title, window: window)
        }

        // B：兜底裸 href（单引号或结构特殊的链接）
        let barePattern = "href=[\"'](/meitu/([A-Za-z0-9]+)-(\\d+)\\.html)[\"']"
        for match in RX.matches(barePattern, in: html) {
            guard let detailPath = RX.group(match, 1, in: html), partials[detailPath] == nil,
                  let slug = RX.group(match, 2, in: html),
                  let numberText = RX.group(match, 3, in: html),
                  let number = Int(numberText) else { continue }
            let window = RX.window(html, around: match.range, radius: 700)
            let cover = findCover(in: window, number: number)
            var title: String? = nil
            // 标题必须带本套期号，防止窗口里抓到邻居标题串卡
            if let titleMatch = RX.firstMatch("title=\"([^\"]*No\\.?\\s*\(number)\\b[^\"]*)\"", in: window) {
                title = RX.group(titleMatch, 1, in: window)
            } else if let altMatch = RX.firstMatch("alt=\"([^\"]*No\\.?\\s*\(number)\\b[^\"]*)\"", in: window) {
                title = RX.group(altMatch, 1, in: window)
            }
            upsert(detailPath: detailPath, slug: slug, number: number,
                   cover: cover, title: title, window: window)
        }

        var items: [GalleryItem] = []
        for detailPath in order {
            guard let partial = partials[detailPath] else { continue }
            let fields = parseTitleFields(title: partial.title, fallbackNumber: partial.number, window: partial.window)
            let coverPath = relativePath(from: partial.coverPath ?? "")
            let slug = resolveSlug(coverPath: coverPath, urlSlug: slugFromDetailPath(detailPath, number: partial.number))
            let catalog = CategoryCatalog.category(forSlug: slug)
            let categoryName = catalog?.name ?? fields.series ?? slug
            let finalCover = coverPath ?? coverDirectory(forSlug: slug, number: partial.number) + "/cover.webp"
            if coverPath == nil {
                XRDLog.write("列表解析：\(detailPath) 未找到封面，使用推测路径 \(finalCover)")
            }
            let finalTitle: String
            if let title = partial.title, !title.isEmpty {
                finalTitle = title
            } else {
                finalTitle = "[\(categoryName)] \(fields.date) No.\(partial.number) \(fields.model)"
                    .trimmingCharacters(in: .whitespaces)
            }
            items.append(GalleryItem(
                categorySlug: slug,
                categoryName: categoryName,
                number: partial.number,
                title: finalTitle,
                model: fields.model,
                date: fields.date,
                coverPath: finalCover,
                detailPath: partial.detailPath,
                imageCount: nil,
                imagePaths: nil
            ))
        }

        let totalPages = parseTotalPages(html: html)
        if items.isEmpty {
            XRDLog.write("列表解析为空 page=\(page) htmlLen=\((html as NSString).length)")
            if page <= 1 {
                throw SiteError.parseFailed("列表页未解析到图集")
            }
            return (items: items, totalPages: max(totalPages, 1))
        }
        return (items: items, totalPages: max(totalPages, page))
    }

    private func attributeValue(named name: String, in text: String) -> String? {
        if let match = RX.firstMatch("\(name)=\"([^\"]*)\"", in: text),
           let value = RX.group(match, 1, in: text), !value.isEmpty {
            return RX.decodeEntities(value)
        }
        if let match = RX.firstMatch("\(name)='([^']*)'", in: text),
           let value = RX.group(match, 1, in: text), !value.isEmpty {
            return RX.decodeEntities(value)
        }
        return nil
    }

    private func pickTitle(candidates: [String?]) -> String? {
        let cleaned = candidates.compactMap { candidate -> String? in
            guard let candidate = candidate else { return nil }
            let trimmed = RX.decodeEntities(candidate).trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 4 ? trimmed : nil
        }
        if let withNumber = cleaned.first(where: { RX.firstMatch("No\\.?\\s*\\d+", in: $0) != nil }) {
            return withNumber
        }
        return cleaned.first
    }

    private func findCover(in window: String, number: Int) -> String? {
        // 只认带本套期号目录段的封面，窗口里邻居的封面一律不抓（串卡根源）
        if let match = RX.firstMatch("src=\"([^\"]+/\(number)/cover\\.webp)\"", in: window) {
            return RX.group(match, 1, in: window)
        }
        if let match = RX.firstMatch("data-src=\"([^\"]+/\(number)/cover\\.webp)\"", in: window) {
            return RX.group(match, 1, in: window)
        }
        if let match = RX.firstMatch("src=\"([^\"]+/\(number)/[^\"]+\\.webp)\"", in: window) {
            return RX.group(match, 1, in: window)
        }
        return nil
    }

    /// 封面目录规律（实拉核实）：秀人系列 /f01/XiuRen/<slug>/<期号>，其余系列 /f01/<Series>/<期号>
    private func coverDirectory(forSlug slug: String, number: Int) -> String {
        switch slug.lowercased() {
        case "rosi": return "/f01/ROSI/\(number)"
        case "beautyleg": return "/f01/Beautyleg/\(number)"
        case "yalayi": return "/f01/YaLaYi/\(number)"
        case "girlt": return "/f01/GirlT/\(number)"
        case "girlt-tg": return "/f01/GirlT-tg/\(number)"
        case "girlt-xcjx": return "/f01/GirlT-xcjx/\(number)"
        default: return "/f01/XiuRen/\(slug)/\(number)"
        }
    }

    /// 从详情路径取完整 slug：/meitu/girlt-tg-6.html -> girlt-tg（正则组会截断成 tg）
    private func slugFromDetailPath(_ detailPath: String, number: Int) -> String {
        var name = (detailPath as NSString).lastPathComponent
        if name.hasSuffix(".html") { name = String(name.dropLast(5)) }
        let suffix = "-\(number)"
        if name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
        return name
    }

    private func parseTitleFields(title: String?, fallbackNumber: Int, window: String)
        -> (series: String?, date: String, number: Int, model: String) {
        let text = title ?? ""
        var series: String? = nil
        var date = ""
        var number = fallbackNumber
        var model = ""

        let fullPattern = "\\[([^\\]]+)\\]\\s*(\\d{4})[\\.\\-/](\\d{1,2})[\\.\\-/](\\d{1,2})\\s*No\\.?\\s*(\\d+)\\s*(.*)"
        if let match = RX.firstMatch(fullPattern, in: text) {
            series = RX.group(match, 1, in: text)?.trimmingCharacters(in: .whitespaces)
            if let year = RX.group(match, 2, in: text),
               let month = RX.group(match, 3, in: text), let monthValue = Int(month),
               let day = RX.group(match, 4, in: text), let dayValue = Int(day) {
                date = String(format: "%@-%02d-%02d", year, monthValue, dayValue)
            }
            if let numberText = RX.group(match, 5, in: text), let value = Int(numberText) {
                number = value
            }
            model = cleanModel(RX.group(match, 6, in: text) ?? "")
            return (series: series, date: date, number: number, model: model)
        }

        if let bracket = RX.firstMatch("\\[([^\\]]+)\\]", in: text) {
            series = RX.group(bracket, 1, in: text)?.trimmingCharacters(in: .whitespaces)
        }
        if let numberMatch = RX.firstMatch("No\\.?\\s*(\\d+)\\s*(.*)", in: text) {
            if let numberText = RX.group(numberMatch, 1, in: text), let value = Int(numberText) {
                number = value
            }
            model = cleanModel(RX.group(numberMatch, 2, in: text) ?? "")
        } else if !text.isEmpty {
            var remainder = RX.replace("\\[[^\\]]+\\]", in: text, with: " ")
            remainder = RX.replace("\\d{4}[\\.\\-/]\\d{1,2}[\\.\\-/]\\d{1,2}", in: remainder, with: " ")
            model = cleanModel(remainder)
        }

        if let dateMatch = RX.firstMatch("(\\d{4})-(\\d{2})-(\\d{2})", in: window) {
            date = RX.group(dateMatch, 0, in: window) ?? ""
        } else if let dateMatch = RX.firstMatch("(\\d{4})[\\.\\-/](\\d{1,2})[\\.\\-/](\\d{1,2})", in: text),
                  let year = RX.group(dateMatch, 1, in: text),
                  let month = RX.group(dateMatch, 2, in: text), let monthValue = Int(month),
                  let day = RX.group(dateMatch, 3, in: text), let dayValue = Int(day) {
            date = String(format: "%@-%02d-%02d", year, monthValue, dayValue)
        }

        return (series: series, date: date, number: number, model: model)
    }

    private func cleanModel(_ raw: String) -> String {
        var model = RX.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        model = RX.replace("\\s+-\\s+.*$", in: model, with: "")
        model = RX.replace("^[\\-–—·:：\\s]+", in: model, with: "")
        return model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func resolveSlug(coverPath: String?, urlSlug: String) -> String {
        // 详情路径 slug 为准（封面段可能来自邻居，不拿它定身份）
        let raw = urlSlug.isEmpty ? slugFromCoverPath(coverPath) : urlSlug
        // 与种子精确匹配时用种子大小写；子系列（girlt-tg 等）保留原 slug
        if let exact = CategoryCatalog.all.first(where: { $0.seedSlug?.lowercased() == raw.lowercased() }),
           let seed = exact.seedSlug {
            return seed
        }
        guard !raw.isEmpty else { return raw }
        return String(raw.prefix(1)).uppercased() + String(raw.dropFirst())
    }

    private func slugFromCoverPath(_ coverPath: String?) -> String {
        guard let coverPath = coverPath else { return "" }
        let segments = coverPath.split(separator: "/").map { String($0) }
        if segments.count >= 3, segments[0].lowercased() == "f01",
           let numberIndex = segments.firstIndex(where: { !$0.isEmpty && $0.allSatisfy { $0.isNumber } }),
           numberIndex >= 1 {
            return segments[numberIndex - 1]
        }
        return ""
    }

    private func parseTotalPages(html: String) -> Int {
        var candidates: [Int] = []
        for match in RX.matches("index_(\\d+)\\.html", in: html) {
            if let text = RX.group(match, 1, in: html), let value = Int(text) {
                candidates.append(value)
            }
        }
        for match in RX.matches("href=\"[^\"]*index_(\\d+)\\.html\"[^>]*>\\s*尾页", in: html) {
            if let text = RX.group(match, 1, in: html), let value = Int(text) {
                candidates.append(value)
            }
        }
        for match in RX.matches("共\\s*(\\d+)\\s*页", in: html) {
            if let text = RX.group(match, 1, in: html), let value = Int(text) {
                candidates.append(value)
            }
        }
        return candidates.max() ?? 1
    }
}
