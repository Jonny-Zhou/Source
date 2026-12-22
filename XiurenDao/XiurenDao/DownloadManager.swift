// 秀人岛 — 整套下载：详情补全 → 建文件夹 → 普通多并发队列（立即开始/并发爬坡/失败重试）→ 进度与索引回填
import Foundation
import Combine

enum DownloadError: Error, LocalizedError {
    case noImages
    case indexOutOfRange(index: Int, count: Int)

    var errorDescription: String? {
        switch self {
        case .noImages: return "图集没有可下载的图片"
        case .indexOutOfRange(let index, let count): return "图片序号越界：\(index)（共 \(count) 张）"
        }
    }
}

final class DownloadManager: ObservableObject {
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var activeIDs: Set<String> = []
    /// 整套下载完成提示（相册/文件去向的收尾结果，界面消费后清掉）
    @Published var completionMessage: String?
    /// 整套导出到「文件」时待分享的文件清单
    @Published var pendingShareURLs: [URL]?

    private let lock = NSLock()
    private var progressStorage: [String: Double] = [:]
    private var activeStorage: Set<String> = []
    private var tasks: [String: Task<Void, Never>] = [:]
    private var cancelledIDs: Set<String> = []

    /// 普通队列：4 条起步爬坡到 8，快连接抢下一张（work-stealing）
    private static let initialWorkers = 4
    private static let maxWorkers = 8
    private static let maxRetries = 2

    // MARK: 对外接口

    /// 下载整套图集；已在下载中则等待同一次任务（若它被取消过，收尾后自动续下一次）。
    /// 断网/失败保留已下文件与进度，可再次调用续下。
    func downloadSet(item: GalleryItem, site: SiteClient, store: Store,
                     destination: SaveDestination = .app) async {
        var restartedAfterExisting = false
        while true {
            let entry: (task: Task<Void, Never>, created: Bool) = lock.xrdLocked {
                if let existing = tasks[item.id] {
                    return (task: existing, created: false)
                }
                cancelledIDs.remove(item.id)
                let created = Task { [weak self] in
                    guard let self = self else { return }
                    await self.performDownloadSet(item: item, site: site, store: store)
                    await self.finishDestination(item: item, store: store, destination: destination)
                }
                tasks[item.id] = created
                return (task: created, created: true)
            }
            await entry.task.value
            if entry.created || restartedAfterExisting || store.isFullyDownloaded(id: item.id) {
                return
            }
            // 等到的是一个刚被取消/收尾的旧任务且未下完：重新发起一次续下
            restartedAfterExisting = true
        }
    }

    /// 整套去向收尾：相册批量入「秀人岛」相簿；文件则备好分享清单（系统导出到文件）
    private func finishDestination(item: GalleryItem, store: Store, destination: SaveDestination) async {
        guard destination != .app else { return }
        guard !isCancelled(item.id), let set = store.downloadedSet(id: item.id), set.complete else { return }
        let folder = store.folderURL(for: set)
        let files = DetailView.localFiles(in: folder)
        guard !files.isEmpty else { return }
        switch destination {
        case .app:
            return
        case .photos:
            do {
                let saved = try await PhotoAlbumSaver.saveBatchToXiurenAlbum(fileURLs: files)
                await MainActor.run { completionMessage = "已保存 \(saved) 张到相册「秀人岛」" }
            } catch PhotoAlbumSaver.SaveError.permissionDenied {
                await MainActor.run { completionMessage = "相册权限未开启，图集已保存在 App 内" }
            } catch {
                await MainActor.run { completionMessage = "保存到相册失败，图集已保存在 App 内" }
            }
        case .files:
            await MainActor.run { pendingShareURLs = files }
        }
    }

    func cancel(itemID: String) {
        let task: Task<Void, Never>? = lock.xrdLocked {
            cancelledIDs.insert(itemID)
            return tasks[itemID]
        }
        task?.cancel()
        setActive(itemID, active: false)
        XRDLog.write("取消下载 \(itemID)")
    }

