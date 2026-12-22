// 秀人岛 — 数据模型与分类定义
import Foundation

/// 一套图集的元数据（索引本地化：只存相对路径，换域名只换前缀）
struct GalleryItem: Identifiable, Codable, Hashable {
    // 唯一键用详情路径：slug-期号会撞（同系列同号不同套，如 ROSI 写真/口罩系列同号），撞 id 会串卡
    var id: String { detailPath }
    var categorySlug: String        // 站点分类 slug，如 XiuRen
    var categoryName: String        // 中文名，如 秀人网
    var number: Int                 // 期号
    var title: String               // 原始标题
    var model: String               // 模特名
    var date: String                // yyyy-MM-dd
    var coverPath: String           // 相对路径 /f01/...
    var detailPath: String          // 相对路径 /meitu/xxx-123.html
    var imageCount: Int?            // 总张数（详情解析后回填）
    var imagePaths: [String]?       // 内页相对路径（详情解析后回填）

    var dateGroupTitle: String {
        // 2026-02-04 -> 2026年2月4日
        let p = date.split(separator: "-")
        guard p.count == 3, let m = Int(p[1]), let d = Int(p[2]) else { return date }
        return "\(p[0])年\(m)月\(d)日"
    }
    var folderName: String { GalleryItem.sanitize(title) }
    static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        var out = s.components(separatedBy: bad).joined(separator: " ")
        out = out.trimmingCharacters(in: .whitespaces)
        if out.count > 120 { out = String(out.prefix(120)) }
        return out.isEmpty ? "未命名图集" : out
    }
}

struct CategoryDef: Identifiable, Codable, Hashable {
    var id: String { name }
    var name: String            // 中文名
    var group: String           // 秀人系列 / 丝袜美腿 / 知名机构
    var seedSlug: String?       // 种子 slug（运行时导航解析可覆盖）
    var seedPath: String?       // 种子列表路径（不在 /xiu-ren/ 下的分类写死，2026-12-22 实拉站点核实）
    var resolvedPath: String?   // 运行时解析到的列表路径，如 /xiu-ren/XiuRen/
    var totalSets: Int?         // 套数（运行时回填）
    var latestCoverPath: String?
    var latestNumber: Int?

    var listPath: String? {
        if let p = resolvedPath { return p }
        if let p = seedPath { return p }
        if let s = seedSlug { return "/xiu-ren/\(s)/" }
        return nil
    }
}

