// 美人图 — 图片管线：内存+磁盘缓存、降采样解码、带 Referer
// 1.0.21 照秀人岛管线重修：下载闸门6+连接6（12并发打图床限流整页黑格）；
// 解码兜底链（1.0.20 严判 statusComplete+黑图采样把真图拒之门外）；
// 请求合并、内存上限带 cost 保留。
import Foundation
import UIKit
import ImageIO
import CryptoKit

final class ImagePipeline {
    static let shared = ImagePipeline()
    private let memory = NSCache<NSString, UIImage>()
    private let fm = FileManager.default
    private let lock = NSLock()
    /// 同一 URL 只下载一次（不同 maxPixel 共用原图数据，各自解码）
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private let session: URLSession
    /// 下载并发闸门（照秀人岛）：网格+预取同时涌入时限流，避免打爆图床整页黑格
    private let downloadGate = MRTDownloadGate(limit: 6)

    private init() {
        memory.totalCostLimit = 128 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 20
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    private var cacheDir: URL {
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent("ImageCacheV2", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func memKey(_ url: String, _ maxPixel: Int) -> String {
        "\(url)#\(maxPixel)"
    }

    private func diskKey(_ url: String) -> String {
        let hash = SHA256.hash(data: Data(url.utf8))
        return hash.map { String(format: "%02x", $0) }.joined()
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
        memory.object(forKey: memKey(url, maxPixel) as NSString)
    }

    private func storeMemory(_ img: UIImage, url: String, maxPixel: Int) {
        let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
        memory.setObject(img, forKey: memKey(url, maxPixel) as NSString, cost: max(cost, 1))
    }

    func image(for urlString: String, maxPixel: Int) async -> UIImage? {
        if let hit = memoryImage(for: urlString, maxPixel: maxPixel) { return hit }
        // 磁盘原图（只存一份，不按尺寸重复下载）
        let file = cacheDir.appendingPathComponent(diskKey(urlString))
        if let data = try? Data(contentsOf: file) {
            if let img = await Self.decodeOffMain(data, maxPixel: maxPixel) {
                storeMemory(img, url: urlString, maxPixel: maxPixel)
                return img
            }
            // 磁盘文件解不出：删掉重下
            try? fm.removeItem(at: file)
            AppLog.shared.log("image cache bad evict \(urlString.suffix(40))")
        }
        // 网络：合并同 URL 请求，解码失败自动重试
        for attempt in 0..<3 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
            }
            guard let data = await download(urlString, noCache: attempt > 0) else { continue }
            guard let img = await Self.decodeOffMain(data, maxPixel: maxPixel) else {
                AppLog.shared.log("image decode bad retry=\(attempt) \(urlString.suffix(40))")
                continue
            }
            try? data.write(to: file, options: .atomic)
            storeMemory(img, url: urlString, maxPixel: maxPixel)
            return img
        }
        return nil
    }

    /// 并发预加载（图集网格/查看器邻页），请求合并+连接上限控速
    func prefetch(_ urls: [String], maxPixel: Int) async {
        let capped = Array(urls.prefix(24))
        await withTaskGroup(of: Void.self) { group in
            var iterator = capped.makeIterator()
            var running = 0
            while running < 4, let u = iterator.next() {
                running += 1
                group.addTask { _ = await self.image(for: u, maxPixel: maxPixel) }
            }
            while await group.next() != nil {
                if Task.isCancelled { group.cancelAll(); return }
                if let u = iterator.next() {
                    group.addTask { _ = await self.image(for: u, maxPixel: maxPixel) }
                }
            }
        }
    }

    private func download(_ urlString: String, noCache: Bool) async -> Data? {
        let task: Task<Data?, Never> = lock.withLock {
            if let existing = inFlight[urlString] { return existing }
            let gate = downloadGate
            let created = Task<Data?, Never> { [session, gate] in
                guard let url = URL(string: urlString) else { return nil }
                var req = URLRequest(url: url)
                req.setValue(Self.referer(for: urlString), forHTTPHeaderField: "Referer")
                req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                             forHTTPHeaderField: "User-Agent")
                if noCache {
                    req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                }
                await gate.acquire()
                let result = try? await session.data(for: req)
                await gate.release()
                guard let (data, resp) = result,
                      let http = resp as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      data.count > 100 else { return nil }
                return data
            }
            inFlight[urlString] = created
            return created
        }
        let data = await task.value
        lock.withLock {
            if inFlight[urlString] == task { inFlight[urlString] = nil }
        }
        return data
    }

    /// 解码离主线程 + 完整性/黑图校验：截断图、占位黑图一律判坏
    static func decodeOffMain(_ data: Data, maxPixel: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            decode(data, maxPixel: maxPixel)
        }.value
    }

    /// 解码兜底链（照秀人岛）：缩略图→原图→UIImage(data)。
    /// 1.0.20 严判 statusComplete+黑图采样，真图被拒 = 已加载却全黑。
    static func decode(_ data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        if maxPixel > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
               cg.width > 8, cg.height > 8 {
                return UIImage(cgImage: cg).preparingForDisplay() ?? UIImage(cgImage: cg)
            }
        }
        if let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return UIImage(cgImage: cg)
        }
        return UIImage(data: data)
    }


    static func decodeFile(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              cg.width > 8, cg.height > 8 else { return nil }
        return UIImage(cgImage: cg).preparingForDisplay()
    }

    func cacheBytes() -> Int64 {
        var total: Int64 = 0
        for name in ["ImageCache", "ImageCacheV2"] {
            let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(name, isDirectory: true)
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
            total += files.reduce(Int64(0)) { sum, f in
                sum + Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    func clearCache() {
        memory.removeAllObjects()
        for name in ["ImageCache", "ImageCacheV2"] {
            let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(name, isDirectory: true)
            try? fm.removeItem(at: dir)
        }
    }
}

extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}

/// FIFO 并发闸门（照秀人岛 DownloadGate）
actor MRTDownloadGate {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(limit: Int) { self.limit = limit }
    func acquire() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        if waiters.isEmpty { running = max(0, running - 1) }
        else { waiters.removeFirst().resume() }
    }
}
