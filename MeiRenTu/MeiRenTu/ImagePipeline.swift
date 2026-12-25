// 美人图 — 图片管线：内存+磁盘缓存、降采样解码、带 Referer
import Foundation
import UIKit
import ImageIO
import CryptoKit

enum ImagePriority: Int { case low = 0, high = 1 }

/// 网络并发闸门（1.0.25）：总 4 路，低优先级最多占 3 路，给当前可见图留 1 路。
/// 旧版 6 路 FIFO 且离屏任务不取消，刷过去的原图堵死队列，后面全黑。
/// 等待可取消；同一 URL 被查看器点开时可从低优先级提升。
actor ImageGate {
    private struct Waiter {
        let id: UUID
        let key: String
        var priority: ImagePriority
        let continuation: CheckedContinuation<Bool, Never>
    }
    private var active = 0
    private var activeLow = 0
    private var waiters: [Waiter] = []

    func acquire(id: UUID, key: String, priority: ImagePriority) async -> Bool {
        if canRun(priority) {
            active += 1
            if priority == .low { activeLow += 1 }
            return true
        }
        return await withCheckedContinuation { waiters.append(Waiter(id: id, key: key, priority: priority, continuation: $0)) }
    }

    private func canRun(_ priority: ImagePriority) -> Bool {
        active < 4 && (priority == .high || activeLow < 3)
    }

    func boost(key: String) {
        for i in waiters.indices where waiters[i].key == key {
            waiters[i].priority = .high
        }
        pump()
    }

    func cancel(id: UUID) {
        if let i = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: i).continuation.resume(returning: false)
        }
    }

    func release(priority: ImagePriority) {
        active = max(0, active - 1)
        if priority == .low { activeLow = max(0, activeLow - 1) }
        pump()
    }

    private func pump() {
        while let i = waiters.indices
            .filter({ canRun(waiters[$0].priority) })
            .max(by: { waiters[$0].priority.rawValue < waiters[$1].priority.rawValue }) {
            let w = waiters.remove(at: i)
            active += 1
            if w.priority == .low { activeLow += 1 }
            w.continuation.resume(returning: true)
        }
    }
}

final class ImagePipeline {
    static let shared = ImagePipeline()
    private let memory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 4
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 60
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    private let fm = FileManager.default
    private let gate = ImageGate()
    /// 同 URL 在飞请求合并：网格预览与查看器原图是同一地址，
    /// 不许各下一遍（查看器黑图根源之一）。
    private final class InFlight {
        var task: Task<Data?, Never>!
        var subscribers = 0
    }
    private var inFlight: [String: InFlight] = [:]
    private let inFlightLock = NSLock()

