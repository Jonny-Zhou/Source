// WallGo（壁纸走起）— 图片管线：内存+磁盘有界缓存、降采样解码。
// 内存上限 64MB，磁盘上限 200MB（超限按最旧删除）。
// 1.0.3 加载优化（Jonny 反馈加载慢，缩略图仅约 26KB，慢在加载方式）：
// ①磁盘读+解码移出主线程（此前 SwiftUI task 在主线程解码，滚动卡顿）；
// ②同 URL 在途请求合并（网格/详情/预加载撞同一张图只下一次）；
// ③专用会话提高同主机并发连接；④下一屏预加载（FeedView 调用 prefetch）。
import Foundation
import UIKit
import ImageIO
import CryptoKit

final class ImagePipeline {
    static let shared = ImagePipeline()
    private let memory = NSCache<NSString, UIImage>()
    private let fm = FileManager.default
    private let diskLimit: Int64 = 200 * 1024 * 1024
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    init() {
        memory.totalCostLimit = 64 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 12
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    private var cacheDir: URL {
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent("ImageCache", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func key(_ url: String, _ maxPixel: Int) -> String {
        let hash = SHA256.hash(data: Data(url.utf8))
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        return "\(hex)-\(maxPixel)"
    }

    func memoryImage(for url: String, maxPixel: Int) -> UIImage? {
        memory.object(forKey: key(url, maxPixel) as NSString)
    }

    func image(for urlString: String, maxPixel: Int) async -> UIImage? {
        let k = key(urlString, maxPixel)
        if let hit = memory.object(forKey: k as NSString) { return hit }
        // 在途合并：同一张图多个调用方只发一次请求
        lock.lock()
        if let existing = inflight[k] {
            lock.unlock()
            return await existing.value
        }
        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.load(urlString: urlString, maxPixel: maxPixel, key: k)
        }
        inflight[k] = task
        lock.unlock()
        let result = await task.value
        lock.lock()
        inflight[k] = nil
        lock.unlock()
        return result
    }

    private func load(urlString: String, maxPixel: Int, key k: String) async -> UIImage? {
        let file = cacheDir.appendingPathComponent(k)
        // 磁盘读+解码在后台线程，不堵主线程滚动
        if let img = await Task.detached(priority: .userInitiated, operation: { () -> UIImage? in
            guard let data = try? Data(contentsOf: file) else { return nil }
            return Self.decode(data, maxPixel: maxPixel)
        }).value {
            store(img, key: k)
            return img
        }
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("WallGo/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count > 512 else { return nil }
        let img = await Task.detached(priority: .userInitiated) {
            Self.decode(data, maxPixel: maxPixel)
        }.value
        guard let img else { return nil }
        try? data.write(to: file, options: .atomic)
        pruneDiskIfNeeded()
        store(img, key: k)
        return img
    }

    /// 下一屏预加载：低优先级后台拉取，进内存+磁盘缓存，滑到即显。
    func prefetch(urls: [String], maxPixel: Int) {
        for url in urls where memoryImage(for: url, maxPixel: maxPixel) == nil {
            Task(priority: .utility) { [weak self] in
                _ = await self?.image(for: url, maxPixel: maxPixel)
            }
        }
    }

    // MARK: - 原图文件缓存（详情自动原图与下载复用同一份，Jonny 2026-12-24）

    /// 原图缓存文件（按原图 URL 哈希命名，与降采样图缓存同目录受 200MB 上限管）。
    func originalCacheFile(for urlString: String) -> URL {
        cacheDir.appendingPathComponent(key(urlString, 0) + "-orig")
    }

    func cachedOriginalFile(for urlString: String) -> URL? {
        let file = originalCacheFile(for: urlString)
        guard let attrs = try? fm.attributesOfItem(atPath: file.path),
              let size = attrs[.size] as? Int64, size > 512 else { return nil }
        return file
    }

    /// 把已下载的原图文件收进缓存（详情加载原图后调用，下载时直接复用）。
    func storeOriginal(file: URL, for urlString: String) {
        let dest = originalCacheFile(for: urlString)
        try? fm.removeItem(at: dest)
        try? fm.copyItem(at: file, to: dest)
        pruneDiskIfNeeded()
    }

    private func store(_ img: UIImage, key: String) {
        let cost = Int(img.size.width * img.size.height * 4)
        memory.setObject(img, forKey: key as NSString, cost: cost)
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

    private func pruneDiskIfNeeded() {
        guard cacheBytes() > diskLimit,
              let files = try? fm.contentsOfDirectory(
                at: cacheDir,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }
        var total = cacheBytes()
        for file in sorted where total > diskLimit {
            let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            try? fm.removeItem(at: file)
            total -= size
        }
    }
}
