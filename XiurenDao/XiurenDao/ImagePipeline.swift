// 秀人岛 — 图片两级缓存：内存 NSCache（降采样）→ 磁盘 Caches/ImageCache（原始字节）→ 网络
// 图片单流 URLSession（小图不走 DownCore 分段，整套下载走 DownCore 队列）；
// 同 path+尺寸档请求合并；预取走多并发队列；失败自动测速切线重试。
import Foundation
import UIKit
import ImageIO
import CryptoKit

enum ImagePipelineError: Error, LocalizedError {
    case http(status: Int)
    case invalidPath(String)
    case emptyData

    var errorDescription: String? {
        switch self {
        case .http(let status): return "图片请求 HTTP \(status)"
        case .invalidPath(let path): return "无效图片路径：\(path)"
        case .emptyData: return "图片数据为空"
        }
    }
}

final class ImagePipeline {
    static let shared = ImagePipeline()

    /// 当前线路来源；默认读 MirrorManager 缓存（切线后自动跟随）
    var hostProvider: () -> String = { MirrorManager.storedCurrentHost() }

    /// 网络失败回调（App 注入 SiteClient 测速切线）；重试时重新读 hostProvider
    var onNetworkFailure: (() async -> Void)?

    private let memoryCache = NSCache<NSString, UIImage>()
    private let cacheDirectory: URL
    private let lock = NSLock()

    /// 图片下载并发闸门：详情网格+预取同时涌入时限流，
    /// 避免几十条连接打爆图床导致整页黑格（只剩已缓存封面）
    private let downloadGate = DownloadGate(limit: 6)

    private var imageInFlight: [String: Task<UIImage?, Never>] = [:]
    private var dataInFlight: [String: Task<Data, Error>] = [:]
    private var prefetchChain: Task<Void, Never>?

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheDirectory = caches.appendingPathComponent("ImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        memoryCache.totalCostLimit = 64 * 1024 * 1024
        memoryCache.countLimit = 400
    }

    // MARK: 对外接口

    /// 取图：内存 → 磁盘 → 网络，解码时降采样到 targetSize（点）对应的像素档
    func image(for path: String, targetSize: CGSize) async -> UIImage? {
        let bucket = bucketPixels(for: targetSize)
        let key = "\(path)|\(bucket)"
        if let cached = memoryCache.object(forKey: key as NSString) {
            return cached
        }
        let task: Task<UIImage?, Never> = lock.xrdLocked {
            if let existing = imageInFlight[key] {
                return existing
            }
            let created = Task.detached(priority: .userInitiated) { [weak self] in
                guard let self = self else { return nil }
                return await self.loadImage(path: path, bucket: bucket)
            }
            imageInFlight[key] = created
            return created
        }
        let result = await task.value
        lock.xrdLocked { imageInFlight[key] = nil }
        return result
    }

    /// 内存命中同步peek（列表 cell 避免闪烁用）
    func memoryImage(for path: String, targetSize: CGSize) -> UIImage? {
        let key = "\(path)|\(bucketPixels(for: targetSize))"
        return memoryCache.object(forKey: key as NSString)
    }

    /// 原图字节：磁盘缓存复用 → 网络下载后写磁盘（下载管理器用）
    func data(for path: String) async throws -> Data {
        try await fetchData(path: path, forceRefresh: false)
    }

    /// 预取：低并发暖缓存（2 并发、最多 24 张）；新预取取消旧队列不叠加，
    /// 设备发热（serious/critical）时直接跳过，优先降温
    func prefetch(paths: [String], targetSize: CGSize) {
        guard !paths.isEmpty else { return }
        let thermal = ProcessInfo.processInfo.thermalState
        guard thermal != .serious, thermal != .critical else { return }
        let capped = Array(paths.prefix(24))
        lock.xrdLocked {
            prefetchChain?.cancel()
            prefetchChain = Task(priority: .utility) { [weak self] in
                guard let self = self else { return }
                await self.runPrefetch(paths: capped, targetSize: targetSize)
            }
        }
    }

