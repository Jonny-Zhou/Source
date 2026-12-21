import Foundation
import SwiftUI

// MimicStore 0.3.26：桌面 + Dock + 壁纸 + 测试应用 + 编辑模式 + 仿 iOS 设置。
// 桌面操作遵循 iOS（ZC 为实现参照）：长按菜单进编辑、编辑内拖拽重排、
// 减号徽章移除。文件夹（1×1，iOS 27 行为）于 0.3.26 按 Jonny 要求
// 加回：拖拽合并创建、打开展开、改名、拖出解散；0.3.14 遗留的
// 旧格式文件夹仍在首次启动时解散（旧条目无 id 字段，与新格式区分）。

enum DesktopMetrics {
    static let columns = 4
    static let rows = 6
    static var slotsPerPage: Int { columns * rows }
    static let dockSlots = 4
}

// MARK: - 测试应用（iPhone 自带应用的占位图标，供后期测试桌面交互）

struct TestApp: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
    let topHex: UInt32
    let bottomHex: UInt32
    var glyphHex: UInt32 = 0xFFFFFF
    var multicolor = false
    /// 包内真实图标文件名（中国区 App Store 图标，SeedIcons/<iconFile>.heic）；nil 走系统仿制/字形渲染。
    var iconFile: String?
    /// 宿主模式：ZC listApps 的 key（启动走 zcontainer 链接）；nil 为演示目录应用
    var hostKey: String? = nil
    /// 宿主模式：应用 bundleId
    var bundleId: String? = nil
    /// 宿主模式：安卓应用（图标角标绿点）
    var isAndroid = false
    /// 演示角标数（0.3.41 iOS 桌面特性）：种子应用的红色角标，
    /// 打开应用后清零（清零记录持久化，重置布局恢复）。
    var badge = 0
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

enum TestAppCatalog {
    /// 顺序即补位顺序：真实应用在前（Dock 优先微信/QQ/抖音/支付宝，Muse 进第一页），系统仿制应用在后。
    static let all: [TestApp] = [
        // 中国区真实应用（图标取自 App Store artwork）
        TestApp(id: "wechat", name: "微信", symbol: "message.fill", topHex: 0x5BE584, bottomHex: 0x12B76A, iconFile: "wechat", badge: 5),
        TestApp(id: "qq", name: "QQ", symbol: "message.fill", topHex: 0x5E9BFF, bottomHex: 0x0A5CFF, iconFile: "qq", badge: 12),
        TestApp(id: "douyin", name: "抖音", symbol: "music.note", topHex: 0x2C2C2E, bottomHex: 0x000000, iconFile: "douyin", badge: 3),
        TestApp(id: "alipay", name: "支付宝", symbol: "creditcard.fill", topHex: 0x3EC6F3, bottomHex: 0x0A84FF, iconFile: "alipay", badge: 1),
        TestApp(id: "muse", name: "Muse", symbol: "sparkles", topHex: 0x7D5CFF, bottomHex: 0x3D2BD8, iconFile: "muse"),
        TestApp(id: "taobao", name: "淘宝", symbol: "bag.fill", topHex: 0xFF9500, bottomHex: 0xFF5E3A, iconFile: "taobao", badge: 8),
        TestApp(id: "pinduoduo", name: "拼多多", symbol: "bag.fill", topHex: 0xFF3B30, bottomHex: 0xD70015, iconFile: "pinduoduo", badge: 7),
        TestApp(id: "jd", name: "京东", symbol: "cart.fill", topHex: 0xFF3B30, bottomHex: 0xC40000, iconFile: "jd", badge: 2),
        TestApp(id: "meituan", name: "美团", symbol: "takeoutbag.and.cup.and.straw.fill", topHex: 0xFFCC00, bottomHex: 0xFF9500, iconFile: "meituan", badge: 4),
        TestApp(id: "eleme", name: "饿了么", symbol: "takeoutbag.and.cup.and.straw.fill", topHex: 0x3EC6F3, bottomHex: 0x0A84FF, iconFile: "eleme"),
        TestApp(id: "xiaohongshu", name: "小红书", symbol: "heart.fill", topHex: 0xFF2D55, bottomHex: 0xD70015, iconFile: "xiaohongshu", badge: 6),
        TestApp(id: "bilibili", name: "哔哩哔哩", symbol: "play.tv.fill", topHex: 0x64D2FF, bottomHex: 0x0A84FF, iconFile: "bilibili", badge: 9),
        TestApp(id: "weibo", name: "微博", symbol: "eye.fill", topHex: 0xFFCC00, bottomHex: 0xFF9500, iconFile: "weibo", badge: 4),
        TestApp(id: "kuaishou", name: "快手", symbol: "play.circle.fill", topHex: 0xFF9500, bottomHex: 0xFF5E3A, iconFile: "kuaishou", badge: 2),
        TestApp(id: "amap", name: "高德地图", symbol: "map.fill", topHex: 0x7ED957, bottomHex: 0x2E9E5B, iconFile: "amap"),
        TestApp(id: "didi", name: "滴滴出行", symbol: "car.fill", topHex: 0xFF9500, bottomHex: 0xFF6B00, iconFile: "didi"),
        TestApp(id: "netease", name: "网易云音乐", symbol: "music.note", topHex: 0xFF3B30, bottomHex: 0xC40000, iconFile: "netease", badge: 3),
        TestApp(id: "qqmusic", name: "QQ音乐", symbol: "music.note", topHex: 0x5BE584, bottomHex: 0x12B76A, iconFile: "qqmusic"),
        TestApp(id: "iqiyi", name: "爱奇艺", symbol: "play.tv.fill", topHex: 0x5BE584, bottomHex: 0x0DBE4B, iconFile: "iqiyi"),
        TestApp(id: "tencentvideo", name: "腾讯视频", symbol: "play.tv.fill", topHex: 0x3EC6F3, bottomHex: 0x0A5CFF, iconFile: "tencentvideo"),
        TestApp(id: "rail12306", name: "铁路12306", symbol: "tram.fill", topHex: 0x5E9BFF, bottomHex: 0x0A5CFF, iconFile: "rail12306"),
        TestApp(id: "xianyu", name: "闲鱼", symbol: "fish.fill", topHex: 0xFFCC00, bottomHex: 0xFF9500, iconFile: "xianyu", badge: 2),
        TestApp(id: "doubao", name: "豆包", symbol: "sparkles", topHex: 0x5E9BFF, bottomHex: 0x7D5CFF, iconFile: "doubao"),
        TestApp(id: "dewu", name: "得物", symbol: "bag.fill", topHex: 0x2C2C2E, bottomHex: 0x000000, iconFile: "dewu"),
        // iOS 系统应用（SF Symbols + 官方配色仿制，见 StockIconView）
        TestApp(id: "settings", name: "设置", symbol: "gearshape.fill", topHex: 0xE9E9EE, bottomHex: 0xC7C7CC, glyphHex: 0x636366, badge: 1),
        TestApp(id: "photos", name: "照片", symbol: "photo.fill", topHex: 0xFFFFFF, bottomHex: 0xF2F2F7, glyphHex: 0xFF9500, multicolor: true),
        TestApp(id: "camera", name: "相机", symbol: "camera.fill", topHex: 0xE8E8ED, bottomHex: 0xAEAEB2, glyphHex: 0x3A3A3C),
        TestApp(id: "clock", name: "时钟", symbol: "clock.fill", topHex: 0x2C2C2E, bottomHex: 0x000000),
        TestApp(id: "weather", name: "天气", symbol: "cloud.sun.fill", topHex: 0x4A90D9, bottomHex: 0x1B4F9C, multicolor: true),
        TestApp(id: "maps", name: "地图", symbol: "map.fill", topHex: 0xE8F5E9, bottomHex: 0xC8E6C9, glyphHex: 0x2E9E5B),
        TestApp(id: "notes", name: "备忘录", symbol: "note.text", topHex: 0xFFFFFF, bottomHex: 0xF2F2F7, glyphHex: 0xFFCC00),
        TestApp(id: "calendar", name: "日历", symbol: "calendar", topHex: 0xFFFFFF, bottomHex: 0xF2F2F7, glyphHex: 0xFF3B30),
        TestApp(id: "reminders", name: "提醒事项", symbol: "list.bullet", topHex: 0xFFFFFF, bottomHex: 0xF2F2F7, glyphHex: 0xFF9500),
        TestApp(id: "files", name: "文件", symbol: "folder.fill", topHex: 0xFFFFFF, bottomHex: 0xE8E8ED, glyphHex: 0x0A84FF),
        TestApp(id: "music", name: "音乐", symbol: "music.note", topHex: 0xFFFFFF, bottomHex: 0xF2F2F7, glyphHex: 0xFA2D48),
        TestApp(id: "appstore", name: "App Store", symbol: "a.square.fill", topHex: 0x3EC6F3, bottomHex: 0x0A5CFF, badge: 7),
    ]

