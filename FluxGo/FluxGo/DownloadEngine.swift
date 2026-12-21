//
//  DownloadEngine.swift
//  FluxGo 内置（正本：Source 仓 DownloadEngine/，同步规则见其 README）
//
//  ZC 与 SourceBox 共用的下载引擎正本。方案（2026-12-19 定稿）：
//  - 立即开始：第一个请求就带 Range 要第一块，字节在第一个
//    响应就流动，没有测速等待。206 给出总长（Content-Range），
//    继续分块下；200 说明服务器不支持 Range，同一响应直接
//    单连接流式落盘。
//  - 边下边爬坡：worker 从 4 条起步，边下边加（上限 16），
//    快连接抢下一块、慢连接只占自己那块（work-stealing）。
//    刚停滞过的时段不扩容。
//  - 分块断点续传：每块独立落盘，失败/停滞的块从停下的
//    字节重试；取消或中断后，同 URL+同目标再次请求即续传。
//  - 停滞看门狗：一条连接 15 秒无字节即切断、重试该块
//    剩余部分，绝不坐等 0 KB/s。
//  - 后台交接：进后台时未下完的块剩余部分交给后台
//    URLSession（带后台任务断言），挂起状态也能全速下完；
//    回前台后前台 worker 续上后台没在搬的块。
//  - 单流兜底：不支持 Range 的服务器自动单连接下载，
//    一样能下，只是没有多连接加速。
//
//  任务状态落在 Documents/Downloads/DownloadEngine/<job-id>/
//  （job.json + 块文件），重启后可对账：后台下完的块合并进
//  目标文件；已完成的下载重复请求直接返回。
//
//  来源：zContainer 2.0.0.30 全局引擎（ZCDownloadEngine）
//  通用化；参数与行为对照 SourceBox 1.0.34 真机验证实现
//  （见 Reference/SourceBoxDownloadEngine.swift，峰值
//  54.8 MB/s）。同步规则见 README.md：下载优化 ZC 全局
//  与盒子一起更新。
//
//  接入：
//  - DownloadEngine.shared.download(from:to:onProgress:)
//  - DownloadEngine.shared.data(from:onProgress:)
//  - AppDelegate 后台唤醒转发 handleBackgroundEvents
//  - 可选：DownloadEngine.logger 接宿主日志
//

import Foundation
import UIKit

/// One chunk's fill state, for segment-map progress UI
/// (FluxGo 1.2.0 精装修）. Read-only export: computed
/// from the job's chunk table at report time; it never
/// feeds back into download decisions.
public struct DownloadSegment: Sendable, Equatable {
    /// 0...1 of this chunk safely on disk.
    public var fraction: Double
    /// A foreground worker or background task is
    /// currently carrying this chunk.
    public var isActive: Bool
}

/// One progress report from the engine.
public struct DownloadProgress: Sendable {
    public var bytesWritten: Int64
    /// -1 while the total is still unknown.
    public var totalBytes: Int64
    /// Bytes per second over a rolling two-second window.
    public var speed: Double
    /// Per-chunk fill snapshot for segment-map UI.
    /// Empty for single-stream downloads (UI falls back
    /// to a plain progress capsule).
    public var segments: [DownloadSegment] = []
    public var fraction: Double {
        totalBytes > 0 ? min(1, Double(bytesWritten) / Double(totalBytes)) : 0
    }
}

public enum DownloadEngineError: Error, LocalizedError {
    case http(Int)
    case stalledOut
    case badResponse
    case chunkMissing(Int)

    public var errorDescription: String? {
        switch self {
        case .http(let code):
            return "HTTP \(code)"
        case .stalledOut:
            return "download stalled"
        case .badResponse:
            return "bad response"
        case .chunkMissing(let index):
            return "下载分片 \(index) 丢失"
        }
    }
}

public final class DownloadEngine: NSObject, @unchecked Sendable {
    public static let shared = DownloadEngine()

    /// Host log hook. Set once at launch to route engine
    /// lines into the host log (ZC: ZCSS.log; SourceBox:
    /// engine.log). Nil = silent.
    public static var logger: ((String) -> Void)?

    static func log(_ message: String) { logger?(message) }

    /// Background-session identifier. The host's app
    /// delegate must forward wake-ups with this identifier
    /// to `handleBackgroundEvents`. Change per host app
    /// (ZC keeps its router prefix; SourceBox keeps
    /// `com.jonny.sourcebox.downloads`).
    public static let sessionIdentifier = "com.jonny.fluxgo.downloads"

    private static let chunkSize: Int64 = 4 * 1024 * 1024
    private static let initialWorkers = 4
    /// Host-configurable connection ceiling (FluxGo
    /// 设置→最大连接数). Clamped 4...32; the ramp still
    /// starts at 4 and only grows while throughput holds.
    public static var maxConnections: Int = 16 {
        didSet { maxConnections = min(32, max(4, maxConnections)) }
    }
    private static var maxWorkers: Int { maxConnections }
    private static let stallSeconds: TimeInterval = 15
    private static let chunkAttempts = 5

    // MARK: Persisted job state

    private struct JobRecord: Codable {
        var id: String
        var url: String
        var finalURL: String?
        var destination: String
        var total: Int64
        var chunkSize: Int64
        /// Bytes safely on disk per chunk index.
        var chunkBytes: [Int64]
        var finished: Bool
        /// Extra request headers (browser downloads carry
        /// UA/Referer/Cookie); nil for plain downloads.
        var headers: [String: String]?
        /// Server refuses Range requests (WeChat
        /// Channels CDN): one plain stream only.
        var singleStream: Bool?
    }

    private final class Job: @unchecked Sendable {
        let record: JobRecord
        let directory: URL
        let lock = NSLock()
        var chunkBytes: [Int64]
        var total: Int64
        var finalURL: URL?
        var finished = false
        var cancelled = false
        var singleStreamOnly = false
        /// Request headers for every connection of this
        /// job; refreshed when download() re-requests.
        var headers: [String: String] = [:]
        var failure: Error?
        var continuations: [CheckedContinuation<Void, Error>] = []
        var running = false
        /// Bumped on every worker start so a finishing
        /// run cannot clear a newer run's flag.
        var runGeneration = 0
        /// Foreground stream tasks by chunk, so a
        /// background handoff can cut them.
        var foregroundTasks: [Int: URLSessionDataTask] = [:]
        var onProgress: (@MainActor (DownloadProgress) -> Void)?
        /// Chunk indices a background task is carrying.
        var backgroundChunks: Set<Int> = []
        /// Bytes each background task has reported, by task id.
        var backgroundTaskBytes: [Int: Int64] = [:]
        var meter = Meter()