    private func runPrefetch(paths: [String], targetSize: CGSize) async {
        let pending = paths.filter { memoryImage(for: $0, targetSize: targetSize) == nil }
        guard !pending.isEmpty else { return }
        let workers = min(4, pending.count)
        await withTaskGroup(of: Void.self) { group in
            var nextIndex = 0
            func enqueueNext() {
                guard nextIndex < pending.count, !Task.isCancelled else { return }
                let path = pending[nextIndex]
                nextIndex += 1
                group.addTask { [weak self] in
                    _ = await self?.image(for: path, targetSize: targetSize)
                }
            }
            for _ in 0..<workers { enqueueNext() }
            for await _ in group {
                if Task.isCancelled { return }
                enqueueNext()
            }
        }
    }

    func cancelPrefetch() {
        lock.xrdLocked {
            prefetchChain?.cancel()
            prefetchChain = nil
        }
    }

    func hasDiskCache(for path: String) -> Bool {
        FileManager.default.fileExists(atPath: diskURL(for: path).path)
    }

    func cacheSizeBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: cacheDirectory,
                                             includingPropertiesForKeys: [.fileSizeKey],
                                             options: [.skipsHiddenFiles]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        lock.xrdLocked {
            for task in dataInFlight.values { task.cancel() }
            for task in imageInFlight.values { task.cancel() }
            dataInFlight.removeAll()
            imageInFlight.removeAll()
            prefetchChain?.cancel()
            prefetchChain = nil
        }
        let fm = FileManager.default
        try? fm.removeItem(at: cacheDirectory)
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        XRDLog.write("图片缓存已清空")
    }

    // MARK: 加载与解码

    private func loadImage(path: String, bucket: Int) async -> UIImage? {
        do {
            let data = try await fetchData(path: path, forceRefresh: false)
            if let image = decode(data: data, maxPixel: bucket) {
                storeInMemory(image, path: path, bucket: bucket)
                return image
            }
            // 磁盘文件可能损坏：删掉强制重下一次
            XRDLog.write("图片解码失败，强制重下 \(path)")
            let fresh = try await fetchData(path: path, forceRefresh: true)
            if let image = decode(data: fresh, maxPixel: bucket) {
                storeInMemory(image, path: path, bucket: bucket)
                return image
            }
            return nil
        } catch {
            XRDLog.write("图片加载失败 \(path): \(error.localizedDescription)")
            return nil
        }
    }

    private func storeInMemory(_ image: UIImage, path: String, bucket: Int) {
        let key = "\(path)|\(bucket)"
        let cost: Int
        if let cgImage = image.cgImage {
            cost = cgImage.width * cgImage.height * 4
        } else {
            cost = Int(image.size.width * image.size.height * 4)
        }
        memoryCache.setObject(image, forKey: key as NSString, cost: max(cost, 1))
    }

    private func decode(data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        if maxPixel > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                // 后台强制解码，避免首次上屏在主线程解 webp 掉帧
                return UIImage(cgImage: cgImage).preparingForDisplay() ?? UIImage(cgImage: cgImage)
            }
        }
        if let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }

    /// 尺寸档（像素）：targetSize 点 × 屏幕倍率后向上取档；0 = 原图
    private func bucketPixels(for targetSize: CGSize) -> Int {
        // 调用方传的 targetSize 已是像素档（多为点宽×2），不再乘屏幕倍率，
        // 否则网格图也解到 1200、查看器超档变原图全解码，翻页掉帧
        let pixels = max(targetSize.width, targetSize.height)
        guard pixels > 0 else { return 0 }
        let buckets = [200, 400, 800, 1200, 2000, 3000]
        return buckets.first(where: { pixels <= CGFloat($0) }) ?? 0
    }

    // MARK: 字节获取（磁盘 → 网络，请求合并）

    private func fetchData(path: String, forceRefresh: Bool) async throws -> Data {
        let fileURL = diskURL(for: path)
        if !forceRefresh, let cached = readDisk(fileURL) {
            return cached
        }
        let task: Task<Data, Error> = lock.xrdLocked {
            if let existing = dataInFlight[path] {
                return existing
            }
            let created = Task.detached(priority: .userInitiated) { [weak self] in
                guard let self = self else { throw ImagePipelineError.emptyData }
                return try await self.downloadData(path: path, fileURL: fileURL)
            }
            dataInFlight[path] = created
            return created
        }
        do {
            let data = try await task.value
            lock.xrdLocked { dataInFlight[path] = nil }
            return data
        } catch {
            lock.xrdLocked { dataInFlight[path] = nil }
            throw error
        }
    }

    private func readDisk(_ fileURL: URL) -> Data? {
        guard let data = try? Data(contentsOf: fileURL), data.count > 100 else {
            return nil
        }
        return data
    }

    /// 图片单流下载：小图（几十 KB）不走 DownCore 分段任务——
    /// 每图一个分段任务 4 连接起步，详情网格并发时几十条连接打图床被限流，
    /// 只剩已缓存封面能出（1.0.16 真机实锤）。整套下载仍走 DownCore 队列。
    /// 失败测速切线全局节流：30 秒内只测一次，不逐图触发。
    private static let imageSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private var lastRetestAt = Date.distantPast
    private let retestLock = NSLock()

    private func retestThrottled() async {
        let should = retestLock.xrdLocked { () -> Bool in
            guard Date().timeIntervalSince(lastRetestAt) > 30 else { return false }
            lastRetestAt = Date()
            return true
        }
        if should { await onNetworkFailure?() }
    }

    private func downloadData(path: String, fileURL: URL) async throws -> Data {
        var lastError: Error = ImagePipelineError.emptyData
        for attempt in 0..<3 {
            let host = hostProvider()
            guard let url = makeURL(path: path, host: host) else {
                throw ImagePipelineError.invalidPath(path)
            }
            var request = URLRequest(url: url)
            request.setValue(SiteConstants.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("https://\(host)/", forHTTPHeaderField: "Referer")
            request.setValue("image/webp,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            do {
                try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
                try await downloadGate.acquire()
                let data: Data
                do {
                    let (body, response) = try await Self.imageSession.data(for: request)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        throw ImagePipelineError.http(status: http.statusCode)
                    }
                    data = body
                } catch {
                    await downloadGate.release()
                    throw error
                }
                await downloadGate.release()
                guard data.count > 100 else { throw ImagePipelineError.emptyData }
                try? data.write(to: fileURL, options: .atomic)
                return data
            } catch {
                lastError = error
                XRDLog.write("图片下载失败 \(path) attempt=\(attempt) host=\(host): \(error.localizedDescription)")
                if attempt < 2 {
                    await retestThrottled()
                    try? await Task.sleep(nanoseconds: UInt64(300_000_000 * (attempt + 1)))
                }
            }
        }
        throw lastError
    }

    private func makeURL(path: String, host: String) -> URL? {
        if path.hasPrefix("https://") || path.hasPrefix("http://") {
            return URL(string: path)
        }
        var normalized = path
        if normalized.hasPrefix("//"), let url = URL(string: "https:" + normalized) {
            // //host/path 残留只留 path 走当前线路，拼双 host 必 404
            normalized = url.path
        }
        if !normalized.hasPrefix("/") { normalized = "/" + normalized }
        let encoded = normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? normalized
        return URL(string: "https://\(host)\(encoded)")
    }

    // MARK: 磁盘路径

    private func diskURL(for path: String) -> URL {
        cacheDirectory.appendingPathComponent(sha256Hex(path) + ".webp")
    }

    private func sha256Hex(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}


/// FIFO 并发闸门：同时最多 limit 个图片下载在跑，其余排队等位
actor DownloadGate {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            running = max(0, running - 1)
        } else {
            // 名额直接转交队首，running 不变
            waiters.removeFirst().resume()
        }
    }
}
