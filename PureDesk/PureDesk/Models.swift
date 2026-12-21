import Foundation
import SwiftUI

// MARK: - 应用目录（种子图标为真实商店图，SeedIcons/<iconFile>.heic）

struct DeskApp: Identifiable, Equatable {
    let id: String
    let name: String
    let iconFile: String?
    let category: String
    var badge: Int = 0
    /// 真跳转 scheme（Dock 应用）：微信 weixin://、AltStore altstore://、Muse muse://。
    var scheme: String? = nil
    /// 深色图标文件名（stock-*-dark），无则沿用 iconFile。
    var darkIconFile: String? { iconFile.map { $0 + "-dark" } }
}

enum Catalog {
    static let all: [DeskApp] = [
        DeskApp(id: "wechat", name: "微信", iconFile: "wechat", category: "社交", badge: 5, scheme: "weixin://"),
        DeskApp(id: "qq", name: "QQ", iconFile: "qq", category: "社交", badge: 12),
        DeskApp(id: "douyin", name: "抖音", iconFile: "douyin", category: "娱乐", badge: 3),
        DeskApp(id: "alipay", name: "支付宝", iconFile: "alipay", category: "工具", badge: 1),
        DeskApp(id: "muse", name: "Muse", iconFile: "muse", category: "工具", scheme: "muse://"),
        DeskApp(id: "altstore", name: "AltStore", iconFile: "altstore", category: "工具", scheme: "altstore://"),
        DeskApp(id: "taobao", name: "淘宝", iconFile: "taobao", category: "购物", badge: 8),
        DeskApp(id: "pinduoduo", name: "拼多多", iconFile: "pinduoduo", category: "购物", badge: 7),
        DeskApp(id: "jd", name: "京东", iconFile: "jd", category: "购物", badge: 2),
        DeskApp(id: "meituan", name: "美团", iconFile: "meituan", category: "生活", badge: 4),
        DeskApp(id: "eleme", name: "饿了么", iconFile: "eleme", category: "生活"),
        DeskApp(id: "xiaohongshu", name: "小红书", iconFile: "xiaohongshu", category: "社交", badge: 6),
        DeskApp(id: "bilibili", name: "哔哩哔哩", iconFile: "bilibili", category: "娱乐", badge: 9),
        DeskApp(id: "weibo", name: "微博", iconFile: "weibo", category: "社交", badge: 4),
        DeskApp(id: "kuaishou", name: "快手", iconFile: "kuaishou", category: "娱乐", badge: 2),
        DeskApp(id: "amap", name: "高德地图", iconFile: "amap", category: "出行"),
        DeskApp(id: "didi", name: "滴滴出行", iconFile: "didi", category: "出行"),
        DeskApp(id: "netease", name: "网易云音乐", iconFile: "netease", category: "娱乐", badge: 3),
        DeskApp(id: "qqmusic", name: "QQ音乐", iconFile: "qqmusic", category: "娱乐"),
        DeskApp(id: "iqiyi", name: "爱奇艺", iconFile: "iqiyi", category: "娱乐"),
        DeskApp(id: "tencentvideo", name: "腾讯视频", iconFile: "tencentvideo", category: "娱乐"),
        DeskApp(id: "rail12306", name: "铁路12306", iconFile: "rail12306", category: "出行"),
        DeskApp(id: "xianyu", name: "闲鱼", iconFile: "xianyu", category: "购物", badge: 2),
        DeskApp(id: "doubao", name: "豆包", iconFile: "doubao", category: "工具"),
        DeskApp(id: "dewu", name: "得物", iconFile: "dewu", category: "购物"),
        DeskApp(id: "settings", name: "设置", iconFile: "stock-settings", category: "系统", badge: 1),
        DeskApp(id: "photos", name: "照片", iconFile: "stock-photos", category: "系统"),
        DeskApp(id: "camera", name: "相机", iconFile: "stock-camera", category: "系统"),
        DeskApp(id: "weather", name: "天气", iconFile: "stock-weather", category: "系统"),
        DeskApp(id: "maps", name: "地图", iconFile: "stock-maps", category: "系统"),
        DeskApp(id: "notes", name: "备忘录", iconFile: "stock-notes", category: "系统"),
        DeskApp(id: "reminders", name: "提醒事项", iconFile: "stock-reminders", category: "系统"),
        DeskApp(id: "files", name: "文件", iconFile: "stock-files", category: "系统"),
        DeskApp(id: "music", name: "音乐", iconFile: "stock-music", category: "娱乐"),
        DeskApp(id: "appstore", name: "App Store", iconFile: "stock-appstore", category: "系统", badge: 7),
    ]
    static func app(_ id: String) -> DeskApp? { all.first { $0.id == id } }
    static let categories = ["社交", "娱乐", "购物", "生活", "出行", "工具", "系统"]
}

