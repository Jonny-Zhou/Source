// 美人图 — 数据模型
import Foundation

/// 一套图集（id = 站点详情 ID，本地缓存/下载的 key）
struct GalleryItem: Identifiable, Codable, Hashable {
    var id: String                  // 详情 ID，如 869798463643
    var title: String
    var coverURL: String
    var date: String                // yyyy-MM-dd，可空
    var views: String               // 浏览数原文，可空
    var detailPath: String          // /pic/<id>.html
    var imageCount: Int?            // 总张数（详情解析后回填）
    var intro: String?              // 简介（详情解析后回填）

    var dateGroupTitle: String {
        let p = date.split(separator: "-")
        guard p.count == 3, let m = Int(p[1]), let d = Int(p[2]) else {
            return date.isEmpty ? "图集" : date
        }
        return "\(p[0])年\(m)月\(d)日"
    }

    /// 标题里的模特名粗提取：[秀人付费] <模特> ... 取 ] 后第一个词
    var modelName: String {
        var t = title
        if let r = t.range(of: "]") { t = String(t[r.upperBound...]) }
        let parts = t.split(separator: " ")
        return parts.first.map(String.init) ?? ""
    }
}

/// 已下载图集记录
struct DownloadedSet: Identifiable, Codable {
    var id: String { item.id }
    var item: GalleryItem
    var imageFiles: [String]        // Downloads/<id>/ 下文件名，按序
    var totalBytes: Int64
    var updatedAt: Date
    var complete: Bool {
        if let total = item.imageCount { return imageFiles.count >= total }
        return !imageFiles.isEmpty
    }
}

/// 五页签
enum AppTab: Int, CaseIterable, Identifiable {
    case home, featured, collections, downloads, settings
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .home: return "首页"
        case .featured: return "精选"
        case .collections: return "合集"
        case .downloads: return "下载"
        case .settings: return "设置"
        }
    }
    var icon: String {
        switch self {
        case .home: return "house"
        case .featured: return "sparkles"
        case .collections: return "square.stack"
        case .downloads: return "arrow.down.circle"
        case .settings: return "gearshape"
        }
    }
}
