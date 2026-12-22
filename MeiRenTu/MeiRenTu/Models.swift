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


    /// 标题里的模特名粗提取：[秀人付费] <模特> ... 取 ] 后第一个词
    var modelName: String {
        var t = title
        if let r = t.range(of: "]") { t = String(t[r.upperBound...]) }
        let parts = t.split(separator: " ")
        return parts.first.map(String.init) ?? ""
    }
}

/// 已下载图集记录
struct DownloadedSet: Identifiable, Codable, Hashable {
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

/// 合集分组（精品全集下的机构，如 XiuRen秀人网 -> /group/xiuren.html）
struct GroupRoute: Identifiable, Hashable {
    var name: String
    var path: String
    var id: String { path }
}

/// 热门搜索标签（带站点字体颜色）
struct HotTag: Identifiable, Hashable {
    var word: String
    var colorHex: String?
    var id: String { word }
}

/// 幻灯片转场（看图界面设置，参考秀人岛）
enum SlideshowStyle: String, CaseIterable, Identifiable {
    case fade, slide, kenBurns
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fade: return "淡入淡出"
        case .slide: return "左右滑动"
        case .kenBurns: return "Ken Burns"
        }
    }
    var icon: String {
        switch self {
        case .fade: return "circle.lefthalf.filled"
        case .slide: return "arrow.left.arrow.right"
        case .kenBurns: return "arrow.up.left.and.arrow.down.right"
        }
    }
}