        init(record: JobRecord, directory: URL) {
            self.record = record
            self.directory = directory
            self.chunkBytes = record.chunkBytes
            self.total = record.total
            self.finalURL = record.finalURL.flatMap(URL.init(string:))
            self.finished = record.finished
            self.singleStreamOnly = record.singleStream == true
        }

        var destination: URL { URL(fileURLWithPath: record.destination) }
        var chunkCount: Int { chunkBytes.count }

        func chunkRange(_ index: Int) -> (start: Int64, end: Int64) {
            let start = Int64(index) * record.chunkSize
            return (start, min(start + record.chunkSize, total) - 1)
        }

        func chunkFile(_ index: Int) -> URL {
            directory.appending(path: "chunk-\(index).part", directoryHint: .notDirectory)
        }

        var downloadedBytes: Int64 {
            lock.lock()
            defer { lock.unlock() }
            return chunkBytes.reduce(0, +)
        }

        var isComplete: Bool {
            lock.lock()
            defer { lock.unlock() }
            guard total > 0 else { return false }
            // Single-stream jobs hold the whole file
            // in chunk 0, past one chunk range: the
            // file total is the finish line.
            if singleStreamOnly {
                return (chunkBytes.first ?? 0) >= total
            }
            return chunkBytes.enumerated().allSatisfy { index, bytes in
                bytes >= chunkRange(index).end - chunkRange(index).start + 1
            }
        }

        /// Per-chunk fill snapshot for segment-map UI.
        /// Caller must hold `lock`. Single-chunk jobs
        /// (single-stream fallback) report no segments.
        func segmentSnapshotLocked() -> [DownloadSegment] {
            guard total > 0, chunkBytes.count > 1 else { return [] }
            return chunkBytes.enumerated().map { index, bytes in
                let range = chunkRange(index)
                let size = max(1, range.end - range.start + 1)
                let active = foregroundTasks[index] != nil || backgroundChunks.contains(index)
                return DownloadSegment(
                    fraction: min(1, max(0, Double(bytes) / Double(size))),
                    isActive: active && bytes < size
                )
            }
        }
    }

    /// Rolling two-second speed meter (2.0.0.28).
    private struct Meter {
        private var samples: [(Date, Int64)] = []
        private var lastReport = Date.distantPast

        mutating func report(bytes: Int64, total: Int64) -> DownloadProgress? {
            let now = Date()
            samples.append((now, bytes))
            while samples.count > 2, let first = samples.first, now.timeIntervalSince(first.0) > 2 {
                samples.removeFirst()
            }
            var speed = 0.0
            if let first = samples.first, samples.count > 1, now.timeIntervalSince(first.0) > 0.2 {
                speed = Double(bytes - first.1) / now.timeIntervalSince(first.0)
            }
            guard now.timeIntervalSince(lastReport) >= 0.25 else { return nil }
            lastReport = now
            return DownloadProgress(bytesWritten: bytes, totalBytes: total, speed: speed)
        }
    }

