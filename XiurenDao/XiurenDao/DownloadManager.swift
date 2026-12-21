// 秀人岛 — 整套下载：详情补全 → 建文件夹 → 并发 5 逐图下载（续下/重试）→ 进度与索引回填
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

    private let lock = NSLock()
    private var progressStorage: [String: Double] = [:]
    private var activeStorage: Set<String> = []
    private var tasks: [String: Task<Void, Never>] = [:]
    private var cancelledIDs: Set<String> = []

    private static let maxConcurrent = 5
    private static let maxRetries = 2

    // MARK: 对外接口

    /// 下载整套图集；已在下载中则等待同一次任务（若它被取消过，收尾后自动续下一次）。
    /// 断网/失败保留已下文件与进度，可再次调用续下。
    func downloadSet(item: GalleryItem, site: SiteClient, store: Store) async {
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

        for chunk in paths.xrdChunked(into: DownloadManager.maxConcurrent) {
            if isCancelled(itemID) {
                XRDLog.write("下载 \(itemID) 已取消，保留进度 \(scan.count)/\(paths.count)")
                break
            }
            await withTaskGroup(of: Void.self) { group in
                for path in chunk {
                    group.addTask { [weak self] in
                        guard let self = self else { return }
                        _ = await self.downloadOne(path: path, folder: folder, itemID: itemID)
                    }
                }
                for await _ in group {
                    scan = scanFolder(folder: folder, paths: paths)
                    upsertRecord(store: store, item: fullItem, scan: scan)
                    setProgress(Double(scan.count) / Double(paths.count), for: itemID)
                }
            }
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

    /// 单图下载：已存在且大小>0 跳过（续下）；失败重试 2 次
    private func downloadOne(path: String, folder: URL, itemID: String) async -> Bool {
        let fileName = (path as NSString).lastPathComponent
        guard !fileName.isEmpty else { return false }
        let destination = folder.appendingPathComponent(fileName)
        if fileSize(at: destination) > 0 {
            return true
        }
        for attempt in 0...DownloadManager.maxRetries {
            if isCancelled(itemID) { return false }
            do {
                let data = try await ImagePipeline.shared.data(for: path)
                try data.write(to: destination, options: .atomic)
                return true
            } catch {
                XRDLog.write("下载图片失败 \(path) attempt=\(attempt): \(error.localizedDescription)")
                if attempt < DownloadManager.maxRetries {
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
