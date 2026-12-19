import Compression
import Foundation

// MARK: - GitHub update checking
//
// Optional second update channel (Jonny 2026-12-20): when enabled,
// the box scans the container-installed apps, matches each one to a
// GitHub repository, and surfaces newer releases on the 更新 page
// next to source updates. A match is only trusted after the release
// IPA's own CFBundleIdentifier has been read (remote ZIP range
// inspection, no full download) and equals the installed bundle ID —
// name similarity alone never produces an update row. Confirmed
// BID → repo matches are cached, so later rounds go straight to the
// releases endpoint. Everything is unauthenticated-safe: ETag
// conditional requests, per-app search throttling, negative-match
// caching, and a hard stop at the rate-limit reset time. Disabled
// means zero GitHub traffic.

struct GitHubRepoRef: Codable, Sendable, Hashable {
    var owner: String
    var name: String
    var fullName: String { owner + "/" + name }
}

struct GitHubFoundUpdate: Codable, Sendable {
    var repo: GitHubRepoRef
    var version: String
    var build: String?
    var downloadURL: String
    var size: Int64?
    var date: String?
    var notes: String?
    var iconURL: String?
}

struct GitHubIPAInfo: Codable, Sendable {
    var bundleIdentifier: String?
    var name: String?
    var version: String?
    var build: String?
}

struct GitHubReleaseCache: Codable, Sendable {
    var checkedAt: Date
    var etag: String?
    /// Confirmed release for this repo+BID (nil = repo checked, no
    /// matching IPA, or matching IPA not newer — `found` still
    /// carries the confirmed release so version comparison can be
    /// redone against a changed installed version without network).
    var found: GitHubFoundUpdate?
}

struct GitHubCache: Codable, Sendable {
    var matches: [String: GitHubRepoRef] = [:]
    var negatives: [String: Date] = [:]
    var releases: [String: GitHubReleaseCache] = [:]
    var inspections: [String: GitHubIPAInfo] = [:]
    var rateLimitedUntil: Date?
}

enum GitHubAPIError: Error {
    case rateLimited(until: Date?)
    case http(Int)
    case transport
    case cancelled
}

/// Minimal GitHub REST client: conditional requests, rate-limit
/// accounting from response headers, no authentication.
struct GitHubClient: Sendable {
    struct Response: Sendable {
        var data: Data
        var status: Int
        var etag: String?
        var remaining: Int?
        var reset: Date?
    }

    func get(_ url: URL, etag: String? = nil) async throws -> Response {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("SourceBox", forHTTPHeaderField: "User-Agent")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        request.timeoutInterval = 30
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw GitHubAPIError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw GitHubAPIError.cancelled
        } catch {
            throw GitHubAPIError.transport
        }
        guard let http = response as? HTTPURLResponse else { throw GitHubAPIError.transport }
        let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init)
        let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset")
            .flatMap(Double.init)
            .map { Date(timeIntervalSince1970: $0) }
        if http.statusCode == 403 || http.statusCode == 429 {
            if remaining == 0 || http.value(forHTTPHeaderField: "Retry-After") != nil {
                throw GitHubAPIError.rateLimited(until: reset)
            }
        }
        return Response(
            data: data,
            status: http.statusCode,
            etag: http.value(forHTTPHeaderField: "ETag"),
            remaining: remaining,
            reset: reset
        )
    }
}

// MARK: - GitHub API payloads

private struct GitHubSearchResponse: Decodable {
    struct Item: Decodable {
        struct Owner: Decodable { var login: String; var avatarURL: String? }
        var fullName: String
        var name: String
        var owner: Owner
        var description: String?
        var stargazersCount: Int?
        var archived: Bool?
        var fork: Bool?

        private enum CodingKeys: String, CodingKey {
            case fullName = "full_name"
            case name, owner, description
            case stargazersCount = "stargazers_count"
            case archived, fork
        }

        private enum OwnerKeys: String, CodingKey {
            case login
            case avatarURL = "avatar_url"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            fullName = try c.decode(String.self, forKey: .fullName)
            name = try c.decode(String.self, forKey: .name)
            let ownerContainer = try c.nestedContainer(keyedBy: OwnerKeys.self, forKey: .owner)
            owner = Owner(
                login: try ownerContainer.decode(String.self, forKey: .login),
                avatarURL: try ownerContainer.decodeIfPresent(String.self, forKey: .avatarURL)
            )
            description = try c.decodeIfPresent(String.self, forKey: .description)
            stargazersCount = try c.decodeIfPresent(Int.self, forKey: .stargazersCount)
            archived = try c.decodeIfPresent(Bool.self, forKey: .archived)
            fork = try c.decodeIfPresent(Bool.self, forKey: .fork)
        }
    }
    var items: [Item]
}