    private let lock = NSLock()
    private var jobs: [String: Job] = [:]
    private var backgroundCompletion: (() -> Void)?
    private lazy var backgroundSession: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()
    private let foregroundSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 32
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config)
    }()

    private var engineRoot: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appending(path: "Downloads/DownloadEngine", directoryHint: .isDirectory)
    }

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handOffToBackground()
        }
        center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handOffToBackground()
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.resumeForeground()
        }
        reconcile()
    }

    // MARK: Public API

    /// Downloads `url` to `destination`, replacing it.
    /// Resumes an interrupted job for the same pair.
    /// Throws CancellationError when the calling task is
    /// cancelled (chunks stay on disk for a later resume).
    public func download(
        from url: URL,
        to destination: URL,
        headers: [String: String] = [:],
        forceSingleStream: Bool = false,
        onProgress: (@MainActor (DownloadProgress) -> Void)? = nil
    ) async throws {
        let job = try jobFor(url: url, destination: destination, headers: headers, forceSingleStream: forceSingleStream)
        job.onProgress = onProgress
        if job.finished {
            if FileManager.default.fileExists(atPath: destination.path) {
                reportProgress(job, force: true)
                return
            }
            // The finished file was consumed and deleted
            // (the core installer does this): start over
            // with a fresh probe. The job directory may
            // have been deleted with the file (host
            // delete / cache clear) while this Job lived
            // on in memory — recreate storage and drop
            // stale chunk files, or every write lands
            // nowhere and the merge dies on a missing
            // chunk-0.part (FluxGo 1.4.17).
            job.lock.lock()
            job.finished = false
            job.total = -1
            job.chunkBytes = []
            job.finalURL = nil
            job.lock.unlock()
            ensureStorage(job)
            removeChunkFiles(job)
            persist(job)
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                job.lock.lock()
                job.continuations.append(continuation)
                job.lock.unlock()
                startWorkers(job)
            }
        } onCancel: {
            cancel(job)
        }
    }

    /// Downloads `url` and returns its bytes. Small
    /// payloads still ride the engine (one chunk covers
    /// them), so checks and tables get the same watchdog
    /// and retry as bulk downloads.
    public func data(
        from url: URL,
        onProgress: (@MainActor (DownloadProgress) -> Void)? = nil
    ) async throws -> Data {
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "DownloadEngine-\(UUID().uuidString).bin", directoryHint: .notDirectory)
        defer {
            try? FileManager.default.removeItem(at: temp)
            discardJobs(forDestination: temp)
        }
        try await download(from: url, to: temp, onProgress: onProgress)
        return try Data(contentsOf: temp)
    }

    /// The app delegate's background-session wake-up for
    /// the engine's identifier. Returns false when the
    /// identifier is not the engine's.
    public func handleBackgroundEvents(identifier: String, completionHandler: @escaping () -> Void) -> Bool {
        guard identifier == Self.sessionIdentifier else { return false }
        lock.lock()
        backgroundCompletion = completionHandler
        lock.unlock()
        _ = backgroundSession
        reconcile()
        return true
    }

    /// Applies the job's extra headers (browser UA /
    /// Referer / Cookie) to a request. Range and
    /// Accept-Encoding are set by callers after this.
    private func applyHeaders(_ request: inout URLRequest, job: Job) {
        job.lock.lock()
        let headers = job.headers
        job.lock.unlock()
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
    }

    // MARK: Job bookkeeping

    /// Drops job records for a destination (one-shot
    /// data() downloads), so their folders do not pile up.
    private func discardJobs(forDestination destination: URL) {
        discard(destination: destination)
    }

    /// Forgets every job for a destination: in-memory
    /// state, foreground/background tasks and the job
    /// folder. Hosts must call this (not just delete
    /// the folder) when a download is deleted or its
    /// partial cache cleared — a folder deleted behind
    /// the engine's back leaves a zombie Job whose
    /// chunk writes silently fail and whose merge
    /// throws "chunk-0.part does not exist" on the
    /// next download of the same destination.
    public func discard(destination: URL) {
        lock.lock()
        let doomed = jobs.values.filter { $0.record.destination == destination.path }
        for job in doomed {
            jobs[job.record.id] = nil
        }
        lock.unlock()
        for job in doomed {
            job.lock.lock()
            let foreground = Array(job.foregroundTasks.values)
            job.foregroundTasks = [:]
            job.lock.unlock()
            foreground.forEach { $0.cancel() }
            backgroundSession.getAllTasks { tasks in
                for task in tasks where task.taskDescription?.hasPrefix(job.record.id) == true {
                    task.cancel()
                }
            }
            try? FileManager.default.removeItem(at: job.directory)
        }
        // Orphan folders from a previous process.
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(atPath: engineRoot.path) {
            for entry in entries {
                let dir = engineRoot.appending(path: entry, directoryHint: .isDirectory)
                if let record = loadRecord(in: dir), record.destination == destination.path {
                    try? fm.removeItem(at: dir)
                }
            }
        }
    }

    /// Recreates the job folder and any missing chunk
    /// files. Safe to call anytime: existing chunk
    /// bytes are never touched.
    private func ensureStorage(_ job: Job) {
        let fm = FileManager.default
        try? fm.createDirectory(at: job.directory, withIntermediateDirectories: true)
        job.lock.lock()
        let count = job.chunkBytes.count
        job.lock.unlock()
        for index in 0..<count {
            let file = job.chunkFile(index)
            if !fm.fileExists(atPath: file.path) {
                fm.createFile(atPath: file.path, contents: nil)
            }
        }
    }

    /// The files are truth: set every chunk's byte
    /// count from its file size (capped at the chunk
    /// size), trimming any stale tail. A chunk whose
    /// file vanished drops to 0 and is re-downloaded
    /// instead of failing the merge.
    private func reconcileChunkBytesFromDisk(_ job: Job) {
        let fm = FileManager.default
        job.lock.lock()
        var changed = false
        for index in job.chunkBytes.indices {
            let file = job.chunkFile(index)
            let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int64 ?? 0
            var actual = size
            if job.total > 0 {
                let range = job.chunkRange(index)
                actual = min(size, range.end - range.start + 1)
            }
            if size > actual, let handle = try? FileHandle(forWritingTo: file) {
                try? handle.truncate(atOffset: UInt64(actual))
                try? handle.close()
            }
            if actual != job.chunkBytes[index] {
                Self.log("[DownloadEngine] chunk \(index) record=\(job.chunkBytes[index]) disk=\(size), disk wins url=\(job.record.url)")
                job.chunkBytes[index] = actual
                changed = true
            }
        }
        job.lock.unlock()
        if changed { persist(job) }
    }

    private func removeChunkFiles(_ job: Job) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: job.directory.path) else { return }
        for entry in entries where entry.hasPrefix("chunk-") && entry.hasSuffix(".part") {
            try? fm.removeItem(at: job.directory.appending(path: entry, directoryHint: .notDirectory))
        }
    }

    private func jobFor(url: URL, destination: URL, headers: [String: String] = [:], forceSingleStream: Bool = false) throws -> Job {
        let key = "\(url.absoluteString)|\(destination.path)"
        let id = String(key.hashValue.magnitude, radix: 16) + "-" + UUID().uuidString.prefix(8)
        lock.lock()
        defer { lock.unlock() }
        // Resume: an unfinished job for this pair wins.
        for job in jobs.values where job.record.url == url.absoluteString && job.record.destination == destination.path {
            if !headers.isEmpty || forceSingleStream {
                job.lock.lock()
                if !headers.isEmpty { job.headers = headers }
                if forceSingleStream { job.singleStreamOnly = true }
                job.lock.unlock()
                persist(job)
            }
            // The folder may have been deleted while
            // this Job lived in memory (host delete /
            // cache clear): recreate it and let the
            // files on disk correct the byte table.
            ensureStorage(job)
            reconcileChunkBytesFromDisk(job)
            return job
        }
        let fm = FileManager.default
        // Look for a persisted job for this pair.
        if let entries = try? fm.contentsOfDirectory(atPath: engineRoot.path) {
            for entry in entries {
                let dir = engineRoot.appending(path: entry, directoryHint: .isDirectory)
                if let record = loadRecord(in: dir),
                   record.url == url.absoluteString, record.destination == destination.path {
                    let job = Job(record: record, directory: dir)
                    job.headers = headers.isEmpty ? (record.headers ?? [:]) : headers
                    if forceSingleStream { job.singleStreamOnly = true }
                    jobs[record.id] = job
                    ensureStorage(job)
                    reconcileChunkBytesFromDisk(job)
                    return job
                }
            }
        }
        let directory = engineRoot.appending(path: id, directoryHint: .isDirectory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let record = JobRecord(
            id: id, url: url.absoluteString, finalURL: nil,
            destination: destination.path, total: -1,
            chunkSize: Self.chunkSize, chunkBytes: [], finished: false,
            headers: headers.isEmpty ? nil : headers,
            singleStream: forceSingleStream ? true : nil
        )
        let job = Job(record: record, directory: directory)
        job.headers = headers
        jobs[id] = job
        persist(job)
        return job
    }

    private func loadRecord(in directory: URL) -> JobRecord? {
        let file = directory.appending(path: "job.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(JobRecord.self, from: data)
    }

    private func persist(_ job: Job) {
        job.lock.lock()
        var record = job.record
        record.total = job.total
        record.finalURL = job.finalURL?.absoluteString
        record.chunkBytes = job.chunkBytes
        record.finished = job.finished
        record.headers = job.headers.isEmpty ? nil : job.headers
        record.singleStream = job.singleStreamOnly ? true : nil
        job.lock.unlock()
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: job.directory.appending(path: "job.json", directoryHint: .notDirectory), options: .atomic)
    }

    /// Merges jobs whose chunks all landed (background
    /// completions from a previous process) and drops
    /// stale finished records whose file is gone.
    private func reconcile() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: engineRoot.path) else { return }
        for entry in entries {
            let dir = engineRoot.appending(path: entry, directoryHint: .isDirectory)
            guard let record = loadRecord(in: dir) else { continue }
            lock.lock()
            let known = jobs[record.id]
            lock.unlock()
            let job = known ?? Job(record: record, directory: dir)
            if known == nil {
                job.headers = record.headers ?? [:]
                // A crash mid-append can leave the record
                // ahead of the files; the files are truth.
                job.lock.lock()
                for index in job.chunkBytes.indices {
                    let size = (try? fm.attributesOfItem(atPath: job.chunkFile(index).path))?[.size] as? Int64 ?? 0
                    job.chunkBytes[index] = min(job.chunkBytes[index], size)
                }
                job.lock.unlock()
                lock.lock()
                jobs[record.id] = job
                lock.unlock()
            }
            if job.isComplete, !job.finished {
                finishJob(job)
            }
        }
    }

    private func reportProgress(_ job: Job, force: Bool = false) {
        let bytes = job.downloadedBytes
        job.lock.lock()
        var progress = job.meter.report(bytes: bytes, total: job.total)
        let segments = job.segmentSnapshotLocked()
        progress?.segments = segments
        let callback = job.onProgress
        job.lock.unlock()
        guard let callback else { return }
        if let progress {
            Task { @MainActor in callback(progress) }
        } else if force {
            var snapshot = DownloadProgress(bytesWritten: bytes, totalBytes: job.total, speed: 0)
            snapshot.segments = segments
            Task { @MainActor in callback(snapshot) }
        }
    }

    // MARK: Foreground workers

    private func startWorkers(_ job: Job) {
        job.lock.lock()
        let alreadyRunning = job.running
        if !alreadyRunning {
            job.running = true
            job.runGeneration += 1
        }
        let generation = job.runGeneration
        job.lock.unlock()
        guard !alreadyRunning else { return }
        ensureStorage(job)
        Self.log("[DownloadEngine] start url=\(job.record.url) resumeBytes=\(job.downloadedBytes)")
        Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runJob(job, generation: generation)
        }
    }

    private func runJob(_ job: Job, generation: Int) async {
        defer {
            job.lock.lock()
            if job.runGeneration == generation {
                job.running = false
            }
            job.lock.unlock()
        }
        // A chunk file can vanish under a complete-
        // looking byte table (deleted cache, zombie
        // job reuse). finishJob re-checks the disk;
        // when it reports incomplete, loop and
        // re-download the missing bytes instead of
        // failing the task on a missing chunk file.
        var redownloadRounds = 0
        while true {
            do {
                if job.total < 0 {
                    try await probeFirstChunk(job)
                }
                if job.isComplete {
                    if finishJob(job) { return }
                    redownloadRounds += 1
                    if redownloadRounds > 3 { throw DownloadEngineError.chunkMissing(0) }
                    continue
                }
                if job.singleStreamOnly {
                    // Range-refusing server: resume as
                    // one plain stream, never chunked.
                    guard let url = job.finalURL ?? URL(string: job.record.url) else {
                        throw DownloadEngineError.badResponse
                    }
                    try await streamRemainder(job: job, url: url)
                    if job.isComplete {
                        if finishJob(job) { return }
                        redownloadRounds += 1
                        if redownloadRounds > 3 { throw DownloadEngineError.chunkMissing(0) }
                        continue
                    }
                    throw DownloadEngineError.stalledOut
                }
                try await runWorkers(job)
                if job.isComplete {
                    if finishJob(job) { return }
                    redownloadRounds += 1
                    if redownloadRounds > 3 { throw DownloadEngineError.chunkMissing(0) }
                    continue
                }
                // Workers drained with chunks still
                // owned by the background session; its
                // delegate finishes or resumes us.
                return
            } catch is CancellationError {
                // cancel() already resumed the continuation.
                return
            } catch {
                failJob(job, error: error)
                return
            }
        }
    }

    /// The first request doubles as the probe: bytes flow
    /// at once, and the answer decides chunked vs single
    /// stream. No HEAD, no speed test, no wait.
    private func probeFirstChunk(_ job: Job) async throws {
        guard let url = URL(string: job.record.url) else { throw DownloadEngineError.badResponse }
        if job.singleStreamOnly {
            try await probeSingleStream(job, url: url)
            return
        }
        var attempt = 0
        var status = 0
        var finalURL = url
        var total: Int64 = -1
        var firstChunk: Int64 = 0
        while true {
            attempt += 1
            do {
                ensureStorage(job)
                (status, finalURL, total, firstChunk) = try await streamChunk(
                    job: job, url: url, chunk: 0, from: 0, to: Self.chunkSize - 1, probing: true
                )
                break
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt < Self.chunkAttempts else { throw error }
                Self.log("[DownloadEngine] probe retry \(attempt + 1): \(error.localizedDescription)")
                try? await Task.sleep(for: .seconds(Double(min(attempt, 5))))
            }
        }
        // Bytes counted in flight can overstate the
        // file after a write hiccup; the file wins.
        let onDisk = (try? FileManager.default.attributesOfItem(atPath: job.chunkFile(0).path))?[.size] as? Int64 ?? 0
        firstChunk = min(firstChunk, onDisk)
        job.lock.lock()
        job.finalURL = finalURL
        job.lock.unlock()
        if status == 200 {
            // Server ignores ranges: the probe stream is
            // the whole file, already written as chunk 0
            // of a one-chunk job.
            job.lock.lock()
            job.total = total >= 0 ? total : firstChunk
            job.chunkBytes = [firstChunk]
            job.lock.unlock()
            persist(job)
            if total >= 0, firstChunk < total {
                // Body ended early; retry the remainder as
                // a fresh single stream from the offset.
                try await streamRemainder(job: job, url: finalURL)
            }
            return
        }
        guard status == 206, total > 0 else { throw DownloadEngineError.badResponse }
        let count = Int((total + Self.chunkSize - 1) / Self.chunkSize)
        job.lock.lock()
        job.total = total
        if job.chunkBytes.count != count {
            var bytes = [Int64](repeating: 0, count: count)
            bytes[0] = firstChunk
            job.chunkBytes = bytes
        } else {
            job.chunkBytes[0] = firstChunk
        }
        job.lock.unlock()
        persist(job)
        Self.log("[DownloadEngine] chunked total=\(total) chunks=\(count)")
    }

    /// First contact for range-refusing servers
    /// (Channels CDN): one plain GET streams the
    /// whole body into chunk 0; an early end falls
    /// into the remainder loop.
    private func probeSingleStream(_ job: Job, url: URL) async throws {
        ensureStorage(job)
        job.lock.lock()
        if job.chunkBytes.isEmpty { job.chunkBytes = [0] }
        job.lock.unlock()
        var attempt = 0
        while true {
            attempt += 1
            do {
                let have = job.downloadedBytes
                if have == 0 { truncateChunk(job: job, chunk: 0, to: 0) }
                let total = try await streamPlain(job: job, url: job.finalURL ?? url, skip: have)
                let onDisk = (try? FileManager.default.attributesOfItem(atPath: job.chunkFile(0).path))?[.size] as? Int64 ?? 0
                job.lock.lock()
                job.total = total > 0 ? total : onDisk
                job.chunkBytes = [onDisk]
                job.lock.unlock()
                persist(job)
                Self.log("[DownloadEngine] single-stream total=\(job.total) bytes=\(onDisk)")
                if job.total > 0, onDisk < job.total {
                    try await streamRemainder(job: job, url: job.finalURL ?? url)
                }
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt < Self.chunkAttempts else { throw error }
                Self.log("[DownloadEngine] single-stream retry \(attempt + 1): \(error.localizedDescription)")
                try? await Task.sleep(for: .seconds(Double(min(attempt, 5))))
            }
        }
    }

    /// Single-stream remainder for range-ignoring servers:
    /// a plain GET whose body appends after the bytes
    /// already written, skipping them client-side when
    /// the server will not seek. Only used when a 200
    /// body ended early; the common 200 path completes
    /// in the probe.
    private func streamRemainder(job: Job, url: URL) async throws {
        var attempt = 0
        while !job.isComplete {
            attempt += 1
            guard attempt <= Self.chunkAttempts else { throw DownloadEngineError.stalledOut }
            let have = job.downloadedBytes
            do {
                try await streamPlain(job: job, url: url, skip: have)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if attempt == Self.chunkAttempts { throw error }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func runWorkers(_ job: Job) async throws {
        // Work-stealing queue: workers pull the next
        // incomplete chunk. Ramp: start at initialWorkers,
        // add one every 1.5s up to maxWorkers while work
        // remains and no stall just happened.
        let queue = ChunkQueue(job: job)
        try await withThrowingTaskGroup(of: Void.self) { group in
            var workers = 0
            var lastStall = Date.distantPast
            func spawn() {
                workers += 1
                group.addTask { [weak self] in
                    guard let self else { return }
                    while let chunk = await queue.next() {
                        try Task.checkCancellation()
                        do {
                            try await self.downloadChunk(job: job, chunk: chunk)
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            await queue.markStalled()
                            throw error
                        }
                    }
                }
            }
            for _ in 0..<Self.initialWorkers { spawn() }
            while workers < Self.maxWorkers {
                try await Task.sleep(for: .seconds(1.5))
                if await queue.isDrained { break }
                if await queue.stalledRecently {
                    lastStall = Date()
                }
                if Date().timeIntervalSince(lastStall) > 3 {
                    spawn()
                    Self.log("[DownloadEngine] ramp workers=\(workers)")
                }
            }
            try await group.waitForAll()
        }
    }

    /// Downloads one chunk with stall watchdog + resume
    /// retries. Bytes append to the chunk file; a retry
    /// asks only for the remainder.
    private func downloadChunk(job: Job, chunk: Int) async throws {
        guard let url = job.finalURL ?? URL(string: job.record.url) else { throw DownloadEngineError.badResponse }
        var attempt = 0
        while true {
            job.lock.lock()
            let have = job.chunkBytes[chunk]
            let range = job.chunkRange(chunk)
            let inBackground = job.backgroundChunks.contains(chunk)
            job.lock.unlock()
            if have >= range.end - range.start + 1 { return }
            if inBackground { return } // background session owns it now
            attempt += 1
            ensureStorage(job)
            do {
                _ = try await streamChunk(
                    job: job, url: url, chunk: chunk,
                    from: range.start + have, to: range.end, probing: false
                )
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt < Self.chunkAttempts else { throw error }
                Self.log("[DownloadEngine] chunk \(chunk) retry \(attempt + 1): \(error.localizedDescription)")
                try? await Task.sleep(for: .seconds(Double(min(attempt, 5))))
            }
        }
    }

    /// Streams one Range response into a chunk file.
    /// Returns (status, finalURL, total, bytesWrittenThisCall).
    /// A stall (no byte for stallSeconds) cancels the
    /// stream and throws, leaving written bytes in place.
    private func streamChunk(
        job: Job, url: URL, chunk: Int, from: Int64, to: Int64, probing: Bool
    ) async throws -> (Int, URL, Int64, Int64) {
        var request = URLRequest(url: url)
        applyHeaders(&request, job: job)
        request.setValue("bytes=\(from)-\(to)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = 60

        let state = StreamState()
        let delegate = StreamDelegate(state: state) { [weak self] data in
            guard let self else { return }
            self.appendChunkData(job: job, chunk: chunk, data: data, state: state)
        }
        if probing {
            // A probe interrupted last time may have left
            // a partial chunk 0; the probe starts at 0.
            truncateChunk(job: job, chunk: 0, to: 0)
        }
        let session = URLSession(configuration: foregroundSession.configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        state.task = task
        job.lock.lock()
        job.foregroundTasks[chunk] = task
        job.lock.unlock()
        defer {
            job.lock.lock()
            if job.foregroundTasks[chunk] === task {
                job.foregroundTasks[chunk] = nil
            }
            job.lock.unlock()
        }

        let watchdog = Task {
            while !state.isDone {
                try? await Task.sleep(for: .seconds(2))
                if state.secondsSinceByte > Self.stallSeconds {
                    Self.log("[DownloadEngine] chunk \(chunk) stalled, cutting connection")
                    task.cancel()
                    return
                }
            }
        }
        defer {
            watchdog.cancel()
            session.finishTasksAndInvalidate()
        }

        task.resume()
        try await withTaskCancellationHandler {
            try await state.wait()
        } onCancel: {
            task.cancel()
        }

        if let error = state.error {
            if (error as NSError).code == NSURLErrorCancelled {
                try Task.checkCancellation()
                throw DownloadEngineError.stalledOut
            }
            throw error
        }
        if let writeError = state.writeError {
            throw writeError
        }
        let status = state.status
        if (400...599).contains(status) {
            throw DownloadEngineError.http(status)
        }
        if !probing, status != 206 {
            // A chunk retry answered 200 means the server
            // stopped honoring ranges mid-download; the
            // bytes just written are the file's head, not
            // this chunk's range. Discard them.
            truncateChunk(job: job, chunk: chunk, to: from - job.chunkRange(chunk).start)
            throw DownloadEngineError.badResponse
        }
        return (status, state.finalURL ?? url, state.total, state.written)
    }

    /// Plain GET streaming for range-ignoring servers,
    /// skipping `skip` bytes already on disk.
    /// Returns the response's total length (-1 when
    /// the server did not declare one).
    @discardableResult
    private func streamPlain(job: Job, url: URL, skip: Int64) async throws -> Int64 {
        var request = URLRequest(url: url)
        applyHeaders(&request, job: job)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = 60
        let state = StreamState()
        var skipped: Int64 = 0
        let delegate = StreamDelegate(state: state) { [weak self] data in
            guard let self else { return }
            var slice = data
            if skipped < skip {
                let drop = min(Int64(slice.count), skip - skipped)
                skipped += drop
                slice = slice.dropFirst(Int(drop))
            }
            if !slice.isEmpty {
                self.appendChunkData(job: job, chunk: 0, data: slice, state: state)
            }
        }
        let session = URLSession(configuration: foregroundSession.configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        state.task = task
        let watchdog = Task {
            while !state.isDone {
                try? await Task.sleep(for: .seconds(2))
                if state.secondsSinceByte > Self.stallSeconds {
                    task.cancel()
                    return
                }
            }
        }
        defer {
            watchdog.cancel()
            session.finishTasksAndInvalidate()
        }
        task.resume()
        try await withTaskCancellationHandler {
            try await state.wait()
        } onCancel: {
            task.cancel()
        }
        if let error = state.error {
            if (error as NSError).code == NSURLErrorCancelled {
                try Task.checkCancellation()
                throw DownloadEngineError.stalledOut
            }
            throw error
        }
        if let writeError = state.writeError {
            throw writeError
        }
        if (400...599).contains(state.status) {
            throw DownloadEngineError.http(state.status)
        }
        return state.total
    }

    private func appendChunkData(job: Job, chunk: Int, data: Data, state: StreamState) {
        // Cap the write at the chunk's remaining size
        // (chunked mode): a background task and a
        // foreground stream can overlap for a beat at
        // handoff, and neither may write past the
        // chunk's end. The lock makes write+count one
        // step per chunk. Bytes are counted only
        // after they are on disk: a swallowed write
        // failure used to advance the byte table
        // anyway, so the merge later died on a
        // missing chunk-0.part (FluxGo 1.4.17).
        job.lock.lock()
        var slice = data
        if job.total > 0, chunk < job.chunkBytes.count {
            // Single-stream chunk 0 holds the whole
            // file: cap by the file total, not by
            // one chunk range.
            let remaining: Int64
            if job.singleStreamOnly {
                remaining = job.total - job.chunkBytes[chunk]
            } else {
                let range = job.chunkRange(chunk)
                remaining = (range.end - range.start + 1) - job.chunkBytes[chunk]
            }
            if remaining <= 0 {
                job.lock.unlock()
                return
            }
            if Int64(slice.count) > remaining {
                slice = slice.prefix(Int(remaining))
            }
        }
        let file = job.chunkFile(chunk)
        let offset: Int64
        if chunk < job.chunkBytes.count {
            offset = job.chunkBytes[chunk]
        } else {
            // Probe phase (no byte table yet): append
            // at the file's current end.
            offset = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64 ?? 0
        }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: job.directory, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: file.path) {
                fm.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: slice)
            try handle.truncate(atOffset: UInt64(offset + Int64(slice.count)))
        } catch {
            job.lock.unlock()
            Self.log("[DownloadEngine] chunk \(chunk) write failed: \(error.localizedDescription) url=\(job.record.url)")
            state.noteWriteError(error)
            return
        }
        if chunk < job.chunkBytes.count {
            job.chunkBytes[chunk] = offset + Int64(slice.count)
        }
        job.lock.unlock()
        reportProgress(job)
    }

    private func truncateChunk(job: Job, chunk: Int, to bytes: Int64) {
        ensureStorage(job)
        let file = job.chunkFile(chunk)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: file) {
            try? handle.truncate(atOffset: UInt64(max(0, bytes)))
            try? handle.close()
        }
        job.lock.lock()
        if chunk < job.chunkBytes.count {
            job.chunkBytes[chunk] = max(0, bytes)
        }
        job.lock.unlock()
        persist(job)
    }

    // MARK: Completion

    /// Merges and completes the job when every chunk
    /// is verifiably on disk. Returns false when the
    /// disk disagrees with the byte table (missing
    /// or short chunk file): the table has been
    /// corrected from the files and the caller
    /// re-downloads the gap instead of failing.
    @discardableResult
    private func finishJob(_ job: Job) -> Bool {
        ensureStorage(job)
        reconcileChunkBytesFromDisk(job)
        guard job.isComplete else {
            persist(job)
            Self.log("[DownloadEngine] finish check: chunks incomplete on disk, redownloading url=\(job.record.url) bytes=\(job.downloadedBytes)/\(job.total)")
            job.lock.lock()
            let waiting = !job.continuations.isEmpty
            let runningNow = job.running
            job.lock.unlock()
            if waiting && !runningNow {
                startWorkers(job)
            }
            return false
        }
        job.lock.lock()
        if job.finished {
            job.lock.unlock()
            return true
        }
        job.finished = true
        let continuations = job.continuations
        job.continuations = []
        job.lock.unlock()

        do {
            try merge(job)
            persist(job)
            reportProgress(job, force: true)
            Self.log("[DownloadEngine] finished url=\(job.record.url) bytes=\(job.total)")
            continuations.forEach { $0.resume() }
            // Keep the record briefly so a repeated request
            // returns at once; chunk files go now.
            for index in 0..<job.chunkCount {
                try? FileManager.default.removeItem(at: job.chunkFile(index))
            }
            return true
        } catch {
            job.lock.lock()
            job.finished = false
            job.lock.unlock()
            if case DownloadEngineError.chunkMissing = error {
                // A chunk vanished between the disk
                // check and the merge: correct the
                // table and let the caller retry.
                job.lock.lock()
                job.continuations = continuations
                job.lock.unlock()
                reconcileChunkBytesFromDisk(job)
                persist(job)
                Self.log("[DownloadEngine] merge hit missing chunk, redownloading url=\(job.record.url)")
                return false
            }
            continuations.forEach { $0.resume(throwing: error) }
            return true
        }
    }

    private func merge(_ job: Job) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: job.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = job.destination.appendingPathExtension("zcengine-tmp")
        try? fm.removeItem(at: temp)
        fm.createFile(atPath: temp.path, contents: nil)
        let out = try FileHandle(forWritingTo: temp)
        defer { try? out.close() }
        for index in 0..<job.chunkCount {
            let file = job.chunkFile(index)
            let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int64 ?? -1
            let range = job.chunkRange(index)
            guard size >= range.end - range.start + 1 else {
                throw DownloadEngineError.chunkMissing(index)
            }
            let data = try Data(contentsOf: file)
            try out.write(contentsOf: data)
        }
        try out.close()
        if fm.fileExists(atPath: job.destination.path) {
            _ = try fm.replaceItemAt(job.destination, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: job.destination)
        }
    }

    private func failJob(_ job: Job, error: Error) {
        persist(job)
        job.lock.lock()
        let continuations = job.continuations
        job.continuations = []
        job.lock.unlock()
        Self.log("[DownloadEngine] failed url=\(job.record.url): \(error.localizedDescription)")
        continuations.forEach { $0.resume(throwing: error) }
    }

    private func cancel(_ job: Job) {
        job.lock.lock()
        job.cancelled = true
        let continuations = job.continuations
        job.continuations = []
        let foreground = Array(job.foregroundTasks.values)
        job.foregroundTasks = [:]
        job.lock.unlock()
        foreground.forEach { $0.cancel() }
        persist(job)
        backgroundSession.getAllTasks { tasks in
            for task in tasks where task.taskDescription?.hasPrefix(job.record.id) == true {
                task.cancel()
            }
        }
        Self.log("[DownloadEngine] cancelled url=\(job.record.url) resumeBytes=\(job.downloadedBytes)")
        continuations.forEach { $0.resume(throwing: CancellationError()) }
    }

    // MARK: Background handoff

    /// Every backgrounding signal lands here (scene and
    /// app level; the second call is a no-op). Runs under
    /// a background-task assertion so suspension cannot
    /// cut the handoff midway (SourceBox 1.0.33).
    private func handOffToBackground() {
        var assertion = UIBackgroundTaskIdentifier.invalid
        assertion = UIApplication.shared.beginBackgroundTask(withName: "download-engine-handoff") {
            if assertion != .invalid {
                UIApplication.shared.endBackgroundTask(assertion)
                assertion = .invalid
            }
        }
        defer {
            if assertion != .invalid {
                UIApplication.shared.endBackgroundTask(assertion)
            }
        }

        lock.lock()
        let active = jobs.values.filter { !$0.finished }
        lock.unlock()
        for job in active {
            job.lock.lock()
            let hasContinuation = !job.continuations.isEmpty
            job.lock.unlock()
            // Single-stream jobs never hand off:
            // background tasks speak Range, which
            // these servers refuse.
            guard hasContinuation, job.total > 0, !job.singleStreamOnly else { continue }
            persist(job)
            var handed = 0
            for index in 0..<job.chunkCount {
                job.lock.lock()
                let have = job.chunkBytes[index]
                let range = job.chunkRange(index)
                let already = job.backgroundChunks.contains(index)
                job.lock.unlock()
                guard have < range.end - range.start + 1, !already else { continue }
                makeBackgroundTask(job: job, chunk: index, from: range.start + have, to: range.end)
                handed += 1
            }
            if handed > 0 {
                // Cut the foreground streams for the
                // chunks just handed off, so a chunk is
                // never written by two connections.
                job.lock.lock()
                let cut = job.foregroundTasks.filter { job.backgroundChunks.contains($0.key) }
                for key in cut.keys { job.foregroundTasks[key] = nil }
                job.lock.unlock()
                cut.values.forEach { $0.cancel() }
                Self.log("[DownloadEngine] bg handoff chunks=\(handed) url=\(job.record.url)")
            }
        }
    }

    private func makeBackgroundTask(job: Job, chunk: Int, from: Int64, to: Int64) {
        guard let url = job.finalURL ?? URL(string: job.record.url) else { return }
        var request = URLRequest(url: url)
        applyHeaders(&request, job: job)
        request.setValue("bytes=\(from)-\(to)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = backgroundSession.downloadTask(with: request)
        task.taskDescription = "\(job.record.id)|\(chunk)"
        job.lock.lock()
        job.backgroundChunks.insert(chunk)
        job.backgroundTaskBytes[task.taskIdentifier] = 0
        job.lock.unlock()
        task.resume()
    }

    /// Foreground return: chunks the background session
    /// is not carrying go back to foreground workers.
    private func resumeForeground() {
        lock.lock()
        let active = jobs.values.filter { !$0.finished }
        lock.unlock()
        for job in active {
            job.lock.lock()
            let waiting = !job.continuations.isEmpty
            job.lock.unlock()
            if waiting {
                startWorkers(job)
            }
        }
        reconcile()
    }

    // MARK: Stream plumbing

    private final class StreamState: @unchecked Sendable {
        private let lock = NSLock()
        private var _written: Int64 = 0
        private var _lastByteAt = Date()
        private var _done = false
        private var _status = 0
        private var _total: Int64 = -1
        private var _finalURL: URL?
        private var _error: Error?
        private var _writeError: Error?
        private var continuation: CheckedContinuation<Void, Error>?
        var task: URLSessionDataTask?

        var written: Int64 { lock.lock(); defer { lock.unlock() }; return _written }
        var status: Int { lock.lock(); defer { lock.unlock() }; return _status }
        var total: Int64 { lock.lock(); defer { lock.unlock() }; return _total }
        var finalURL: URL? { lock.lock(); defer { lock.unlock() }; return _finalURL }
        var error: Error? { lock.lock(); defer { lock.unlock() }; return _error }
        var writeError: Error? { lock.lock(); defer { lock.unlock() }; return _writeError }

        func noteWriteError(_ error: Error) {
            lock.lock()
            if _writeError == nil { _writeError = error }
            lock.unlock()
        }
        var isDone: Bool { lock.lock(); defer { lock.unlock() }; return _done }
        var secondsSinceByte: TimeInterval {
            lock.lock()
            defer { lock.unlock() }
            return Date().timeIntervalSince(_lastByteAt)
        }

        func note(bytes: Int64) {
            lock.lock()
            _written += bytes
            _lastByteAt = Date()
            lock.unlock()
        }

        func noteResponse(status: Int, total: Int64, finalURL: URL?) {
            lock.lock()
            _status = status
            _total = total
            _finalURL = finalURL
            _lastByteAt = Date()
            lock.unlock()
        }

        func wait() async throws {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if _done {
                    lock.unlock()
                    continuation.resume()
                } else {
                    self.continuation = continuation
                    lock.unlock()
                }
            }
        }

        func finish(error: Error?) {
            lock.lock()
            _done = true
            _error = error
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume()
        }
    }

    private final class StreamDelegate: NSObject, URLSessionDataDelegate {
        private let state: StreamState
        private let onData: (Data) -> Void

        init(state: StreamState, onData: @escaping (Data) -> Void) {
            self.state = state
            self.onData = onData
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let http = response as? HTTPURLResponse
            var total: Int64 = -1
            if let range = http?.value(forHTTPHeaderField: "Content-Range"),
               let slash = range.lastIndex(of: "/") {
                total = Int64(range[range.index(after: slash)...]) ?? -1
            } else if response.expectedContentLength > 0 {
                total = response.expectedContentLength
            }
            state.noteResponse(status: http?.statusCode ?? 0, total: total, finalURL: response.url)
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            state.note(bytes: Int64(data.count))
            onData(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            state.finish(error: error)
        }
    }

    private actor ChunkQueue {
        private let job: Job
        private var nextIndex = 0
        private var lastStall = Date.distantPast

        init(job: Job) {
            self.job = job
        }

        func next() -> Int? {
            while nextIndex < job.chunkCount {
                let index = nextIndex
                nextIndex += 1
                job.lock.lock()
                let have = job.chunkBytes[index]
                let range = job.chunkRange(index)
                let inBackground = job.backgroundChunks.contains(index)
                job.lock.unlock()
                if have < range.end - range.start + 1, !inBackground {
                    return index
                }
            }
            return nil
        }

        var isDrained: Bool {
            nextIndex >= job.chunkCount
        }

        func markStalled() {
            lastStall = Date()
        }

        var stalledRecently: Bool {
            Date().timeIntervalSince(lastStall) < 3
        }
    }
}

// MARK: - Background session delegate

extension DownloadEngine: URLSessionDownloadDelegate {
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let (job, chunk) = jobAndChunk(for: downloadTask) else { return }
        job.lock.lock()
        let previous = job.backgroundTaskBytes[downloadTask.taskIdentifier] ?? 0
        job.backgroundTaskBytes[downloadTask.taskIdentifier] = totalBytesWritten
        job.lock.unlock()
        if totalBytesWritten > previous {
            // Background bytes count toward progress but
            // land in the chunk file only on finish.
            job.lock.lock()
            let inFlight = job.backgroundTaskBytes.values.reduce(0, +)
            job.lock.unlock()
            let bytes = job.downloadedBytes + inFlight
            job.lock.lock()
            var progress = job.meter.report(bytes: bytes, total: job.total)
            progress?.segments = job.segmentSnapshotLocked()
            let callback = job.onProgress
            job.lock.unlock()
            if let progress, let callback {
                Task { @MainActor in callback(progress) }
            }
        }
        _ = chunk
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (job, chunk) = jobAndChunk(for: downloadTask) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        job.lock.lock()
        job.backgroundChunks.remove(chunk)
        job.backgroundTaskBytes[downloadTask.taskIdentifier] = nil
        let have = job.chunkBytes[chunk]
        let range = job.chunkRange(chunk)
        job.lock.unlock()

        guard status == 206 else {
            // Range refused in the background: leave the
            // chunk to foreground workers.
            Self.log("[DownloadEngine] bg chunk \(chunk) status=\(status), foreground will retry")
            resumeForeground()
            return
        }
        // The downloaded file is the chunk remainder:
        // append it to the chunk file.
        if let data = try? Data(contentsOf: location) {
            let expected = (range.end - range.start + 1) - have
            if Int64(data.count) == expected {
                appendChunkData(job: job, chunk: chunk, data: data, state: StreamState())
                persist(job)
                Self.log("[DownloadEngine] bg chunk \(chunk) landed")
            } else {
                Self.log("[DownloadEngine] bg chunk \(chunk) size \(data.count) != \(expected), foreground will retry")
            }
        }
        reconcileChunkBytesFromDisk(job)
        if job.isComplete {
            if !finishJob(job) {
                resumeForeground()
            }
        } else {
            resumeForeground()
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let downloadTask = task as? URLSessionDownloadTask,
              let (job, chunk) = jobAndChunk(for: downloadTask) else { return }
        if let error {
            job.lock.lock()
            job.backgroundChunks.remove(chunk)
            job.backgroundTaskBytes[task.taskIdentifier] = nil
            job.lock.unlock()
            Self.log("[DownloadEngine] bg chunk \(chunk) failed: \(error.localizedDescription)")
            resumeForeground()
        }
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let completion = backgroundCompletion
        backgroundCompletion = nil
        lock.unlock()
        DispatchQueue.main.async {
            completion?()
        }
    }

    private func jobAndChunk(for task: URLSessionDownloadTask) -> (Job, Int)? {
        guard let description = task.taskDescription else { return nil }
        let parts = description.split(separator: "|")
        guard parts.count == 2, let chunk = Int(parts[1]) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let job = jobs[String(parts[0])] else { return nil }
        return (job, chunk)
    }
}
