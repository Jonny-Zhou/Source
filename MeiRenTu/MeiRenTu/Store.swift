// 美人图 — 本地存储：日志、下载、设置
import Foundation
import UIKit

/// 日志集中 Documents/Logs/MeiRenTu.log
final class AppLog {
    static let shared = AppLog()
    private let queue = DispatchQueue(label: "meirentu.log")
    private var fileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("MeiRenTu.log")
    }
    func log(_ msg: String) {
        queue.async {
            let line = "[\(Date())] \(msg)\n"
            if let data = line.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: self.fileURL.path),
                   let h = try? FileHandle(forWritingTo: self.fileURL) {
                    h.seekToEndOfFile(); h.write(data); try? h.close()
                } else {
                    try? data.write(to: self.fileURL)
                }
            }
        }
    }
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var downloads: [DownloadedSet] = []
    @Published var downloading: [String: Double] = [:]   // id -> 0...1
    /// 我的收藏：只存图集链接/封面/标题，不下载图片（Jonny 2026-12-25）
    @Published var favorites: [GalleryItem] = []

    private let fm = FileManager.default
    var downloadsRoot: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private var indexURL: URL { downloadsRoot.appendingPathComponent("index.json") }
    private var favoritesURL: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Favorites", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("favorites.json")
    }

    init() { loadIndex(); loadFavorites() }

    func loadFavorites() {
        guard let data = try? Data(contentsOf: favoritesURL),
              var list = try? JSONDecoder().decode([GalleryItem].self, from: data) else { return }
        // 1.0.23: 已存收藏的 href 残片标题清洗掉，清洗后为空的用图集 ID 兜底
        for i in list.indices {
            let cleaned = SiteClient.cleanTitle(list[i].title)
            list[i].title = cleaned.isEmpty ? "图集 \(list[i].id)" : cleaned
        }
        favorites = list
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            try? data.write(to: favoritesURL, options: .atomic)
        }
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains { $0.id == id } }

    func toggleFavorite(_ item: GalleryItem) {
        if isFavorite(item.id) {
            favorites.removeAll { $0.id == item.id }
            AppLog.shared.log("favorite remove \(item.id)")
        } else {
            favorites.insert(item, at: 0)
            AppLog.shared.log("favorite add \(item.id)")
        }
        saveFavorites()
    }

    func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([DownloadedSet].self, from: data) else { return }
        downloads = list.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(downloads) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func isDownloaded(_ id: String) -> Bool { downloads.contains { $0.id == id } }

    func localImageURLs(for set: DownloadedSet) -> [URL] {
        let dir = downloadsRoot.appendingPathComponent(set.item.id, isDirectory: true)
        return set.imageFiles.map { dir.appendingPathComponent($0) }
    }

    /// 整套下载：普通 URLSession 多并发（6 路），失败重试一次
    func download(item: GalleryItem, imageURLs: [String]) async {
        guard downloading[item.id] == nil, !imageURLs.isEmpty else { return }
        downloading[item.id] = 0
        defer { downloading[item.id] = nil }
        let dir = downloadsRoot.appendingPathComponent(item.id, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var files: [String] = []
        var bytes: Int64 = 0
        var done = 0
        let total = imageURLs.count
        await withTaskGroup(of: (Int, String?, Int64).self) { group in
            var next = 0
            func enqueue(_ i: Int) {
                let urlString = imageURLs[i]
                group.addTask {
                    for attempt in 0..<2 {
                        if attempt > 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
                        guard let url = URL(string: urlString) else { break }
                        var req = URLRequest(url: url)
                        req.setValue(ImagePipeline.referer(for: urlString), forHTTPHeaderField: "Referer")
                        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                                     forHTTPHeaderField: "User-Agent")
                        if let (data, resp) = try? await URLSession.shared.data(for: req),
                           let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                           data.count > 1024 {
                            let ext = (url.pathExtension.isEmpty ? "jpg" : url.pathExtension).lowercased()
                            let name = String(format: "%04d.%@", i + 1, ext)
                            let dest = dir.appendingPathComponent(name)
                            if (try? data.write(to: dest, options: .atomic)) != nil {
                                return (i, name, Int64(data.count))
                            }
                        }
                    }
                    return (i, nil, 0)
                }
            }
            while next < min(6, total) { enqueue(next); next += 1 }
            var results: [Int: (String, Int64)] = [:]
            for await (i, name, size) in group {
                if let name { results[i] = (name, size) }
                done += 1
                downloading[item.id] = Double(done) / Double(total)
                if next < total { enqueue(next); next += 1 }
            }
            for i in 0..<total {
                if let (name, size) = results[i] { files.append(name); bytes += size }
            }
        }
        var recordItem = item
        if recordItem.imageCount == nil { recordItem.imageCount = total }
        let record = DownloadedSet(item: recordItem, imageFiles: files,
                                   totalBytes: bytes, updatedAt: Date())
        downloads.removeAll { $0.id == item.id }
        downloads.insert(record, at: 0)
        saveIndex()
        AppLog.shared.log("download \(item.id) \(files.count)/\(total) bytes=\(bytes)")
    }

    func deleteDownload(_ set: DownloadedSet) {
        let dir = downloadsRoot.appendingPathComponent(set.item.id, isDirectory: true)
        try? fm.removeItem(at: dir)
        downloads.removeAll { $0.id == set.id }
        saveIndex()
    }

    var downloadsBytes: Int64 { downloads.reduce(0) { $0 + $1.totalBytes } }
}
