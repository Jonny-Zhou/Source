import Foundation

/// DeskTidy 侧的整理逻辑：宿主只给应用清单与当前布局、只收新布局，
/// 分组、排序、建文件夹全在这里算。
///
/// 基本模型：
/// - 桌面散装应用 = pages 上的 app: 项。Dock 不动，已在用户文件夹里的应用不动。
/// - settings / sidestore / 已有文件夹图标是「钉住项」，保持其在展开顺序中的位置：
///   先排散装序列，再把钉住项按原展开下标插回。
/// - 只排安卓 + 经典/混排是位置保持式：iOS 散装保持原展开位置，
///   安卓散装只在安卓原占的展开位置之间重排。
/// - 只排安卓 + 建文件夹类：文件夹序列放在第一个安卓位置处，其余安卓位置收拢，
///   iOS 散装保持相对顺序。
/// 发送前做完整性校验（每个应用恰好一次、文件夹引用齐全等），不过校验不发送。

enum GroupingMode: String, CaseIterable {
    case classic      // 经典：iOS 靠前、安卓靠后
    case mixed        // 混排：iOS 与安卓一起排
    case byType       // 按类型建文件夹
    case androidPack  // 安卓打包文件夹（名为 Android）

    var title: String {
        switch self {
        case .classic: return "经典"
        case .mixed: return "混排"
        case .byType: return "按类型建文件夹"
        case .androidPack: return "安卓打包文件夹"
        }
    }

    var subtitle: String {
        switch self {
        case .classic: return "iOS 靠前、安卓靠后"
        case .mixed: return "iOS 与安卓一起排"
        case .byType: return "同类应用收进类型文件夹"
        case .androidPack: return "安卓应用收进名为 Android 的文件夹"
        }
    }
}

enum SortMode: String, CaseIterable {
    case name         // 名称
    case installed    // 安装时间（新→旧）
    case launchCount  // 启动次数（多→少）
    case lastLaunched // 最近启动（新→旧）

    var title: String {
        switch self {
        case .name: return "名称"
        case .installed: return "安装时间"
        case .launchCount: return "启动次数"
        case .lastLaunched: return "最近启动"
        }
    }

    var subtitle: String {
        switch self {
        case .name: return "按名称排序"
        case .installed: return "新装的靠前"
        case .launchCount: return "启动次数从 ZC 2.0.0.51 起统计"
        case .lastLaunched: return "最近打开的靠前"
        }
    }
}

struct OrganizeOptions {
    var grouping: GroupingMode
    var sort: SortMode
    var androidOnly: Bool
}

struct ComputedLayout {
    var pages: [[String]]
    var folders: [String: HostFolder]
}

enum OrganizeError: Error {
    case invalid(String)

    var message: String {
        switch self {
        case .invalid(let text): return text
        }
    }
}

enum Organizer {
    // MARK: - 分类

    /// 类型文件夹的序列顺序。
    static let typeOrder = ["社交", "视频", "音乐", "游戏", "购物", "金融", "办公", "工具", "生活", "阅读"]

    /// 关键词表（名称 + bundleId，大小写不敏感）。
    /// 匹配时较长的关键词优先（让「微信读书」「QQ音乐」这类具体词命中自己的类型），
    /// 等长时按表序首命中。
    static let keywordTable: [(type: String, keywords: [String])] = [
        ("社交", ["微信", "wechat", "tencent.xin", "qq", "微博", "weibo", "陌陌", "探探",
                  "telegram", "whatsapp", "discord", "钉钉", "企业微信", "飞书", "feishu"]),
        ("视频", ["抖音", "douyin", "快手", "kuaishou", "bilibili", "b站", "爱奇艺", "iqiyi",
                  "优酷", "youku", "腾讯视频", "youtube", "netflix", "西瓜", "微视", "视频", "tv", "影"]),
        ("音乐", ["网易云音乐", "qq音乐", "spotify", "酷狗", "酷我", "音乐", "music"]),
        ("游戏", ["游戏", "game", "王者", "原神", "genshin", "和平精英", "明日方舟", "2048", "cows"]),
        ("购物", ["淘宝", "taobao", "京东", "jd", "拼多多", "pinduoduo", "闲鱼", "唯品会", "amazon"]),
        ("金融", ["支付宝", "alipay", "银行", "bank", "招商", "云闪付", "股票", "证券"]),
        ("办公", ["wps", "office", "word", "excel", "notion", "印象笔记", "石墨", "腾讯文档", "文档"]),
        ("阅读", ["微信读书", "阅读", "书", "novel", "kindle", "知乎", "zhihu"]),
        ("生活", ["美团", "饿了么", "大众点评", "地图", "map", "天气", "weather", "12306", "滴滴", "健康"]),
        ("工具", ["文件", "file", "管理器", "浏览器", "browser", "via", "夸克", "下载",
                  "计算器", "calculator", "设置", "工具"]),
    ]

