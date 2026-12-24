// WallGo（壁纸走起）— Wallhaven API 数据模型。
// 容错解码（1.0.1 修复轮）：真机出现 HTTP 200 却整页解析失败。
// 本机用真实 API 响应（toplist/latest/random/categories/purity 多组合）
// 验证旧模型可解，说明真机响应形态有差异（字段缺失/类型混杂/单条坏数据）。
// 故全部字段改可选+灵活类型，单条坏数据跳过不整页失败。
import Foundation

struct Wallpaper: Codable, Identifiable, Hashable {
    let id: String
    let url: String
    let source: String
    let purity: String          // sfw / sketchy / nsfw
    let category: String        // general / anime / people
    let dimensionX: Int
    let dimensionY: Int
    let resolution: String
    let ratio: String
    let fileSize: Int
    let fileType: String
    let path: String            // 原图直链
    let thumbs: Thumbs
    let views: Int
    let favorites: Int
    let createdAt: String

    struct Thumbs: Codable, Hashable {
        let large: String
        let original: String
        let small: String
    }

    enum CodingKeys: String, CodingKey {
        case id, url, source, purity, category, resolution, ratio, path, thumbs, views, favorites
        case dimensionX = "dimension_x"
        case dimensionY = "dimension_y"
        case fileSize = "file_size"
        case fileType = "file_type"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = c.flexString(.id), !id.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .id, in: c, debugDescription: "wallpaper id missing")
        }
        self.id = id
        url = c.flexString(.url) ?? "https://wallhaven.cc/w/\(id)"
        source = c.flexString(.source) ?? ""
        purity = c.flexString(.purity) ?? "sfw"
        category = c.flexString(.category) ?? "general"
        dimensionX = c.flexInt(.dimensionX) ?? 0
        dimensionY = c.flexInt(.dimensionY) ?? 0
        resolution = c.flexString(.resolution)
            ?? (dimensionX > 0 && dimensionY > 0 ? "\(dimensionX)x\(dimensionY)" : "")
        ratio = c.flexString(.ratio) ?? ""
        fileSize = c.flexInt(.fileSize) ?? 0
        fileType = c.flexString(.fileType) ?? ""
        // thumbs 三档互为兜底；path 缺失时退到缩略图，保证能显示/能存
        let t = try? c.decode(Thumbs.self, forKey: .thumbs)
        let anyThumb = [t?.original, t?.large, t?.small]
            .compactMap { $0 }.first { !$0.isEmpty } ?? ""
        path = c.flexString(.path) ?? anyThumb
        thumbs = Thumbs(large: t?.large ?? anyThumb,
                        original: t?.original ?? anyThumb,
                        small: t?.small ?? anyThumb)
        views = c.flexInt(.views) ?? 0
        favorites = c.flexInt(.favorites) ?? 0
        createdAt = c.flexString(.createdAt) ?? ""
    }

    /// 实际宽高比（宽/高），网格按真实比例显示用；数据缺失退 9:16。
    var aspectRatio: Double {
        if dimensionX > 0, dimensionY > 0 {
            return Double(dimensionX) / Double(dimensionY)
        }
        if let r = Double(ratio), r > 0 { return r }
        return 9.0 / 16.0
    }

    var categoryTitle: String {
        switch category {
        case "anime": return "动漫"
        case "people": return "人物"
        default: return "通用"
        }
    }

    var purityTitle: String {
        switch purity {
        case "sketchy": return "擦边"
        case "nsfw": return "18+"
        default: return "安全"
        }
    }

    var fileSizeText: String {
        let mb = Double(fileSize) / 1048576.0
        return mb >= 1 ? String(format: "%.1f MB", mb)
                       : String(format: "%.0f KB", Double(fileSize) / 1024.0)
    }
}

extension Wallpaper.Thumbs {
    enum CodingKeys: String, CodingKey { case large, original, small }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        large = c.flexString(.large) ?? ""
        original = c.flexString(.original) ?? ""
        small = c.flexString(.small) ?? ""
    }
}

