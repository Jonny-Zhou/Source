//
//  Models.swift
//  PureDesk
//
//  桌面只有四个应用：设置、AltStore、Muse、微信（都在 Dock）。
//  网格初始为空；编辑模式下可把图标拖上桌面、合并成文件夹。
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
    static let all: [DeskApp] = [
        DeskApp(id: "settings", name: "设置", iconFile: "stock-settings", darkIconFile: "stock-settings-dark"),
        DeskApp(id: "altstore", name: "AltStore", iconFile: "altstore", scheme: "altstore://"),
        DeskApp(id: "muse", name: "Muse", iconFile: "muse", scheme: "muse://"),
        DeskApp(id: "wechat", name: "微信", iconFile: "wechat", scheme: "weixin://"),
    ]
    static func app(_ id: String) -> DeskApp? { all.first { $0.id == id } }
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
            pages: [[]],
            dock: Catalog.all.map { .app($0.id) },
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

// MARK: - 壁纸（iOS 27 内置风格，深浅自动）

enum WallpaperStyle: String, CaseIterable, Codable {
    case aurora, dusk, meadow, graphite

    var title: String {
        switch self {
        case .aurora: return "极光"
        case .dusk: return "暮色"
        case .meadow: return "原野"
        case .graphite: return "石墨"
        }
    }

    /// 浅色/深色两套渐变（深色更沉、浅色更亮，自动切换）。
    func colors(dark: Bool) -> [Color] {
        switch (self, dark) {
        case (.aurora, false):
            return [Color(red: 0.62, green: 0.78, blue: 0.98),
                    Color(red: 0.55, green: 0.72, blue: 0.95),
                    Color(red: 0.72, green: 0.62, blue: 0.92)]
        case (.aurora, true):
            return [Color(red: 0.05, green: 0.10, blue: 0.28),
                    Color(red: 0.08, green: 0.16, blue: 0.38),
                    Color(red: 0.16, green: 0.10, blue: 0.34)]
        case (.dusk, false):
            return [Color(red: 0.99, green: 0.82, blue: 0.66),
                    Color(red: 0.97, green: 0.62, blue: 0.55),
                    Color(red: 0.62, green: 0.52, blue: 0.82)]
        case (.dusk, true):
            return [Color(red: 0.30, green: 0.14, blue: 0.16),
                    Color(red: 0.28, green: 0.12, blue: 0.28),
                    Color(red: 0.08, green: 0.08, blue: 0.24)]
        case (.meadow, false):
            return [Color(red: 0.70, green: 0.90, blue: 0.78),
                    Color(red: 0.52, green: 0.82, blue: 0.72),
                    Color(red: 0.60, green: 0.78, blue: 0.90)]
        case (.meadow, true):
            return [Color(red: 0.04, green: 0.16, blue: 0.12),
                    Color(red: 0.05, green: 0.20, blue: 0.18),
                    Color(red: 0.04, green: 0.12, blue: 0.22)]
        case (.graphite, false):
            return [Color(red: 0.86, green: 0.87, blue: 0.90),
                    Color(red: 0.72, green: 0.74, blue: 0.80),
                    Color(red: 0.60, green: 0.63, blue: 0.70)]
        case (.graphite, true):
            return [Color(red: 0.10, green: 0.10, blue: 0.12),
                    Color(red: 0.06, green: 0.06, blue: 0.08),
                    Color(red: 0.03, green: 0.03, blue: 0.04)]
        }
    }

    /// 壁纸下半部（胶囊所在区域）的平均亮度，决定胶囊文字深浅。
    func bottomBrightness(dark: Bool) -> Double {
        let c = colors(dark: dark).last ?? .black
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Double(0.299 * r + 0.587 * g + 0.114 * b)
    }
}

// MARK: - 状态

@MainActor
final class DeskStore: ObservableObject {
    @Published var layout: DeskLayout {
        didSet { save() }
    }
    @Published var wallpaper: WallpaperStyle {
        didSet { UserDefaults.standard.set(wallpaper.rawValue, forKey: "pd.wallpaper") }
    }
    @Published var isEditing = false
    @Published var page: Int = 0
    @Published var openFolderID: String?
    @Published var searchOpen = false
    @Published var searchPresence: Double = 0
    @Published var settingsOpen = false
    @Published var wallpaperPickerOpen = false
    @Published var alertMessage: String?

    init() {
        if let data = try? Data(contentsOf: Self.layoutURL),
           let decoded = try? JSONDecoder().decode(DeskLayout.self, from: data) {
            layout = decoded
        } else {
            layout = .initial
        }
        wallpaper = WallpaperStyle(rawValue: UserDefaults.standard.string(forKey: "pd.wallpaper") ?? "") ?? .aurora
    }

    private static var layoutURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("puredesk-layout.json")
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

    func launch(_ app: DeskApp) {
        if app.id == "settings" {
            settingsOpen = true
            return
        }
        guard let scheme = app.scheme, let url = URL(string: scheme) else { return }
        UIApplication.shared.open(url) { [weak self] ok in
            if !ok {
                Task { @MainActor in self?.alertMessage = "未能打开\(app.name)" }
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
