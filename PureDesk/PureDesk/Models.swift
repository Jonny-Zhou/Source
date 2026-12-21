//
//  Models.swift
//  PureDesk
//
//  Dock 四个应用：设置、AltStore、Muse、微信（真链接跳转）。
//  桌面 20 个热门应用是假应用（官方图标，按名称排序）：点按无动作，
//  只具备移动、合并文件夹、卸载（删除后在搜索里加回）。
//  壁纸为 iOS 27 内置 Celosia 原图。
//

import Foundation
import SwiftUI

struct DeskApp: Identifiable, Equatable {
    let id: String
    let name: String
    let iconFile: String
    var darkIconFile: String? = nil
    /// 真跳转 scheme；nil 表示打开应用内页面（设置）。
    var scheme: String? = nil
}

enum Catalog {
    /// Dock 四应用（固定顺序：设置-AltStore-Muse-微信）。
    static let dockApps: [DeskApp] = [
        DeskApp(id: "settings", name: "设置", iconFile: "stock-settings", darkIconFile: "stock-settings-dark"),
        DeskApp(id: "altstore", name: "AltStore", iconFile: "altstore", scheme: "altstore://"),
        DeskApp(id: "muse", name: "Muse", iconFile: "muse", scheme: "muse://"),
        DeskApp(id: "wechat", name: "微信", iconFile: "wechat", scheme: "weixin://"),
    ]

    /// 桌面 20 个热门应用（假应用：官方商店图标，无跳转，只移动与卸载）。
    static let seedApps: [DeskApp] = [
        DeskApp(id: "rail12306", name: "12306", iconFile: "rail12306"),
        DeskApp(id: "qq", name: "QQ", iconFile: "qq"),
        DeskApp(id: "qqmusic", name: "QQ音乐", iconFile: "qqmusic"),
        DeskApp(id: "bilibili", name: "哔哩哔哩", iconFile: "bilibili"),
        DeskApp(id: "didi", name: "滴滴出行", iconFile: "didi"),
        DeskApp(id: "douyin", name: "抖音", iconFile: "douyin"),
        DeskApp(id: "eleme", name: "饿了么", iconFile: "eleme"),
        DeskApp(id: "amap", name: "高德地图", iconFile: "amap"),
        DeskApp(id: "jd", name: "京东", iconFile: "jd"),
        DeskApp(id: "kuaishou", name: "快手", iconFile: "kuaishou"),
        DeskApp(id: "meituan", name: "美团", iconFile: "meituan"),
        DeskApp(id: "pinduoduo", name: "拼多多", iconFile: "pinduoduo"),
        DeskApp(id: "taobao", name: "淘宝", iconFile: "taobao"),
        DeskApp(id: "tencentvideo", name: "腾讯视频", iconFile: "tencentvideo"),
        DeskApp(id: "netease", name: "网易云音乐", iconFile: "netease"),
        DeskApp(id: "weibo", name: "微博", iconFile: "weibo"),
        DeskApp(id: "xianyu", name: "闲鱼", iconFile: "xianyu"),
        DeskApp(id: "xiaohongshu", name: "小红书", iconFile: "xiaohongshu"),
        DeskApp(id: "alipay", name: "支付宝", iconFile: "alipay"),
        DeskApp(id: "iqiyi", name: "爱奇艺", iconFile: "iqiyi"),
    ]

    static let all: [DeskApp] = dockApps + seedApps

    /// 搜索建议（iOS Siri 建议式 8 个）。
    static let suggestionIDs = ["wechat", "alipay", "douyin", "taobao",
                                "qq", "meituan", "bilibili", "amap"]

    static func app(_ id: String) -> DeskApp? { all.first { $0.id == id } }

    /// 桌面种子应用按名称排序（中文按拼音序，数字在前）。
    static var sortedSeedApps: [DeskApp] {
        seedApps.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
}

// MARK: - 桌面条目

enum ItemKind: String, Codable { case app, folder }

struct DeskItem: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var kind: ItemKind
    var appID: String? = nil
    var folderName: String? = nil
    var members: [String]? = nil

    var title: String {
        switch kind {
        case .app: return Catalog.app(appID ?? "")?.name ?? ""
        case .folder: return folderName ?? "文件夹"
        }
    }

    static func app(_ appID: String) -> DeskItem {
        DeskItem(kind: .app, appID: appID)
    }

    static func folder(name: String, members: [String]) -> DeskItem {
        DeskItem(kind: .folder, folderName: name, members: members)
    }
}