/// 灵活类型读取：字符串/数字混型、null、缺失都不抛错。
extension KeyedDecodingContainer {
    func flexString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) {
            return d == d.rounded() ? String(Int(d)) : String(d)
        }
        return nil
    }

    func flexInt(_ key: Key) -> Int? {
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int(s) }
        return nil
    }
}

struct SearchResponse: Decodable {
    let data: [Wallpaper]
    let meta: Meta

    struct Meta: Decodable {
        let currentPage: Int
        let lastPage: Int
        let perPage: Int
        let total: Int
        let seed: String?
        enum CodingKeys: String, CodingKey {
            case seed, total
            case currentPage = "current_page"
            case lastPage = "last_page"
            case perPage = "per_page"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            currentPage = c.flexInt(.currentPage) ?? 1
            lastPage = c.flexInt(.lastPage) ?? currentPage
            perPage = c.flexInt(.perPage) ?? 24
            total = c.flexInt(.total) ?? 0
            seed = c.flexString(.seed)
        }
        init(currentPage: Int, lastPage: Int, perPage: Int, total: Int, seed: String?) {
            self.currentPage = currentPage
            self.lastPage = lastPage
            self.perPage = perPage
            self.total = total
            self.seed = seed
        }
    }

    enum CodingKeys: String, CodingKey { case data, meta }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 单条坏数据跳过，不整页失败
        let lossy = (try? c.decode([LossyWallpaper].self, forKey: .data)) ?? []
        data = lossy.compactMap(\.value)
        meta = (try? c.decode(Meta.self, forKey: .meta))
            ?? Meta(currentPage: 1, lastPage: 1, perPage: 24, total: data.count, seed: nil)
    }

    private struct LossyWallpaper: Decodable {
        let value: Wallpaper?
        init(from decoder: Decoder) throws {
            value = try? Wallpaper(from: decoder)
        }
    }
}

/// 一次列表查询的完整参数（首页/分类共用）。
enum Orientation: String, CaseIterable {
    case portrait, landscape, all
    var title: String {
        switch self {
        case .portrait: return "竖屏"
        case .landscape: return "横屏"
        case .all: return "全部"
        }
    }
}

/// 分辨率筛选（Jonny 2026-12-24）：1080P/2K/4K/全部 单选，选中粉色，
/// 「全部」在最右边（1.0.9 多选去掉全部，1.0.11 恢复单选并移到右侧）。
/// atleast 按方向换算作清晰度下限，全部不带 atleast。
enum ResolutionTier: String, CaseIterable {
    case p1080, p2k, p4k, all
    var title: String {
        switch self {
        case .all: return "全部"
        case .p1080: return "1080P"
        case .p2k: return "2K"
        case .p4k: return "4K"
        }
    }
    var shortEdge: Int {
        switch self {
        case .all: return 0
        case .p1080: return 1080
        case .p2k: return 1440
        case .p4k: return 2160
        }
    }
    /// atleast 参数；全部方向按短边换算（两边都≥短边）。
    func atleast(for orientation: Orientation) -> String {
        let short = shortEdge
        let long = short * 16 / 9
        switch orientation {
        case .portrait: return "\(short)x\(long)"
        case .landscape: return "\(long)x\(short)"
        case .all: return "\(short)x\(short)"
        }
    }
}

/// 网格预览图三档（Jonny 2026-12-24）：标清=官网缩略图（默认），
/// 原图=网格加载原图降采样，渐进=缩略图占位、原图后台换上随刷随清。
enum GridPreviewMode: String, CaseIterable {
    case standard, original, progressive
    var title: String {
        switch self {
        case .standard: return "标清"
        case .original: return "原图"
        case .progressive: return "渐进"
        }
    }
}

/// 详情导航参数：整列图片+当前下标，详情页左右滑翻图用（手势模板）。
struct DetailRoute: Hashable {
    let items: [Wallpaper]
    let index: Int
}

struct FeedQuery: Equatable {
    var sorting: String = "toplist"     // toplist / date_added / random / relevance
    var categories: String = "111"      // general/anime/people 三位开关
    var keyword: String = ""            // q，支持 +必须 -排除
    var orientation: Orientation = .portrait
    var resolution: ResolutionTier = .p1080
}