// MARK: - 桌面条目

enum ItemKind: String, Codable { case app, folder, widget }

struct DeskItem: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var kind: ItemKind
    var appID: String? = nil
    var folderName: String? = nil
    var members: [String]? = nil
    var widgetKind: String? = nil
    var widgetSize: String? = nil // "2x2" / "4x2"

    var span: (cols: Int, rows: Int) {
        guard kind == .widget else { return (1, 1) }
        return widgetSize == "4x2" ? (4, 2) : (2, 2)
    }
    var title: String {
        switch kind {
        case .app: return Catalog.app(appID ?? "")?.name ?? ""
        case .folder: return folderName ?? "文件夹"
        case .widget: return WidgetKind(rawValue: widgetKind ?? "")?.title ?? "小组件"
        }
    }
}

enum WidgetKind: String, CaseIterable {
    case clock, calendar, weather, battery, photos, notes
    var title: String {
        switch self {
        case .clock: return "时钟"
        case .calendar: return "日历"
        case .weather: return "天气"
        case .battery: return "电池"
        case .photos: return "照片"
        case .notes: return "备忘录"
        }
    }
    var symbol: String {
        switch self {
        case .clock: return "clock.fill"
        case .calendar: return "calendar"
        case .weather: return "cloud.sun.fill"
        case .battery: return "battery.100"
        case .photos: return "photo.fill"
        case .notes: return "note.text"
        }
    }
}

// MARK: - 布局打包（4×6 网格，first-fit）

struct Placed: Identifiable {
    var item: DeskItem
    var col: Int
    var row: Int
    var id: String { item.id }
}

enum Packer {
    static let cols = 4
    static let rows = 6
    static func pack(_ items: [DeskItem]) -> [[Placed]] {
        var pages: [[Placed]] = []
        var grid: [[Bool]] = []
        var current: [Placed] = []
        func newPage() {
            if !current.isEmpty { pages.append(current) }
            current = []
            grid = Array(repeating: Array(repeating: false, count: cols), count: rows)
        }
        newPage()
        for item in items {
            let (sc, sr) = item.span
            var placedAt: (Int, Int)? = nil
            outer: for r in 0...(rows - sr) {
                for c in 0...(cols - sc) {
                    var free = true
                    for dr in 0..<sr { for dc in 0..<sc { if grid[r + dr][c + dc] { free = false } } }
                    if free { placedAt = (c, r); break outer }
                }
            }
            if placedAt == nil { newPage() }
            // 新页必有位置（最大 4×2）
            var found: (Int, Int) = (0, 0)
            outer2: for r in 0...(rows - sr) {
                for c in 0...(cols - sc) {
                    var free = true
                    for dr in 0..<sr { for dc in 0..<sc { if grid[r + dr][c + dc] { free = false } } }
                    if free { found = (c, r); break outer2 }
                }
            }
            let (c, r) = placedAt ?? found
            for dr in 0..<sr { for dc in 0..<sc { grid[r + dr][c + dc] = true } }
            current.append(Placed(item: item, col: c, row: r))
        }
        if !current.isEmpty { pages.append(current) }
        return pages.isEmpty ? [[]] : pages
    }
}

// MARK: - 设置