// MARK: - 布局

struct DeskLayout: Codable, Equatable {
    /// 每页的条目（按阅读顺序打包进 4×6 网格）。
    var pages: [[DeskItem]]
    /// Dock 条目（最多 4）。
    var dock: [DeskItem]
    /// 已从桌面移除的应用（可在搜索里加回）。
    var removedApps: [String]

    static var initial: DeskLayout {
        DeskLayout(
            pages: [Catalog.sortedSeedApps.map { .app($0.id) }],
            dock: Catalog.dockApps.map { .app($0.id) },
            removedApps: [])
    }
}

struct Placed: Identifiable {
    var item: DeskItem
    var col: Int
    var row: Int
    var id: String { item.id }
    var slotIndex: Int { row * 4 + col }
}

enum Packer {
    static let cols = 4
    static let rows = 6

    /// 按阅读顺序把条目放进网格（一格一个）。
    static func place(_ items: [DeskItem]) -> [Placed] {
        items.enumerated().compactMap { index, item in
            guard index < cols * rows else { return nil }
            return Placed(item: item, col: index % cols, row: index / cols)
        }
    }
}

// MARK: - 状态

@MainActor
final class DeskStore: ObservableObject {
    @Published var layout: DeskLayout {
        didSet { save() }
    }
    @Published var isEditing = false
    @Published var page: Int = 0 {
        didSet { UserDefaults.standard.set(page, forKey: "pd.page") }
    }
    @Published var openFolderID: String?
    @Published var searchOpen = false
    @Published var searchPresence: Double = 0
    @Published var settingsOpen = false
    @Published var alertMessage: String?
    init() {
        if let data = try? Data(contentsOf: Self.layoutURL),
           let decoded = try? JSONDecoder().decode(DeskLayout.self, from: data) {
            layout = decoded
        } else if let legacy = Self.loadLegacyLayout(),
                  legacy.pages.contains(where: { !$0.isEmpty }) {
            // 27.0.0.1 有实际排布才迁移；空桌面直接用新种子布局。
            layout = legacy
        } else {
            layout = .initial
        }
        page = min(UserDefaults.standard.integer(forKey: "pd.page"),
                   max(layout.pages.count - 1, 0))
    }