    /// 宿主模式注册表（0.3.39 引入，0.3.40 停用）：ZC 真实应用
    /// + 设置/SideStore。独立桌面下恒空，目录以自有目录为准；
    /// 0.3.39 存下的 host: 条目在加载消毒时丢弃并由目录补位。
    static var hostApps: [TestApp] = []

    static var effectiveAll: [TestApp] { hostApps.isEmpty ? all : hostApps }

    static func app(_ id: String) -> TestApp? {
        hostApps.first { $0.id == id } ?? all.first { $0.id == id }
    }
    static func contains(_ id: String) -> Bool { app(id) != nil }

    /// iOS 系统仿制应用（无包内真实图标文件）：重置布局时排在最前面。
    static func isSystemApp(_ app: TestApp) -> Bool { app.iconFile == nil }

    /// 重置布局的桌面顺序：系统应用在前、其余应用在后，两组内均按
    /// 名称排序（中文按拼音、拉丁字母按字母序，localizedStandardCompare）。
    /// Dock 应用不进桌面（重置时 Dock 恢复种子 Dock）。
    static var resetDesktopOrder: [TestApp] {
        let dockIDs = Set(seedDock)
        let desktop = all.filter { !dockIDs.contains($0.id) }
        func byName(_ a: TestApp, _ b: TestApp) -> Bool {
            a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return desktop.filter(isSystemApp).sorted(by: byName)
            + desktop.filter { !isSystemApp($0) }.sorted(by: byName)
    }

    /// 首次种子 Dock（0.3.32 固定规格）：Muse、抖音、QQ、微信。
    /// 首次安装桌面与重置布局共用 resetDesktopOrder（系统应用
    /// 在前、其余在后，两组均按名称排序，逐页填满）。
    static let seedDock = ["muse", "douyin", "qq", "wechat"]
}

// MARK: - 桌面条目（应用）与位置

struct DesktopItem: Codable, Identifiable, Equatable {
    var id: String
    /// 应用条目的应用 id；文件夹条目为空串（成员见 folderApps）。
    var appID: String
    /// 文件夹名称（仅文件夹条目有值，可改名持久化）。
    var folderName: String?
    /// 文件夹成员应用 id（有序）；nil 表示普通应用条目。
    var folderApps: [String]?

