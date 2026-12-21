import Foundation
import UIKit
import Network
import UserNotifications

/// Task queue over the canonical DownloadEngine.
/// Pause = cancel the calling task (engine keeps chunks
/// on disk); resume re-requests the same URL+destination
/// pair and the engine continues from the stopped byte.
/// Cancel = cancel + drop the partial file and job state.
@MainActor
final class DownloadManager: ObservableObject {
    @Published private(set) var tasks: [DownloadTask] = []
    @Published var speeds: [UUID: Double] = [:]
    /// Per-task chunk fill snapshots for the segment map
    /// (engine read-only export; empty = single-stream).
    @Published var segments: [UUID: [DownloadSegment]] = [:]
    /// Aggregate speed across tasks + 60-sample history
    /// (1s ticks) for the downloads header chart.
    @Published private(set) var totalSpeed: Double = 0
    @Published private(set) var speedHistory: [Double] = []
    @Published private(set) var peakSpeed: Double = 0
    private var speedTimer: Timer?

    static let appGroup = "group.com.jonny.fluxgo"
    static let pendingURLKey = "fluxgo.pendingURL"
    static let pendingQueueKey = "fluxgo.pendingQueue"

    /// One payload parked by the share extension.
    /// `type` is "url" (route it) or "text" (search it).
    /// Mirrored in ShareViewController — keep in sync.
    struct SharedItem: Codable {
        var type: String
        var value: String
    }

    private var running: [UUID: Task<Void, Never>] = [:]
    private var lastPersist = Date.distantPast
    private let pathMonitor = NWPathMonitor()
    private var onWiFi = true

    private var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    var filesDirectory: URL {
        documents.appending(path: "Downloads", directoryHint: .isDirectory)
    }
    private var storeFile: URL {
        documents.appending(path: "tasks.json", directoryHint: .notDirectory)
    }