enum AppearanceMode: String, Codable, CaseIterable {
    case auto, light, dark
    var title: String { self == .auto ? "自动" : (self == .light ? "浅色" : "深色") }
}
enum IconMode: String, Codable, CaseIterable {
    case auto, light, dark, tinted
    var title: String {
        switch self { case .auto: return "自动"; case .light: return "浅色"; case .dark: return "深色"; case .tinted: return "染色" }
    }
}

struct DeskSettings: Codable {
    var appearance: AppearanceMode = .auto
    var iconMode: IconMode = .auto
    var tintHex: UInt32 = 0x0A84FF
    var largeIcons: Bool = false
    var showBadges: Bool = true
    var searchSuggestions: Bool = true
    var wallpaperPreset: Int = 0
    var hiddenPages: [Int] = []
}

// MARK: - 存储

final class DeskStore: ObservableObject {
    @Published var items: [DeskItem] = []
    @Published var dock: [String] = []
    @Published var hiddenApps: [String] = []      // 已卸载（演示），资源库可恢复
    @Published var clearedBadges: [String] = []
    @Published var settings = DeskSettings()
    @Published var wallpaperImageData: Data? = nil

    var colorSchemeOverride: ColorScheme? {
        switch settings.appearance { case .auto: return nil; case .light: return .light; case .dark: return .dark }
    }