    /// 下载单张图到图集文件夹并更新记录，返回本地文件 URL
    func downloadSingle(item: GalleryItem, index: Int, site: SiteClient, store: Store) async throws -> URL {
        var fullItem = item
        if (fullItem.imagePaths ?? []).isEmpty {
            fullItem = try await site.fetchDetail(item: item)
        }
        let paths = fullItem.imagePaths ?? []
        guard paths.indices.contains(index) else {
            throw DownloadError.indexOutOfRange(index: index, count: paths.count)
        }
        let path = paths[index]
        let folder = store.folderURL(for: fullItem)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let fileName = (path as NSString).lastPathComponent
        let destination = folder.appendingPathComponent(fileName)
        if fileSize(at: destination) <= 0 {
            let data = try await ImagePipeline.shared.data(for: path)
            try data.write(to: destination, options: .atomic)
        }

        let scan = scanFolder(folder: folder, paths: paths)
        store.upsertDownloaded(DownloadedSet(
            item: fullItem,
            folderName: fullItem.folderName,
            downloadedCount: scan.count,
            totalBytes: scan.bytes,
            updatedAt: Date()
        ))
        setProgress(Double(scan.count) / Double(max(paths.count, 1)), for: fullItem.id)
        return destination
    }

    func isDownloading(_ itemID: String) -> Bool {
        lock.xrdLocked { activeStorage.contains(itemID) }
    }

    func progressValue(for itemID: String) -> Double {
        lock.xrdLocked { progressStorage[itemID] ?? 0 }
    }

    // MARK: 整套下载流程

    private func performDownloadSet(item: GalleryItem, site: SiteClient, store: Store) async {
        let itemID = item.id
        setActive(itemID, active: true)
        defer {
            setActive(itemID, active: false)
            lock.xrdLocked {
                tasks[itemID] = nil
                cancelledIDs.remove(itemID)
            }
        }

        var fullItem = item
        if (fullItem.imagePaths ?? []).isEmpty {
            do {
                fullItem = try await site.fetchDetail(item: item)
            } catch {
                XRDLog.write("下载 \(itemID) 详情解析失败: \(error.localizedDescription)")
                return
            }
        }
        let paths = fullItem.imagePaths ?? []
        guard !paths.isEmpty else {
            XRDLog.write("下载 \(itemID) 无图片路径")
            return
        }

        let folder = store.folderURL(for: fullItem)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            XRDLog.write("下载 \(itemID) 建文件夹失败: \(error.localizedDescription)")
            return
        }

        var scan = scanFolder(folder: folder, paths: paths)
        upsertRecord(store: store, item: fullItem, scan: scan)
        setProgress(Double(scan.count) / Double(paths.count), for: itemID)
        XRDLog.write("下载开始 \(itemID) 已有 \(scan.count)/\(paths.count)")

        // 普通多并发队列：立即开始，worker 从 4 爬坡到 8，空闲 worker 抢下一张
        let pending = paths.filter { fileSize(at: folder.appendingPathComponent(($0 as NSString).lastPathComponent)) <= 0 }
        if !pending.isEmpty && !isCancelled(itemID) {
            await runDownloadQueue(pending: pending, folder: folder, itemID: itemID, site: site) { [weak self] in
                guard let self = self else { return }
                scan = self.scanFolder(folder: folder, paths: paths)
                self.upsertRecord(store: store, item: fullItem, scan: scan)
                self.setProgress(Double(scan.count) / Double(paths.count), for: itemID)
            }
        }
        if isCancelled(itemID) {
            XRDLog.write("下载 \(itemID) 已取消，保留进度 \(scan.count)/\(paths.count)")
        }