    // 1.0.23: 缓存命名空间升级，1.0.20/21 的坏图缓存整体作废；
    // 旧 ImageCache 目录首次访问时删掉，不留残骸。
    private var cacheDir: URL {
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let old = caches.appendingPathComponent("ImageCache", isDirectory: true)
        if fm.fileExists(atPath: old.path) { try? fm.removeItem(at: old) }
        let dir = caches.appendingPathComponent("ImageCache-v2", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func key(_ url: String, _ maxPixel: Int) -> String {
        let hash = SHA256.hash(data: Data(url.utf8))
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        return "\(hex)-\(maxPixel)"
    }

    /// mmdb.cc 图片防盗链：Referer 带对应图集详情页（URL 路径含 12 位图集 ID）
    static func referer(for urlString: String) -> String {
        if let r = urlString.range(of: #"/(\d{12})/"#, options: .regularExpression) {
            let id = urlString[r].dropFirst().dropLast()
            return "https://meirentu.club/pic/\(id).html"
        }
        return "https://meirentu.club/"
    }

    func memoryImage(for url: String, maxPixel: Int) -> UIImage? {
        memory.object(forKey: key(url, maxPixel) as NSString)
    }

    /// 已加载预览（网格 500/封面 600 等任一尺寸）：查看器先显示它，
    /// 原图到位再换、失败保留预览不黑（1.0.24）。
    func previewImage(for url: String) -> UIImage? {
        for mp in [360, 500, 600, 300, 1600] {
            if let hit = memoryImage(for: url, maxPixel: mp) { return hit }
        }
        return nil
    }

    private func storeMemory(_ img: UIImage, key k: String) {
        let cost = Int(img.size.width * img.scale) * Int(img.size.height * img.scale) * 4
        memory.setObject(img, forKey: k as NSString, cost: max(cost, 1))
    }

    /// 只查缓存不联网：内存任一尺寸 / 磁盘原图字节解当前尺寸。
    /// 查看器点开已加载图走这里，零排队不黑（1.0.25）。
    func cachedImage(for urlString: String, maxPixel: Int) async -> UIImage? {
        let k = key(urlString, maxPixel)
        if let hit = memory.object(forKey: k as NSString) { return hit }
        if maxPixel > 600, let preview = previewImage(for: urlString) { return preview }
        for mp in [0, maxPixel, 360, 500, 600, 300, 1600, 3000] {
            let file = cacheDir.appendingPathComponent(key(urlString, mp))
            guard let data = try? Data(contentsOf: file) else { continue }
            guard Self.sniffFormat(data) != "unknown" else {
                try? fm.removeItem(at: file); continue
            }
            let img = await Task.detached(priority: .userInitiated) {
                Self.decode(data, maxPixel: maxPixel)
            }.value
            if let img {
                storeMemory(img, key: k)
                return img
            }
            AppLog.shared.log("image cache bad url=\(urlString) bytes=\(data.count) format=\(Self.sniffFormat(data))")
            try? fm.removeItem(at: file)
        }
        return nil
    }

    func image(for urlString: String, maxPixel: Int,
               priority: ImagePriority = .high) async -> UIImage? {
        let k = key(urlString, maxPixel)
        if let hit = memory.object(forKey: k as NSString) { return hit }
        // 磁盘命中直接解，不进网络队列；查看器预览命中也不重下原图字节
        if let cached = await cachedImage(for: urlString, maxPixel: maxPixel),
           maxPixel <= 600 || memory.object(forKey: k as NSString) != nil {
            return cached
        }
        guard let data = await fetchData(urlString, priority: priority) else { return nil }
        // 原图字节只存一份（key 0 尺寸），各尺寸共用，不重复占磁盘
        try? data.write(to: cacheDir.appendingPathComponent(key(urlString, 0)), options: .atomic)
        let img = await Task.detached(priority: .userInitiated) {
            Self.decode(data, maxPixel: maxPixel)
        }.value
        guard let img else { return nil }
        storeMemory(img, key: k)
        return img
    }

    /// 分享当前图片用：取原图数据（带 Referer），不走降采样
    func originalData(for urlString: String) async -> Data? {
        for mp in [0, 1600, 360, 500, 600, 300, 3000] {
            let file = cacheDir.appendingPathComponent(key(urlString, mp))
            if let data = try? Data(contentsOf: file),
               Self.sniffFormat(data) != "unknown", data.count > 512 {
                return data
            }
        }
        return await fetchData(urlString, priority: .high)
    }

    /// 合并同 URL 在飞请求 + 4 路优先闸门。订阅者全取消（离屏）才取消下载，
    /// 不让刷过去的图堵队列；查看器加入时提升优先级。
    private func fetchData(_ urlString: String, priority: ImagePriority) async -> Data? {
        let entry: InFlight = {
            inFlightLock.lock(); defer { inFlightLock.unlock() }
            if let existing = inFlight[urlString] {
                existing.subscribers += 1
                return existing
            }
            let created = InFlight()
            created.subscribers = 1
            let gateID = UUID()
            created.task = Task<Data?, Never> { [weak self] in
                guard let self else { return nil }
                let granted = await withTaskCancellationHandler {
                    await self.gate.acquire(id: gateID, key: urlString, priority: priority)
                } onCancel: {
                    Task { await self.gate.cancel(id: gateID) }
                }
                guard granted, !Task.isCancelled else { return nil }
                let data = await self.performFetch(urlString)
                await self.gate.release(priority: priority)
                return data
            }
            inFlight[urlString] = created
            return created
        }()
        if priority == .high {
            Task { await gate.boost(key: urlString) }
        }
        let data = await withTaskCancellationHandler {
            await entry.task.value
        } onCancel: { [weak self] in
            guard let self else { return }
            self.inFlightLock.lock()
            entry.subscribers -= 1
            let shouldCancel = entry.subscribers <= 0
            self.inFlightLock.unlock()
            if shouldCancel { entry.task.cancel() }
        }
        inFlightLock.lock()
        if inFlight[urlString] === entry { inFlight[urlString] = nil }
        inFlightLock.unlock()
        return Task.isCancelled ? nil : data
    }

    private func performFetch(_ urlString: String) async -> Data? {
        guard let url = URL(string: SiteClient.encodedURLString(urlString)) else {
            AppLog.shared.log("image bad url=\(urlString)")
            return nil
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue(Self.referer(for: urlString), forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else {
            AppLog.shared.log("image fetch fail url=\(urlString)")
            return nil
        }
        let format = Self.sniffFormat(data)
        let ctype = http.value(forHTTPHeaderField: "Content-Type") ?? "-"
        guard (200..<300).contains(http.statusCode), data.count > 512,
              format != "unknown" else {
            AppLog.shared.log("image bad url=\(urlString) status=\(http.statusCode) type=\(ctype) bytes=\(data.count) format=\(format)")
            return nil
        }
        return data
    }

    /// 文件头格式嗅探：后缀/Content-Type 都可能撒谎，以魔数为准
    static func sniffFormat(_ data: Data) -> String {
        let b = [UInt8](data.prefix(16))
        guard b.count >= 4 else { return "unknown" }
        if b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return "jpeg" }
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "png" }
        if b.count >= 12, String(bytes: b[0..<4], encoding: .ascii) == "RIFF",
           String(bytes: b[8..<12], encoding: .ascii) == "WEBP" { return "webp" }
        if b.count >= 12, String(bytes: b[4..<8], encoding: .ascii) == "ftyp" {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            if brand.hasPrefix("avif") || brand.hasPrefix("avis") { return "avif" }
            if brand.hasPrefix("heic") || brand.hasPrefix("heix")
                || brand.hasPrefix("mif1") { return "heic" }
        }
        if String(bytes: b[0..<4], encoding: .ascii) == "GIF8" { return "gif" }
        return "unknown"
    }

    static func decode(_ data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg).preparingForDisplay()
    }

    static func decodeFile(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).preparingForDisplay()
    }

    func cacheBytes() -> Int64 {
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(Int64(0)) { sum, f in
            sum + Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func clearCache() {
        memory.removeAllObjects()
        try? fm.removeItem(at: cacheDir)
    }
}