    var isFolder: Bool { folderApps != nil }
    var app: TestApp? { TestAppCatalog.app(appID) }
    var displayName: String { folderName ?? app?.name ?? "" }
    /// 条目包含的全部应用 id（文件夹为成员列表，应用为自身）。
    var memberAppIDs: [String] { folderApps ?? [appID] }

    static func app(_ appID: String) -> DesktopItem {
        DesktopItem(id: "app:\(appID)", appID: appID)
    }

    static func folder(name: String, apps: [String]) -> DesktopItem {
        DesktopItem(id: "folder:\(UUID().uuidString)", appID: "", folderName: name, folderApps: apps)
    }
}

/// 0.3.14 及更早的布局条目（可能含文件夹），仅用于首次启动迁移解码。
private struct LegacyDesktopItem: Decodable {
    var appID: String?
    var folderApps: [String]?
}

/// 桌面槽位（Dock 或某页某格）。
enum DropTarget: Equatable {
    case dock(Int)
    case page(Int, Int)
}

/// 拖拽来源（桌面槽位）。
enum DragSource: Equatable {
    case dock(Int)
    case page(Int, Int)

    var target: DropTarget {
        switch self {
        case .dock(let i): return .dock(i)
        case .page(let p, let s): return .page(p, s)
        }
    }
}

// MARK: - 外观模式

enum AppearanceMode: String, CaseIterable {
    case system, light, dark
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - 存储（壁纸 + 槽位布局 + 偏好）

final class DesktopStore: ObservableObject {
    @Published private(set) var wallpaperImage: UIImage?
    /// Dock 槽位（固定 4 格，可空）。
    @Published private(set) var dock: [DesktopItem?] = Array(repeating: nil, count: DesktopMetrics.dockSlots)
    /// 每页 24 格（4×6），空格即自由摆放的间隙。
    @Published private(set) var pages: [[DesktopItem?]] = []
    @Published var appearanceMode: AppearanceMode = .system {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: Self.appearanceKey) }
    }
    @Published var zoomAnimationEnabled = true {
        didSet { UserDefaults.standard.set(zoomAnimationEnabled, forKey: Self.zoomKey) }
    }