    init() {
        try? FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        load()
        DownloadEngine.logger = { line in
            FluxLog.write(line)
        }
        DownloadEngine.maxConnections = AppSettings.maxConnections
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in
                guard let self else { return }
                let wasWiFi = self.onWiFi
                self.onWiFi = wifi
                if AppSettings.wifiOnly {
                    if !wifi {
                        for task in self.tasks where task.state == .downloading {
                            self.pause(task.id)
                        }
                    } else if !wasWiFi {
                        for task in self.tasks where task.state == .paused {
                            self.start(task.id)
                        }
                    }
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "fluxgo.path"))
        // Anything mid-flight when the process died resumes
        // automatically; the engine reconciles its chunk
        // state and continues from the stopped byte.
        // start() still honours the Wi-Fi-only setting.
        let interrupted = tasks.filter { $0.state == .downloading || $0.state == .waiting }.map(\.id)
        for id in interrupted {
            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].state = .paused
            }
        }
        if !interrupted.isEmpty { persist() }
        for id in interrupted { start(id) }
        // 解析中途被杀掉的任务，重启后重新解析：
        // 作者批量作品静默重解析，其余按平台走。
        for task in tasks where task.state == .resolving {
            if task.silentResolve == true {
                resolveWorkSilently(task.id)
            } else if let url = task.url, DouyinLink.isDouyin(url) {
                resolveDouyin(task.id)
            } else {
                resolveMedia(task.id)
            }
        }
        checkPendingSharedItems()
        speedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleTotalSpeed() }
        }
    }

    private func sampleTotalSpeed() {
        let total = speeds.values.reduce(0, +)
        totalSpeed = total
        peakSpeed = max(peakSpeed, total)
        speedHistory.append(total)
        if speedHistory.count > 60 {
            speedHistory.removeFirst(speedHistory.count - 60)
        }
    }

    var downloadingCount: Int {
        tasks.filter { $0.state == .downloading || $0.state == .waiting || $0.state == .resolving }.count
    }

    // MARK: Intake

    /// Set by RootView: opens a URL in the browser tab.
    /// Until wired (cold-start share-in), the URL is kept
    /// in `pendingBrowserURL` and consumed on appear.
    var onOpenInBrowser: ((URL) -> Void)?
    var pendingBrowserURL: URL?

    /// The one smart entry: classify the link, then
    /// download / parse / browse accordingly. Used by
    /// the input box, clipboard banner, share-in and
    /// fluxgo://add alike.
    /// Batch entry: every link in pasted/shared text
    /// is queued through the smart router in order
    /// (the share-in drain uses the same path).
    /// Pasting several links used to download only
    /// the first because intake extracted one URL.
    func routeURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        FluxLog.write("batch route: \(urls.count) link(s)")
        // Several links at once = batch import: each
        // resolves at the default quality without a
        // per-link quality picker.
        let batch = urls.count > 1
        for url in urls {
            routeSmart(url: url, batch: batch)
        }
    }

    /// Extracts every link from arbitrary text and
    /// routes them all. Returns false when the text
    /// holds no link (caller falls back to search).
    @discardableResult
    func routeText(_ text: String) -> Bool {
        let urls = LinkParser.extractURLs(from: text)
        guard !urls.isEmpty else { return false }
        routeURLs(urls)
        return true
    }

    func routeSmart(url: URL, batch: Bool = false) {
        switch SmartRouter.classify(url) {
        case .douyin, .media, .download:
            addSmart(url: url, batch: batch)
        case .browse:
            openInBrowser(url)
        case .probe:
            Task { [weak self] in
                let route = await SmartRouter.probe(url)
                guard let self else { return }
                if route == .download {
                    self.addSmart(url: url, batch: batch)
                } else {
                    self.openInBrowser(url)
                }
            }
        }
    }

    func openInBrowser(_ url: URL) {
        FluxLog.write("smart route -> browser: \(url.absoluteString)")
        if let onOpenInBrowser {
            onOpenInBrowser(url)
        } else {
            pendingBrowserURL = url
            NotificationCenter.default.post(name: .fluxGoBrowseURL, object: url)
        }
    }

    /// Intake for user-supplied links: Douyin links go
    /// through the no-watermark resolver first (placeholder
    /// task in .resolving), everything else downloads direct.
    @discardableResult
    func addSmart(url: URL, batch: Bool = false) -> DownloadTask {
        if DouyinLink.isDouyin(url) {
            var task = DownloadTask(
                id: UUID(), urlString: url.absoluteString, fileName: "抖音作品",
                state: .resolving, bytesWritten: 0, totalBytes: -1,
                createdAt: Date(), finishedAt: nil, errorMessage: nil,
                headers: nil
            )
            task.batchResolve = batch ? true : nil
            tasks.insert(task, at: 0)
            persist()
            resolveDouyin(task.id)
            return task
        }
        if let platform = MediaPlatform.detect(url) {
            var task = DownloadTask(
                id: UUID(), urlString: url.absoluteString, fileName: "\(platform.label)作品",
                state: .resolving, bytesWritten: 0, totalBytes: -1,
                createdAt: Date(), finishedAt: nil, errorMessage: nil,
                headers: nil
            )
            task.batchResolve = batch ? true : nil
            tasks.insert(task, at: 0)
            persist()
            resolveMedia(task.id)
            return task
        }
        return add(url: url)
    }

    /// Resolution awaiting the user's quality choice.
    struct PendingResolution: Identifiable {
        let id: UUID
        var media: ResolvedMedia
    }
    @Published var pendingResolution: PendingResolution?
    private var dashAudio: [UUID: URL] = [:]

    /// Overall resolve watchdog: a stuck platform
    /// request fails the task (retryable) instead
    /// of spinning 解析中 forever.
    private func withResolveTimeout<T>(_ work: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: 45_000_000_000)
                throw MediaResolveError.network("解析超时，请点重试")
            }
            guard let first = try await group.next() else {
                throw MediaResolveError.network("解析超时，请点重试")
            }
            group.cancelAll()
            return first
        }
    }

    private func resolveMedia(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              let url = tasks[index].url else { return }
        let batch = tasks[index].batchResolve == true
        tasks[index].state = .resolving
        tasks[index].errorMessage = nil
        persist()
        Task { [weak self] in
            do {
                guard let self else { return }
                // Author homepage: list every work for
                // batch selection instead of resolving
                // the page as a single post.
                if let author = try await self.withResolveTimeout({ try await MediaResolver.authorMedia(url) }) {
                    FluxLog.write("author listing: \(author.platform.rawValue) \(author.author) items=\(author.options.count)")
                    self.pendingResolution = PendingResolution(id: id, media: author)
                    return
                }
                let media = try await self.withResolveTimeout { try await MediaResolver.resolve(url) }
                if media.options.count == 1 {
                    self.applyMedia(media, option: media.options[0], to: id)
                } else if batch {
                    // Batch import: no per-link picker.
                    // Quality tiers take the default
                    // quality; albums/multi-media works
                    // download every item.
                    self.applyResolvedSilently(media, to: id)
                } else {
                    // Several streams or several media
                    // items: the user picks (quality for
                    // tiers, checkboxes for items) —
                    // nothing downloads automatically.
                    self.pendingResolution = PendingResolution(id: id, media: media)
                }
            } catch {
                guard let self, let i = self.tasks.firstIndex(where: { $0.id == id }) else { return }
                self.tasks[i].state = .failed
                self.tasks[i].errorMessage = error.localizedDescription
                FluxLog.write("media resolve failed: \(error.localizedDescription)")
                self.persist()
                // Channels parsing needs the user's
                // Yuanbao login: open it in the
                // in-app browser so the login is one
                // tap away; retry after logging in.
                if let resolveError = error as? MediaResolveError,
                   case .needsLogin = resolveError,
                   MediaPlatform.detect(url) == .wechatChannels {
                    let login = ParserRulesStore.shared.endpointURL(
                        "wechatChannels", "login", fallback: "https://yuanbao.tencent.com/")
                    self.openInBrowser(login)
                }
            }
        }
    }

    private func mediaStem(_ media: ResolvedMedia) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        var stem = media.title.components(separatedBy: illegal).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.count > 60 { stem = String(stem.prefix(60)) }
        if stem.isEmpty { stem = "\(media.platform.label)作品" }
        return stem
    }

    /// Points an existing (placeholder) task at one
    /// resolved option and starts it.
    private func applyOption(_ option: MediaOption, media: ResolvedMedia, fileName: String, to id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].urlString = option.url.absoluteString
        tasks[index].fileName = uniqueFileName(fileName)
        tasks[index].headers = media.headers.isEmpty ? nil : media.headers
        tasks[index].state = .waiting
        tasks[index].gifPending = option.kind == .gif ? true : nil
        tasks[index].gifFailed = nil
        tasks[index].channelsDecodeKey = option.decodeKey.map(String.init)
        tasks[index].channelsDecryptFailed = nil
        tasks[index].singleStreamOnly = option.singleStream ? true : nil
        if let audio = option.audioURL { dashAudio[id] = audio }
        persist()
        start(id)
    }

    func applyMedia(_ media: ResolvedMedia, option: MediaOption, to id: UUID) {
        let stem = mediaStem(media)
        if media.isAlbum {
            // Legacy whole-album apply (selection page
            // is the normal route now): every item
            // keeps its GIF flag so conversion cannot
            // be skipped.
            applyOption(media.options[0], media: media, fileName: "\(stem)-1.\(media.options[0].fileExtension)", to: id)
            for (offset, opt) in media.options.dropFirst().enumerated() {
                add(url: opt.url, fileName: "\(stem)-\(offset + 2).\(opt.fileExtension)", headers: media.headers, gifPending: opt.kind == .gif, audioURL: opt.audioURL, decodeKey: opt.decodeKey, singleStream: opt.singleStream)
            }
        } else {
            applyOption(option, media: media, fileName: "\(stem).\(option.fileExtension)", to: id)
        }
        FluxLog.write("media resolved: \(media.platform.rawValue) \(option.label) album=\(media.isAlbum)")
    }

    /// Multi-select page confirmed: download exactly
    /// the chosen items. The first reuses the
    /// placeholder task, the rest become new tasks.
    func applySelection(_ media: ResolvedMedia, chosen: [MediaOption], to id: UUID) {
        guard let first = chosen.first else {
            cancelPendingResolution()
            return
        }
        let stem = mediaStem(media)
        func name(for option: MediaOption, position: Int) -> String {
            if let fileStem = option.fileStem, !fileStem.isEmpty {
                return "\(fileStem).\(option.fileExtension)"
            }
            guard chosen.count > 1 else { return "\(stem).\(option.fileExtension)" }
            let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
            let tag = option.source.components(separatedBy: illegal).joined(separator: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = tag.isEmpty ? "\(position + 1)" : tag
            return "\(stem)-\(suffix).\(option.fileExtension)"
        }
        // Direct options download at once; work-page
        // options (author batch) each become a
        // resolving task that silently resolves its
        // work (highest quality / all media).
        var placeholderUsed = false
        for (position, option) in chosen.enumerated() {
            if option.needsResolve {
                if !placeholderUsed {
                    placeholderUsed = true
                    prepareWorkTask(id, option: option, media: media)
                } else {
                    let task = DownloadTask(
                        id: UUID(), urlString: option.url.absoluteString,
                        fileName: uniqueFileName(name(for: option, position: position)),
                        state: .resolving, bytesWritten: 0, totalBytes: -1,
                        createdAt: Date(), finishedAt: nil, errorMessage: nil,
                        headers: media.headers.isEmpty ? nil : media.headers,
                        silentResolve: true
                    )
                    tasks.insert(task, at: 0)
                    resolveWorkSilently(task.id)
                }
            } else if !placeholderUsed {
                placeholderUsed = true
                applyOption(option, media: media, fileName: name(for: option, position: position), to: id)
            } else {
                add(url: option.url, fileName: name(for: option, position: position), headers: media.headers, gifPending: option.kind == .gif, audioURL: option.audioURL, decodeKey: option.decodeKey, singleStream: option.singleStream)
            }
        }
        persist()
        FluxLog.write("media selection: \(media.platform.rawValue) chose \(chosen.count)/\(media.options.count)")
        _ = first
    }

    /// Points the placeholder task at one author
    /// work page and starts its silent resolve.
    private func prepareWorkTask(_ id: UUID, option: MediaOption, media: ResolvedMedia) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].urlString = option.url.absoluteString
        tasks[index].fileName = uniqueFileName("\(option.fileStem ?? mediaStem(media)).\(option.fileExtension)")
        tasks[index].headers = media.headers.isEmpty ? nil : media.headers
        tasks[index].state = .resolving
        tasks[index].silentResolve = true
        persist()
        resolveWorkSilently(id)
    }

    /// Author-batch work resolve: no picker — a
    /// multi-media work downloads all its media, a
    /// quality-tier work takes the highest tier.
    private func resolveWorkSilently(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              let url = tasks[index].url else { return }
        tasks[index].state = .resolving
        tasks[index].errorMessage = nil
        persist()
        Task { [weak self] in
            do {
                guard let self else { return }
                let media: ResolvedMedia = try await self.withResolveTimeout {
                    if DouyinLink.isDouyin(url) {
                        let dy = try await DouyinResolver.resolve(url)
                        return ResolvedMedia(
                            platform: .douyin, title: dy.title, author: dy.author,
                            options: dy.urls.enumerated().map { i, u in
                                MediaOption(label: dy.isAlbum ? "图片 \(i + 1)" : dy.qualityLabel,
                                            kind: dy.isAlbum ? .image : .video, url: u,
                                            fileExtension: dy.isAlbum ? "jpg" : "mp4")
                            },
                            headers: dy.headers, multiItem: dy.isAlbum)
                    }
                    return try await MediaResolver.resolve(url)
                }
                self.applyResolvedSilently(media, to: id)
            } catch {
                guard let self, let i = self.tasks.firstIndex(where: { $0.id == id }) else { return }
                self.tasks[i].state = .failed
                self.tasks[i].errorMessage = error.localizedDescription
                FluxLog.write("work resolve failed: \(error.localizedDescription)")
                self.persist()
            }
        }
    }

    private func applyResolvedSilently(_ media: ResolvedMedia, to id: UUID) {
        guard let first = media.options.first else { return }
        let stem = mediaStem(media)
        if media.multiItem || media.isAlbum {
            applyOption(first, media: media, fileName: "\(stem)-1.\(first.fileExtension)", to: id)
            for (offset, opt) in media.options.dropFirst().enumerated() {
                add(url: opt.url, fileName: "\(stem)-\(offset + 2).\(opt.fileExtension)", headers: media.headers, gifPending: opt.kind == .gif, audioURL: opt.audioURL, decodeKey: opt.decodeKey, singleStream: opt.singleStream)
            }
        } else if let picked = DefaultQuality.pick(from: media.options, quality: AppSettings.defaultQuality) {
            // Quality tiers: the default quality
            // decides (每次询问 falls back to highest
            // for silent/batch downloads).
            applyMedia(media, option: picked, to: id)
        } else {
            applyMedia(media, option: first, to: id)
        }
        if let i = tasks.firstIndex(where: { $0.id == id }) {
            tasks[i].silentResolve = nil
            tasks[i].batchResolve = nil
        }
    }

    func cancelPendingResolution() {
        guard let pending = pendingResolution else { return }
        pendingResolution = nil
        cancelAndDelete(pending.id)
    }

    private func resolveDouyin(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              let url = tasks[index].url else { return }
        tasks[index].state = .resolving
        tasks[index].errorMessage = nil
        persist()
        Task { [weak self] in
            do {
                if let author = try await MediaResolver.authorMedia(url) {
                    guard let self else { return }
                    FluxLog.write("author listing: douyin \(author.author) items=\(author.options.count)")
                    self.pendingResolution = PendingResolution(id: id, media: author)
                    return
                }
                let media = try await DouyinResolver.resolve(url)
                self?.applyDouyin(media, to: id)
            } catch {
                guard let self, let i = self.tasks.firstIndex(where: { $0.id == id }) else { return }
                self.tasks[i].state = .failed
                self.tasks[i].errorMessage = error.localizedDescription
                FluxLog.write("douyin resolve failed: \(error.localizedDescription)")
                self.persist()
            }
        }
    }

    private func applyDouyin(_ media: DouyinMedia, to id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let baseTitle = media.title.isEmpty ? "抖音作品" : media.title
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        var stem = baseTitle.components(separatedBy: illegal).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.count > 60 { stem = String(stem.prefix(60)) }
        if stem.isEmpty { stem = "抖音作品" }
        if media.isAlbum {
            // First image takes over the placeholder task;
            // the rest become their own tasks.
            let first = media.urls[0]
            tasks[index].urlString = first.absoluteString
            tasks[index].fileName = uniqueFileName("\(stem)-1.jpg")
            tasks[index].headers = media.headers
            tasks[index].state = .waiting
            persist()
            start(id)
            for (offset, imageURL) in media.urls.dropFirst().enumerated() {
                add(url: imageURL, fileName: "\(stem)-\(offset + 2).jpg", headers: media.headers)
            }
        } else {
            tasks[index].urlString = media.urls[0].absoluteString
            tasks[index].fileName = uniqueFileName("\(stem).mp4")
            tasks[index].headers = media.headers
            tasks[index].state = .waiting
            persist()
            start(id)
        }
        FluxLog.write("douyin resolved: \(media.author) \(media.qualityLabel) album=\(media.isAlbum)")
    }

    @discardableResult
    func add(url: URL, fileName: String? = nil, headers: [String: String] = [:], gifPending: Bool = false, audioURL: URL? = nil, decodeKey: UInt64? = nil, singleStream: Bool = false) -> DownloadTask {
        let name = uniqueFileName(fileName ?? LinkParser.suggestedFileName(for: url))
        var task = DownloadTask(
            id: UUID(), urlString: url.absoluteString, fileName: name,
            state: .waiting, bytesWritten: 0, totalBytes: -1,
            createdAt: Date(), finishedAt: nil, errorMessage: nil,
            headers: headers.isEmpty ? nil : headers,
            gifPending: gifPending ? true : nil
        )
        task.channelsDecodeKey = decodeKey.map(String.init)
        task.singleStreamOnly = singleStream ? true : nil
        tasks.insert(task, at: 0)
        if let audioURL { dashAudio[task.id] = audioURL }
        persist()
        start(task.id)
        return task
    }

    /// Drains the share-extension queue: every parked
    /// link goes through the smart router (download /
    /// parse / browser), parked plain text becomes a
    /// browser search. The queue is cleared before
    /// routing so overlapping triggers (cold-start
    /// init, scene activation, fluxgo://add) can never
    /// process the same share twice.
    func checkPendingSharedItems() {
        guard let defaults = UserDefaults(suiteName: Self.appGroup) else { return }
        var items: [SharedItem] = []
        if let data = defaults.data(forKey: Self.pendingQueueKey),
           let decoded = try? JSONDecoder().decode([SharedItem].self, from: data) {
            items = decoded
            defaults.removeObject(forKey: Self.pendingQueueKey)
        }
        // Pre-queue builds parked a single URL string.
        if let legacy = defaults.string(forKey: Self.pendingURLKey) {
            defaults.removeObject(forKey: Self.pendingURLKey)
            items.append(SharedItem(type: "url", value: legacy))
        }
        guard !items.isEmpty else { return }
        FluxLog.write("share-in: \(items.count) item(s)")
        for item in items {
            if item.type == "text" {
                let query = item.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? item.value
                if let url = URL(string: "https://www.baidu.com/s?wd=" + query) {
                    FluxLog.write("share-in text -> search: \(item.value)")
                    openInBrowser(url)
                }
            } else {
                let urls = LinkParser.extractURLs(from: item.value)
                if !urls.isEmpty {
                    FluxLog.write("share-in urls: \(urls.count)")
                    routeURLs(urls)
                }
            }
        }
    }

    func clipboardURL() -> URL? {
        clipboardURLs().first
    }

    /// Every link on the clipboard (batch paste).
    func clipboardURLs() -> [URL] {
        if let url = UIPasteboard.general.url,
           let scheme = url.scheme?.lowercased(),
           ["http", "https", "itms-services", "itms"].contains(scheme) {
            return [url]
        }
        guard let text = UIPasteboard.general.string else { return [] }
        return LinkParser.extractURLs(from: text)
    }

    // MARK: Control

    func start(_ id: UUID) {
        guard running[id] == nil, let index = tasks.firstIndex(where: { $0.id == id }),
              let url = tasks[index].url else { return }
        if AppSettings.wifiOnly && !onWiFi {
            tasks[index].state = .paused
            tasks[index].errorMessage = "等待 Wi-Fi"
            persist()
            return
        }
        DownloadEngine.maxConnections = AppSettings.maxConnections
        tasks[index].state = .downloading
        tasks[index].errorMessage = nil
        persist()
        let destination = fileURL(for: tasks[index])
        let headers = tasks[index].headers ?? [:]
        let singleStream = tasks[index].singleStreamOnly == true
        running[id] = Task { [weak self] in
            do {
                try await DownloadEngine.shared.download(from: url, to: destination, headers: headers, forceSingleStream: singleStream) { progress in
                    self?.apply(progress, to: id)
                }
                self?.finish(id, error: nil)
            } catch is CancellationError {
                self?.finish(id, error: nil, cancelled: true)
            } catch {
                self?.finish(id, error: error)
            }
        }
    }

    func pause(_ id: UUID) {
        running[id]?.cancel()
        running[id] = nil
        if let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].state == .downloading {
            tasks[index].state = .paused
            speeds[id] = 0
            persist()
        }
    }

    func resume(_ id: UUID) {
        start(id)
    }

    func retry(_ id: UUID) {
        // Visible restart: clear the failure state so
        // the card shows the retry actually running.
        // The engine re-checks its chunk files on
        // disk and re-downloads whatever is missing,
        // so a retry after a lost-chunk failure
        // self-heals instead of failing the same way.
        if let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].state == .failed {
            tasks[index].state = .waiting
            tasks[index].errorMessage = nil
            tasks[index].bytesWritten = 0
            speeds[id] = 0
            FluxLog.write("retry task: \(tasks[index].fileName)")
            persist()
        }
        // A failed Douyin placeholder still carries the
        // original share link: re-resolve instead of
        // handing the share page to the engine.
        if let task = tasks.first(where: { $0.id == id }),
           let url = task.url, DouyinLink.isDouyin(url) {
            resolveDouyin(id)
            return
        }
        // A Channels file whose restore failed keeps
        // its bytes and key: retry only the restore.
        if let task = tasks.first(where: { $0.id == id }),
           task.channelsDecryptFailed == true, task.needsChannelsDecrypt {
            decryptChannels(id)
            return
        }
        if let task = tasks.first(where: { $0.id == id }), task.silentResolve == true {
            resolveWorkSilently(id)
            return
        }
        if let task = tasks.first(where: { $0.id == id }),
           let url = task.url, MediaPlatform.detect(url) != nil,
           task.state == .failed {
            resolveMedia(id)
            return
        }
        start(id)
    }

    /// Cancel and delete: partial file and engine job state
    /// go away, so nothing half-downloaded lingers.
    func cancelAndDelete(_ id: UUID) {
        running[id]?.cancel()
        running[id] = nil
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let task = tasks[index]
        try? FileManager.default.removeItem(at: fileURL(for: task))
        discardEngineJobs(destination: fileURL(for: task))
        tasks.remove(at: index)
        speeds[id] = nil
        segments[id] = nil
        persist()
    }

    enum RenameResult {
        case success
        case failure(String)
    }

    /// Renames a completed file and its record
    /// together: the file moves on disk, the task's
    /// fileName follows, and the old destination's
    /// engine state is discarded so no zombie job
    /// points at a path that no longer exists.
    func renameCompleted(_ id: UUID, to newName: String) -> RenameResult {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            return .failure("文件已不存在，可能已被删除")
        }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure("文件名不能为空") }
        guard !trimmed.contains("/"), !trimmed.contains(":"),
              trimmed != ".", trimmed != ".." else {
            return .failure("文件名不能包含 / 或 :")
        }
        let task = tasks[index]
        guard trimmed != task.fileName else { return .success }
        let oldURL = fileURL(for: task)
        let newURL = filesDirectory.appending(path: trimmed, directoryHint: .notDirectory)
        let fm = FileManager.default
        guard fm.fileExists(atPath: oldURL.path) else {
            return .failure("文件已不存在，可能已被删除")
        }
        guard !fm.fileExists(atPath: newURL.path),
              !tasks.contains(where: { $0.id != id && $0.fileName == trimmed }) else {
            return .failure("已有同名文件，请换一个名字")
        }
        do {
            try fm.moveItem(at: oldURL, to: newURL)
        } catch {
            return .failure("重命名失败：\(error.localizedDescription)")
        }
        discardEngineJobs(destination: oldURL)
        tasks[index].fileName = trimmed
        persist()
        return .success
    }

    func deleteCompleted(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: fileURL(for: tasks[index]))
        discardEngineJobs(destination: fileURL(for: tasks[index]))
        tasks.remove(at: index)
        segments[id] = nil
        persist()
    }

    /// One-tap cleanup of every completed file: files
    /// and records go together, engine jobs discarded
    /// so no zombie state survives (same discipline as
    /// deleteCompleted, batched with a single persist).
    func clearCompleted() {
        let completed = tasks.filter { $0.state == .completed }
        guard !completed.isEmpty else { return }
        for task in completed {
            try? FileManager.default.removeItem(at: fileURL(for: task))
            discardEngineJobs(destination: fileURL(for: task))
            segments[task.id] = nil
        }
        tasks.removeAll { $0.state == .completed }
        persist()
        FluxLog.write("clear completed: \(completed.count) files")
    }

    /// Drops every unfinished task's chunk cache and
    /// resets its progress; completed files are untouched.
    /// Goes through the engine's discard so its
    /// in-memory jobs forget the deleted folders too —
    /// deleting the folder behind the engine's back
    /// left zombie jobs that failed every later
    /// download with a missing chunk-0.part.
    func clearPartialCache() {
        for task in tasks where task.state != .completed {
            running[task.id]?.cancel()
            running[task.id] = nil
            DownloadEngine.shared.discard(destination: fileURL(for: task))
        }
        let root = documents.appending(path: "Downloads/DownloadEngine", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: root)
        for i in tasks.indices where tasks[i].state != .completed {
            tasks[i].bytesWritten = 0
            if tasks[i].state == .downloading || tasks[i].state == .waiting {
                tasks[i].state = .paused
            }
            speeds[tasks[i].id] = 0
        }
        persist()
    }

    func fileURL(for task: DownloadTask) -> URL {
        filesDirectory.appending(path: task.fileName, directoryHint: .notDirectory)
    }

    func fileExists(_ task: DownloadTask) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: task).path)
    }

    var activeTasks: [DownloadTask] { tasks.filter { $0.state != .completed } }
    var completedTasks: [DownloadTask] { tasks.filter { $0.state == .completed } }

    // MARK: Engine callbacks

    private var lastApply: [UUID: Date] = [:]

    private func apply(_ progress: DownloadProgress, to id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        // Coalesce UI updates to ~4Hz per task and
        // skip no-op writes: every @Published mutation
        // re-renders the whole home list, which made
        // scrolling stutter while downloads ran.
        let now = Date()
        let bytesChanged = abs(progress.bytesWritten - tasks[index].bytesWritten) >= 65_536
        let due = now.timeIntervalSince(lastApply[id] ?? .distantPast) >= 0.25
        guard bytesChanged || due else { return }
        lastApply[id] = now
        if tasks[index].bytesWritten != progress.bytesWritten {
            tasks[index].bytesWritten = progress.bytesWritten
        }
        if progress.totalBytes > 0, tasks[index].totalBytes != progress.totalBytes {
            tasks[index].totalBytes = progress.totalBytes
        }
        if speeds[id] != progress.speed { speeds[id] = progress.speed }
        if segments[id] != progress.segments { segments[id] = progress.segments }
        let total = speeds.values.reduce(0, +)
        if abs(total - totalSpeed) > 1024 { totalSpeed = total }
        if total > peakSpeed { peakSpeed = total }
        if Date().timeIntervalSince(lastPersist) > 2 {
            lastPersist = Date()
            persist()
        }
    }

    private func finish(_ id: UUID, error: Error?, cancelled: Bool = false) {
        running[id] = nil
        speeds[id] = 0
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        if cancelled {
            if tasks[index].state == .downloading { tasks[index].state = .paused }
        } else if let error {
            tasks[index].state = .failed
            tasks[index].errorMessage = error.localizedDescription
        } else if let audioURL = dashAudio[id] {
            dashAudio[id] = nil
            mergeDash(id, audioURL: audioURL)
            persist()
            return
        } else if tasks[index].needsGifConversion {
            convertGif(id)
            persist()
            return
        } else if tasks[index].needsChannelsDecrypt {
            decryptChannels(id)
            persist()
            return
        } else {
            tasks[index].state = .completed
            tasks[index].finishedAt = Date()
            if var segs = segments[id] {
                for i in segs.indices { segs[i].fraction = 1; segs[i].isActive = false }
                segments[id] = segs
            }
            notifyCompletion(tasks[index])
            if tasks[index].totalBytes > 0 {
                tasks[index].bytesWritten = tasks[index].totalBytes
            } else if let size = try? FileManager.default.attributesOfItem(atPath: fileURL(for: tasks[index]).path)[.size] as? Int64 {
                tasks[index].totalBytes = size
                tasks[index].bytesWritten = size
            }
        }
        persist()
    }

    /// DASH second stage: download the audio track,
    /// passthrough-mux it with the finished video
    /// track, then complete the task.
    private func mergeDash(_ id: UUID, audioURL: URL) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let task = tasks[index]
        let videoFile = fileURL(for: task)
        let audioFile = FileManager.default.temporaryDirectory.appending(path: "fluxgo-audio-\(id.uuidString).m4s")
        let mergedFile = FileManager.default.temporaryDirectory.appending(path: "fluxgo-merged-\(id.uuidString).mp4")
        tasks[index].errorMessage = "正在合并音视频…"
        persist()
        running[id] = Task { [weak self] in
            do {
                try await DownloadEngine.shared.download(from: audioURL, to: audioFile, headers: task.headers ?? [:]) { _ in }
                try await DashMerger.merge(video: videoFile, audio: audioFile, output: mergedFile)
                try FileManager.default.removeItem(at: videoFile)
                try FileManager.default.moveItem(at: mergedFile, to: videoFile)
                try? FileManager.default.removeItem(at: audioFile)
                self?.finish(id, error: nil)
            } catch {
                try? FileManager.default.removeItem(at: audioFile)
                self?.finish(id, error: error)
            }
        }
    }

    /// X GIF second stage: the download landed as MP4
    /// content in a .gif-named file; convert it into a
    /// real animated GIF in place. On failure the MP4
    /// is kept (renamed .mp4) so the download is never
    /// lost — but the failure is flagged on the task
    /// and shown on the file row, with a retry action
    /// in the file menu, instead of silently leaving
    /// a video behind.
    private func convertGif(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let task = tasks[index]
        let file = fileURL(for: task)
        let converted = FileManager.default.temporaryDirectory.appending(path: "fluxgo-gif-\(id.uuidString).gif")
        tasks[index].errorMessage = "正在转换 GIF…"
        persist()
        running[id] = Task { [weak self] in
            do {
                try await GifConverter.convert(video: file, to: converted)
                try FileManager.default.removeItem(at: file)
                try FileManager.default.moveItem(at: converted, to: file)
                FluxLog.write("gif converted: \(task.fileName)")
                if let self, let i = self.tasks.firstIndex(where: { $0.id == id }) {
                    self.tasks[i].gifPending = nil
                    self.tasks[i].gifFailed = nil
                    self.tasks[i].errorMessage = nil
                }
                self?.finish(id, error: nil)
            } catch {
                FluxLog.write("gif convert failed, keep mp4: \(task.fileName) \(error.localizedDescription)")
                try? FileManager.default.removeItem(at: converted)
                if let self, let i = self.tasks.firstIndex(where: { $0.id == id }) {
                    let stem = (task.fileName as NSString).deletingPathExtension
                    let mp4Name = self.uniqueFileName("\(stem).mp4")
                    let mp4File = self.filesDirectory.appending(path: mp4Name, directoryHint: .notDirectory)
                    try? FileManager.default.moveItem(at: file, to: mp4File)
                    self.tasks[i].fileName = mp4Name
                    self.tasks[i].gifPending = nil
                    self.tasks[i].gifFailed = true
                    self.tasks[i].errorMessage = "GIF 转换失败，已保留为 MP4 视频"
                }
                self?.finish(id, error: nil)
            }
        }
    }

    /// WeChat Channels second stage: some CDN files
    /// arrive with an ISAAC64-encrypted head. A
    /// valid ftyp head completes as-is; otherwise
    /// the persisted decode key restores the head
    /// and the MP4 structure is verified. Failure
    /// keeps the original file and fails the task
    /// honestly (retry re-runs only the restore).
    private func decryptChannels(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let task = tasks[index]
        let file = fileURL(for: task)
        guard FileManager.default.fileExists(atPath: file.path) else {
            finish(id, error: MediaResolveError.network("视频号文件不存在，请重新解析下载"))
            return
        }
        if ChannelsDecrypt.isMP4(file) {
            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].channelsDecodeKey = nil
                tasks[i].channelsDecryptFailed = nil
                tasks[i].errorMessage = nil
            }
            finish(id, error: nil)
            return
        }
        guard let keyText = task.channelsDecodeKey, let key = UInt64(keyText), key != 0 else {
            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].channelsDecryptFailed = true
            }
            finish(id, error: MediaResolveError.network("视频号文件已加密但未取得解密密钥，已保留原文件，请重新解析"))
            return
        }
        tasks[index].errorMessage = "正在还原视频号文件…"
        persist()
        running[id] = Task { [weak self] in
            let ok = await Task.detached(priority: .userInitiated) {
                ChannelsDecrypt.restore(file, key: key)
            }.value
            guard let self, let i = self.tasks.firstIndex(where: { $0.id == id }) else { return }
            if ok {
                FluxLog.write("channels decrypted: \(task.fileName)")
                self.tasks[i].channelsDecodeKey = nil
                self.tasks[i].channelsDecryptFailed = nil
                self.tasks[i].errorMessage = nil
                self.finish(id, error: nil)
            } else {
                FluxLog.write("channels decrypt failed, keep original: \(task.fileName)")
                self.tasks[i].channelsDecryptFailed = true
                self.finish(id, error: MediaResolveError.network("视频号解密失败，已保留原文件，点重试可再次还原"))
            }
        }
    }

    /// File-menu retry for a GIF whose conversion
    /// failed earlier: convert the kept MP4 now and
    /// rename it back to .gif on success.
    func retryGifConversion(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].gifFailed == true, running[id] == nil else { return }
        let task = tasks[index]
        let file = fileURL(for: task)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let converted = FileManager.default.temporaryDirectory.appending(path: "fluxgo-gif-retry-\(id.uuidString).gif")
        tasks[index].errorMessage = "正在转换 GIF…"
        persist()
        running[id] = Task { [weak self] in
            do {
                try await GifConverter.convert(video: file, to: converted)
                guard let self, let i = self.tasks.firstIndex(where: { $0.id == id }) else { return }
                let stem = (task.fileName as NSString).deletingPathExtension
                let gifName = self.uniqueFileName("\(stem).gif")
                let gifFile = self.filesDirectory.appending(path: gifName, directoryHint: .notDirectory)
                try FileManager.default.moveItem(at: converted, to: gifFile)
                try? FileManager.default.removeItem(at: file)
                self.tasks[i].fileName = gifName
                self.tasks[i].gifFailed = nil
                self.tasks[i].errorMessage = nil
                if let size = try? FileManager.default.attributesOfItem(atPath: gifFile.path)[.size] as? Int64 {
                    self.tasks[i].totalBytes = size
                    self.tasks[i].bytesWritten = size
                }
                FluxLog.write("gif retry converted: \(gifName)")
            } catch {
                FluxLog.write("gif retry failed: \(task.fileName) \(error.localizedDescription)")
                try? FileManager.default.removeItem(at: converted)
                if let self, let i = self.tasks.firstIndex(where: { $0.id == id }) {
                    self.tasks[i].errorMessage = "GIF 转换失败，已保留为 MP4 视频"
                }
            }
            self?.running[id] = nil
            self?.persist()
        }
    }

    private func notifyCompletion(_ task: DownloadTask) {
        guard AppSettings.notifications else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = "下载完成"
            content.body = task.fileName
            content.sound = .default
            let request = UNNotificationRequest(identifier: "fluxgo-\(task.id.uuidString)", content: content, trigger: nil)
            center.add(request)
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storeFile),
              let decoded = try? JSONDecoder().decode([DownloadTask].self, from: data) else { return }
        tasks = decoded
        repairGifLeftovers()
    }

    /// Repairs X GIFs that finished as video: tasks
    /// flagged for conversion whose file is not a
    /// real GIF yet, plus pre-1.4.14 leftovers (a
    /// .gif-named file holding MP4 bytes, from when
    /// the conversion flag lived only in memory).
    /// Runs once at launch; conversion itself is
    /// async and leaves the file untouched on failure
    /// beyond the flagged MP4 rename.
    private func repairGifLeftovers() {
        for task in tasks where task.state == .completed {
            let file = fileURL(for: task)
            guard FileManager.default.fileExists(atPath: file.path),
                  !GifConverter.isGIFFile(file) else { continue }
            let isGifNamed = (task.fileName as NSString).pathExtension.lowercased() == "gif"
            guard task.needsGifConversion || isGifNamed else { continue }
            FluxLog.write("gif repair queued: \(task.fileName)")
            if let i = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[i].gifPending = true
            }
            convertGif(task.id)
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(tasks) else { return }
        try? data.write(to: storeFile, options: .atomic)
    }

    private func uniqueFileName(_ name: String) -> String {
        let fm = FileManager.default
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var candidate = name
        var counter = 1
        while fm.fileExists(atPath: filesDirectory.appending(path: candidate).path)
                || tasks.contains(where: { $0.fileName == candidate }) {
            counter += 1
            candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
        }
        return candidate
    }

    /// Forgets engine jobs for a destination (the
    /// engine keeps them for resume; cancel/delete
    /// drops them so a later same-name download
    /// starts clean). Must go through the engine:
    /// deleting only the folder leaves the engine's
    /// in-memory Job pointing at a missing directory,
    /// and the next download of that destination
    /// fails merging a chunk-0.part that was never
    /// written (FluxGo 1.4.17).
    private func discardEngineJobs(destination: URL) {
        DownloadEngine.shared.discard(destination: destination)
    }
}

enum FluxLog {
    private static let queue = DispatchQueue(label: "fluxgo.log")
    static func write(_ line: String) {
        queue.async {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appending(path: "Logs", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appending(path: "FluxGo.log", directoryHint: .notDirectory)
            let stamp = ISO8601DateFormatter().string(from: Date())
            let text = "[\(stamp)] \(line)\n"
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data(text.utf8))
                try? handle.close()
            } else {
                try? text.write(to: file, atomically: true, encoding: .utf8)
            }
        }
    }
}
