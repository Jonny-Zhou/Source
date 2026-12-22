// 美人图 — 图片管线：内存+磁盘缓存、降采样解码、带 Referer
import Foundation
import UIKit
import ImageIO
import CryptoKit

final class ImagePipeline {
    static let shared = ImagePipeline()
    private let memory = NSCache<NSString, UIImage>()
    private let fm = FileManager.default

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

    func image(for urlString: String, maxPixel: Int) async -> UIImage? {
        let k = key(urlString, maxPixel)
        if let hit = memory.object(forKey: k as NSString) { return hit }
        let file = cacheDir.appendingPathComponent(k)
        if let data = try? Data(contentsOf: file), let img = Self.decode(data, maxPixel: maxPixel) {
            memory.setObject(img, forKey: k as NSString)
            return img
        }
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(Self.referer(for: urlString), forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count > 512,
              let img = Self.decode(data, maxPixel: maxPixel) else { return nil }
        try? data.write(to: file, options: .atomic)
        memory.setObject(img, forKey: k as NSString)
        return img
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