    /// 宿主 category（iOS 的 LSApplicationCategoryType）映射，关键词未命中时用。
    static let categoryMap: [String: String] = [
        "games": "游戏",
        "social-networking": "社交",
        "music": "音乐",
        "photo-video": "视频",
        "entertainment": "视频",
        "shopping": "购物",
        "finance": "金融",
        "productivity": "办公",
        "business": "办公",
        "books": "阅读",
        "news": "阅读",
        "education": "阅读",
        "lifestyle": "生活",
        "travel": "生活",
        "food-drink": "生活",
        "sports": "生活",
        "health-fitness": "生活",
        "weather": "生活",
        "navigation": "生活",
        "medical": "生活",
        "utilities": "工具",
        "reference": "工具",
        "developer-tools": "工具",
        "graphics-design": "工具",
    ]

    static func classify(_ app: HostApp) -> String? {
        let haystack = (app.name + " " + (app.bundleId ?? "")).lowercased()
        var bestType: String?
        var bestLength = 0
        for entry in keywordTable {
            for keyword in entry.keywords {
                let needle = keyword.lowercased()
                if needle.count > bestLength && haystack.contains(needle) {
                    bestType = entry.type
                    bestLength = needle.count
                }
            }
        }
        if let bestType { return bestType }
        guard var category = app.category?.lowercased() else { return nil }
        if category.hasPrefix("public.app-category.") {
            category = String(category.dropFirst("public.app-category.".count))
        }
        return categoryMap[category]
    }

    // MARK: - 排序

    /// 主排序键比较；并列时依次用最近启动、名称兜底，最后用 key 保稳定。
    static func sorted(_ apps: [HostApp], by mode: SortMode) -> [HostApp] {
        apps.sorted { a, b in
            switch mode {
            case .name:
                let c = a.name.localizedStandardCompare(b.name)
                if c != .orderedSame { return c == .orderedAscending }
            case .installed:
                if let c = compareDesc(a.installedAt, b.installedAt) { return c }
            case .launchCount:
                let ca = a.launchCount ?? 0, cb = b.launchCount ?? 0
                if ca != cb { return ca > cb }
            case .lastLaunched:
                if let c = compareDesc(a.lastLaunchedAt, b.lastLaunchedAt) { return c }
            }
            if mode != .lastLaunched, let c = compareDesc(a.lastLaunchedAt, b.lastLaunchedAt) { return c }
            let c = a.name.localizedStandardCompare(b.name)
            if c != .orderedSame { return c == .orderedAscending }
            return a.key < b.key
        }
    }

    /// 降序比较（nil 排最后）；相等或同为 nil 时返回 nil 表示继续兜底。
    private static func compareDesc(_ a: Double?, _ b: Double?) -> Bool? {
        switch (a, b) {
        case (nil, nil): return nil
        case (nil, _): return false
        case (_, nil): return true
        case let (x?, y?): return x == y ? nil : x > y
        }
    }

    // MARK: - 布局计算