    private var layoutURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("puredesk-layout.json")
    }
    private var wallpaperURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("puredesk-wallpaper.jpg")
    }

    struct Saved: Codable {
        var items: [DeskItem]; var dock: [String]; var hiddenApps: [String]
        var clearedBadges: [String]; var settings: DeskSettings
    }

    init() { load() }

    func load() {
        if let data = try? Data(contentsOf: layoutURL),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            items = saved.items; dock = saved.dock; hiddenApps = saved.hiddenApps
            clearedBadges = saved.clearedBadges; settings = saved.settings
        } else {
            resetLayout(save: false)
        }
        wallpaperImageData = try? Data(contentsOf: wallpaperURL)
    }

    func save() {
        let saved = Saved(items: items, dock: dock, hiddenApps: hiddenApps,
                          clearedBadges: clearedBadges, settings: settings)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: layoutURL) }
    }

    func setWallpaperImage(_ data: Data?) {
        wallpaperImageData = data
        if let data { try? data.write(to: wallpaperURL) }
        else { try? FileManager.default.removeItem(at: wallpaperURL) }
        save()
    }

    func resetLayout(save: Bool = true) {
        dock = ["settings", "altstore", "muse", "wechat"]
        hiddenApps = []
        clearedBadges = []
        var list: [DeskItem] = []
        list.append(DeskItem(kind: .widget, widgetKind: "weather", widgetSize: "4x2"))
        let order = ["qq", "douyin", "alipay", "photos", "camera", "weather", "maps", "notes", "reminders", "files",
                     "music", "appstore", "taobao", "pinduoduo", "jd", "meituan", "eleme",
                     "xiaohongshu", "bilibili", "weibo", "kuaishou", "amap", "didi", "netease", "qqmusic",
                     "iqiyi", "tencentvideo", "rail12306", "xianyu", "doubao", "dewu"]
        list += order.map { DeskItem(kind: .app, appID: $0) }
        list.append(DeskItem(kind: .folder, folderName: "购物", members: ["taobao", "jd", "pinduoduo"]))
        items = list
        if save { self.save() }
    }

    // 角标
    func badge(for appID: String) -> Int {
        guard settings.showBadges, !clearedBadges.contains(appID) else { return 0 }
        return Catalog.app(appID)?.badge ?? 0
    }
    func badge(for item: DeskItem) -> Int {
        switch item.kind {
        case .app: return badge(for: item.appID ?? "")
        case .folder: return (item.members ?? []).reduce(0) { $0 + badge(for: $1) }
        case .widget: return 0
        }
    }
    func clearBadge(_ appID: String) {
        if !clearedBadges.contains(appID) { clearedBadges.append(appID); save() }
    }

    // 布局操作
    func moveItem(id: String, toIndex: Int) {
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, min(toIndex, items.count - 1))
        guard from != clamped else { return }
        let it = items.remove(at: from)
        items.insert(it, at: clamped)
        save()
    }
    func merge(draggedID: String, onto targetID: String) {
        guard draggedID != targetID,
              let di = items.firstIndex(where: { $0.id == draggedID }),
              let ti = items.firstIndex(where: { $0.id == targetID }) else { return }
        let dragged = items[di]; let target = items[ti]
        guard dragged.kind != .widget, target.kind != .widget else { return }
        var members: [String] = []
        if target.kind == .folder { members = target.members ?? [] }
        else if let a = target.appID { members = [a] }
        if dragged.kind == .folder { members += dragged.members ?? [] }
        else if let a = dragged.appID { members.append(a) }
        var folder = target
        folder.kind = .folder
        folder.appID = nil
        folder.members = members
        if folder.folderName == nil { folder.folderName = "文件夹" }
        items[ti] = folder
        items.remove(at: di)
        save()
    }
    func removeFromFolder(folderID: String, appID: String) {
        guard let fi = items.firstIndex(where: { $0.id == folderID }) else { return }
        var folder = items[fi]
        folder.members?.removeAll { $0 == appID }
        if (folder.members?.count ?? 0) <= 1 {
            let rest = folder.members ?? []
            items.remove(at: fi)
            items.insert(DeskItem(kind: .app, appID: appID), at: fi)
            for m in rest { items.insert(DeskItem(kind: .app, appID: m), at: fi + 1) }
        } else {
            items[fi] = folder
            items.insert(DeskItem(kind: .app, appID: appID), at: fi + 1)
        }
        save()
    }
    func renameFolder(id: String, name: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].folderName = name; save()
    }
    func removeItem(id: String) { items.removeAll { $0.id == id }; save() }
    func uninstall(appID: String) {
        items.removeAll { $0.appID == appID }
        for i in items.indices { items[i].members?.removeAll { $0 == appID } }
        items.removeAll { $0.kind == .folder && ($0.members?.isEmpty ?? true) }
        dock.removeAll { $0 == appID }
        if !hiddenApps.contains(appID) { hiddenApps.append(appID) }
        save()
    }
    func removeFromHome(appID: String) {
        items.removeAll { $0.appID == appID }
        dock.removeAll { $0 == appID }
        save()
    }
    func addToHome(appID: String) {
        hiddenApps.removeAll { $0 == appID }
        if !items.contains(where: { $0.appID == appID }) && !dock.contains(appID) {
            items.append(DeskItem(kind: .app, appID: appID))
        }
        save()
    }
    func addWidget(kind: WidgetKind, size: String, page: Int) {
        let pages = Packer.pack(items)
        var insertAt = items.count
        if page < pages.count, let last = pages[page].last,
           let idx = items.firstIndex(where: { $0.id == last.item.id }) {
            insertAt = idx + 1
        }
        items.insert(DeskItem(kind: .widget, widgetKind: kind.rawValue, widgetSize: size), at: insertAt)
        save()
    }
    func moveToDock(appID: String) {
        guard dock.count < 4, !dock.contains(appID) else { return }
        items.removeAll { $0.appID == appID }
        dock.append(appID); save()
    }
    func moveFromDock(appID: String) {
        dock.removeAll { $0 == appID }
        items.append(DeskItem(kind: .app, appID: appID)); save()
    }
    var visiblePages: [[Placed]] {
        let pages = Packer.pack(items)
        return pages.enumerated().filter { !settings.hiddenPages.contains($0.offset) }.map { $0.element }
    }
    var allPages: [[Placed]] { Packer.pack(items) }
    func isOnHome(_ appID: String) -> Bool {
        dock.contains(appID) || items.contains { $0.appID == appID || ($0.members?.contains(appID) ?? false) }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
    var hexValue: UInt32 {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (UInt32(r * 255) << 16) | (UInt32(g * 255) << 8) | UInt32(b * 255)
    }
}