    var pageCount: Int { max(pages.count, 1) }
    var appCount: Int { TestAppCatalog.all.count }
    /// 被用户从主屏幕移除的应用（减号徽章/菜单移除），补位时跳过，可从「编辑」菜单重新添加。
    @Published private(set) var removedAppIDs: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(removedAppIDs), forKey: Self.removedKey) }
    }
    var removedApps: [TestApp] { TestAppCatalog.all.filter { removedAppIDs.contains($0.id) } }

    /// 角标清零记录（0.3.41）：打开过的应用角标清零，持久化；
    /// 重置布局时恢复（与已移除应用同一重置语义）。
    @Published private(set) var clearedBadgeIDs: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(clearedBadgeIDs), forKey: Self.clearedBadgesKey) }
    }

    /// 应用当前角标数（清零后为 0）。
    func badgeCount(appID: String) -> Int {
        guard !clearedBadgeIDs.contains(appID) else { return 0 }
        return TestAppCatalog.app(appID)?.badge ?? 0
    }

    /// 条目角标数：文件夹为成员角标之和（iOS 同款）。
    func badgeCount(item: DesktopItem) -> Int {
        item.memberAppIDs.reduce(0) { $0 + badgeCount(appID: $1) }
    }

    /// 打开应用清零其角标（iOS 同款）。
    func clearBadge(appID: String) {
        guard badgeCount(appID: appID) > 0 else { return }
        clearedBadgeIDs.insert(appID)
    }

    private var wallpaperURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("wallpaper.jpg")
    }

    private static let layoutKeyV2 = "desktopLayout.v2"
    private static let layoutKeyV1 = "testAppsLayout.v1"
    private static let seededKeyV1 = "testAppsSeeded.v1"
    private static let appearanceKey = "appearanceMode.v1"
    private static let zoomKey = "zoomAnimationEnabled.v1"
    private static let removedKey = "removedApps.v1"
    private static let clearedBadgesKey = "clearedBadges.v1"

    private struct SavedLayoutV2: Codable {
        var dock: [DesktopItem?]
        var pages: [[DesktopItem?]]
    }
    /// 旧版布局（条目可能含文件夹字段），迁移解码用。
    private struct LegacyLayoutV2: Decodable {
        var dock: [LegacyDesktopItem?]
        var pages: [[LegacyDesktopItem?]]
    }
    private struct SavedLayoutV1: Codable {
        var dock: [String]
        var pages: [[String]]
    }

    init() {
        if let data = try? Data(contentsOf: wallpaperURL) {
            wallpaperImage = UIImage(data: data)
        }
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Self.appearanceKey),
           let mode = AppearanceMode(rawValue: raw) {
            appearanceMode = mode
        }
        if defaults.object(forKey: Self.zoomKey) != nil {
            zoomAnimationEnabled = defaults.bool(forKey: Self.zoomKey)
        }
        removedAppIDs = Set(defaults.stringArray(forKey: Self.removedKey) ?? [])
        clearedBadgeIDs = Set(defaults.stringArray(forKey: Self.clearedBadgesKey) ?? [])
        loadLayout()
    }

    // MARK: 布局读写

    private func loadLayout() {
        let defaults = UserDefaults.standard
        // 新格式优先：条目带 id 字段（含文件夹条目）。0.3.14 及更早的
        // 旧条目无 id，解码新格式必失败，才落到旧迁移（解散旧文件夹）。
        // 顺序不可换：旧解码会把新文件夹当旧文件夹解散。
        if let data = defaults.data(forKey: Self.layoutKeyV2),
           let saved = try? JSONDecoder().decode(SavedLayoutV2.self, from: data) {
            adoptSavedLayout(saved)
            ensureCatalogApps()
            save()
            return
        }
        if let data = defaults.data(forKey: Self.layoutKeyV2),
           let saved = try? JSONDecoder().decode(LegacyLayoutV2.self, from: data) {
            migrateLegacyLayout(saved)
            ensureCatalogApps()
            save()
            return
        }
        // v1 迁移：紧凑列表 → 槽位（顺序不变，已下架的旧测试应用丢弃）。
        if defaults.bool(forKey: Self.seededKeyV1),
           let data = defaults.data(forKey: Self.layoutKeyV1),
           let v1 = try? JSONDecoder().decode(SavedLayoutV1.self, from: data) {
            dock = Self.normalizedDock(v1.dock.filter(TestAppCatalog.contains).map { DesktopItem.app($0) })
            pages = v1.pages.map { ids in Self.normalizedPage(ids.filter(TestAppCatalog.contains).map { DesktopItem.app($0) }) }
            if pages.isEmpty { pages = [Self.emptyPage()] }
            ensureCatalogApps()
            return
        }
        applySeed()
    }

    /// 旧布局迁移：应用条目原样保留；文件夹解散——首个应用占文件夹原槽位，
    /// 其余应用依次放进页面空位（从文件夹所在页起向后找，找不到则加页）。
    /// 目录中不存在的应用丢弃；重复应用只保留先出现的一份。不丢应用，
    /// Dock 与页面上原有的应用位置不动。
    private func migrateLegacyLayout(_ saved: LegacyLayoutV2) {
        var newDock = Self.normalizedDock(saved.dock.map { Self.legacyApp($0) })
        var newPages = saved.pages.map { Self.normalizedPage($0.map { Self.legacyApp($0) }) }
        if newPages.isEmpty { newPages = [Self.emptyPage()] }

        var placed = Set<String>()
        for item in newDock.compactMap({ $0 }) + newPages.flatMap({ $0.compactMap { $0 } }) {
            placed.insert(item.appID)
        }

        // 收集文件夹（Dock 在前、页面按序），逐个解散。
        var folders: [(target: DropTarget, apps: [String])] = []
        for (index, item) in saved.dock.enumerated() {
            if let apps = item?.folderApps { folders.append((.dock(index), apps)) }
        }
        for (page, slots) in saved.pages.enumerated() {
            for (slot, item) in slots.enumerated() {
                if let apps = item?.folderApps { folders.append((.page(page, slot), apps)) }
            }
        }
        // 两阶段放置：先把每个文件夹的首个应用放进文件夹原槽位（占住槽位，
        // 避免其他文件夹的剩余应用先占走），再放各文件夹的剩余应用。
        var remainders: [(appID: String, fromPage: Int)] = []
        for folder in folders {
            let apps = folder.apps.filter { TestAppCatalog.contains($0) && !placed.contains($0) }
            guard let first = apps.first else { continue }
            switch folder.target {
            case .dock(let index) where newDock.indices.contains(index) && newDock[index] == nil:
                newDock[index] = DesktopItem.app(first)
            case .page(let page, let slot) where newPages.indices.contains(page)
                && newPages[page].indices.contains(slot) && newPages[page][slot] == nil:
                newPages[page][slot] = DesktopItem.app(first)
            default:
                Self.placeInFreeSlot(first, pages: &newPages, fromPage: 0)
            }
            placed.insert(first)
            let startPage: Int
            if case .page(let page, _) = folder.target { startPage = page } else { startPage = 0 }
            for appID in apps.dropFirst() where !placed.contains(appID) {
                remainders.append((appID, startPage))
                placed.insert(appID)
            }
        }
        for remainder in remainders {
            Self.placeInFreeSlot(remainder.appID, pages: &newPages, fromPage: remainder.fromPage)
        }
        dock = newDock
        pages = newPages
    }

    /// 采用新格式布局并消毒：目录外应用丢弃、重复应用只保留先出现的
    /// 一份（含文件夹成员间去重）、空文件夹删除。位置一律不动。
    private func adoptSavedLayout(_ saved: SavedLayoutV2) {
        var seen = Set<String>()
        func sanitize(_ item: DesktopItem?) -> DesktopItem? {
            guard var item else { return nil }
            if item.isFolder {
                let members = (item.folderApps ?? []).filter {
                    TestAppCatalog.contains($0) && !seen.contains($0)
                }
                guard !members.isEmpty else { return nil }
                members.forEach { seen.insert($0) }
                item.folderApps = members
                if item.folderName == nil { item.folderName = "文件夹" }
                return item
            }
            guard TestAppCatalog.contains(item.appID), !seen.contains(item.appID) else { return nil }
            seen.insert(item.appID)
            return item
        }
        dock = Self.normalizedDock(saved.dock.map(sanitize))
        pages = saved.pages.map { Self.normalizedPage($0.map(sanitize)) }
        if pages.isEmpty { pages = [Self.emptyPage()] }
    }

    /// 旧条目转应用条目：文件夹与目录外应用返回 nil（文件夹另行解散）。
    private static func legacyApp(_ item: LegacyDesktopItem?) -> DesktopItem? {
        guard let appID = item?.appID, TestAppCatalog.contains(appID) else { return nil }
        return DesktopItem.app(appID)
    }

    /// 把应用放进页面空位：从指定页起向后找，再绕回前面的页；全满则加页。
    private static func placeInFreeSlot(_ appID: String, pages: inout [[DesktopItem?]], fromPage: Int) {
        let start = min(max(fromPage, 0), pages.count)
        let order = Array(start..<pages.count) + Array(0..<start)
        for page in order {
            if let slot = pages[page].firstIndex(where: { $0 == nil }) {
                pages[page][slot] = DesktopItem.app(appID)
                return
            }
        }
        pages.append(emptyPage())
        pages[pages.count - 1][0] = DesktopItem.app(appID)
    }

    /// 目录中尚未上桌面的应用按目录顺序补位：先填 Dock 空位，再填各页空位（不够则加页）。
    private func ensureCatalogApps() {
        var present = Set<String>()
        for item in dock.compactMap({ $0 }) + pages.flatMap({ $0.compactMap { $0 } }) {
            present.formUnion(item.memberAppIDs)
        }
        var changed = false
        for app in TestAppCatalog.all where !present.contains(app.id) && !removedAppIDs.contains(app.id) {
            if let slot = dock.firstIndex(where: { $0 == nil }) {
                dock[slot] = DesktopItem.app(app.id)
            } else if let page = pages.firstIndex(where: { $0.contains(nil) }),
                      let slot = pages[page].firstIndex(where: { $0 == nil }) {
                pages[page][slot] = DesktopItem.app(app.id)
            } else {
                pages.append(Self.emptyPage())
                pages[pages.count - 1][0] = DesktopItem.app(app.id)
            }
            changed = true
        }
        if changed { save() }
    }

    private func applySeed() {
        dock = Self.normalizedDock(TestAppCatalog.seedDock.map { DesktopItem.app($0) })
        let ordered = TestAppCatalog.resetDesktopOrder
        let perPage = DesktopMetrics.slotsPerPage
        pages = stride(from: 0, to: ordered.count, by: perPage).map { start in
            Self.normalizedPage(
                ordered[start..<min(start + perPage, ordered.count)].map { DesktopItem.app($0.id) }
            )
        }
        if pages.isEmpty { pages = [Self.emptyPage()] }
        save()
    }

    /// 重置主屏幕布局：恢复种子 Dock；桌面按「系统应用在前、其余按
    /// 名称排序」顺序逐格填满每一页（24 格）再开下一页，不再保留
    /// 每页只排几个的稀疏分布。已移除应用照旧恢复（重置语义不变）。
    func resetLayout() {
        removedAppIDs = []
        clearedBadgeIDs = []
        dock = Self.normalizedDock(TestAppCatalog.seedDock.map { DesktopItem.app($0) })
        let ordered = TestAppCatalog.resetDesktopOrder
        let perPage = DesktopMetrics.slotsPerPage
        pages = stride(from: 0, to: ordered.count, by: perPage).map { start in
            Self.normalizedPage(
                ordered[start..<min(start + perPage, ordered.count)].map { DesktopItem.app($0.id) }
            )
        }
        if pages.isEmpty { pages = [Self.emptyPage()] }
        save()
    }

    func save() {
        // 去掉尾部空页（至少保留一页），与 iOS 一致。
        while pages.count > 1, pages.last?.allSatisfy({ $0 == nil }) == true {
            pages.removeLast()
        }
        let saved = SavedLayoutV2(dock: dock, pages: pages)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.layoutKeyV2)
        }
        if hostMode { scheduleHostSync() }
    }

    // MARK: 宿主模式（0.3.39 真桌面，0.3.40 停用：独立桌面，
    // 布局只存自有持久化，启动走 URL scheme；以下代码保留
    // 但不再被调用，hostMode 恒 false）

    /// 是否已接上 ZC 宿主（真实应用/真实布局/真启动）
    @Published private(set) var hostMode = false
    @Published private(set) var hostVersion: String?
    private var hostSyncTask: Task<Void, Never>?

    /// 采用宿主快照：目录换真实应用，布局按宿主 itemId 还原
    /// （app:<key> / settings / sidestore / folder:<fid>）。
    func adoptHostSnapshot(_ snapshot: HostSnapshotInfo) {
        hostVersion = snapshot.hostVersion
        var apps: [TestApp] = snapshot.apps.map { host in
            TestApp(
                id: "host:\(host.key)",
                name: host.name,
                symbol: host.isAndroid ? "a.square.fill" : "app.fill",
                topHex: 0x5E9BFF, bottomHex: 0x0A5CFF,
                iconFile: host.bundleId.flatMap { HostBridge.iconFileByBundleId[$0] },
                hostKey: host.key,
                bundleId: host.bundleId,
                isAndroid: host.isAndroid
            )
        }
        apps.append(TestApp(id: "settings", name: "设置", symbol: "gearshape.fill",
                            topHex: 0xE9E9EE, bottomHex: 0xC7C7CC, glyphHex: 0x636366))
        apps.append(TestApp(id: "sidestore", name: "SideStore", symbol: "storefront.fill",
                            topHex: 0x3EC6F3, bottomHex: 0x0A5CFF))
        TestAppCatalog.hostApps = apps
        let validKeys = Set(snapshot.apps.map(\.key))

        func item(fromHostID hostID: String) -> DesktopItem? {
            if hostID == "settings" { return .app("settings") }
            if hostID == "sidestore" { return .app("sidestore") }
            if hostID.hasPrefix("app:") {
                let key = String(hostID.dropFirst(4))
                guard validKeys.contains(key) else { return nil }
                return .app("host:\(key)")
            }
            if hostID.hasPrefix("folder:") {
                let fid = String(hostID.dropFirst(7))
                guard let folder = snapshot.layout.folders[fid] else { return nil }
                let members = folder.items.compactMap { memberID -> String? in
                    guard memberID.hasPrefix("app:") else { return nil }
                    let key = String(memberID.dropFirst(4))
                    return validKeys.contains(key) ? "host:\(key)" : nil
                }
                guard !members.isEmpty else { return nil }
                return DesktopItem(id: "folder:\(fid)", appID: "",
                                   folderName: folder.name.isEmpty ? "文件夹" : folder.name,
                                   folderApps: members)
            }
            return nil
        }

        var seen = Set<String>()
        func dedup(_ item: DesktopItem?) -> DesktopItem? {
            guard let item else { return nil }
            let members = item.memberAppIDs.filter { !seen.contains($0) }
            guard !members.isEmpty else { return nil }
            members.forEach { seen.insert($0) }
            if item.isFolder {
                var copy = item
                copy.folderApps = members
                return copy
            }
            return item
        }

        let newDock = Self.normalizedDock(snapshot.layout.dock.map { dedup(item(fromHostID: $0)) })
        var newPages: [[DesktopItem?]] = []
        for hostPage in snapshot.layout.pages {
            var slots: [DesktopItem?] = []
            for hostID in hostPage {
                slots.append(dedup(item(fromHostID: hostID)))
            }
            // 宿主页是紧凑列表：逐格填入，溢出顺延下一页
            var page = Self.emptyPage()
            var slot = 0
            for entry in slots {
                guard let entry else { continue }
                if slot >= DesktopMetrics.slotsPerPage {
                    newPages.append(page)
                    page = Self.emptyPage()
                    slot = 0
                }
                page[slot] = entry
                slot += 1
            }
            newPages.append(page)
        }
        if newPages.isEmpty { newPages = [Self.emptyPage()] }
        // 未被布局引用的真实应用补到空位（不丢应用）
        for app in apps where !seen.contains(app.id) {
            if let page = newPages.firstIndex(where: { $0.contains(nil) }),
               let slot = newPages[page].firstIndex(where: { $0 == nil }) {
                newPages[page][slot] = .app(app.id)
            } else {
                newPages.append(Self.emptyPage())
                newPages[newPages.count - 1][0] = .app(app.id)
            }
            seen.insert(app.id)
        }
        dock = newDock
        pages = newPages
        hostMode = true
        MimicDragLog.write("host snapshot adopted apps=\(snapshot.apps.count) pages=\(newPages.count) host=\(snapshot.hostVersion ?? "?")")
        save()
    }

    /// Mimic 内整理结果同步回宿主（防抖 1.5s；dock 按协议不变）
    private func scheduleHostSync() {
        hostSyncTask?.cancel()
        hostSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.hostMode else { return }
            var folders: [String: HostFolderInfo] = [:]
            func hostID(for item: DesktopItem) -> String? {
                if item.isFolder {
                    let fid = item.id.hasPrefix("folder:") ? String(item.id.dropFirst(7)) : "mimic-\(item.id)"
                    let members = (item.folderApps ?? []).compactMap { appID -> String? in
                        appID.hasPrefix("host:") ? "app:\(String(appID.dropFirst(5)))" : nil
                    }
                    guard !members.isEmpty else { return nil }
                    folders[fid] = HostFolderInfo(name: item.folderName ?? "文件夹", items: members)
                    return "folder:\(fid)"
                }
                if item.appID == "settings" { return "settings" }
                if item.appID == "sidestore" { return "sidestore" }
                if item.appID.hasPrefix("host:") { return "app:\(String(item.appID.dropFirst(5)))" }
                return nil
            }
            let hostPages: [[String]] = self.pages.map { page in
                page.compactMap { $0 }.compactMap(hostID)
            }.filter { !$0.isEmpty }
            let ok = await HostBridge.applyLayout(pages: hostPages, folders: folders)
            MimicDragLog.write("host applyLayout ok=\(ok)")
        }
    }

    private static func emptyPage() -> [DesktopItem?] {
        Array(repeating: nil, count: DesktopMetrics.slotsPerPage)
    }
    private static func normalizedDock(_ items: [DesktopItem?]) -> [DesktopItem?] {
        var result = Array(items.prefix(DesktopMetrics.dockSlots))
        while result.count < DesktopMetrics.dockSlots { result.append(nil) }
        return result
    }
    private static func normalizedPage(_ items: [DesktopItem?]) -> [DesktopItem?] {
        var result = Array(items.prefix(DesktopMetrics.slotsPerPage))
        while result.count < DesktopMetrics.slotsPerPage { result.append(nil) }
        return result
    }

    // MARK: 查询

    func item(at target: DropTarget) -> DesktopItem? {
        switch target {
        case .dock(let i):
            return dock.indices.contains(i) ? dock[i] : nil
        case .page(let p, let s):
            guard pages.indices.contains(p), pages[p].indices.contains(s) else { return nil }
            return pages[p][s]
        }
    }

    func ensurePage(_ index: Int) {
        while pages.count <= index { pages.append(Self.emptyPage()) }
    }

    // MARK: 预览重排（ZC/iOS 式：拖动中图标让位，落点即预览）

    /// 一份可渲染的布局快照（拖动预览或已提交布局）。
    struct LayoutPreview: Equatable {
        var dock: [DesktopItem?]
        var pages: [[DesktopItem?]]
    }

    var currentPreview: LayoutPreview { LayoutPreview(dock: dock, pages: pages) }

    /// 条目当前所在槽位。
    func slot(of item: DesktopItem) -> DropTarget? {
        for i in dock.indices where dock[i]?.id == item.id { return .dock(i) }
        for p in pages.indices {
            for s in pages[p].indices where pages[p][s]?.id == item.id { return .page(p, s) }
        }
        return nil
    }

    /// 从预览中摘下条目（其槽位变空）。
    static func removing(_ items: [DesktopItem], from preview: LayoutPreview) -> LayoutPreview {
        var result = preview
        let ids = Set(items.map(\.id))
        for i in result.dock.indices where result.dock[i].map({ ids.contains($0.id) }) == true {
            result.dock[i] = nil
        }
        for p in result.pages.indices {
            for s in result.pages[p].indices where result.pages[p][s].map({ ids.contains($0.id) }) == true {
                result.pages[p][s] = nil
            }
        }
        return result
    }

    /// 把条目链式插入目标槽位：被占的图标逐个后移让位（跨页顺延）；
    /// Dock 满且条目来自页面时拒绝（返回 nil，预览保持原样）。
    static func inserting(_ items: [DesktopItem], at target: DropTarget, into preview: LayoutPreview,
                          origins: [DropTarget?]) -> LayoutPreview? {
        var result = preview
        switch target {
        case .dock(let index):
            let dockCount = result.dock.compactMap { $0 }.count
            let fromDock = origins.contains { if case .dock = $0 { return true }; return false }
            guard dockCount + items.count <= DesktopMetrics.dockSlots || fromDock else { return nil }
            var slot = min(index, DesktopMetrics.dockSlots - 1)
            for item in items {
                var displaced: DesktopItem? = item
                var cursor = slot
                while let current = displaced {
                    guard cursor < DesktopMetrics.dockSlots else { return nil }
                    displaced = result.dock[cursor]
                    result.dock[cursor] = current
                    cursor += 1
                }
                slot += 1
            }
            return result
        case .page(let page, let slot):
            while result.pages.count <= page { result.pages.append(emptyPage()) }
            var anchor = slot
            for item in items {
                // 链式后移：被占的图标逐个顺延到下一格（跨页继续）。
                var displaced: DesktopItem? = item
                var cursorPage = page
                var cursor = anchor
                while let current = displaced {
                    if cursor >= DesktopMetrics.slotsPerPage {
                        cursorPage += 1
                        cursor = 0
                        while result.pages.count <= cursorPage { result.pages.append(emptyPage()) }
                    }
                    displaced = result.pages[cursorPage][cursor]
                    result.pages[cursorPage][cursor] = current
                    cursor += 1
                }
                anchor += 1
            }
            return result
        }
    }

    /// 拖动预览：摘下条目（含同行加入的 extras）再插入目标。
    func previewMoving(item: DesktopItem, extras: [DesktopItem], to target: DropTarget) -> LayoutPreview? {
        let items = [item] + extras
        let origins = items.map { slot(of: $0) }
        let base = Self.removing(items, from: currentPreview)
        return Self.inserting(items, at: target, into: base, origins: origins)
    }

    /// 提交预览为正式布局。
    func commit(_ preview: LayoutPreview) {
        dock = Self.normalizedDock(preview.dock)
        pages = preview.pages.map { Self.normalizedPage($0) }
        if pages.isEmpty { pages = [Self.emptyPage()] }
        save()
    }

    // MARK: 文件夹（1×1，iOS 27 行为）

    /// 按 id 查条目（已提交布局）。
    func item(id: String) -> DesktopItem? {
        for item in dock.compactMap({ $0 }) + pages.flatMap({ $0.compactMap { $0 } }) where item.id == id {
            return item
        }
        return nil
    }

    /// 合并预览：把拖动中的应用条目并入目标条目（目标为应用则新建
    /// 文件夹，为文件夹则追加成员）。目标槽位不变，拖动条目从原位
    /// 摘下。拖动条目含文件夹时拒绝（文件夹不能并入文件夹，iOS 同款）。
    /// 返回合并后预览、结果文件夹条目与是否新建（新建才自动打开
    /// 供命名；并入已有文件夹静默合并，iOS 机制）。
    static func merging(dragged: [DesktopItem], onto targetID: String,
                        in preview: LayoutPreview) -> (preview: LayoutPreview, folder: DesktopItem, created: Bool)? {
        guard !dragged.isEmpty, dragged.allSatisfy({ !$0.isFolder }) else { return nil }
        var result = removing(dragged, from: preview)
        // 在摘下后的布局里定位目标（目标不可能是被拖条目自身）。
        func locate(_ id: String) -> (target: DropTarget, item: DesktopItem)? {
            for i in result.dock.indices where result.dock[i]?.id == id {
                return (.dock(i), result.dock[i]!)
            }
            for p in result.pages.indices {
                for s in result.pages[p].indices where result.pages[p][s]?.id == id {
                    return (.page(p, s), result.pages[p][s]!)
                }
            }
            return nil
        }
        guard let located = locate(targetID) else { return nil }
        var members = located.item.memberAppIDs
        for item in dragged where !members.contains(item.appID) {
            members.append(item.appID)
        }
        let folder: DesktopItem
        let created = !located.item.isFolder
        if located.item.isFolder {
            folder = DesktopItem(id: located.item.id, appID: "",
                                 folderName: located.item.folderName ?? "文件夹", folderApps: members)
        } else {
            folder = DesktopItem.folder(name: suggestedFolderName(for: members), apps: members)
        }
        switch located.target {
        case .dock(let i): result.dock[i] = folder
        case .page(let p, let s): result.pages[p][s] = folder
        }
        return (result, folder, created)
    }

    /// 文件夹改名输入中：原始文本实时保存（ZC renameFolder
    /// 同款，允许暂时为空）；收尾归一见 finishFolderRename。
    func updateFolderName(id: String, name: String) {
        guard item(id: id)?.folderName != name else { return }
        updateItem(id: id) { $0.folderName = name }
    }

    /// 结束文件夹改名：去空白，空名回退「文件夹」（ZC
    /// finishRenaming 同款）。
    func finishFolderRename(id: String) {
        let trimmed = (item(id: id)?.folderName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        updateItem(id: id) { $0.folderName = trimmed.isEmpty ? "文件夹" : trimmed }
    }

    /// 文件夹改名（一步到位：写入并收尾归一）。
    func renameFolder(id: String, name: String) {
        updateFolderName(id: id, name: name)
        finishFolderRename(id: id)
    }

    /// 设置文件夹成员顺序（文件夹内重排）；成员为空则解散文件夹。
    func setFolderApps(id: String, apps: [String]) {
        let members = apps.filter(TestAppCatalog.contains)
        if members.isEmpty {
            commit(Self.removing([DesktopItem(id: id, appID: "")], from: currentPreview))
            return
        }
        updateItem(id: id) { $0.folderApps = members }
    }

    /// 把应用移出文件夹回到桌面：优先文件夹所在页空位，找不到依次
    /// 向后找页、全满加页。文件夹变空则解散（槽位腾空）。返回是否解散。
    @discardableResult
    func removeAppFromFolder(appID: String, folderID: String) -> Bool {
        guard let folder = item(id: folderID), folder.isFolder,
              (folder.folderApps ?? []).contains(appID) else { return false }
        let folderPage: Int
        if case .page(let page, _) = slot(of: folder) ?? .page(0, 0) { folderPage = page } else { folderPage = 0 }
        let members = (folder.folderApps ?? []).filter { $0 != appID }
        if members.isEmpty {
            commit(Self.removing([folder], from: currentPreview))
        } else {
            updateItem(id: folderID) { $0.folderApps = members }
        }
        Self.placeInFreeSlot(appID, pages: &pages, fromPage: folderPage)
        save()
        return members.isEmpty
    }

    /// 拖出文件夹的桌面拖拽被取消时恢复：应用从桌面摘下放回文件夹
    /// 原位置；文件夹已解散则按快照在原槽位重建。
    func restoreFolderApp(appID: String, folderBefore: DesktopItem, at target: DropTarget) {
        commit(Self.removing([DesktopItem.app(appID)], from: currentPreview))
        if item(id: folderBefore.id) != nil {
            updateItem(id: folderBefore.id) { $0.folderApps = folderBefore.folderApps }
            return
        }
        switch target {
        case .dock(let i) where dock.indices.contains(i) && dock[i] == nil:
            dock[i] = folderBefore
        case .page(let p, let s) where pages.indices.contains(p) && pages[p].indices.contains(s) && pages[p][s] == nil:
            pages[p][s] = folderBefore
        default:
            // 原槽位被占：退而把成员逐个放回桌面空位，不丢应用。
            for member in folderBefore.memberAppIDs {
                Self.placeInFreeSlot(member, pages: &pages, fromPage: 0)
            }
        }
        save()
    }

    /// 就地更新已提交布局中的条目并保存。
    private func updateItem(id: String, _ mutate: (inout DesktopItem) -> Void) {
        for i in dock.indices where dock[i]?.id == id {
            mutate(&dock[i]!)
            save()
            return
        }
        for p in pages.indices {
            for s in pages[p].indices where pages[p][s]?.id == id {
                mutate(&pages[p][s]!)
                save()
                return
            }
        }
    }

    /// iOS 同款按类别建议文件夹名：成员同类用类名，混合用「文件夹」。
    static func suggestedFolderName(for appIDs: [String]) -> String {
        let categories: [String: String] = [
            "wechat": "社交", "qq": "社交", "weibo": "社交", "xiaohongshu": "社交",
            "taobao": "购物", "pinduoduo": "购物", "jd": "购物", "xianyu": "购物", "dewu": "购物",
            "douyin": "视频", "bilibili": "视频", "kuaishou": "视频", "iqiyi": "视频", "tencentvideo": "视频",
            "meituan": "美食", "eleme": "美食",
            "amap": "出行", "didi": "出行", "rail12306": "出行", "maps": "出行",
            "netease": "音乐", "qqmusic": "音乐", "music": "音乐",
            "alipay": "财务",
            "settings": "工具", "files": "工具", "appstore": "工具", "notes": "工具",
            "reminders": "工具", "calendar": "工具", "clock": "工具", "weather": "工具",
            "photos": "工具", "camera": "工具", "doubao": "工具", "muse": "工具",
        ]
        let names = Set(appIDs.compactMap { categories[$0] })
        return names.count == 1 ? names.first! : "文件夹"
    }

    // MARK: 移除 / 添加

    /// 从主屏幕移除应用（减号徽章/菜单）：摘下并记入移除名单。
    /// 文件夹无减号徽章（iOS 同款：空文件夹自动解散），此处拒绝。
    func removeFromDesktop(_ item: DesktopItem) {
        guard !item.isFolder else { return }
        commit(Self.removing([item], from: currentPreview))
        removedAppIDs.insert(item.appID)
    }

    /// 把已移除的应用放回桌面：优先当前页空位，否则依次找空位，不够加页。
    func addToDesktop(appID: String, preferredPage: Int) {
        guard TestAppCatalog.contains(appID) else { return }
        removedAppIDs.remove(appID)
        let item = DesktopItem.app(appID)
        let order = [preferredPage] + pages.indices.filter { $0 != preferredPage }
        for page in order where pages.indices.contains(page) {
            if let slot = pages[page].firstIndex(where: { $0 == nil }) {
                pages[page][slot] = item
                save()
                return
            }
        }
        pages.append(Self.emptyPage())
        pages[pages.count - 1][0] = item
        save()
    }

    // MARK: 壁纸与存储信息

    func setWallpaper(_ image: UIImage) {
        wallpaperImage = image
        if let data = image.jpegData(compressionQuality: 0.9) {
            try? data.write(to: wallpaperURL, options: .atomic)
        }
    }

    func restoreDefaultWallpaper() {
        wallpaperImage = nil
        try? FileManager.default.removeItem(at: wallpaperURL)
    }

    var wallpaperFileSize: Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: wallpaperURL.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    var documentsSize: Int64 {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let enumerator = FileManager.default.enumerator(at: docs, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