    static func computeLayout(apps: [HostApp], layout: HostLayout,
                              options: OrganizeOptions) -> Result<ComputedLayout, OrganizeError> {
        let appByKey = Dictionary(apps.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let expanded = layout.pages.flatMap { $0 }

        func looseApp(of itemId: String) -> HostApp? {
            guard itemId.hasPrefix("app:") else { return nil }
            return appByKey[String(itemId.dropFirst("app:".count))]
        }

        let looseApps: [HostApp] = expanded.compactMap { looseApp(of: $0) }
        let iosLoose = looseApps.filter { !$0.isAndroid }
        let androidLoose = looseApps.filter { $0.isAndroid }
        let pinned: [(index: Int, itemId: String)] = expanded.enumerated()
            .compactMap { index, itemId -> (index: Int, itemId: String)? in
                looseApp(of: itemId) == nil ? (index: index, itemId: itemId) : nil
            }

        // 宿主清单里有、但布局里 nowhere 的应用（正常不应出现）：排到桌面末尾，
        // 保证发送的布局里每个应用恰好出现一次。
        var placed = Set(expanded)
        placed.formUnion(layout.dock)
        for folder in layout.folders.values { placed.formUnion(folder.items) }
        let orphans = sorted(apps.filter { !placed.contains($0.itemId) }, by: options.sort)

        var folders = layout.folders

        func existingFolderId(named name: String) -> String? {
            folders.keys.sorted().first {
                folders[$0]?.name.trimmingCharacters(in: .whitespaces)
                    .caseInsensitiveCompare(name) == .orderedSame
            }
        }

        func mergeIntoExisting(_ fid: String, _ group: [HostApp]) {
            guard var folder = folders[fid] else { return }
            for app in sorted(group, by: options.sort) where !folder.items.contains(app.itemId) {
                folder.items.append(app.itemId)
            }
            folders[fid] = folder
        }

        func makeFolder(named name: String, _ group: [HostApp]) -> String {
            let fid = "dt-" + UUID().uuidString.lowercased()
            folders[fid] = HostFolder(name: name, items: sorted(group, by: options.sort).map { $0.itemId })
            return "folder:\(fid)"
        }

        /// 按类型分组处理一组散装应用：返回文件夹序列（按类型顺序）与留散装的应用。
        /// 已有同名文件夹时并入（该文件夹保持钉住位置），不再新建；
        /// 无同名文件夹时每类 ≥2 个才建，1 个的留散装。
        func typeFolders(from pool: [HostApp]) -> (folderItems: [String], looseTail: [HostApp]) {
            var groups: [String: [HostApp]] = [:]
            var tail: [HostApp] = []
            for app in pool {
                if let type = classify(app) {
                    groups[type, default: []].append(app)
                } else {
                    tail.append(app)
                }
            }
            var folderItems: [String] = []
            for type in typeOrder {
                guard let group = groups[type], !group.isEmpty else { continue }
                if let fid = existingFolderId(named: type) {
                    mergeIntoExisting(fid, group)
                } else if group.count >= 2 {
                    folderItems.append(makeFolder(named: type, group))
                } else {
                    tail.append(contentsOf: group)
                }
            }
            return (folderItems, tail)
        }

        /// 安卓打包：全部安卓散装进名为 Android 的文件夹（已有则并入）。
        func androidFolderItem() -> String? {
            guard !androidLoose.isEmpty else { return nil }
            if let fid = existingFolderId(named: "Android") {
                mergeIntoExisting(fid, androidLoose)
                return nil
            }
            return makeFolder(named: "Android", androidLoose)
        }

        var finalExpanded: [String]

        if options.androidOnly && (options.grouping == .classic || options.grouping == .mixed) {
            // 位置保持式：钉住项与 iOS 散装原地不动，安卓散装在安卓原占位置之间重排。
            let androidIds = Set(androidLoose.map { $0.itemId })
            var queue = sorted(androidLoose, by: options.sort).map { $0.itemId }
            finalExpanded = expanded.map { itemId in
                guard androidIds.contains(itemId), !queue.isEmpty else { return itemId }
                return queue.removeFirst()
            }
        } else {
            let stream: [String]
            switch (options.androidOnly, options.grouping) {
            case (false, .classic):
                stream = (sorted(iosLoose, by: options.sort) + sorted(androidLoose, by: options.sort))
                    .map { $0.itemId }
            case (false, .mixed):
                stream = sorted(looseApps, by: options.sort).map { $0.itemId }
            case (false, .byType):
                let (folderItems, tail) = typeFolders(from: looseApps)
                stream = folderItems + sorted(tail, by: options.sort).map { $0.itemId }
            case (false, .androidPack):
                var items = sorted(iosLoose, by: options.sort).map { $0.itemId }
                if let folderItem = androidFolderItem() { items.append(folderItem) }
                stream = items
            case (true, .byType):
                // 只对安卓散装分类；文件夹序列放在第一个安卓位置，其余安卓位置收拢。
                let (folderItems, tail) = typeFolders(from: androidLoose)
                let block = folderItems + sorted(tail, by: options.sort).map { $0.itemId }
                stream = insertingBlock(block, into: looseApps)
            case (true, .androidPack):
                let block = androidFolderItem().map { [$0] } ?? []
                stream = insertingBlock(block, into: looseApps)
            case (true, .classic), (true, .mixed):
                stream = looseApps.map { $0.itemId } // 不会走到：上面已位置保持式处理
            }
            // 钉住项按原展开下标插回。
            var result = stream
            for pin in pinned {
                result.insert(pin.itemId, at: min(pin.index, result.count))
            }
            finalExpanded = result
        }

        finalExpanded.append(contentsOf: orphans.map { $0.itemId })

        let pages = paginate(finalExpanded, capacities: layout.pages.map { $0.count })
        let computed = ComputedLayout(pages: pages, folders: folders)
        if let problem = validate(computed, apps: apps, original: layout) {
            return .failure(.invalid(problem))
        }
        return .success(computed)
    }

    /// 把 block 放在第一个安卓散装位置处，iOS 散装保持相对顺序，其余安卓位置收拢。
    private static func insertingBlock(_ block: [String], into looseApps: [HostApp]) -> [String] {
        var stream: [String] = []
        var inserted = false
        for app in looseApps {
            if app.isAndroid {
                if !inserted {
                    stream.append(contentsOf: block)
                    inserted = true
                }
            } else {
                stream.append(app.itemId)
            }
        }
        if !inserted { stream.append(contentsOf: block) }
        return stream
    }

    /// 按原页面容量切页；溢出部分多出一页，宿主会自动顺延。
    private static func paginate(_ items: [String], capacities: [Int]) -> [[String]] {
        guard !items.isEmpty else { return [[]] }
        var pages: [[String]] = []
        var rest = items[...]
        for capacity in capacities where capacity > 0 {
            if rest.isEmpty { break }
            pages.append(Array(rest.prefix(capacity)))
            rest = rest.dropFirst(capacity)
        }
        if !rest.isEmpty { pages.append(Array(rest)) }
        return pages.isEmpty ? [items] : pages
    }

    // MARK: - 发送前校验

    /// 与宿主校验对齐的本地校验：不过校验不发送。
    private static func validate(_ computed: ComputedLayout, apps: [HostApp],
                                 original: HostLayout) -> String? {
        let pageItems = computed.pages.flatMap { $0 }
        var counts: [String: Int] = [:]
        for item in pageItems + original.dock { counts[item, default: 0] += 1 }
        for folder in computed.folders.values {
            for item in folder.items {
                guard item.hasPrefix("app:") else { return "本地校验未通过：文件夹里有非应用项" }
                counts[item, default: 0] += 1
            }
        }
        for app in apps where counts[app.itemId] != 1 {
            return "本地校验未通过：应用「\(app.name)」出现次数异常"
        }
        if counts.values.contains(where: { $0 > 1 }) {
            return "本地校验未通过：桌面项有重复"
        }
        func originalCount(_ itemId: String) -> Int {
            original.pages.flatMap { $0 }.filter { $0 == itemId }.count
                + original.dock.filter { $0 == itemId }.count
        }
        for special in ["settings", "sidestore"] where (counts[special] ?? 0) != originalCount(special) {
            return "本地校验未通过：\(special) 出现次数异常"
        }
        let referenced = Set((pageItems + original.dock).compactMap { item -> String? in
            item.hasPrefix("folder:") ? String(item.dropFirst("folder:".count)) : nil
        })
        for fid in referenced where computed.folders[fid] == nil {
            return "本地校验未通过：引用了不存在的文件夹"
        }
        for fid in computed.folders.keys where !referenced.contains(fid) {
            return "本地校验未通过：有未被引用的文件夹"
        }
        return nil
    }
}