        scan = scanFolder(folder: folder, paths: paths)
        upsertRecord(store: store, item: fullItem, scan: scan)
        if scan.count >= paths.count {
            setProgress(1.0, for: itemID)
        } else {
            setProgress(Double(scan.count) / Double(paths.count), for: itemID)
        }
        XRDLog.write("下载结束 \(itemID) \(scan.count)/\(paths.count) bytes=\(scan.bytes)")
    }

    /// 爬坡队列：4 worker 起步，每完成 6 张加 1 条（上限 12）；失败多时不加
    private func runDownloadQueue(pending: [String], folder: URL, itemID: String,
                                  site: SiteClient, onProgress: @escaping () -> Void) async {
        await withTaskGroup(of: Bool.self) { group in
            var nextIndex = 0
            var activeWorkers = 0
            var completed = 0
            var failures = 0

            func enqueueNext() {
                guard nextIndex < pending.count, !isCancelled(itemID) else { return }
                let path = pending[nextIndex]
                nextIndex += 1
                activeWorkers += 1
                group.addTask { [weak self] in
                    guard let self = self else { return false }
                    return await self.downloadOne(path: path, folder: folder, itemID: itemID, site: site)
                }
            }

            for _ in 0..<min(DownloadManager.initialWorkers, pending.count) { enqueueNext() }
            for await success in group {
                activeWorkers -= 1
                completed += 1
                if !success { failures += 1 }
                onProgress()
                if isCancelled(itemID) { continue }
                // 爬坡：吞吐健康时加并发，失败多则回滚
                let targetWorkers = failures * 3 > completed
                    ? DownloadManager.initialWorkers
                    : min(DownloadManager.initialWorkers + completed / 6, DownloadManager.maxWorkers)
                while activeWorkers < targetWorkers && nextIndex < pending.count {
                    enqueueNext()
                }
                if activeWorkers == 0 && nextIndex < pending.count {
                    enqueueNext()
                }
            }
        }
    }

    /// 普通下载会话：单流直连，不走下载核心
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()

    /// 单图下载：普通 URLSession 单流落盘；失败测速切线后重试
    private func downloadOne(path: String, folder: URL, itemID: String, site: SiteClient) async -> Bool {
        let fileName = (path as NSString).lastPathComponent
        guard !fileName.isEmpty else { return false }
        let destination = folder.appendingPathComponent(fileName)
        if fileSize(at: destination) > 0 {
            return true
        }
        // 磁盘图片缓存已有原图时直接落盘，不重复走网络
        if ImagePipeline.shared.hasDiskCache(for: path),
           let data = try? await ImagePipeline.shared.data(for: path) {
            try? data.write(to: destination, options: .atomic)
            if fileSize(at: destination) > 0 { return true }
        }
        for attempt in 0...DownloadManager.maxRetries {
            if isCancelled(itemID) { return false }
            do {
                let url = site.url(for: path)
                let host = url.host ?? ""
                let headers = [
                    "User-Agent": SiteConstants.userAgent,
                    "Referer": "https://\(host)/",
                    "Accept": "image/webp,image/*,*/*;q=0.8",
                    "Accept-Language": "zh-CN,zh;q=0.9"
                ]
                var request = URLRequest(url: url)
                for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
                let (data, response) = try await Self.session.data(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    throw URLError(.badServerResponse)
                }
                guard data.count > 100 else { throw URLError(.zeroByteResource) }
                try data.write(to: destination, options: .atomic)
                return fileSize(at: destination) > 0
            } catch {
                XRDLog.write("下载图片失败 \(path) attempt=\(attempt): \(error.localizedDescription)")
                if attempt < DownloadManager.maxRetries {
                    await site.retestMirrors()
                    try? await Task.sleep(nanoseconds: UInt64(500_000_000 * (attempt + 1)))
                }
            }
        }
        return false
    }

    // MARK: 辅助

    private func isCancelled(_ itemID: String) -> Bool {
        lock.xrdLocked { cancelledIDs.contains(itemID) } || Task.isCancelled
    }

    private func upsertRecord(store: Store, item: GalleryItem, scan: (count: Int, bytes: Int64)) {
        store.upsertDownloaded(DownloadedSet(
            item: item,
            folderName: item.folderName,
            downloadedCount: scan.count,
            totalBytes: scan.bytes,
            updatedAt: Date()
        ))
    }

    /// 按期望文件名清单扫描文件夹（真实落盘数与总字节）
    private func scanFolder(folder: URL, paths: [String]) -> (count: Int, bytes: Int64) {
        var count = 0
        var bytes: Int64 = 0
        for path in paths {
            let fileName = (path as NSString).lastPathComponent
            let size = fileSize(at: folder.appendingPathComponent(fileName))
            if size > 0 {
                count += 1
                bytes += size
            }
        }
        return (count: count, bytes: bytes)
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value else {
            return 0
        }
        return size
    }

    private func setProgress(_ value: Double, for itemID: String) {
        let clamped = min(max(value, 0), 1)
        lock.xrdLocked { progressStorage[itemID] = clamped }
        publishState()
    }

    private func setActive(_ itemID: String, active: Bool) {
        lock.xrdLocked {
            if active {
                activeStorage.insert(itemID)
            } else {
                activeStorage.remove(itemID)
            }
        }
        publishState()
    }

    private func publishState() {
        let snapshot = lock.xrdLocked { (progress: progressStorage, active: activeStorage) }
        if Thread.isMainThread {
            progress = snapshot.progress
            activeIDs = snapshot.active
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.progress = snapshot.progress
                self.activeIDs = snapshot.active
            }
        }
    }
}