enum CategoryCatalog {
    static let groups = ["秀人系列", "丝袜美腿", "知名机构"]
    static let all: [CategoryDef] = [
        // 秀人系列（Jonny 02:33 CST 定版顺序）
        .init(name: "秀人网", group: "秀人系列", seedSlug: "XiuRen"),
        .init(name: "嗲囡囡", group: "秀人系列", seedSlug: "FeiLin"),
        .init(name: "花漾", group: "秀人系列", seedSlug: "HuaYang"),
        .init(name: "爱蜜社", group: "秀人系列", seedSlug: "IMiss"),
        .init(name: "语画界", group: "秀人系列", seedSlug: "XiaoYu"),
        .init(name: "星颜社", group: "秀人系列", seedSlug: "XingYan"),
        .init(name: "尤蜜荟", group: "秀人系列", seedSlug: "YouMi"),
        .init(name: "波萝社", group: "秀人系列", seedSlug: "BoLoli"),
        .init(name: "糖果画报", group: "秀人系列", seedSlug: "Candy"),
        .init(name: "御女郎", group: "秀人系列", seedSlug: "DKGirl"),
        .init(name: "花颜", group: "秀人系列", seedSlug: "HuaYan"),
        .init(name: "星乐园", group: "秀人系列", seedSlug: "LeYuan"),
        .init(name: "范模学院", group: "秀人系列", seedSlug: "MFStar"),
        .init(name: "猫萌榜", group: "秀人系列", seedSlug: "Kimoe"),
        .init(name: "蜜桃社", group: "秀人系列", seedSlug: "MiiTao"),
        .init(name: "薄荷叶", group: "秀人系列", seedSlug: "MintYe"),
        .init(name: "魅妍社", group: "秀人系列", seedSlug: "MiStar"),
        .init(name: "模特联盟", group: "秀人系列", seedSlug: "MTMeng"),
        .init(name: "美媛馆", group: "秀人系列", seedSlug: "MyGirl"),
        .init(name: "瑞丝馆", group: "秀人系列", seedSlug: "RuiSG"),
        .init(name: "顽味生活", group: "秀人系列", seedSlug: "Taste"),
        .init(name: "兔几盟", group: "秀人系列", seedSlug: "TuiGirl"),
        .init(name: "优星馆", group: "秀人系列", seedSlug: "UXing"),
        .init(name: "影私荟", group: "秀人系列", seedSlug: "WingS"),
        .init(name: "尤物馆", group: "秀人系列", seedSlug: "YouWu"),
        // 丝袜美腿（种子路径 2026-12-22 实拉站点核实，运行时解析可覆盖）
        .init(name: "ROSI写真", group: "丝袜美腿", seedSlug: "ROSI", seedPath: "/mei-tui/rosi/"),
        .init(name: "Beautyleg", group: "丝袜美腿", seedSlug: "Beautyleg", seedPath: "/mei-tui/beautyleg/"),
        // 知名机构（种子路径同上）
        .init(name: "雅拉伊", group: "知名机构", seedSlug: "YaLaYi", seedPath: "/zhi-ming/yalayi/"),
        .init(name: "果团网", group: "知名机构", seedSlug: "GirlT", seedPath: "/zhi-ming/girlt/"),
    ]
    static func category(forSlug slug: String) -> CategoryDef? {
        if let exact = all.first(where: { $0.seedSlug?.lowercased() == slug.lowercased() }) {
            return exact
        }
        // 子系列 slug（如 GirlT-xcjx / GirlT-tg）归到主分类
        let lowered = slug.lowercased()
        return all.first { def in
            guard let seed = def.seedSlug?.lowercased() else { return false }
            return lowered.hasPrefix(seed + "-") || lowered.hasPrefix(seed + "_")
        }
    }
}

/// 分类摘要（最新封面/期号/总套数，本地缓存秒开分类卡）
struct CategorySummary: Codable, Hashable {
    var coverPath: String
    var number: Int
    var totalSets: Int
    var updatedAt: Date
}

/// 已下载图集记录
struct DownloadedSet: Identifiable, Codable {
    var id: String { item.id }
    var item: GalleryItem
    var folderName: String
    var downloadedCount: Int
    var totalBytes: Int64
    var updatedAt: Date
    var complete: Bool { (item.imageCount ?? downloadedCount) <= downloadedCount && downloadedCount > 0 }
}

/// 幻灯片转场风格
enum SlideshowStyle: String, CaseIterable, Identifiable {
    case fade = "fade"
    case slide = "slide"
    case kenBurns = "kenBurns"
    case pageFlip = "pageFlip"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .fade: return "淡入淡出"
        case .slide: return "左右滑动"
        case .kenBurns: return "Ken Burns"
        case .pageFlip: return "翻页"
        }
    }
    var icon: String {
        switch self {
        case .fade: return "circle.lefthalf.filled"
        case .slide: return "arrow.left.arrow.right"
        case .kenBurns: return "arrow.up.left.and.arrow.down.right"
        case .pageFlip: return "book"
        }
    }
}

/// 保存位置：app 内 / 手机相册「秀人岛」/ 系统文件导出
enum SaveDestination: String, CaseIterable, Identifiable {
    case app = "app"
    case photos = "photos"
    case files = "files"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .app: return "App 内"
        case .photos: return "手机相册"
        case .files: return "文件"
        }
    }
    var icon: String {
        switch self {
        case .app: return "tray.and.arrow.down.fill"
        case .photos: return "photo.on.rectangle.angled"
        case .files: return "folder.fill"
        }
    }
}

/// 线路探针结果
struct MirrorProbe: Identifiable, Codable {
    var id: String { host }
    var host: String        // www.xiurendao.net
    var latencyMs: Int?     // nil = 不可用
    var isCurrent: Bool
}
