// 秀人岛 — 本地索引：Documents/Index/store.json + Documents/Galleries/
// 持久化结构：categoriesResolved / anchors / downloaded / feedCache（每 feed 只留最近 3 页 ≈ 60 条）
import Foundation
import Combine

final class Store: ObservableObject {
    @Published private(set) var downloaded: [DownloadedSet] = []
    @Published private(set) var categoriesResolved: [String: String] = [:]
    @Published private(set) var categorySummaries: [String: CategorySummary] = [:]

    private struct PersistedState: Codable {
        var categoriesResolved: [String: String] = [:]
        var anchors: [String: FeedAnchor] = [:]
        var downloaded: [DownloadedSet] = []
        var feedCache: [String: [GalleryItem]] = [:]
        var categorySummaries: [String: CategorySummary] = [:]
        var searchIndex: [GalleryItem] = []

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            categoriesResolved = try container.decodeIfPresent([String: String].self, forKey: .categoriesResolved) ?? [:]
            anchors = try container.decodeIfPresent([String: FeedAnchor].self, forKey: .anchors) ?? [:]
            downloaded = try container.decodeIfPresent([DownloadedSet].self, forKey: .downloaded) ?? []
            feedCache = try container.decodeIfPresent([String: [GalleryItem]].self, forKey: .feedCache) ?? [:]
            categorySummaries = try container.decodeIfPresent([String: CategorySummary].self, forKey: .categorySummaries) ?? [:]
            searchIndex = try container.decodeIfPresent([GalleryItem].self, forKey: .searchIndex) ?? []
        }
    }

    private let lock = NSLock()
    private let saveQueue = DispatchQueue(label: "xrd.store.save", qos: .utility)
    private var pendingSave: DispatchWorkItem?

    private var categoriesResolvedStorage: [String: String] = [:]
    private var anchorsStorage: [String: FeedAnchor] = [:]
    private var downloadedStorage: [DownloadedSet] = []
    private var feedCacheStorage: [String: [GalleryItem]] = [:]
    private var categorySummariesStorage: [String: CategorySummary] = [:]
    private var searchIndexStorage: [GalleryItem] = []

    /// 每 feed 缓存条数上限（3 页 × 20）
    private static let feedCacheLimit = 60

    init() {
        createDirectories()
        load()
    }

    // MARK: 路径

    var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    var indexDirectory: URL {
        documentsDirectory.appendingPathComponent("Index", isDirectory: true)
    }

    var galleriesDirectory: URL {
        documentsDirectory.appendingPathComponent("Galleries", isDirectory: true)
    }

    private var storeFileURL: URL {
        indexDirectory.appendingPathComponent("store.json")
    }

    private func createDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: indexDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: galleriesDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: documentsDirectory.appendingPathComponent("Logs", isDirectory: true),
                                withIntermediateDirectories: true)
    }

    func folderURL(for set: DownloadedSet) -> URL {
        galleriesDirectory.appendingPathComponent(set.folderName, isDirectory: true)
    }

    func folderURL(for item: GalleryItem) -> URL {
        galleriesDirectory.appendingPathComponent(item.folderName, isDirectory: true)
    }

    // MARK: 加载与保存

    func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: storeFileURL.path) else {
            XRDLog.write("Store 首次启动，无索引文件")
            return
        }
        do {
            let data = try Data(contentsOf: storeFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let state = try decoder.decode(PersistedState.self, from: data)
            lock.xrdLocked {
                categoriesResolvedStorage = state.categoriesResolved
                anchorsStorage = state.anchors
                downloadedStorage = state.downloaded.sorted { $0.updatedAt > $1.updatedAt }
                feedCacheStorage = state.feedCache
                categorySummariesStorage = state.categorySummaries
                searchIndexStorage = state.searchIndex
            }
            publishDownloaded()
            publishCategoriesResolved()
            publishCategorySummaries()
            XRDLog.write("Store 加载完成 downloaded=\(state.downloaded.count) anchors=\(state.anchors.count) feeds=\(state.feedCache.count)")
        } catch {
            XRDLog.write("Store 索引损坏，备份后重建: \(error.localizedDescription)")
            let backupURL = indexDirectory.appendingPathComponent("store.corrupt.json")
            try? fm.removeItem(at: backupURL)
            try? fm.moveItem(at: storeFileURL, to: backupURL)
        }
    }

    /// 防抖写（0.5s 内多次变更只落盘一次）
    func save() {
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.writeSnapshot()
        }
        lock.xrdLocked {
            pendingSave?.cancel()
            pendingSave = workItem
        }
        saveQueue.asyncAfter(deadline: .now() + 0.5, execute: workItem)
    }

    /// 立即同步落盘（退后台等时机用）
    func flush() {
        lock.xrdLocked {
            pendingSave?.cancel()
            pendingSave = nil
        }
        saveQueue.sync {
            writeSnapshot()
        }
    }

    private func writeSnapshot() {
        let state: PersistedState = lock.xrdLocked {
            var snapshot = PersistedState()
            snapshot.categoriesResolved = categoriesResolvedStorage
            snapshot.anchors = anchorsStorage
            snapshot.downloaded = downloadedStorage
            snapshot.feedCache = feedCacheStorage
            snapshot.categorySummaries = categorySummariesStorage
            snapshot.searchIndex = searchIndexStorage
            return snapshot
        }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try FileManager.default.createDirectory(at: indexDirectory, withIntermediateDirectories: true)
            try data.write(to: storeFileURL, options: .atomic)
        } catch {
            XRDLog.write("Store 落盘失败: \(error.localizedDescription)")
        }
    }

    // MARK: 已下载

    /// 全部已下载记录（updatedAt 降序）
    var allDownloaded: [DownloadedSet] {
        lock.xrdLocked { downloadedStorage }
    }

    func upsertDownloaded(_ set: DownloadedSet) {
        lock.xrdLocked {
            if let index = downloadedStorage.firstIndex(where: { $0.id == set.id }) {
                downloadedStorage[index] = set
            } else {
                downloadedStorage.append(set)
            }
            downloadedStorage.sort { $0.updatedAt > $1.updatedAt }
        }
        publishDownloaded()
        save()
    }

    func removeDownloaded(id: String, deleteFiles: Bool = true) {
        let removed: DownloadedSet? = lock.xrdLocked {
            guard let index = downloadedStorage.firstIndex(where: { $0.id == id }) else { return nil }
            return downloadedStorage.remove(at: index)
        }
        guard let removedSet = removed else { return }
        publishDownloaded()
        save()
        if deleteFiles {
            let folder = folderURL(for: removedSet)
            do {
                try FileManager.default.removeItem(at: folder)
                XRDLog.write("已删除下载 \(id) 文件夹 \(removedSet.folderName)")
            } catch {
                XRDLog.write("删除下载文件夹失败 \(id): \(error.localizedDescription)")
            }
        }
    }

    func downloadedSet(id: String) -> DownloadedSet? {
        lock.xrdLocked { downloadedStorage.first(where: { $0.id == id }) }
    }

    /// 是否有下载记录（含未下完；是否完整看 downloadedSet(id:)?.complete）
    func isDownloaded(id: String) -> Bool {
        downloadedSet(id: id) != nil
    }

    /// 是否已完整下载
    func isFullyDownloaded(id: String) -> Bool {
        downloadedSet(id: id)?.complete ?? false
    }

    // MARK: 分页锚点

    func anchor(for feedKey: String) -> FeedAnchor? {
        lock.xrdLocked { anchorsStorage[feedKey] }
    }

    func setAnchor(_ anchor: FeedAnchor?, for feedKey: String) {
        lock.xrdLocked {
            if let anchor = anchor {
                anchorsStorage[feedKey] = anchor
            } else {
                anchorsStorage[feedKey] = nil
            }
        }
        save()
    }

    // MARK: Feed 缓存（每 feed 只留最近 3 页条目）

    func cacheFeed(key: String, items: [GalleryItem]) {
        let trimmed = trimmedFeedItems(items)
        lock.xrdLocked { feedCacheStorage[key] = trimmed }
        indexItems(items)
        save()
    }

    /// 追加一页到 feed 缓存（去重后仍只留最近 3 页）
    func appendFeedPage(key: String, items: [GalleryItem]) {
        lock.xrdLocked {
            let merged = trimmedFeedItems((feedCacheStorage[key] ?? []) + items)
            feedCacheStorage[key] = merged
        }
        indexItems(items)
        save()
    }

    func cachedFeed(key: String) -> [GalleryItem] {
        lock.xrdLocked { feedCacheStorage[key] ?? [] }
    }

    func clearFeedCache(key: String) {
        lock.xrdLocked { feedCacheStorage[key] = nil }
        save()
    }

    private func trimmedFeedItems(_ items: [GalleryItem]) -> [GalleryItem] {
        var seen = Set<String>()
        var result: [GalleryItem] = []
        for item in items where seen.insert(item.id).inserted {
            result.append(item)
            if result.count >= Store.feedCacheLimit { break }
        }
        return result
    }

    // MARK: 分类解析结果

    func resolvedCategories() -> [String: String] {
        lock.xrdLocked { categoriesResolvedStorage }
    }

    func resolvedPath(forCategory name: String) -> String? {
        lock.xrdLocked { categoriesResolvedStorage[name] }
    }

    func setCategoryResolved(name: String, path: String) {
        lock.xrdLocked { categoriesResolvedStorage[name] = path }
        publishCategoriesResolved()
        save()
    }

    func applyResolvedCategories(_ mapping: [String: String]) {
        guard !mapping.isEmpty else { return }
        lock.xrdLocked {
            for (name, path) in mapping {
                categoriesResolvedStorage[name] = path
            }
        }
        publishCategoriesResolved()
        save()
    }

    // MARK: 本地搜索索引（浏览过的图集自动入索引，模特/标题/期号可搜）

    private static let searchIndexLimit = 6000

    func indexItems(_ items: [GalleryItem]) {
        guard !items.isEmpty else { return }
        lock.xrdLocked {
            var byID: [String: GalleryItem] = [:]
            for existing in searchIndexStorage { byID[existing.id] = existing }
            for item in items { byID[item.id] = item }
            var merged = Array(byID.values)
            merged.sort { $0.date > $1.date }
            if merged.count > Store.searchIndexLimit {
                merged = Array(merged.prefix(Store.searchIndexLimit))
            }
            searchIndexStorage = merged
        }
    }

    func searchLocal(keyword: String) -> [GalleryItem] {
        let kw = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        guard !kw.isEmpty else { return [] }
        let number = Int(kw.filter { $0.isNumber })
        let pool: [GalleryItem] = lock.xrdLocked {
            var seen = Set<String>()
            var out: [GalleryItem] = []
            for item in downloadedStorage.map(\.item) + searchIndexStorage {
                if seen.insert(item.id).inserted { out.append(item) }
            }
            return out
        }
        return pool.filter { item in
            if let number, item.number == number { return true }
            return item.model.lowercased().contains(kw)
                || item.title.lowercased().contains(kw)
                || item.categoryName.lowercased().contains(kw)
                || "no.\(item.number)".contains(kw)
        }
    }

    // MARK: 分类摘要（最新封面/期号/总套数）

    func categorySummary(for name: String) -> CategorySummary? {
        lock.xrdLocked { categorySummariesStorage[name] }
    }

    func allCategorySummaries() -> [String: CategorySummary] {
        lock.xrdLocked { categorySummariesStorage }
    }

    func saveCategorySummary(name: String, summary: CategorySummary) {
        lock.xrdLocked { categorySummariesStorage[name] = summary }
        publishCategorySummaries()
        save()
    }

    // MARK: 发布到主线程

    private func publishDownloaded() {
        let snapshot = lock.xrdLocked { downloadedStorage }
        if Thread.isMainThread {
            downloaded = snapshot
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.downloaded = snapshot
            }
        }
    }

    private func publishCategorySummaries() {
        let snapshot = lock.xrdLocked { categorySummariesStorage }
        if Thread.isMainThread {
            categorySummaries = snapshot
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.categorySummaries = snapshot
            }
        }
    }

    private func publishCategoriesResolved() {
        let snapshot = lock.xrdLocked { categoriesResolvedStorage }
        if Thread.isMainThread {
            categoriesResolved = snapshot
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.categoriesResolved = snapshot
            }
        }
    }
}