    private static var layoutURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("puredesk-layout-v2.json")
    }

    private static func loadLegacyLayout() -> DeskLayout? {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("puredesk-layout.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DeskLayout.self, from: data)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(layout) {
            try? data.write(to: Self.layoutURL, options: .atomic)
        }
    }

    // MARK: 查找

    func item(_ id: String) -> DeskItem? {
        if let found = layout.dock.first(where: { $0.id == id }) { return found }
        for page in layout.pages {
            if let found = page.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    func openFolder() -> DeskItem? {
        guard let id = openFolderID else { return nil }
        return item(id)
    }

    // MARK: 打开应用

    /// 启动请求路由：桌面层接管做缩放动画后回调用 performLaunch；
    /// 未接管时（搜索层等无图标帧场景）直接 performLaunch。
    var onLaunchRequest: ((DeskApp) -> Void)?

    private var launching = false
    private var launchGeneration = 0

    func launch(_ app: DeskApp) {
        if let onLaunchRequest {
            onLaunchRequest(app)
        } else {
            performLaunch(app)
        }
    }

    /// 真跳转：只有 Dock 四个；假应用不进这里（桌面层走演示缩放）。
    /// 防连点、防回调不归：open 回调 2 秒不归且场景仍活跃即报失败，
    /// 启动标记必释放，永不卡死。
    func performLaunch(_ app: DeskApp) {
        guard Catalog.dockApps.contains(where: { $0.id == app.id }) else { return }
        guard !launching else { return }
        if app.id == "settings" {
            settingsOpen = true
            return
        }
        guard let scheme = app.scheme, let url = URL(string: scheme) else { return }
        launching = true
        launchGeneration += 1
        let generation = launchGeneration
        UIApplication.shared.open(url, options: [:]) { [weak self] ok in
            Task { @MainActor in
                guard let self, self.launchGeneration == generation else { return }
                self.launchGeneration += 1
                self.launching = false
                if !ok {
                    self.alertMessage = "未能打开\(app.name)"
                }
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.launchGeneration == generation else { return }
            self.launchGeneration += 1
            self.launching = false
            if UIApplication.shared.applicationState == .active {
                self.alertMessage = "未能打开\(app.name)"
            }
        }
    }

    // MARK: 编辑

    func beginEditing() {
        guard !isEditing else { return }
        withAnimation(PDDesign.modeChange) { isEditing = true }
    }

    func endEditing() {
        withAnimation(PDDesign.modeChange) {
            isEditing = false
            openFolderID = nil
        }
        prunePages()
    }

    /// 去掉末尾空页（至少留一页），页码收回。
    func prunePages() {
        var pages = layout.pages
        while pages.count > 1, pages.last?.isEmpty == true {
            pages.removeLast()
        }
        if pages.isEmpty { pages = [[]] }
        layout.pages = pages
        page = min(page, pages.count - 1)
    }

    /// 把条目从当前位置摘下，返回它（拖动开始时调用，位置先占着防跳动由调用方处理）。
    func removeItem(_ id: String) -> DeskItem? {
        if let i = layout.dock.firstIndex(where: { $0.id == id }) {
            return layout.dock.remove(at: i)
        }
        for p in layout.pages.indices {
            if let i = layout.pages[p].firstIndex(where: { $0.id == id }) {
                return layout.pages[p].remove(at: i)
            }
        }
        return nil
    }

    /// 把条目插入某页的指定下标（夹紧到页容量内；满页则进下一页）。
    func insert(_ item: DeskItem, page: Int, index: Int) {
        var p = max(page, 0)
        while layout.pages.count <= p { layout.pages.append([]) }
        if layout.pages[p].count >= Packer.cols * Packer.rows {
            p += 1
            while layout.pages.count <= p { layout.pages.append([]) }
        }
        let i = min(max(index, 0), layout.pages[p].count)
        layout.pages[p].insert(item, at: i)
    }

    func insertIntoDock(_ item: DeskItem, index: Int) {
        let i = min(max(index, 0), layout.dock.count)
        layout.dock.insert(item, at: i)
    }

    /// 把 dragged 合进 target：target 是文件夹则加入成员；是应用则新建文件夹。
    func merge(_ dragged: DeskItem, into target: DeskItem) {
        guard dragged.kind == .app, let draggedApp = dragged.appID else { return }
        if target.kind == .folder {
            updateItem(target.id) { item in
                var members = item.members ?? []
                if !members.contains(draggedApp) { members.append(draggedApp) }
                item.members = members
            }
        } else if target.kind == .app, let targetApp = target.appID {
            let folder = DeskItem.folder(
                name: "文件夹",
                members: [targetApp, draggedApp])
            replaceItem(target.id, with: folder)
        }
    }

    func updateItem(_ id: String, _ change: (inout DeskItem) -> Void) {
        if let i = layout.dock.firstIndex(where: { $0.id == id }) {
            change(&layout.dock[i])
            return
        }
        for p in layout.pages.indices {
            if let i = layout.pages[p].firstIndex(where: { $0.id == id }) {
                change(&layout.pages[p][i])
                return
            }
        }
    }

    func replaceItem(_ id: String, with newItem: DeskItem) {
        updateItem(id) { $0 = newItem }
    }

    /// 文件夹内删除钮：应用从桌面移除（进已移除池）；文件夹空了就消失，
    /// 只剩 1 个成员时文件夹保留（iOS 同款）。
    func minusRemoveFromFolder(folderID: String, appID: String) {
        guard var folder = item(folderID), folder.kind == .folder else { return }
        folder.members?.removeAll { $0 == appID }
        if (folder.members ?? []).isEmpty {
            _ = removeItem(folderID)
            if openFolderID == folderID { openFolderID = nil }
        } else {
            replaceItem(folderID, with: folder)
        }
        if !layout.removedApps.contains(appID) {
            layout.removedApps.append(appID)
        }
    }

    /// 移除桌面图标：应用进已移除池；文件夹解散，成员回桌面当前页。
    func removeFromDesktop(_ item: DeskItem, currentPage: Int) {
        switch item.kind {
        case .app:
            if let appID = item.appID {
                _ = removeItem(item.id)
                if !layout.removedApps.contains(appID) {
                    layout.removedApps.append(appID)
                }
            }
        case .folder:
            let members = item.members ?? []
            _ = removeItem(item.id)
            for member in members {
                insert(.app(member), page: currentPage, index: Int.max)
            }
            if openFolderID == item.id { openFolderID = nil }
        }
    }

    /// 把已移除应用加回当前页。
    func restoreApp(_ appID: String) {
        layout.removedApps.removeAll { $0 == appID }
        insert(.app(appID), page: page, index: Int.max)
    }
}
