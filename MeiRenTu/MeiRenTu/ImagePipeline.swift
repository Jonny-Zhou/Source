// 美人图 — 图片管线：内存+磁盘缓存、降采样解码、带 Referer
import Foundation
import UIKit
import ImageIO
import CryptoKit

/// 网络并发闸门：详情网格几十格同时下原图会打爆图床限流，
/// 前几张能显示、后面全黑（Jonny 2026-12-25 实测）。限 6 路。
actor ImageGate {
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func acquire() async {
        if active < 6 { active += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        if waiters.isEmpty { active = max(0, active - 1) }
        else { waiters.removeFirst().resume() }
    }
}

final class ImagePipeline {
    static let shared = ImagePipeline()
    private let memory = NSCache<NSString, UIImage>()
    private let fm = FileManager.default
    private let gate = ImageGate()
    /// 同 URL 在飞请求合并：网格预览与查看器原图是同一地址，
    /// 不许各下一遍（查看器黑图根源之一）。
    private var inFlight: [String: Task<Data?, Never>] = [:]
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
        for mp in [500, 600, 300, 1600] {
            if let hit = memoryImage(for: url, maxPixel: mp) { return hit }
        }
        return nil
    }

    func image(for urlString: String, maxPixel: Int) async -> UIImage? {
        let k = key(urlString, maxPixel)
        if let hit = memory.object(forKey: k as NSString) { return hit }
        // 磁盘存的是原图字节：任一尺寸的缓存文件都能解出当前尺寸，
        // 预览下过就不再为查看器重下同一地址。
        for mp in [maxPixel, 500, 600, 300, 1600, 3000] {
            let file = cacheDir.appendingPathComponent(key(urlString, mp))
            guard let data = try? Data(contentsOf: file) else { continue }
            if Self.sniffFormat(data) != "unknown",
               let img = Self.decode(data, maxPixel: maxPixel) {
                memory.setObject(img, forKey: k as NSString)
                return img
            }
            AppLog.shared.log("image cache bad url=\(urlString) bytes=\(data.count) format=\(Self.sniffFormat(data))")
            try? fm.removeItem(at: file)
        }
        guard let data = await fetchData(urlString),
              let img = Self.decode(data, maxPixel: maxPixel) else { return nil }
        try? data.write(to: cacheDir.appendingPathComponent(k), options: .atomic)
        memory.setObject(img, forKey: k as NSString)
        return img
    }

    /// 分享当前图片用：取原图数据（带 Referer），不走降采样
    func originalData(for urlString: String) async -> Data? {
        for mp in [1600, 500, 600, 300, 3000] {
            let file = cacheDir.appendingPathComponent(key(urlString, mp))
            if let data = try? Data(contentsOf: file),
               Self.sniffFormat(data) != "unknown", data.count > 512 {
                return data
            }
        }
        return await fetchData(urlString)
    }

    /// 合并同 URL 在飞请求 + 6 路闸门，校验状态/格式后回数据。
    private func fetchData(_ urlString: String) async -> Data? {
        let task: Task<Data?, Never> = {
            inFlightLock.lock(); defer { inFlightLock.unlock() }
            if let existing = inFlight[urlString] { return existing }
            let created = Task<Data?, Never> { [weak self] in
                guard let self else { return nil }
                await self.gate.acquire()
                let data = await self.performFetch(urlString)
                await self.gate.release()
                self.inFlightLock.lock()
                self.inFlight[urlString] = nil
                self.inFlightLock.unlock()
                return data
            }
            inFlight[urlString] = created
            return created
        }()
        return await task.value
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
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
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