private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        var id: Int64
        var name: String
        var size: Int64?
        var downloadURL: String
        var updatedAt: String?

        private enum CodingKeys: String, CodingKey {
            case id, name, size
            case downloadURL = "browser_download_url"
            case updatedAt = "updated_at"
        }
    }
    var id: Int64
    var tagName: String
    var name: String?
    var draft: Bool?
    var prerelease: Bool?
    var publishedAt: String?
    var body: String?
    var assets: [Asset]

    private enum CodingKeys: String, CodingKey {
        case id, name, draft, prerelease, body, assets
        case tagName = "tag_name"
        case publishedAt = "published_at"
    }
}

// MARK: - Remote IPA inspection (HTTP range ZIP read)

/// Reads Payload/<App>.app/Info.plist from a remote IPA using HTTP
/// range requests only: tail (EOCD) → central directory → the one
/// entry's compressed bytes. Fail-closed on any structural surprise
/// (including ZIP64), so an uninspectable asset never confirms a
/// match.
enum RemoteIPAInspector {
    static func inspect(_ url: URL) async -> GitHubIPAInfo? {
        guard let size = await contentLength(url), size > 22 else { return nil }
        let tailCount = Int(min(size, 65_557))
        guard let tail = await rangeData(url, start: size - Int64(tailCount), end: size - 1) else { return nil }
        let tailBytes = [UInt8](tail)
        var eocd: Int?
        var i = tailBytes.count - 22
        while i >= 0 {
            if u32(tailBytes, i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard let eocd,
              let entryCount = u16(tailBytes, eocd + 10),
              let cdSize = u32(tailBytes, eocd + 12),
              let cdOffset = u32(tailBytes, eocd + 16),
              cdOffset != 0xFFFF_FFFF, cdSize > 0, cdSize <= 64 * 1024 * 1024,
              cdOffset + cdSize <= size,
              let directoryData = await rangeData(url, start: cdOffset, end: cdOffset + cdSize - 1) else {
            return nil
        }
        let directory = [UInt8](directoryData)
        var cursor = 0
        var scanned = 0
        var infoEntry: (method: Int, compressed: Int64, uncompressed: Int64, localOffset: Int64)?
        while cursor + 46 <= directory.count, scanned < entryCount {
            guard u32(directory, cursor) == 0x0201_4b50,
                  let method = u16(directory, cursor + 10),
                  let compressed = u32(directory, cursor + 20),
                  let uncompressed = u32(directory, cursor + 24),
                  let nameLen = u16(directory, cursor + 28),
                  let extraLen = u16(directory, cursor + 30),
                  let commentLen = u16(directory, cursor + 32),
                  let localOffset = u32(directory, cursor + 42) else {
                return nil
            }
            let nameStart = cursor + 46
            guard nameStart + nameLen <= directory.count else { return nil }
            let name = String(decoding: directory[nameStart..<(nameStart + nameLen)], as: UTF8.self)
            let parts = name.split(separator: "/")
            if parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts[2] == "Info.plist" {
                infoEntry = (method, compressed, uncompressed, localOffset)
                break
            }
            cursor = nameStart + nameLen + extraLen + commentLen
            scanned += 1
        }
        guard let entry = infoEntry,
              entry.uncompressed > 0, entry.uncompressed <= 16 * 1024 * 1024,
              entry.compressed > 0, entry.compressed <= 16 * 1024 * 1024,
              let headerData = await rangeData(url, start: entry.localOffset, end: entry.localOffset + 29) else {
            return nil
        }
        let header = [UInt8](headerData)
        guard u32(header, 0) == 0x0403_4b50,
              let nameLen = u16(header, 26),
              let extraLen = u16(header, 28) else {
            return nil
        }
        let dataOffset = entry.localOffset + 30 + Int64(nameLen) + Int64(extraLen)
        guard let compressedData = await rangeData(url, start: dataOffset, end: dataOffset + entry.compressed - 1),
              compressedData.count == Int(entry.compressed) else {
            return nil
        }
        let plistData: Data?
        switch entry.method {
        case 0:
            plistData = compressedData
        case 8:
            var output = Data(count: Int(entry.uncompressed))
            let written = output.withUnsafeMutableBytes { dst -> Int in
                compressedData.withUnsafeBytes { src -> Int in
                    compression_decode_buffer(
                        dst.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        Int(entry.uncompressed),
                        src.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        compressedData.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            plistData = written == Int(entry.uncompressed) ? output : nil
        default:
            plistData = nil
        }
        guard let plistData,
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            return nil
        }
        let info = GitHubIPAInfo(
            bundleIdentifier: plist["CFBundleIdentifier"] as? String,
            name: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String),
            version: plist["CFBundleShortVersionString"] as? String,
            build: plist["CFBundleVersion"] as? String
        )
        return info.bundleIdentifier == nil ? nil : info
    }

    private static func contentLength(_ url: URL) async -> Int64? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue("SourceBox", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        let length = http.expectedContentLength
        return length > 0 ? length : nil
    }

    private static func rangeData(_ url: URL, start: Int64, end: Int64) async -> Data? {
        guard start >= 0, end >= start else { return nil }
        var request = URLRequest(url: url)
        request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        request.setValue("SourceBox", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 206,
              data.count == Int(end - start + 1) else {
            return nil
        }
        return data
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> Int? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> Int64? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return Int64(bytes[offset])
            | (Int64(bytes[offset + 1]) << 8)
            | (Int64(bytes[offset + 2]) << 16)
            | (Int64(bytes[offset + 3]) << 24)
    }
}

// MARK: - SourceStore GitHub channel

extension SourceStore {
    static let githubSourceID = UUID(uuidString: "47495448-5542-5550-4441-544553000001")!
    static let githubEnabledKey = "sourcebox.githubUpdatesEnabled.v1"

    var githubEnabled: Bool { githubUpdatesEnabled }

    func loadGitHubState() {
        githubUpdatesEnabled = UserDefaults.standard.bool(forKey: Self.githubEnabledKey)
        let validate: (Data) -> Bool = { data in
            (try? JSONDecoder().decode(GitHubCache.self, from: data)) != nil
        }
        if let data = StateFiles.load("github-updates.json", validate: validate),
           let decoded = try? JSONDecoder().decode(GitHubCache.self, from: data) {
            githubCache = decoded
        }
    }

    private func saveGitHubCache() {
        guard let data = try? JSONEncoder().encode(githubCache) else { return }
        StateFiles.write(data, to: "github-updates.json")
    }

    func isGitHubEntry(_ entry: CatalogApp) -> Bool {
        entry.sourceID == Self.githubSourceID
    }

    /// The 更新 page's merged list: source updates plus GitHub
    /// updates, deduplicated by installed bundle ID (highest
    /// version wins, ties keep the source entry).
    var visibleUpdates: [CatalogApp] {
        var byKey: [String: CatalogApp] = [:]
        var order: [String] = []
        func key(for entry: CatalogApp) -> String {
            installedApp(for: entry)?.bundleIdentifier ?? realBID(forSourceBID: entry.bestEntry.app.bundleIdentifier)
        }
        func offer(_ entry: CatalogApp) {
            let k = key(for: entry)
            guard let existing = byKey[k] else {
                byKey[k] = entry
                order.append(k)
                return
            }
            let newVersion = entry.bestDownloadableVersion?.version ?? ""
            let oldVersion = existing.bestDownloadableVersion?.version ?? ""
            if VersionCompare.compare(newVersion, oldVersion) == .orderedDescending {
                byKey[k] = entry
            }
        }
        for entry in updates { offer(entry) }
        if githubUpdatesEnabled {
            for entry in githubUpdates { offer(entry) }
        }
        return order.compactMap { byKey[$0] }
    }

    func githubAutoCheckIfNeeded() {
        guard githubUpdatesEnabled, githubTask == nil else { return }
        if let last = githubLastCheckedAt, Date().timeIntervalSince(last) < 30 * 60 { return }
        startGitHubCheck(force: false)
    }

    func startGitHubCheck(force: Bool) {
        guard githubUpdatesEnabled else { return }
        githubTask?.cancel()
        githubChecking = true
        githubStatusText = "正在检查 GitHub…"
        githubTask = Task { @MainActor in
            await performGitHubCheck(force: force)
            githubChecking = false
            githubTask = nil
        }
    }

    func stopGitHubCheck() {
        githubTask?.cancel()
        githubTask = nil
        githubChecking = false
        githubUpdates = []
        githubStatusText = ""
        IconBadgeSync.sync(count: badgeUpdateCount)
    }

    private func performGitHubCheck(force: Bool) async {
        // Make sure the installed scan has landed before judging
        // the set (an early check would see only the seeded own
        // entry and report nothing to check).
        refreshInstalled()
        try? await Task.sleep(for: .milliseconds(600))
        if Task.isCancelled { return }
        // Installed set: unique real bundle IDs with a version.
        var byBID: [String: InstalledApp] = [:]
        for app in installed.values {
            guard app.bundleIdentifier != Self.ownBundleID, app.version != nil else { continue }
            if byBID[app.bundleIdentifier] == nil { byBID[app.bundleIdentifier] = app }
        }
        let apps = byBID.values.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        guard !apps.isEmpty else {
            githubUpdates = []
            githubStatusText = "没有可检查的已安装应用"
            githubLastCheckedAt = Date()
            return
        }
        if let until = githubCache.rateLimitedUntil, until > Date(), !force {
            githubStatusText = "GitHub 请求受限，稍后再试"
            return
        }
        let hints = catalogGitHubHints()
        var found: [CatalogApp] = []
        var rateLimited = false
        for app in apps {
            if Task.isCancelled { return }
            let groupKey = "bid:" + app.bundleIdentifier
            if ignoredAppKeys.contains(groupKey) { continue }
            do {
                if let entry = try await githubUpdate(for: app, hints: hints, force: force) {
                    if skippedVersions[groupKey] != entry.bestDownloadableVersion?.version {
                        found.append(entry)
                    }
                }
            } catch GitHubAPIError.rateLimited(let until) {
                githubCache.rateLimitedUntil = until ?? Date().addingTimeInterval(3600)
                rateLimited = true
                break
            } catch GitHubAPIError.cancelled {
                return
            } catch {
                continue
            }
        }
        githubCache.rateLimitedUntil = rateLimited ? githubCache.rateLimitedUntil : nil
        saveGitHubCache()
        githubUpdates = found.sorted { $0.app.name.localizedCompare($1.app.name) == .orderedAscending }
        githubLastCheckedAt = Date()
        if rateLimited {
            githubStatusText = "GitHub 请求受限，已检查部分应用"
        } else if githubUpdates.isEmpty {
            githubStatusText = "GitHub 已是最新"
        } else {
            githubStatusText = "发现 \(githubUpdates.count) 个 GitHub 更新"
        }
        IconBadgeSync.sync(count: badgeUpdateCount)
    }

    /// Repos + icons the existing catalog already points at, keyed
    /// by real bundle ID (and normalized name as a fallback key).
    private func catalogGitHubHints() -> [String: (repos: [GitHubRepoRef], iconURL: String?)] {
        var hints: [String: (repos: [GitHubRepoRef], iconURL: String?)] = [:]
        for entry in catalog {
            for member in entry.groupMembers {
                let real = realBID(forSourceBID: member.app.bundleIdentifier)
                var repos: [GitHubRepoRef] = []
                for version in member.app.versions {
                    if let repo = Self.repoRef(fromDownloadURL: version.downloadURL), !repos.contains(repo) {
                        repos.append(repo)
                    }
                }
                guard !repos.isEmpty else { continue }
                for key in [real, "name:" + member.nameKey] {
                    var existing = hints[key] ?? (repos: [], iconURL: nil)
                    for repo in repos where !existing.repos.contains(repo) { existing.repos.append(repo) }
                    if existing.iconURL == nil { existing.iconURL = member.app.iconURL }
                    hints[key] = existing
                }
            }
        }
        return hints
    }

    static func repoRef(fromDownloadURL raw: String) -> GitHubRepoRef? {
        guard let url = URL(string: raw), let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if host == "github.com", parts.count >= 2 {
            return GitHubRepoRef(owner: parts[0], name: parts[1])
        }
        if host == "raw.githubusercontent.com", parts.count >= 2 {
            return GitHubRepoRef(owner: parts[0], name: parts[1])
        }
        return nil
    }

    private func githubUpdate(
        for app: InstalledApp,
        hints: [String: (repos: [GitHubRepoRef], iconURL: String?)],
        force: Bool
    ) async throws -> CatalogApp? {
        let bid = app.bundleIdentifier
        let hint = hints[bid] ?? hints["name:" + CatalogApp.normalizedName(app.name)]
        let iconURL = hint?.iconURL

        // Confirmed match: straight to releases.
        if let repo = githubCache.matches[bid] {
            if let found = try await confirmedRelease(repo: repo, app: app, iconURL: iconURL, force: force) {
                return catalogEntry(from: found, app: app)
            }
            // Match went stale (repo emptied/renamed): drop it and
            // fall through to a fresh search.
            githubCache.matches[bid] = nil
        }

        if !force, let negative = githubCache.negatives[bid],
           Date().timeIntervalSince(negative) < 3 * 24 * 3600 {
            return nil
        }

        var candidates: [(repo: GitHubRepoRef, score: Int)] = []
        for repo in hint?.repos ?? [] {
            candidates.append((repo, 100))
        }
        let searched = try await searchCandidates(for: app)
        for candidate in searched where !candidates.contains(where: { $0.repo == candidate.repo }) {
            candidates.append(candidate)
        }
        candidates.sort { $0.score > $1.score }

        for candidate in candidates.prefix(3) {
            if Task.isCancelled { throw GitHubAPIError.cancelled }
            if let found = try await confirmedRelease(repo: candidate.repo, app: app, iconURL: iconURL, force: force) {
                githubCache.matches[bid] = candidate.repo
                githubCache.negatives[bid] = nil
                saveGitHubCache()
                return catalogEntry(from: found, app: app)
            }
        }
        githubCache.negatives[bid] = Date()
        saveGitHubCache()
        return nil
    }

    private func catalogEntry(from found: GitHubFoundUpdate, app: InstalledApp) -> CatalogApp? {
        guard let installedVersion = app.version,
              VersionCompare.isNewer(version: found.version, build: found.build, than: installedVersion, installedBuild: app.build) else {
            return nil
        }
        let altApp = AltApp(
            name: app.name,
            bundleIdentifier: app.bundleIdentifier,
            developerName: found.repo.owner,
            subtitle: "GitHub · \(found.repo.fullName)",
            iconURL: found.iconURL,
            tintColor: "#24292F",
            versions: [AltVersion(
                version: found.version,
                buildVersion: found.build,
                date: found.date,
                downloadURL: found.downloadURL,
                size: found.size,
                localizedDescription: found.notes,
                minOSVersion: nil
            )]
        )
        var entry = CatalogApp(
            app: altApp,
            sourceID: Self.githubSourceID,
            sourceName: "GitHub · \(found.repo.fullName)",
            sourceTint: "#24292F"
        )
        entry.groupKey = "bid:" + app.bundleIdentifier
        return entry
    }

    /// Fetches a repo's releases and returns the newest release
    /// whose IPA's real bundle ID equals the installed app's.
    /// Returns nil when no inspected asset confirms the match.
    private func confirmedRelease(
        repo: GitHubRepoRef,
        app: InstalledApp,
        iconURL: String?,
        force: Bool
    ) async throws -> GitHubFoundUpdate? {
        let cacheKey = repo.fullName + "|" + app.bundleIdentifier
        if !force, let cached = githubCache.releases[cacheKey],
           Date().timeIntervalSince(cached.checkedAt) < 6 * 3600 {
            return cached.found
        }
        let client = GitHubClient()
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(repo.owner)/\(repo.name)/releases"
        components.queryItems = [URLQueryItem(name: "per_page", value: "10")]
        guard let url = components.url else { return nil }
        let response = try await client.get(url, etag: githubCache.releases[cacheKey]?.etag)
        if response.status == 304, let cached = githubCache.releases[cacheKey] {
            githubCache.releases[cacheKey] = GitHubReleaseCache(checkedAt: Date(), etag: cached.etag, found: cached.found)
            saveGitHubCache()
            return cached.found
        }
        guard response.status == 200,
              let releases = try? JSONDecoder().decode([GitHubRelease].self, from: response.data) else {
            return nil
        }
        var confirmed: GitHubFoundUpdate?
        outer: for release in releases.prefix(5) where release.draft != true {
            let ipaAssets = release.assets
                .filter { $0.name.lowercased().hasSuffix(".ipa") }
                .sorted { assetScore($0, app: app, repo: repo) > assetScore($1, app: app, repo: repo) }
            for asset in ipaAssets.prefix(4) {
                if Task.isCancelled { throw GitHubAPIError.cancelled }
                guard let assetURL = URL(string: asset.downloadURL) else { continue }
                let inspectionKey = "\(asset.id)|\(asset.updatedAt ?? "")"
                let info: GitHubIPAInfo?
                if let cached = githubCache.inspections[inspectionKey] {
                    info = cached
                } else {
                    info = await RemoteIPAInspector.inspect(assetURL)
                    if let info {
                        githubCache.inspections[inspectionKey] = info
                    }
                }
                guard let info, info.bundleIdentifier == app.bundleIdentifier else { continue }
                let version = info.version ?? Self.versionFromTag(release.tagName) ?? release.tagName
                confirmed = GitHubFoundUpdate(
                    repo: repo,
                    version: version,
                    build: info.build,
                    downloadURL: asset.downloadURL,
                    size: asset.size,
                    date: release.publishedAt,
                    notes: release.body.map { String($0.prefix(500)) },
                    iconURL: iconURL
                )
                break outer
            }
        }
        githubCache.releases[cacheKey] = GitHubReleaseCache(checkedAt: Date(), etag: response.etag, found: confirmed)
        saveGitHubCache()
        return confirmed
    }

    private func assetScore(_ asset: GitHubRelease.Asset, app: InstalledApp, repo: GitHubRepoRef) -> Int {
        let name = CatalogApp.normalizedName(asset.name)
        var score = 0
        if name.contains(CatalogApp.normalizedName(app.name)) { score += 10 }
        if name.contains(CatalogApp.normalizedName(repo.name)) { score += 5 }
        if let last = app.bundleIdentifier.split(separator: ".").last,
           name.contains(CatalogApp.normalizedName(String(last))) { score += 5 }
        return score
    }

    private func searchCandidates(for app: InstalledApp) async throws -> [(repo: GitHubRepoRef, score: Int)] {
        let client = GitHubClient()
        var queries: [String] = []
        let name = app.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { queries.append("\(name) in:name") }
        queries.append(app.bundleIdentifier)
        var scored: [String: (repo: GitHubRepoRef, score: Int)] = [:]
        for (index, query) in queries.enumerated() {
            if index > 0 {
                try? await Task.sleep(for: .milliseconds(400))
            }
            var components = URLComponents()
            components.scheme = "https"
            components.host = "api.github.com"
            components.path = "/search/repositories"
            components.queryItems = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "sort", value: "stars"),
                URLQueryItem(name: "order", value: "desc"),
                URLQueryItem(name: "per_page", value: "10"),
            ]
            guard let url = components.url else { continue }
            let response = try await client.get(url)
            guard response.status == 200,
                  let decoded = try? JSONDecoder().decode(GitHubSearchResponse.self, from: response.data) else {
                continue
            }
            for item in decoded.items {
                if item.archived == true { continue }
                let repo = GitHubRepoRef(owner: item.owner.login, name: item.name)
                let score = candidateScore(item: item, app: app)
                if score >= 20 {
                    if let existing = scored[repo.fullName] {
                        scored[repo.fullName] = (repo, max(existing.score, score))
                    } else {
                        scored[repo.fullName] = (repo, score)
                    }
                }
            }
        }
        return scored.values.sorted { $0.score > $1.score }
    }

    private func candidateScore(item: GitHubSearchResponse.Item, app: InstalledApp) -> Int {
        var score = 0
        let repoName = CatalogApp.normalizedName(item.name)
        let appName = CatalogApp.normalizedName(app.name)
        let lastComponent = app.bundleIdentifier.split(separator: ".").last.map(String.init) ?? ""
        let bidToken = CatalogApp.normalizedName(lastComponent)
        if repoName == appName || repoName == bidToken { score += 50 }
        if !appName.isEmpty, repoName.contains(appName) { score += 20 }
        if !bidToken.isEmpty, repoName.contains(bidToken) { score += 15 }
        let description = (item.description ?? "").lowercased()
        if description.contains(app.bundleIdentifier.lowercased()) { score += 40 }
        if !appName.isEmpty, description.contains(app.name.lowercased()) { score += 10 }
        if item.fork == true { score -= 10 }
        if let stars = item.stargazersCount, stars > 0 {
            score += min(10, Int(log10(Double(stars + 1)) * 3))
        }
        return score
    }

    static func versionFromTag(_ tag: String) -> String? {
        let pattern = #"[0-9]+(?:\.[0-9]+){0,3}"#
        guard let range = tag.range(of: pattern, options: .regularExpression) else { return nil }
        return String(tag[range])
    }
}
