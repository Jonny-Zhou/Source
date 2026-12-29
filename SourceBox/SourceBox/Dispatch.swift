import CryptoKit
import Darwin
import Foundation
import Network
import Security
import UIKit

enum ContainerKind: String, CaseIterable, Sendable {
    case zContainer
    case liveContainer

    var displayName: String {
        switch self {
        case .zContainer: return "zContainer"
        case .liveContainer: return "LiveContainer"
        }
    }

    var scheme: String {
        switch self {
        case .zContainer: return "zcontainer"
        case .liveContainer: return "livecontainer"
        }
    }
}

enum DispatchOutcome: Sendable {
    /// `realBundleID` is the IPA's own CFBundleIdentifier —
    /// the install identity. Source-declared bundle IDs can be
    /// placeholders (91Sign's sb.store.*), so every outcome
    /// carries the real ID for the store's alias map.
    case sentToZeus(requestID: UUID, realBundleID: String?)
    case openedDeepLink(container: ContainerKind, realBundleID: String?)
    /// LiveContainer hand-off: the IPA sits in the host's
    /// Documents/SourceBoxStaging and the host install entry
    /// was opened. Completion is confirmed by polling the
    /// installed version, never assumed. In classic mode the
    /// host UI must run the install (a guest opening the
    /// install link only gets LC's "restart to install"
    /// alert), so the message names the picker step.
    case handedToHost(container: ContainerKind, classicHostUI: Bool, stagedFileName: String?, realBundleID: String?)
    case shared
    /// Finished in-process (plugin self-update replaced +
    /// signed the dylib); message is user-facing.
    case completed(message: String)
    /// The hand-off could not reach the host right now —
    /// opening the host link failed, which is guaranteed
    /// when a background download completes while the box
    /// is not in the foreground (Jonny 20:54 CST: update
    /// in background → 「无法打开 zContainer」安装失败）.
    /// Not a failure: the download is kept and the
    /// coordinator retries the hand-off when the box
    /// returns to the foreground. A Zeus request already
    /// written carries its ID so the retry re-opens the
    /// same request instead of duplicating it.
    case deferred(message: String, zeusRequestID: UUID?, realBundleID: String?)
    case failed(String)

    var realBundleID: String? {
        switch self {
        case .sentToZeus(_, let real): return real
        case .openedDeepLink(_, let real): return real
        case .handedToHost(_, _, _, let real): return real
        case .deferred(_, _, let real): return real
        case .shared, .completed, .failed: return nil
        }
    }

    var message: String {
        switch self {
        case .sentToZeus: return "已发送到 zContainer，等待安装确认"
        case .openedDeepLink(let c, _): return "已发送到 \(c.displayName) 安装"
        case .handedToHost(let c, let classicHostUI, let stagedFileName, _):
            if classicHostUI {
                return "已交给 \(c.displayName)：请在 \(c.displayName) 界面点左上角 + → 从文件安装，选择 SourceBoxStaging 里的 \(stagedFileName ?? "安装包")"
            }
            return "已发送到 \(c.displayName) 安装，等待确认"
        case .shared: return "已通过分享发送"
        case .completed(let m): return m
        case .deferred(let m, _, _): return m
        case .failed(let m): return m
        }
    }
}

/// Which form this build is (Jonny 2026-12-29: 插件版是插件版，
/// 软件版是软件版 — the two forms are independent and never borrow
/// each other's channels: plugin self-update only via the dylib
/// channel, software self-update only via IPA/host hand-off).
enum SourceBoxForm: String, Sendable {
    case plugin
    case software

    static var current: SourceBoxForm {
        #if SOURCEBOX_ADDON
        return .plugin
        #else
        return .software
        #endif
    }
}

/// Which container hosts this box process. Detected from the host
/// bundle ID only (argv[0] walks to the host .app) — never from
/// canOpenURL, scheme registration, the Zeus manifest or guest
/// markers, all of which the *other* container can also satisfy
/// (Jonny 2026-12-29: 软件版在 LC 里别调用 ZC 的，在 ZC 里别调用
/// LC 的；判定不明确就 fail-closed，不要乱试另一容器通道).
enum HostKind: String, Sendable {
    case zContainer
    case liveContainer
    case standalone

    var logName: String {
        switch self {
        case .zContainer: return "zcontainer"
        case .liveContainer: return "livecontainer"
        case .standalone: return "standalone"
        }
    }
}

struct HostInfo: Sendable {
    var kind: HostKind
    /// False when the host bundle ID could not be read and the
    /// container is genuinely unknown: every container channel
    /// then fails closed instead of guessing the other container.
    var containerKnown: Bool = true
    /// The host's URL scheme (livecontainer/livecontainer2/… or zcontainer).
    var scheme: String
    /// Host home directory when running as a guest (LC_HOME_PATH).
    var hostHome: URL?
    /// Guest runs in a LiveProcess appex (host UI is a separate
    /// process, so the install link reaches it directly). Classic
    /// guests share the host process and must switch to the UI.
    var isLiveProcess: Bool
    var hostBundleID: String?

    var displayName: String {
        switch kind {
        case .zContainer: return "zContainer"
        case .liveContainer: return "LiveContainer"
        case .standalone: return "容器"
        }
    }

    /// One identity line for addon.log / install.log / scan.log:
    /// form + container + host bundle, so any device log names
    /// exactly which form in which container produced it.
    var identityLine: String {
        "form=\(SourceBoxForm.current.rawValue) container=\(kind.logName)"
            + (containerKnown ? "" : "(unknown)")
            + " hostBID=\(hostBundleID ?? "?")"
    }
}

/// Detects LC/ZC, reads installed apps, and dispatches downloaded IPAs to a
/// container install entry. Never touches signing.
@MainActor
final class ContainerBridge {
    static let shared = ContainerBridge()

    private var localServer: LocalFileServer?

    var availableContainers: [ContainerKind] {
        ContainerKind.allCases.filter { kind in
            guard let url = URL(string: kind.scheme + "://") else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
    }

    private var cachedHostInfo: HostInfo?

    /// The container hosting this process (cached; the host cannot
    /// change within a process lifetime).
    var hostInfo: HostInfo {
        if let cachedHostInfo { return cachedHostInfo }
        let info = detectHost()
        cachedHostInfo = info
        return info
    }

    /// Nonisolated container identity for the installed scan
    /// (same bundle-ID-only rule as detectHost; unknown reads
    /// as standalone+unknown so Zeus is never touched).
    nonisolated static func detectedContainer() -> (kind: HostKind, known: Bool) {
        let argv0 = ProcessInfo.processInfo.arguments.first ?? ""
        guard let appRange = argv0.range(of: ".app/") else { return (.standalone, false) }
        let bundlePath = String(argv0[..<appRange.upperBound].dropLast())
        let plistURL = URL(fileURLWithPath: bundlePath)
            .appending(path: "Info.plist", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bid = plist["CFBundleIdentifier"] as? String else {
            return (.standalone, false)
        }
        if bid == "app.reiko.zcontainer" || bid.hasPrefix("app.reiko.zcontainer.") {
            return (.zContainer, true)
        }
        if bid == "com.kdt.livecontainer" || bid.hasPrefix("com.kdt.livecontainer.") {
            return (.liveContainer, true)
        }
        if bid == "com.jonny.sourcebox" || bid.hasPrefix("com.jonny.sourcebox.") {
            return (.standalone, true)
        }
        return (.standalone, false)
    }

    /// Name of the actual host for user-facing copy. On LC this is
    /// always LiveContainer — dispatch copy must never name
    /// zContainer there (Jonny, 2026-12-19).
    var hostDisplayName: String {
        switch hostInfo.kind {
        case .zContainer: return "zContainer"
        case .liveContainer: return "LiveContainer"
        case .standalone: return preferredContainer?.displayName ?? "容器"
        }
    }

    /// The only container this process may call. Inside a
    /// container it is always that container — never the other
    /// one (Jonny 2026-12-29). Standalone (known own bundle)
    /// hands off externally to whichever container is installed.
    /// Unknown container: nil, every channel fails closed.
    var preferredContainer: ContainerKind? {
        let host = hostInfo
        guard host.containerKnown else { return nil }
        switch host.kind {
        case .zContainer: return .zContainer
        case .liveContainer: return .liveContainer
        case .standalone:
            let available = availableContainers
            if available.contains(.zContainer) { return .zContainer }
            return available.first
        }
    }

    private func detectHost() -> HostInfo {
        let fm = FileManager.default
        let argv0 = ProcessInfo.processInfo.arguments.first ?? ""
        let isLiveProcess = argv0.contains(".appex/")

        // Host bundle: argv[0] is the host executable in classic
        // mode, the LiveProcess appex executable in window mode,
        // and SourceBox's own executable standalone. The first
        // .app component on the path is the host app bundle.
        var hostBundleID: String?
        var hostScheme: String?
        if let appRange = argv0.range(of: ".app/") {
            let bundlePath = String(argv0[..<appRange.upperBound].dropLast())
            let plistURL = URL(fileURLWithPath: bundlePath).appending(path: "Info.plist", directoryHint: .notDirectory)
            if let data = try? Data(contentsOf: plistURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                hostBundleID = plist["CFBundleIdentifier"] as? String
                if let types = plist["CFBundleURLTypes"] as? [[String: Any]],
                   let schemes = types.first?["CFBundleURLSchemes"] as? [String] {
                    hostScheme = schemes.first
                }
            }
        }

        // Host home: LC/ZC bootstrap exports LC_HOME_PATH (the
        // host HOME before the guest home remap); the guest
        // Applications folder's grandparent is the same place.
        let env = ProcessInfo.processInfo.environment
        var hostHome: URL?
        for (key, value) in env where key.hasSuffix("HOME_PATH") && !value.isEmpty && value != env["HOME"] {
            let candidate = URL(fileURLWithPath: value)
            if fm.fileExists(atPath: candidate.appending(path: "Documents", directoryHint: .isDirectory).path) {
                hostHome = candidate
                break
            }
        }
        if hostHome == nil, let (applications, _) = guestApplicationsFolder() {
            let candidate = applications.deletingLastPathComponent().deletingLastPathComponent()
            if fm.fileExists(atPath: candidate.appending(path: "Documents", directoryHint: .isDirectory).path) {
                hostHome = candidate
            }
        }

        let kind: HostKind
        let containerKnown: Bool
        // 1.0.115 (Jonny: 插件版/软件版分开，软件版识别当前容器，
        // 在 LC 里别调用 ZC 的、在 ZC 里别调用 LC 的): the host
        // bundle ID is the ONLY identity evidence. Signed hosts
        // carry a team suffix (com.kdt.livecontainer.<TEAMID>),
        // so prefix-match; ZC first because ZC also registers
        // the livecontainer scheme (1.0.114). The old fallbacks
        // are deleted: Zeus-manifest presence is readable from
        // an LC guest (would call ZC channels inside LC),
        // scheme+LiveProcess matches ZC guests (would call LC
        // channels inside ZC), and hostHome exists in both.
        // Unreadable/foreign bundle ID = unknown container,
        // fail-closed everywhere instead of guessing.
        if hostBundleID == "app.reiko.zcontainer"
            || hostBundleID?.hasPrefix("app.reiko.zcontainer.") == true {
            kind = .zContainer
            containerKnown = true
        } else if hostBundleID == "com.kdt.livecontainer"
            || hostBundleID?.hasPrefix("com.kdt.livecontainer.") == true {
            kind = .liveContainer
            containerKnown = true
        } else if hostBundleID == "com.jonny.sourcebox"
            || hostBundleID?.hasPrefix("com.jonny.sourcebox.") == true {
            kind = .standalone
            containerKnown = true
        } else {
            kind = .standalone
            containerKnown = false
        }

        let scheme: String
        switch kind {
        case .zContainer:
            scheme = "zcontainer"
        case .liveContainer:
            scheme = (hostScheme?.hasPrefix("livecontainer") == true) ? hostScheme! : "livecontainer"
        case .standalone:
            scheme = hostScheme ?? "livecontainer"
        }

        return HostInfo(
            kind: kind,
            containerKnown: containerKnown,
            scheme: scheme,
            hostHome: kind == .standalone ? nil : hostHome,
            isLiveProcess: isLiveProcess,
            hostBundleID: hostBundleID
        )
    }

    // MARK: Installed apps

    /// Outcome of one installed-apps scan.
    struct InstalledScan {
        var apps: [String: InstalledApp]
        /// True when a live source (guest bundle scan or decoded
        /// host manifest) answered: absence then means uninstalled.
        var hasAuthoritativeSource: Bool
        /// Dispatch records the authoritative answer contradicts
        /// (app gone, record past its grace window). The caller
        /// deletes them so they can never resurrect the app on a
        /// later scan whose sources transiently fail.
        var contradictedRecordBIDs: [String]
    }

    /// Current installed set.
    ///
    /// Presence authority, strongest first:
    /// 1. The guest Applications scan — physical .app bundles on
    ///    disk. A bundle that is gone is uninstalled, whatever
    ///    any cached list says. (1.0.11 unioned the scan with
    ///    the host manifest, so a stale manifest resurrected
    ///    uninstalled apps forever; and with no live source at
    ///    all, dispatch records resurrected them without expiry.)
    /// 2. The host manifest (Apps.json), when no bundle scan is
    ///    reachable. Manifest entries enrich scanned apps and
    ///    cover bundles whose Info.plist didn't parse, verified
    ///    by the bundle folder still existing on disk.
    /// 3. Dispatch records, only as a short-lived bridge: 120s
    ///    after a confirmed install (host list may lag), or 24h
    ///    when no live source answers at all. Older records
    ///    never resurrect an app.
    nonisolated func scanInstalledApps(records: [String: DispatchRecord]) -> InstalledScan {
        #if SOURCEBOX_ADDON
        // Prefer the host's own app list when it answers; the
        // bundle scan below stays as the fallback/merge base.
        if let reflected = Self.addOnReflectedApps() {
            // The host's live list is the sole authority here:
            // unioning the bundle scan resurrected apps already
            // uninstalled on the App page. Records the list
            // contradicts (past the 120s bridge) are pruned.
            var result: [String: InstalledApp] = [:]
            for app in reflected { result[app.bundleIdentifier] = app }
            let now = Date()
            var contradicted: [String] = []
            let tombstoned = Self.addOnUninstalledAt()
            for record in records.values where record.succeeded && result[record.bundleIdentifier] == nil {
                // Tombstoned = uninstalled after that record:
                // never bridge it back, prune it now (1.0.113).
                if let uninstalledAt = tombstoned[record.bundleIdentifier],
                   record.finishedAt <= uninstalledAt.addingTimeInterval(2) {
                    contradicted.append(record.bundleIdentifier)
                } else if now.timeIntervalSince(record.finishedAt) <= 120 {
                    result[record.bundleIdentifier] = recordInstalledApp(record)
                } else {
                    contradicted.append(record.bundleIdentifier)
                }
            }
            return InstalledScan(apps: result, hasAuthoritativeSource: true, contradictedRecordBIDs: contradicted)
        }
        #endif
        // 1.0.115 form/container separation: inside LC the Zeus
        // (ZC) manifest is never read, inside ZC only ZC's own
        // guest folder + Zeus manifest answer. Standalone-known
        // may read Zeus as an external inventory; unknown reads
        // neither container's channel.
        let identity = Self.detectedContainer()
        let guest = guestScan(origin: identity.kind == .zContainer ? .zContainer : .liveContainer)
        let zeus = (identity.known && identity.kind != .liveContainer)
            ? zeusInstalledApps() : nil
        var result: [String: InstalledApp] = [:]
        var droppedManifestOnly: [String] = []

        if let guest {
            for app in guest.apps {
                result[app.bundleIdentifier] = app
            }
            // Manifest metadata (folder) enriches scanned apps;
            // manifest-only apps count only when their bundle
            // folder is physically still there. Version/build
            // come from the scanned bundle first: its Info.plist
            // was just read, while the manifest can lag an
            // install — letting it win resurrected the previous
            // version and offered the just-installed update
            // again (Jonny, 2026-12-19).
            for app in zeus?.apps ?? [] {
                if let scanned = result[app.bundleIdentifier] {
                    result[app.bundleIdentifier] = InstalledApp(
                        bundleIdentifier: app.bundleIdentifier,
                        name: scanned.name,
                        version: scanned.version ?? app.version,
                        build: scanned.build ?? app.build,
                        folder: app.folder ?? scanned.folder,
                        origin: .zContainer,
                        installedAt: [scanned.installedAt, app.installedAt].compactMap { $0 }.max()
                    )
                } else if let folder = app.folder, guest.folderNames.contains(folder) {
                    result[app.bundleIdentifier] = app
                } else {
                    droppedManifestOnly.append(app.bundleIdentifier)
                }
            }
        } else if let zeus {
            for app in zeus.apps {
                result[app.bundleIdentifier] = app
            }
            for bid in zeus.withheldBundleIdentifiers where result[bid] == nil {
                result[bid] = InstalledApp(bundleIdentifier: bid, name: bid, version: nil, build: nil, folder: nil, origin: .zContainer)
            }
        }

        // A partial guest scan (LC LiveProcess: private
        // Applications unreadable, only shared apps visible)
        // proves presence but never absence — treating it as
        // authoritative pruned every private app's record and
        // showed 安装 instead of 打开/更新 (Jonny, 2026-12-28).
        let hasAuthoritativeSource = (guest?.complete ?? false) || zeus != nil
        let partialGuestScan = guest != nil && !(guest?.complete ?? true)
        let now = Date()
        // Version-lag bridge: the host manifest can still name
        // the previous version for a while after a confirmed
        // install. When the version came from the manifest
        // (not from a physically scanned bundle) and a fresh
        // succeeded dispatch record is newer, the record's
        // version stands for the same 120s bridge window —
        // otherwise the stale manifest version overwrites the
        // optimistic flip and the finished update reappears
        // on the badge until the manifest catches up.
        let guestScannedBIDs = Set(guest?.apps.map(\.bundleIdentifier) ?? [])
        for record in records.values where record.succeeded {
            let bid = record.bundleIdentifier
            guard !guestScannedBIDs.contains(bid),
                  let existing = result[bid],
                  let existingVersion = existing.version,
                  now.timeIntervalSince(record.finishedAt) <= 120,
                  VersionCompare.isNewer(
                      version: record.version, build: record.build,
                      than: existingVersion, installedBuild: existing.build
                  ) else { continue }
            result[bid] = InstalledApp(
                bundleIdentifier: bid,
                name: existing.name,
                version: record.version,
                build: record.build,
                folder: existing.folder,
                origin: existing.origin,
                installedAt: max(existing.installedAt ?? .distantPast, record.finishedAt)
            )
        }
        var contradicted: [String] = []
        var resurrected: [String] = []
        for record in records.values where record.succeeded && result[record.bundleIdentifier] == nil {
            let age = now.timeIntervalSince(record.finishedAt)
            if hasAuthoritativeSource {
                if age <= 120 {
                    result[record.bundleIdentifier] = recordInstalledApp(record)
                    resurrected.append(record.bundleIdentifier)
                } else {
                    contradicted.append(record.bundleIdentifier)
                }
            } else if partialGuestScan || age <= 24 * 3600 {
                // Partial scan: the record is the only proof
                // this private app is installed, so it stands
                // until a complete scan contradicts it.
                result[record.bundleIdentifier] = recordInstalledApp(record)
                resurrected.append(record.bundleIdentifier)
            }
        }

        logScan(guest: guest, zeus: zeus, dropped: droppedManifestOnly, resurrected: resurrected, contradicted: contradicted, total: result.count)
        return InstalledScan(apps: result, hasAuthoritativeSource: hasAuthoritativeSource, contradictedRecordBIDs: contradicted)
    }

    nonisolated private func recordInstalledApp(_ record: DispatchRecord) -> InstalledApp {
        InstalledApp(
            bundleIdentifier: record.bundleIdentifier,
            name: record.bundleIdentifier,
            version: record.version,
            build: record.build,
            folder: nil,
            origin: .record,
            installedAt: record.finishedAt
        )
    }

    /// One line per scan in ApplicationSupport/Downloads/scan.log
    /// (next to engine.log), so a stale-state report can name
    /// which source answered. Bounded: rotates past 256KB.
    nonisolated private func logScan(guest: GuestScan?, zeus: ZeusApps?, dropped: [String], resurrected: [String], contradicted: [String], total: Int) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let guestText = guest.map { "guest=\($0.apps.count)/\($0.folderNames.count)bundles complete=\($0.complete) [\($0.diagnostics)]" } ?? "guest=nil"
        let zeusText = zeus.map { "zeus=\($0.apps.count)+\($0.withheldBundleIdentifiers.count)withheld" } ?? "zeus=nil"
        let identity = Self.detectedContainer()
        var line = "\(stamp) form=\(SourceBoxForm.current.rawValue) container=\(identity.kind.logName)\(identity.known ? "" : "(unknown)") \(guestText) \(zeusText) total=\(total)"
        if !dropped.isEmpty { line += " droppedManifestOnly=\(dropped.joined(separator: ","))" }
        if !resurrected.isEmpty { line += " recordBridge=\(resurrected.joined(separator: ","))" }
        if !contradicted.isEmpty { line += " prunedRecords=\(contradicted.joined(separator: ","))" }
        line += "\n"
        let fm = FileManager.default
        let dir = SourceBoxPaths.downloads
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "scan.log", directoryHint: .notDirectory)
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = (attrs[.size] as? NSNumber)?.intValue, size > 256 * 1024,
           let data = try? Data(contentsOf: url) {
            try? data.suffix(64 * 1024).write(to: url, options: [.atomic])
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url, options: [.atomic])
        }
    }

    /// Hand-off trail in ApplicationSupport/Downloads/install.log
    /// (next to scan.log): mode, channel, staging and open
    /// results for every LiveContainer dispatch, so a failed
    /// install on a friend's LC can be diagnosed from the log
    /// alone. URLs are reduced to scheme+host, never logged
    /// whole. Bounded like ImportLog.
    private final class InstallLog {
        private var lines: [String] = []
        func add(_ line: String) { lines.append(line) }
        func write() {
            let stamp = ISO8601DateFormatter().string(from: Date())
            var text = "=== install \(stamp) ===\n" + lines.joined(separator: "\n") + "\n"
            let fm = FileManager.default
            let dir = SourceBoxPaths.downloads
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appending(path: "install.log", directoryHint: .notDirectory)
            if let existing = try? String(contentsOf: url, encoding: .utf8) {
                text = String(existing.suffix(65_536)) + text
            }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private struct ZeusApps {
        var apps: [InstalledApp]
        var withheldBundleIdentifiers: [String]
    }

    /// zContainer's Apps.json in the shared Zeus app group.
    /// Nil when the manifest is unreadable/undecodable (no
    /// authoritative answer); a decoded manifest is authoritative
    /// even when its app list is empty.
    nonisolated private func zeusInstalledApps() -> ZeusApps? {
        guard let root = zeusGroupRoot() else { return nil }
        let manifestURL = root
            .appending(path: "zContainer", directoryHint: .isDirectory)
            .appending(path: "Apps.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: manifestURL),
              data.count <= 1024 * 1024 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(ZeusManifest.self, from: data) else { return nil }
        let apps = manifest.apps.map {
            InstalledApp(
                bundleIdentifier: $0.bundleIdentifier,
                name: $0.name,
                version: $0.version,
                build: $0.build,
                folder: $0.folder,
                origin: .zContainer,
                installedAt: $0.installedAt
            )
        }
        return ZeusApps(apps: apps, withheldBundleIdentifiers: manifest.withheldBundleIdentifiers)
    }

    private struct GuestScan {
        var apps: [InstalledApp]
        /// Every .app folder name in the Applications directory,
        /// parseable or not — the physical presence ground truth.
        var folderNames: Set<String>
        /// True when the host's private Applications folder was
        /// readable, so absence means uninstalled. False in LC
        /// LiveProcess window mode: bookmarks cover only the
        /// guest's own bundle/container/Tweaks, private apps
        /// (the default install location) are invisible and
        /// only shared-group apps scan.
        var complete: Bool
        /// Per-location readable/bundle counts for scan.log.
        var diagnostics: String
    }

    /// When SourceBox runs as a guest, the host's Applications folder may be
    /// reachable from the shared sandbox. Walk up from Documents looking for
    /// an Applications directory of .app bundles. Bounded and fail-closed.
    /// Nil when no readable Applications folder with bundles was found
    /// (no authoritative answer).
    /// The host Applications folder reachable from the guest
    /// sandbox, with its .app bundles. Bounded walk up from
    /// Documents; nil when no readable folder with bundles
    /// exists (not running as a guest, or no apps installed).
    nonisolated private func guestApplicationsFolder() -> (folder: URL, bundles: [URL])? {
        let fm = FileManager.default
        guard let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        var candidates: [URL] = []
        var cursor: URL? = documents
        for _ in 0..<6 {
            guard let dir = cursor else { break }
            candidates.append(dir.appending(path: "Applications", directoryHint: .isDirectory))
            cursor = dir.deletingLastPathComponent()
        }
        for folder in candidates {
            guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            let bundles = entries.filter { $0.pathExtension == "app" }
            guard !bundles.isEmpty else { continue }
            return (folder, bundles)
        }
        return nil
    }

    /// Every Applications folder a guest can reach, with
    /// per-location diagnostics. LC upstream facts (2026-12-28
    /// source check): default installs land in the host's
    /// private Documents/Applications/<BID>.app; shared apps
    /// live in appGroup/LiveContainer/Applications. The guest
    /// containerURL hook passes through ONLY the exact
    /// appGroupID (group.com.SideStore.SideStore.<team> or
    /// group.com.rileytestut.AltStore.<team>) and redirects
    /// every other group to a simulated folder — 1.0.97's
    /// group.com.kdt.livecontainer / bare SideStore / wrong
    /// AltStore IDs all scanned empty simulated dirs. In
    /// LiveProcess mode the private folder is bookmarked only
    /// with LC's "share private data" setting on.
    nonisolated private func guestApplicationBundles() -> (bundles: [URL], complete: Bool, diagnostics: String) {
        let fm = FileManager.default
        var locations: [(label: String, folder: URL, isPrivate: Bool)] = []
        var seenFolders = Set<String>()
        func add(_ label: String, _ folder: URL, _ isPrivate: Bool) {
            if seenFolders.insert(folder.path).inserted {
                locations.append((label, folder, isPrivate))
            }
        }
        if let lcHome = ProcessInfo.processInfo.environment["LC_HOME_PATH"], !lcHome.isEmpty {
            add("private", URL(fileURLWithPath: lcHome)
                .appending(path: "Documents/Applications", directoryHint: .isDirectory), true)
        }
        if let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            var cursor: URL? = documents
            for _ in 0..<6 {
                guard let dir = cursor else { break }
                add("walkup", dir.appending(path: "Applications", directoryHint: .isDirectory), true)
                cursor = dir.deletingLastPathComponent()
            }
        }
        if let team = teamIdentifier() {
            for groupID in ["group.com.SideStore.SideStore.\(team)",
                            "group.com.rileytestut.AltStore.\(team)"] {
                guard let root = fm.containerURL(forSecurityApplicationGroupIdentifier: groupID) else { continue }
                add("shared", root.appending(path: "LiveContainer/Applications", directoryHint: .isDirectory), false)
            }
        }
        var seen = Set<String>()
        var bundles: [URL] = []
        var complete = false
        var anyReadable = false
        var diag: [String] = []
        for location in locations {
            guard let entries = try? fm.contentsOfDirectory(at: location.folder, includingPropertiesForKeys: nil) else {
                diag.append("\(location.label)=unreadable")
                continue
            }
            anyReadable = true
            if location.isPrivate { complete = true }
            let apps = entries.filter { $0.pathExtension == "app" }
            diag.append("\(location.label)=\(apps.count)")
            for entry in apps where seen.insert(entry.lastPathComponent).inserted {
                bundles.append(entry)
            }
        }
        if !anyReadable { diag.append("none-readable") }
        return (bundles, complete, diag.joined(separator: " "))
    }

    /// Whether a physical scan can confirm installs here
    /// (private Applications readable). False in LC
    /// LiveProcess without shared private data.
    nonisolated func canConfirmInstalls() -> Bool {
        guestApplicationBundles().complete
    }

    nonisolated private func guestScan(origin: InstalledApp.Origin = .liveContainer) -> GuestScan? {
        let (bundles, complete, diagnostics) = guestApplicationBundles()
        // Complete-but-empty is an authoritative answer;
        // partial-and-empty proves nothing.
        guard !bundles.isEmpty || complete else { return nil }
        var apps: [InstalledApp] = []
        for bundle in bundles.prefix(500) {
            let plistURL = bundle.appending(path: "Info.plist", directoryHint: .notDirectory)
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            // LC patches Info.plist bundle IDs on install; the
            // original ID in LCAppInfo.plist is the identity the
            // catalog uses (LCUpdateChecker reads it first too).
            var bid = plist["CFBundleIdentifier"] as? String
            var installedAt: Date?
            if let infoData = try? Data(contentsOf: bundle.appending(path: "LCAppInfo.plist", directoryHint: .notDirectory)),
               let appInfo = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any] {
                if let original = appInfo["LCOrignalBundleIdentifier"] as? String, !original.isEmpty {
                    bid = original
                }
                // Host writes installationDate on install and on
                // update (the value, not the file stamp: settings
                // saves rewrite LCAppInfo.plist without touching it).
                installedAt = appInfo["installationDate"] as? Date
            }
            guard let bid else { continue }
            if installedAt == nil {
                // Older hosts never recorded it: the bundle's
                // Info.plist is patched at install time, so its
                // stamp is the closest install/update time left.
                installedAt = (try? FileManager.default.attributesOfItem(atPath: plistURL.path))?[.modificationDate] as? Date
            }
            let name = (plist["CFBundleDisplayName"] as? String)
                ?? (plist["CFBundleName"] as? String)
                ?? bundle.deletingPathExtension().lastPathComponent
            apps.append(InstalledApp(
                bundleIdentifier: bid,
                name: name,
                version: plist["CFBundleShortVersionString"] as? String,
                build: plist["CFBundleVersion"] as? String,
                folder: bundle.lastPathComponent,
                origin: origin,
                installedAt: installedAt
            ))
        }
        // The folder listing itself is the answer even when
        // some bundles didn't parse: presence is physical.
        return GuestScan(apps: apps, folderNames: Set(bundles.map(\.lastPathComponent)),
                         complete: complete, diagnostics: diagnostics)
    }

    nonisolated func guestScannedApps() -> [InstalledApp]? {
        guestScan()?.apps
    }

    var isRunningAsGuest: Bool {
        // Identity, not channel reachability: the Zeus group is
        // readable from an LC guest and must not make an LC
        // guest count as a ZC guest (1.0.115).
        hostInfo.kind != .standalone
    }

    #if SOURCEBOX_ADDON
    /// LCUITweakHelper.apps()/hiddenApps() via runtime
    /// reflection — never linked against the host. (The
    /// extension lives in LCAppManagement.swift upstream, but
    /// the class is LCUITweakHelper; 1.0.102 fixed the lookup
    /// name, which silently never matched.) Defensive KVC:
    /// any shape mismatch returns nil and the bundle scan
    /// carries on alone.
    nonisolated private static func addOnHostModels() -> [AnyObject] {
        guard let cls = NSClassFromString("LCUITweakHelper") as? NSObject.Type else { return [] }
        var models: [AnyObject] = []
        for selectorName in ["apps", "hiddenApps"] {
            let selector = Selector((selectorName))
            guard cls.responds(to: selector),
                  let value = cls.perform(selector)?.takeUnretainedValue() else { continue }
            if let array = value as? [AnyObject] { models += array }
        }
        return models
    }

    /// Visible apps only. Hidden apps must NOT count as
    /// installed here (1.0.111, Jonny: WallGo showed 打开 in
    /// the box but was nowhere on LC's App page, even after
    /// restart — it was in hiddenApps, merged in since
    /// 1.0.102). A hidden-only app reads as not installed, so
    /// tapping 安装 re-dispatches and LC's replace prompt can
    /// install it as a visible new app.
    nonisolated private static func addOnVisibleHostModels() -> [AnyObject]? {
        guard let cls = NSClassFromString("LCUITweakHelper") as? NSObject.Type,
              cls.responds(to: Selector(("apps"))),
              let value = cls.perform(Selector(("apps")))?.takeUnretainedValue(),
              let array = value as? [AnyObject] else { return nil }
        return array
    }

    /// Uninstall tombstones: bid -> uninstall time. Written
    /// on EVERY plugin uninstall (1.0.113), not only when the
    /// host list lags: the 120s dispatch-record bridge was
    /// resurrecting just-uninstalled apps as 打开.
    nonisolated static func addOnUninstalledAt() -> [String: Date] {
        var result: [String: Date] = [:]
        if let dict = UserDefaults.standard.dictionary(forKey: "sourcebox.addonUninstalledAt") {
            for (bid, raw) in dict {
                if let stamp = raw as? Double { result[bid] = Date(timeIntervalSince1970: stamp) }
            }
        }
        // Legacy array form (pre-1.0.113): no timestamps, treat
        // as uninstalled long ago so a newer install wins.
        for bid in UserDefaults.standard.stringArray(forKey: "sourcebox.addonUninstalledBIDs") ?? []
        where result[bid] == nil {
            result[bid] = .distantPast
        }
        return result
    }

    nonisolated static func addOnMarkUninstalled(_ bid: String) {
        var dict = UserDefaults.standard.dictionary(forKey: "sourcebox.addonUninstalledAt") ?? [:]
        dict[bid] = Date().timeIntervalSince1970
        UserDefaults.standard.set(dict, forKey: "sourcebox.addonUninstalledAt")
    }

    nonisolated static func addOnClearUninstalled(_ bid: String) {
        var dict = UserDefaults.standard.dictionary(forKey: "sourcebox.addonUninstalledAt") ?? [:]
        if dict.removeValue(forKey: bid) != nil {
            UserDefaults.standard.set(dict, forKey: "sourcebox.addonUninstalledAt")
        }
        var legacy = UserDefaults.standard.stringArray(forKey: "sourcebox.addonUninstalledBIDs") ?? []
        if legacy.contains(bid) {
            legacy.removeAll { $0 == bid }
            UserDefaults.standard.set(legacy, forKey: "sourcebox.addonUninstalledBIDs")
        }
    }

    nonisolated private static func addOnReflectedApps() -> [InstalledApp]? {
        // Nil only when the helper does not answer at all; an
        // answered empty visible list is authoritative (else
        // the bundle-scan fallback resurrects hidden apps).
        guard let models = addOnVisibleHostModels() else { return nil }
        // KVC on an unknown key raises an uncatchable
        // exception, so every hop is gated on responds(to:).
        func value(_ object: AnyObject, _ keyPath: String) -> Any? {
            var current: AnyObject = object
            for key in keyPath.split(separator: ".").map(String.init) {
                guard current.responds(to: Selector((key))),
                      let next = current.value(forKey: key) as AnyObject? else { return nil }
                current = next
            }
            return current
        }
        func string(_ object: AnyObject, _ keys: [String]) -> String? {
            for key in keys {
                if let value = value(object, key) as? String, !value.isEmpty {
                    return value
                }
            }
            return nil
        }
        var apps: [InstalledApp] = []
        let tombstones = Self.addOnUninstalledAt()
        for model in models {
            guard let bid = string(model, ["appInfo.bundleIdentifier", "bundleIdentifier", "appInfo.LCOrignalBundleIdentifier"]) else { continue }
            // 1.0.113 (Jonny: 卸载后重启LC盒子依旧显示打开):
            // a tombstoned app stays hidden while the host
            // model predates the uninstall — bundlePath may be
            // relative, so existence alone never proved it.
            // A genuinely newer installationDate (reinstalled
            // on the App page) clears the tombstone and shows.
            if let uninstalledAt = tombstones[bid] {
                let installedAt = value(model, "appInfo.installationDate") as? Date
                if let installedAt, installedAt.timeIntervalSince(uninstalledAt) > 2 {
                    Self.addOnClearUninstalled(bid)
                } else {
                    continue
                }
            }
            apps.append(InstalledApp(
                bundleIdentifier: bid,
                name: string(model, ["appInfo.displayName", "displayName", "appInfo.bundleName", "name"]) ?? bid,
                version: string(model, ["appInfo.version", "version"]),
                build: string(model, ["appInfo.buildVersion", "buildVersion"]),
                folder: string(model, ["appInfo.bundlePath", "bundlePath"]).map { URL(fileURLWithPath: $0).lastPathComponent },
                origin: .liveContainer,
                installedAt: value(model, "appInfo.installationDate") as? Date
            ))
        }
        return apps
    }
    #endif

    // MARK: Zeus group

    // Accessed only under zeusRootLock from the nonisolated scan path.
    nonisolated(unsafe) private var cachedZeusGroupRoot: URL??
    private let zeusRootLock = NSLock()

    nonisolated func zeusGroupRoot() -> URL? {
        // Resolved once per process: container lookups + manifest
        // existence checks ran on every installed scan (tab switch,
        // foreground, refresh), all on the caller's thread.
        zeusRootLock.lock()
        if let cached = cachedZeusGroupRoot {
            zeusRootLock.unlock()
            return cached
        }
        zeusRootLock.unlock()
        let resolved = resolveZeusGroupRoot()
        zeusRootLock.lock()
        cachedZeusGroupRoot = resolved
        zeusRootLock.unlock()
        return resolved
    }

    nonisolated private func resolveZeusGroupRoot() -> URL? {
        let fm = FileManager.default
        var firstContainer: URL?
        for candidate in zeusGroupCandidates() {
            guard let url = fm.containerURL(forSecurityApplicationGroupIdentifier: candidate) else { continue }
            if firstContainer == nil { firstContainer = url }
            // Prefer the container the host actually writes its
            // manifest into: a wrong candidate can resolve to an
            // empty private container while the shared one holds
            // Apps.json.
            let manifest = url
                .appending(path: "zContainer", directoryHint: .isDirectory)
                .appending(path: "Apps.json", directoryHint: .notDirectory)
            if fm.fileExists(atPath: manifest.path) {
                return url
            }
        }
        return firstContainer
    }

    nonisolated private func zeusGroupCandidates() -> [String] {
        let base = "group.app.reiko.zeus"
        var candidates: [String] = []
        if let team = teamIdentifier() {
            candidates.append(base + "." + team)
        }
        candidates.append(base)
        return candidates
    }

    /// The signing team, read from the keychain access-group seed (the same
    /// fallback LiveContainer uses). Installers append the team to the
    /// requested app-group name, so the shared group is base + "." + team.
    nonisolated private func teamIdentifier() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "sourcebox-bundle-seed",
            kSecAttrService as String: "",
            kSecReturnAttributes as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            status = SecItemAdd(query as CFDictionary, &result)
        }
        guard status == errSecSuccess, let dict = result as? [String: Any] else { return nil }
        SecItemDelete(query as CFDictionary)
        guard let accessGroup = dict[kSecAttrAccessGroup as String] as? String else { return nil }
        return accessGroup.components(separatedBy: ".").first
    }

    // MARK: Dispatch

    /// `willHandOff` runs synchronously right before a classic-mode
    /// LC hand-off switches to the host UI (which may terminate
    /// this guest): the caller persists its waiting state there so
    /// the hand-off survives the switch.
    func dispatch(fileURL: URL, app: CatalogApp, version: AltVersion, installed: InstalledApp?, willHandOff: (@MainActor (String?) -> Void)? = nil) async -> DispatchOutcome {
        guard let container = preferredContainer else {
            return .failed("未检测到 zContainer 或 LiveContainer，请先安装容器，或用分享发送")
        }
        return await dispatch(fileURL: fileURL, app: app, version: version, installed: installed, to: container, willHandOff: willHandOff)
    }

    func dispatch(fileURL: URL, app: CatalogApp, version: AltVersion, installed: InstalledApp?, to container: ContainerKind, willHandOff: (@MainActor (String?) -> Void)? = nil) async -> DispatchOutcome {
        // Install identity is the IPA's own bundle ID. The
        // source-declared ID is only a catalog key: some
        // sources (91Sign) declare placeholder IDs
        // (sb.store.*) that never match the package, and
        // handing the placeholder to the host made it reject
        // the install ("Zeus 发送的是 com.tfourj.Palladium，
        // 而不是 sb.store.…", Jonny 2026-12-20).
        let realBID = IPAInspector.inspect(fileURL)?.bundleIdentifier
        if app.app.bundleIdentifier == SelfUpdate.bundleID || realBID == SelfUpdate.bundleID {
            return await dispatchSelfUpdate(fileURL: fileURL, version: version.version, build: version.buildVersion, downloadURL: version.downloadURL, installed: installed, willHandOff: willHandOff)
        }
        let installBID = realBID ?? app.app.bundleIdentifier
        switch container {
        case .zContainer:
            if let outcome = await dispatchViaZeus(fileURL: fileURL, bundleID: installBID, name: app.app.name, installed: installed, realBundleID: realBID) {
                return outcome
            }
            return await dispatchViaLocalServer(fileURL: fileURL, container: .zContainer, realBundleID: realBID)
        case .liveContainer:
            return await dispatchViaLiveContainer(
                fileURL: fileURL,
                bundleID: installBID,
                version: version.version,
                downloadURL: version.downloadURL,
                realBundleID: realBID,
                willHandOff: willHandOff
            )
        }
    }

    /// Dispatch for link downloads (no catalog entry): identity comes from
    /// the IPA's own Info.plist. Without a bundle ID the Zeus path is
    /// skipped and the loopback deep link carries the install.
    func dispatchLink(fileURL: URL, bundleID: String?, name: String, installed: InstalledApp?, version: String? = nil, build: String? = nil, downloadURL: String? = nil, willHandOff: (@MainActor (String?) -> Void)? = nil) async -> DispatchOutcome {
        if bundleID == SelfUpdate.bundleID {
            return await dispatchSelfUpdate(fileURL: fileURL, version: version, build: build, downloadURL: downloadURL, installed: installed, willHandOff: willHandOff)
        }
        guard let container = preferredContainer else {
            return .failed("未检测到 zContainer 或 LiveContainer，请先安装容器，或用分享发送")
        }
        // APK payloads never reach a container (1.0.70):
        // DispatchCoordinator settles them as kept
        // downloads first. This guard fails closed if one
        // ever slips through, instead of handing an
        // Android package to an iOS install entry.
        if fileURL.pathExtension.lowercased() == "apk" {
            return .failed("APK 已改为仅下载，不再安装到容器")
        }
        switch container {
        case .zContainer:
            if let bundleID,
               let outcome = await dispatchViaZeus(fileURL: fileURL, bundleID: bundleID, name: name, installed: installed, realBundleID: bundleID) {
                return outcome
            }
            return await dispatchViaLocalServer(fileURL: fileURL, container: .zContainer, realBundleID: bundleID)
        case .liveContainer:
            return await dispatchViaLiveContainer(
                fileURL: fileURL,
                bundleID: bundleID ?? "link",
                version: version ?? "",
                downloadURL: downloadURL,
                realBundleID: bundleID,
                willHandOff: willHandOff
            )
        }
    }

    /// Self-update dispatch: SourceBox cannot replace its own running
    /// bundle, and the loopback file server would die with this process.
    /// zContainer carries it out via Zeus after terminating this guest;
    /// LiveContainer installs the staged IPA through its own install
    /// entry (the box reconciles on its next launch). Standalone there
    /// is no host to hand off to.
    func dispatchSelfUpdate(fileURL: URL, version: String?, build: String?, downloadURL: String? = nil, installed: InstalledApp?, willHandOff: (@MainActor (String?) -> Void)? = nil) async -> DispatchOutcome {
        #if SOURCEBOX_ADDON
        // One-tap plugin self-update (1.0.102): download the new
        // dylib into Tweaks/UIAddOns staging, sign it in-process
        // via LCUtils.signFilesWithURLs (the same signer the
        // module page import uses), then atomically replace
        // SourceBox.dylib. The loaded image keeps running; the
        // new one takes effect on LC restart. Any failure keeps
        // the old dylib untouched and says exactly where it broke.
        let url = URL(string: "https://raw.githubusercontent.com/Jonny-Zhou/Source/release/SourceBox.dylib")!
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard status == 200, data.count > 1_000_000 else {
                return .failed("插件更新下载失败：服务器返回 \(status)，请重试")
            }
            let fm = FileManager.default
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let addOns = docs
                .appending(path: "Tweaks", directoryHint: .isDirectory)
                .appending(path: "UIAddOns", directoryHint: .isDirectory)
            try fm.createDirectory(at: addOns, withIntermediateDirectories: true)
            let staging = addOns.appending(path: "SourceBox-new.dylib")
            try data.write(to: staging, options: [.atomic])
            // Sign the staging file with LC's own signer.
            guard let utilsClass = NSClassFromString("LCUtils") as? NSObject.Type,
                  utilsClass.responds(to: Selector(("signFilesWithURLs:completionHandler:"))) else {
                return .failed("新版插件已下载到 Tweaks/UIAddOns/SourceBox-new.dylib，但当前 LiveContainer 无签名接口：请在模块页 UIAddOns 删旧 SourceBox.dylib 后导入它，再重启 LiveContainer")
            }
            let signed: (Bool, String?) = await withCheckedContinuation { continuation in
                let block: @convention(block) (Bool, NSError?) -> Void = { success, error in
                    continuation.resume(returning: (success, error?.localizedDescription))
                }
                _ = utilsClass.perform(
                    Selector(("signFilesWithURLs:completionHandler:")),
                    with: [staging] as NSArray,
                    with: block
                )
            }
            guard signed.0 else {
                return .failed("插件签名失败：\(signed.1 ?? "未知错误")。新版已留在 Tweaks/UIAddOns/SourceBox-new.dylib，可在模块页手动导入")
            }
            let dest = addOns.appending(path: "SourceBox.dylib")
            if fm.fileExists(atPath: dest.path) {
                _ = try fm.replaceItemAt(dest, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: dest)
            }
            SelfUpdate.markPendingRestart(version: version ?? "")
            return .completed(message: "SourceBox_\(version ?? "") 更新完毕，需重启LC生效")
        } catch {
            return .failed("插件更新失败：\(error.localizedDescription)")
        }
        #else
        switch hostInfo.kind {
        case .zContainer:
            guard zeusGroupRoot() != nil else {
                return .failed("未能把更新交给 zContainer，请确认 zContainer 可打开后重试")
            }
            guard let outcome = await dispatchViaZeus(
                fileURL: fileURL,
                bundleID: SelfUpdate.bundleID,
                name: "盒子",
                installed: installed,
                selfUpdate: true,
                expectedVersion: version,
                expectedBuild: build
            ) else {
                return .failed("未能把更新交给 zContainer，请确认 zContainer 可打开后重试")
            }
            return outcome
        case .liveContainer:
            return await dispatchViaLiveContainer(
                fileURL: fileURL,
                bundleID: SelfUpdate.bundleID,
                version: version ?? "",
                downloadURL: downloadURL,
                realBundleID: SelfUpdate.bundleID,
                willHandOff: willHandOff
            )
        case .standalone:
            // Host detection can miss in odd guest setups; if a
            // container answers its scheme, hand off through the
            // same channel as a normal install instead of
            // failing silently-looking (1.0.98 button no-op).
            if let container = preferredContainer {
                switch container {
                case .liveContainer:
                    return await dispatchViaLiveContainer(
                        fileURL: fileURL,
                        bundleID: SelfUpdate.bundleID,
                        version: version ?? "",
                        downloadURL: downloadURL,
                        realBundleID: SelfUpdate.bundleID,
                        willHandOff: willHandOff
                    )
                case .zContainer:
                    if let outcome = await dispatchViaZeus(
                        fileURL: fileURL,
                        bundleID: SelfUpdate.bundleID,
                        name: "盒子",
                        installed: installed,
                        selfUpdate: true,
                        expectedVersion: version,
                        expectedBuild: build
                    ) { return outcome }
                }
            }
            return .failed("未检测到 LiveContainer 或 zContainer，请先打开容器后再点交给宿主更新，或用分享发送安装包")
        }
        #endif
    }

    // MARK: LiveContainer hand-off
    //
    // LC's real install entry is `<scheme>://install?url=<url>`:
    // the host UI downloads (http) or reads (file) the IPA and
    // runs its own install (patch + sign + replace prompt).
    //
    // LiveProcess mode (host UI is a separate process): the
    // install link reaches the host directly, but the guest
    // sandbox cannot write the host container (bookmarks cover
    // only the guest bundle/data/Tweaks), so 1.0.31's Inbox
    // staging failed there. Channels, in order:
    //   A. loopback — the host downloads the IPA from this
    //      process's local server (no re-download, no host
    //      write needed);
    //   B. the origin http(s) URL — the host downloads it
    //      itself;
    //   C. staging into host Documents/SourceBoxStaging +
    //      file install link (works when LC's "share private
    //      data with LiveProcess" grants the Documents
    //      bookmark).
    //
    // Classic mode (guest and host share one process): a guest
    // opening the install link only gets LC's "restart to
    // install" alert — the guest hook stops it — so the IPA is
    // staged in host Documents/SourceBoxStaging and the guest
    // switches to the host UI via
    // livecontainer-launch?bundle-name=ui for the file-import
    // pick. Documents/Inbox is never used: it is the system
    // delivery directory and file creation there fails.
    //
    // Every step lands in Downloads/install.log.

    #if SOURCEBOX_ADDON
    // MARK: Plugin host-model access (1.0.115)
    //
    // Upstream facts (LiveContainer main, read 2026-12-29):
    // - InstallAppNotification is received by LCTabView, which
    //   sets sharedModel.appRequest then sharedModel.selectedTab
    //   = "apps" DIRECTLY (never LCUITweakHelper.selectTab:), so
    //   the old selectTab swizzle guard could not intercept the
    //   jump and the old prewarm bounce (apps -> sourcebox on
    //   every tab appearance) made the SourceBox tab need 2-3
    //   taps. Both are deleted.
    // - SharedModel.selectedTab didSet posts
    //   LCUITabSelectionDidChange synchronously during the
    //   assignment, before SwiftUI re-renders the TabView. An
    //   observer armed only for the install post can therefore
    //   set the selection back to "sourcebox" in the same
    //   synchronous stack — the App page never renders (no
    //   flash, not a jump-and-return).
    // - LCAppListViewController consumes appRequest in update()
    //   and viewDidAppear via handleAppRequest(); we also call
    //   it directly after posting so consumption does not wait
    //   for an App-page appearance.
    // - Uninstall: LCUITweakHelper.removeApp is a Swift static
    //   with no internal callers and is dead-stripped in the
    //   host build Jonny runs (dlsym misses, list lags until
    //   restart). The host's own uninstall mutates
    //   SharedModel.apps/hiddenApps directly; we do the same
    //   via DataManager.shared.model accessors resolved by
    //   scanning the host framework's symbol table (mangled
    //   names found by substring, never guessed whole).

    private var tabGuardObserver: NSObjectProtocol?
    private var tabGuardArmed = false

    static func addonLog(_ line: String) {
        let url = SourceBoxPaths.base.appending(path: "addon.log", directoryHint: .notDirectory)
        let text = "\(Date()) \(line)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: url, options: [.atomic])
        }
    }

    /// Arm the synchronous tab-selection guard for one install
    /// post. Returns false only if the host helper is missing,
    /// in which case the caller must not post (fail-closed:
    /// an unguarded post jumps to the App page and stays).
    func armInstallTabGuard() -> Bool {
        guard let helper = NSClassFromString("LCUITweakHelper") as? NSObject.Type,
              helper.responds(to: Selector(("selectTab:"))) else { return false }
        if tabGuardObserver == nil {
            tabGuardObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name("LCUITabSelectionDidChangeNotification"),
                object: nil, queue: nil
            ) { [weak self] notification in
                guard let self, self.tabGuardArmed,
                      (notification.object as? String) == "apps" else { return }
                // Synchronous bounce inside selectedTab's didSet,
                // before SwiftUI commits the TabView selection.
                _ = helper.perform(Selector(("selectTab:")), with: "sourcebox")
                Self.addonLog("install tab guard: bounced apps -> sourcebox synchronously")
            }
        }
        tabGuardArmed = true
        return true
    }

    func disarmInstallTabGuard(after seconds: Double = 2) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            self.tabGuardArmed = false
        }
    }

    private nonisolated(unsafe) static var hostSymbolNames: [String]?
    private static let hostSymbolLock = NSLock()

    /// Exported Swift symbol names of the host framework,
    /// parsed from its Mach-O symbol table (bounded, fail-nil).
    nonisolated static func hostSymbols() -> [String]? {
        hostSymbolLock.lock()
        defer { hostSymbolLock.unlock() }
        if let hostSymbolNames { return hostSymbolNames }
        let path = Bundle.main.bundleURL
            .appending(path: "Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI")
        guard let data = try? Data(contentsOf: path), data.count > 64 else { return nil }
        func u32be(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian }
        }
        func u32le(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian }
        }
        var slice = 0
        if u32be(0) == 0xCAFEBABE {
            // Fat binary: find the arm64 slice.
            guard let count = u32be(4), count < 16 else { return nil }
            var found: Int?
            for i in 0..<Int(count) {
                let entry = 8 + i * 20
                if u32be(entry) == 0x0100000C, let offset = u32be(entry + 8) {
                    found = Int(offset)
                    break
                }
            }
            guard let found else { return nil }
            slice = found
        }
        guard u32le(slice) == 0xFEEDFACF, let ncmds = u32le(slice + 16), ncmds < 256 else { return nil }
        var command = slice + 32
        var symtab: (symoff: Int, nsyms: Int, stroff: Int, strsize: Int)?
        for _ in 0..<Int(ncmds) {
            guard let cmd = u32le(command), let cmdsize = u32le(command + 4),
                  cmdsize >= 8, command + Int(cmdsize) <= data.count else { return nil }
            if cmd == 0x2 { // LC_SYMTAB
                guard let symoff = u32le(command + 8), let nsyms = u32le(command + 12),
                      let stroff = u32le(command + 16), let strsize = u32le(command + 20) else { return nil }
                symtab = (slice + Int(symoff), Int(nsyms), slice + Int(stroff), Int(strsize))
            }
            command += Int(cmdsize)
        }
        guard let symtab, symtab.nsyms < 200_000,
              symtab.symoff + symtab.nsyms * 16 <= data.count,
              symtab.stroff + symtab.strsize <= data.count else { return nil }
        var names: [String] = []
        for i in 0..<symtab.nsyms {
            let entry = symtab.symoff + i * 16
            guard let strx = u32le(entry), strx > 0, Int(strx) < symtab.strsize else { continue }
            let start = symtab.stroff + Int(strx)
            let limit = min(symtab.stroff + symtab.strsize, start + 512)
            var end = start
            while end < limit, data[end] != 0 { end += 1 }
            guard end > start,
                  let name = String(bytes: data[start..<end], encoding: .utf8),
                  name.hasPrefix("_$s20LiveContainerSwiftUI") else { continue }
            names.append(String(name.dropFirst()))
        }
        hostSymbolNames = names
        return names
    }

    /// Resolve a host Swift symbol by mangled-name substring +
    /// exact suffix (getter "vg", setter "vs", function "yyF"…).
    nonisolated static func hostFunction(containing needle: String, suffix: String) -> UnsafeMutableRawPointer? {
        guard let names = hostSymbols(),
              let name = names.first(where: { $0.contains(needle) && $0.hasSuffix(suffix) })
        else { return nil }
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }

    /// DataManager.shared.model (the host SharedModel instance).
    nonisolated static func hostSharedModel() -> AnyObject? {
        typealias SharedFn = @convention(swift) () -> AnyObject
        typealias ModelFn = @convention(swift) (AnyObject) -> AnyObject
        guard let sharedSym = hostFunction(containing: "11DataManagerC6shared", suffix: "vgZ"),
              let modelSym = hostFunction(containing: "11DataManagerC5model", suffix: "vg")
        else { return nil }
        let shared = unsafeBitCast(sharedSym, to: SharedFn.self)()
        return unsafeBitCast(modelSym, to: ModelFn.self)(shared)
    }

    /// Remove a model from SharedModel.apps/hiddenApps exactly
    /// like the host's own uninstall, then refreshAppIndexes
    /// (posts LCUIAppListDidChange). False when any accessor is
    /// missing — caller keeps the restart-prompt fallback.
    nonisolated static func hostRemoveFromAppLists(_ model: AnyObject) -> Bool {
        guard let shared = hostSharedModel() else { return false }
        typealias GetFn = @convention(swift) (AnyObject) -> [AnyObject]
        typealias SetFn = @convention(swift) ([AnyObject], AnyObject) -> Void
        var ok = true
        for property in ["4apps", "10hiddenApps"] {
            guard let getSym = hostFunction(containing: "11SharedModelC\(property)", suffix: "vg"),
                  let setSym = hostFunction(containing: "11SharedModelC\(property)", suffix: "vs")
            else { ok = false; continue }
            let current = unsafeBitCast(getSym, to: GetFn.self)(shared)
            let filtered = current.filter { $0 !== model }
            if filtered.count != current.count {
                unsafeBitCast(setSym, to: SetFn.self)(filtered, shared)
            }
        }
        if let refreshSym = hostFunction(containing: "11SharedModelC17refreshAppIndexes", suffix: "yyF") {
            typealias RefreshFn = @convention(swift) (AnyObject) -> Void
            unsafeBitCast(refreshSym, to: RefreshFn.self)(shared)
        }
        return ok
    }

    /// Call LCAppListViewController.handleAppRequest() directly
    /// so a posted install request is consumed without waiting
    /// for the App page to appear. Returns a log fragment.
    func hostConsumeAppRequest() -> String {
        var stack: [UIViewController] = []
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if let root = window.rootViewController { stack.append(root) }
            }
        }
        var seen = Set<ObjectIdentifier>()
        var target: UIViewController?
        var steps = 0
        while let vc = stack.popLast(), steps < 500 {
            steps += 1
            guard seen.insert(ObjectIdentifier(vc)).inserted else { continue }
            if String(describing: type(of: vc)) == "LCAppListViewController" {
                target = vc
                break
            }
            stack.append(contentsOf: vc.children)
            if let presented = vc.presentedViewController { stack.append(presented) }
        }
        guard let target else { return "appListVC=missing" }
        let inWindow = target.navigationController?.viewIfLoaded?.window != nil
            || target.viewIfLoaded?.window != nil
        guard let sym = Self.hostFunction(
            containing: "23LCAppListViewControllerC16handleAppRequest", suffix: "yyF")
        else { return "appListVC=found inWindow=\(inWindow) handleSymbol=missing" }
        typealias HandleFn = @convention(swift) (AnyObject) -> Void
        unsafeBitCast(sym, to: HandleFn.self)(target)
        return "appListVC=found inWindow=\(inWindow) handleAppRequest=called"
    }
    #endif

    private func dispatchViaLiveContainer(fileURL: URL, bundleID: String, version: String, downloadURL: String?, realBundleID: String?, willHandOff: (@MainActor (String?) -> Void)?) async -> DispatchOutcome {
        let host = hostInfo
        let log = InstallLog()
        log.add("LC hand-off \(host.identityLine) bid=\(bundleID) version=\(version) mode=\(host.isLiveProcess ? "liveprocess" : "classic") scheme=\(host.scheme) hostHome=\(host.hostHome?.path ?? "nil")")
        // LC channels only inside LC (or standalone external
        // hand-off); inside ZC never call LC (1.0.115).
        guard host.containerKnown, host.kind != .zContainer else {
            log.add("blocked: LC channel called from \(host.identityLine)")
            log.write()
            return .failed("当前容器未识别或与安装通道不一致，已停止安装")
        }
        if let problem = verifyIPAForDispatch(fileURL: fileURL, expectedBundleID: bundleID) {
            log.add("verify failed: \(problem)")
            log.write()
            return .failed(problem)
        }
        log.add("verify ok")
        #if SOURCEBOX_ADDON
        // Plugin form (1.0.115): post InstallAppNotification
        // with the synchronous tab guard armed. LCTabView sets
        // appRequest + selectedTab="apps" directly; the guard
        // observer bounces the selection back to "sourcebox"
        // inside selectedTab's didSet, before SwiftUI renders
        // the App page — install stays on the SourceBox tab
        // with no flash and no stay on the App page. Then
        // handleAppRequest() is called directly so the request
        // is consumed without an App-page appearance. No
        // prewarm bounce, no selectTab swizzle (both deleted:
        // prewarm caused the 2-3 tap tab entry, the swizzle
        // never intercepted the direct assignment).
        let alreadyVisible = (Self.addOnReflectedApps() ?? [])
            .contains { $0.bundleIdentifier == bundleID }
        Self.addOnClearUninstalled(bundleID)
        guard armInstallTabGuard() else {
            log.add("addon install blocked: tab guard unavailable (host helper missing)")
            log.write()
            return .failed("当前 LiveContainer 缺少标签接口，已停止安装")
        }
        NotificationCenter.default.post(
            name: Notification.Name("InstallAppNotification"),
            object: ["url": fileURL]
        )
        let consume = hostConsumeAppRequest()
        disarmInstallTabGuard()
        log.add("addon InstallAppNotification posted alreadyVisible=\(alreadyVisible) tabGuard=armed \(consume)")
        log.write()
        Self.addonLog("install posted bid=\(bundleID) \(host.identityLine) \(consume)")
        return .handedToHost(container: .liveContainer, classicHostUI: false, stagedFileName: nil, realBundleID: realBundleID)
        #endif
        guard host.kind == .liveContainer, let hostHome = host.hostHome else {
            // Standalone box: no host home; the loopback deep
            // link carries the install as before.
            log.add("no host home -> local server fallback")
            log.write()
            return await dispatchViaLocalServer(fileURL: fileURL, container: .liveContainer, realBundleID: realBundleID)
        }

        if host.isLiveProcess {
            // Channel A: loopback.
            if let outcome = await openHostInstallLink(fileURL: fileURL, host: host, log: log, realBundleID: realBundleID) {
                log.write()
                return outcome
            }
            // Channel B: origin URL.
            if let downloadURL, let origin = URL(string: downloadURL),
               origin.scheme == "http" || origin.scheme == "https" {
                log.add("channel B origin \(origin.scheme ?? "")://\(origin.host ?? "")")
                if let outcome = await openInstallLink(urlString: downloadURL, host: host, log: log, realBundleID: realBundleID) {
                    log.write()
                    return outcome
                }
            } else {
                log.add("channel B skipped: no http(s) origin URL")
            }
            // Channel C: staging + file link.
            if let staged = stageIPAForHost(fileURL: fileURL, bundleID: bundleID, version: version, hostHome: hostHome) {
                log.add("channel C staged \(staged.fileName)")
                if let outcome = await openInstallLink(urlString: staged.url.absoluteString, host: host, log: log, realBundleID: realBundleID) {
                    log.write()
                    return outcome
                }
            } else {
                log.add("channel C staging failed (sandbox?)")
            }
            log.write()
            // Every channel ends at a host-link open; when
            // none landed the hand-off defers to the next
            // foreground instead of failing outright (the
            // coordinator caps active-state retries).
            return .deferred(message: Self.deferredMessage, zeusRequestID: nil, realBundleID: realBundleID)
        }

        // Classic: stage, persist the waiting state, then
        // switch to the host UI (the switch may terminate this
        // guest).
        guard let staged = stageIPAForHost(fileURL: fileURL, bundleID: bundleID, version: version, hostHome: hostHome) else {
            log.add("classic staging failed")
            log.write()
            return .failed("未能把安装包交给 LiveContainer，请重试")
        }
        log.add("classic staged \(staged.fileName)")
        willHandOff?(staged.fileName)
        var components = URLComponents()
        components.scheme = host.scheme
        components.host = "livecontainer-launch"
        components.queryItems = [URLQueryItem(name: "bundle-name", value: "ui")]
        guard let url = components.url else {
            log.add("classic switch link build failed")
            log.write()
            return .failed("安装链接生成失败")
        }
        let opened = await UIApplication.shared.open(url)
        log.add("classic switch open=\(opened)")
        log.write()
        // The staged IPA persists (24h sweep), so a failed
        // switch defers: the foreground retry re-opens the
        // switch link against the same staged file.
        return opened
            ? .handedToHost(container: .liveContainer, classicHostUI: true, stagedFileName: staged.fileName, realBundleID: realBundleID)
            : .deferred(message: Self.deferredMessage, zeusRequestID: nil, realBundleID: realBundleID)
    }

    /// Opens `<scheme>://install?url=<urlString>` on the host.
    /// Presented box UI is dismissed first and the open is
    /// delayed ~400ms so the host's install confirmation is
    /// not swallowed by a still-presenting sheet
    /// (LCUpdateChecker's HandToLCInstall does the same).
    /// Returns nil when the link could not be built or opened,
    /// so the caller can fall to the next channel.
    private func openInstallLink(urlString: String, host: HostInfo, log: InstallLog, realBundleID: String?) async -> DispatchOutcome? {
        guard appIsActive else {
            log.add("install link skipped: app not active")
            return nil
        }
        var components = URLComponents()
        components.scheme = host.scheme
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: urlString)]
        guard let url = components.url else {
            log.add("install link build failed")
            return nil
        }
        dismissPresentedUI()
        try? await Task.sleep(for: .milliseconds(400))
        let opened = await UIApplication.shared.open(url)
        log.add("install link open=\(opened)")
        guard opened else { return nil }
        return .handedToHost(container: .liveContainer, classicHostUI: false, stagedFileName: nil, realBundleID: realBundleID)
    }

    /// LiveProcess channel A: serve the downloaded IPA on
    /// loopback and point the host install entry at it. The
    /// server stays up until the host fetched the file or the
    /// timeout passes; completion is still confirmed by
    /// polling the installed version.
    private func openHostInstallLink(fileURL: URL, host: HostInfo, log: InstallLog, realBundleID: String?) async -> DispatchOutcome? {
        let server = LocalFileServer(fileURL: fileURL)
        localServer = server
        do {
            let port = try await server.start()
            log.add("channel A loopback port=\(port)")
            guard let outcome = await openInstallLink(urlString: "http://127.0.0.1:\(port)/app.ipa", host: host, log: log, realBundleID: realBundleID) else {
                server.stop()
                if localServer === server { localServer = nil }
                return nil
            }
            Task { @MainActor in
                await server.waitUntilServedOrTimeout(seconds: 300)
                server.stop()
                if self.localServer === server { self.localServer = nil }
            }
            return outcome
        } catch {
            log.add("channel A server start failed: \(error.localizedDescription)")
            if localServer === server { localServer = nil }
            return nil
        }
    }

    /// Dismisses anything the box is presenting so the host's
    /// install confirmation lands on a clean scene.
    private func dismissPresentedUI() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for window in scene.windows where window.isKeyWindow {
                window.rootViewController?.dismiss(animated: false)
            }
        }
    }

    /// Copies the IPA into the host's Documents/SourceBoxStaging
    /// under a stable, recognizable name. LC's file import reads
    /// it from there. Documents/Inbox is NOT used: it is the
    /// system delivery directory — apps may read and delete
    /// there but creating files fails (LCUpdateChecker hit this
    /// in production; 1.0.31's Inbox staging is the prime
    /// suspect for the friend's install failures). Staged files
    /// are kept 24h (LC's install confirmation may sit
    /// unanswered; deleting early breaks the install), then
    /// swept on the next dispatch.
    private func stageIPAForHost(fileURL: URL, bundleID: String, version: String, hostHome: URL) -> (url: URL, fileName: String)? {
        let fm = FileManager.default
        let stagingDir = hostHome
            .appending(path: "Documents", directoryHint: .isDirectory)
            .appending(path: "SourceBoxStaging", directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            sweepStagedIPAs(in: stagingDir)
            let rawName = version.isEmpty ? "\(bundleID).ipa" : "\(bundleID)-\(version).ipa"
            let fileName = String(rawName.map { ch -> Character in
                (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_") ? ch : "-"
            })
            let staging = stagingDir.appending(path: ".sourcebox-staging-\(UUID().uuidString).ipa", directoryHint: .notDirectory)
            try fm.copyItem(at: fileURL, to: staging)
            let sourceSize = (try fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value
            let stagedSize = (try fm.attributesOfItem(atPath: staging.path)[.size] as? NSNumber)?.int64Value
            guard let sourceSize, sourceSize == stagedSize, sourceSize > 0 else {
                try? fm.removeItem(at: staging)
                return nil
            }
            let final = stagingDir.appending(path: fileName, directoryHint: .notDirectory)
            try? fm.removeItem(at: final)
            try fm.moveItem(at: staging, to: final)
            return (final, fileName)
        } catch {
            return nil
        }
    }

    /// Deletes staged IPAs older than 24h. Bounded and
    /// best-effort: a failed sweep never blocks dispatch.
    private func sweepStagedIPAs(in dir: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for entry in entries.prefix(200) where entry.pathExtension == "ipa" {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            if let modified, modified < cutoff {
                try? fm.removeItem(at: entry)
            }
        }
    }

    /// Pre-dispatch package check (LCUpdateChecker's
    /// finishWithFile discipline): ZIP header and sane size.
    /// Bundle-ID mismatch no longer fails the install: the
    /// IPA's own CFBundleIdentifier is the install identity
    /// and source-declared IDs may be placeholders
    /// (sb.store.*) that never match the package. The one
    /// strict case left is self-update, where the package
    /// must really be the box. Returns a failure message, or
    /// nil when the package checks out.
    private func verifyIPAForDispatch(fileURL: URL, expectedBundleID: String) -> String? {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 10_240 else { return "安装包不完整，请重新下载" }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return "安装包读取失败，请重新下载" }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 4)) ?? nil
        guard let header, header.count == 4,
              header[0] == 0x50, header[1] == 0x4B, header[2] == 0x03, header[3] == 0x04 else {
            return "安装包损坏（不是有效的 IPA），请重新下载"
        }
        if expectedBundleID == SelfUpdate.bundleID,
           let info = IPAInspector.inspect(fileURL),
           let actual = info.bundleIdentifier, actual != expectedBundleID {
            return "安装包与目标软件不一致，已取消安装"
        }
        return nil
    }

    private func dispatchViaZeus(fileURL: URL, bundleID: String, name: String, installed: InstalledApp?, selfUpdate: Bool = false, expectedVersion: String? = nil, expectedBuild: String? = nil, realBundleID: String? = nil) async -> DispatchOutcome? {
        // Zeus is ZC's channel only: never from the plugin form,
        // never from inside LC, never when the container is
        // unknown (1.0.115, Jonny: 在 LC 里别调用 ZC 的).
        guard SourceBoxForm.current == .software,
              hostInfo.containerKnown, hostInfo.kind != .liveContainer,
              let root = zeusGroupRoot() else { return nil }
        let fm = FileManager.default
        let requestID = UUID()
        let requestsRoot = root
            .appending(path: "Zeus", directoryHint: .isDirectory)
            .appending(path: "Requests", directoryHint: .isDirectory)
        let staging = requestsRoot.appending(path: ".staging-" + requestID.uuidString, directoryHint: .isDirectory)
        let final = requestsRoot.appending(path: requestID.uuidString, directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let payload = staging.appending(path: "app.ipa", directoryHint: .notDirectory)
            try fm.copyItem(at: fileURL, to: payload)
            let attrs = try fm.attributesOfItem(atPath: payload.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let hash = try sha256(of: payload)
            let request = ZeusRequestPayload(
                format: 1,
                id: requestID.uuidString,
                kind: "app",
                createdAt: Date(),
                payload: "app.ipa",
                bundleIdentifier: bundleID,
                name: String(name.prefix(512)),
                replacesFolder: installed?.folder,
                size: size,
                sha256: hash,
                silent: true,
                terminateRunning: true,
                selfUpdate: selfUpdate ? true : nil,
                requesterBundleIdentifier: selfUpdate ? SelfUpdate.bundleID : nil,
                relaunchAfterInstall: selfUpdate ? true : nil,
                expectedVersion: selfUpdate ? expectedVersion : nil,
                expectedBuild: selfUpdate ? expectedBuild : nil
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(request)
            try data.write(to: staging.appending(path: "request.json", directoryHint: .notDirectory), options: [.atomic])
            try fm.moveItem(at: staging, to: final)
        } catch {
            try? fm.removeItem(at: staging)
            return nil
        }
        // The request is durably written. Opening the host
        // link from the background cannot succeed, so a
        // background completion defers: the coordinator
        // re-opens this same request on foreground.
        guard appIsActive, let url = URL(string: "zcontainer://zeus-request?id=\(requestID.uuidString)") else {
            return .deferred(message: Self.deferredMessage, zeusRequestID: requestID, realBundleID: realBundleID ?? bundleID)
        }
        let opened = await UIApplication.shared.open(url)
        return opened
            ? .sentToZeus(requestID: requestID, realBundleID: realBundleID ?? bundleID)
            : .deferred(message: Self.deferredMessage, zeusRequestID: requestID, realBundleID: realBundleID ?? bundleID)
    }

    // MARK: Host device info (UDID auto-fetch)
    //
    // Protocol with the zContainer host (ZC .9):
    // - Host maintains `zContainer/DeviceInfo.json` in the Zeus group:
    //   {"udid": "<device UDID>", "updatedAt": "<ISO8601>"} — written when
    //   pairing info is known and refreshed on change.
    // - SourceBox can also send a Zeus request with kind "device-info"
    //   (no payload file); the host rewrites DeviceInfo.json and drops a
    //   Result. SourceBox polls the file briefly after sending.

    private struct DeviceInfoPayload: Decodable {
        var udid: String?
        var UDID: String?
        var deviceUDID: String?
    }

    /// UDID the host has published into the shared group, if any.
    func hostDeviceUDID() -> String? {
        guard let root = zeusGroupRoot() else { return nil }
        let url = root
            .appending(path: "zContainer", directoryHint: .isDirectory)
            .appending(path: "DeviceInfo.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: url), data.count <= 64 * 1024,
              let payload = try? JSONDecoder().decode(DeviceInfoPayload.self, from: data) else { return nil }
        let value = payload.udid ?? payload.UDID ?? payload.deviceUDID
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    /// Outcome of a host UDID request, typed so the UI can say the right
    /// thing: hosts before 2.0.0.9 don't know the device-info request
    /// kind and answer "无法读取 Zeus 发送的内容" — that is an upgrade
    /// prompt, not a pairing problem.
    enum HostUDIDResult {
        case found(String)
        case hostTooOld(hostVersion: String?)
        case unavailable
    }

    /// The host version from zContainer/Apps.json (nil when unreadable).
    func hostVersion() -> String? {
        guard let root = zeusGroupRoot() else { return nil }
        let url = root
            .appending(path: "zContainer", directoryHint: .isDirectory)
            .appending(path: "Apps.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: url), data.count <= 1024 * 1024,
              let manifest = try? JSONDecoder().decode(ZeusManifest.self, from: data) else { return nil }
        return manifest.hostVersion
    }

    /// Whether the host predates the device-info channel (2.0.0.9).
    /// Unknown versions are treated as current — the request result
    /// decides then.
    func hostPredatesDeviceInfo() -> Bool {
        guard let version = hostVersion() else { return false }
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        let required = [2, 0, 0, 9]
        for i in 0..<max(parts.count, required.count) {
            let have = i < parts.count ? parts[i] : 0
            let need = i < required.count ? required[i] : 0
            if have != need { return have < need }
        }
        return false
    }

    /// Asks the host for the device UDID: returns the published value when
    /// present, otherwise sends a device-info Zeus request and polls.
    func requestHostDeviceUDID() async -> HostUDIDResult {
        if let existing = hostDeviceUDID() { return .found(existing) }
        if hostPredatesDeviceInfo() {
            return .hostTooOld(hostVersion: hostVersion())
        }
        guard let root = zeusGroupRoot() else { return .unavailable }
        let fm = FileManager.default
        let requestID = UUID()
        let requestsRoot = root
            .appending(path: "Zeus", directoryHint: .isDirectory)
            .appending(path: "Requests", directoryHint: .isDirectory)
        let staging = requestsRoot.appending(path: ".staging-" + requestID.uuidString, directoryHint: .isDirectory)
        let final = requestsRoot.appending(path: requestID.uuidString, directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let request = ZeusRequestPayload(
                format: 1,
                id: requestID.uuidString,
                kind: "device-info",
                createdAt: Date(),
                payload: "",
                bundleIdentifier: nil,
                name: nil,
                replacesFolder: nil,
                size: nil,
                sha256: nil,
                silent: true,
                terminateRunning: false
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(request).write(
                to: staging.appending(path: "request.json", directoryHint: .notDirectory),
                options: [.atomic]
            )
            try fm.moveItem(at: staging, to: final)
        } catch {
            try? fm.removeItem(at: staging)
            return .unavailable
        }
        if let url = URL(string: "zcontainer://zeus-request?id=\(requestID.uuidString)") {
            _ = await UIApplication.shared.open(url)
        }
        for _ in 0..<12 {
            try? await Task.sleep(for: .seconds(1))
            if let udid = hostDeviceUDID() { return .found(udid) }
            // A failed result with no DeviceInfo.json means the host
            // couldn't answer: an unreadable failure is the pre-.9
            // unknown-kind rejection; anything else is pairing state.
            if let result = zeusResult(requestID: requestID),
               !result.succeeded, result.outcome != "completed" {
                if hostPredatesDeviceInfo() {
                    return .hostTooOld(hostVersion: hostVersion())
                }
                return .unavailable
            }
        }
        return hostPredatesDeviceInfo() ? .hostTooOld(hostVersion: hostVersion()) : .unavailable
    }

    /// Whether this process may open host links right now.
    /// `UIApplication.open` from the background always
    /// fails, so hand-offs attempted there defer instead
    /// of failing (background downloads complete while
    /// the box is minimized inside the container).
    var appIsActive: Bool {
        UIApplication.shared.applicationState == .active
    }

    /// Message shown while a hand-off waits for the box to
    /// return to the foreground.
    static let deferredMessage = "已下载，回到盒子后继续安装"

    /// Whether a Zeus request directory is still waiting
    /// for the host (written but the open never landed).
    func zeusRequestPending(requestID: UUID) -> Bool {
        guard let root = zeusGroupRoot() else { return false }
        let dir = root
            .appending(path: "Zeus", directoryHint: .isDirectory)
            .appending(path: "Requests", directoryHint: .isDirectory)
            .appending(path: requestID.uuidString, directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Re-opens the host link for an already-written Zeus
    /// request (foreground retry of a deferred hand-off).
    func reopenZeusRequest(requestID: UUID) async -> Bool {
        guard appIsActive, let url = URL(string: "zcontainer://zeus-request?id=\(requestID.uuidString)") else { return false }
        return await UIApplication.shared.open(url)
    }

    func zeusResult(requestID: UUID) -> ZeusResultPayload? {
        guard let root = zeusGroupRoot() else { return nil }
        let url = root
            .appending(path: "zContainer", directoryHint: .isDirectory)
            .appending(path: "Results", directoryHint: .isDirectory)
            .appending(path: requestID.uuidString, directoryHint: .notDirectory)
            .appendingPathExtension("json")
        guard let data = try? Data(contentsOf: url), data.count <= 64 * 1024 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ZeusResultPayload.self, from: data)
    }

    // MARK: Open / uninstall installed apps

    enum UninstallOutcome: Equatable {
        case removed
        /// Bundle+data deleted on disk, but the host's in-memory
        /// list could not be unregistered (removeApp symbol
        /// dead-stripped upstream); restart host to clear it.
        case removedNeedsRestart(String)
        /// The host took the request but no result landed inside
        /// the poll window; the installed rescan settles it.
        case sentToHost
        case failed(String)
    }

    /// Opens an installed guest through the host's launch link
    /// (`<scheme>://livecontainer-launch?bundle-name=<folder>`),
    /// the same link Home Screen shortcuts use. The folder is
    /// the host's relative bundle path (manifest/scan value,
    /// ".app" suffix included).
    /// 1.0.77: open result carries the real reason instead of a
    /// bare Bool — the old 「无法打开该应用」 hid whether the
    /// folder was unknown, the host link was unopenable, or the
    /// host refused. A successful hand-off is `.sent`: if the
    /// host then needs Face ID for a strictly-hidden guest, that
    /// verification happens host-side and is not a box failure.
    enum OpenOutcome: Equatable {
        case sent
        case failed(String)
    }

    func openInstalledApp(_ app: InstalledApp) async -> OpenOutcome {
        // 1.0.80: no folder is not a failure. Hidden/locked
        // guests are withheld from the host manifest by bundle
        // ID only (no folder), and a standalone box has no
        // guest scan to fill it in — the old guard failed here
        // and the request never reached the host (Jonny,
        // 2026-12-24, 秀人岛). Send bundle-id + source and let
        // the host resolve it (Face ID host-side).
        let folder = app.folder.flatMap { $0.isEmpty ? nil : $0 }
        // 1.0.115: the launch link only ever targets the
        // container this process is in — in LC never
        // zcontainer://, in ZC never livecontainer:// —
        // whatever origin the scan record carries. Standalone
        // known hands off to the record's container externally;
        // unknown container fails closed.
        let host = hostInfo
        guard host.containerKnown else {
            return .failed("当前容器未识别，已停止打开")
        }
        let scheme: String
        let hostName: String
        switch host.kind {
        case .zContainer:
            scheme = ContainerKind.zContainer.scheme; hostName = "zContainer"
        case .liveContainer:
            scheme = host.scheme; hostName = "LiveContainer"
        case .standalone:
            switch app.origin {
            case .zContainer:
                scheme = ContainerKind.zContainer.scheme; hostName = "zContainer"
            case .liveContainer:
                scheme = ContainerKind.liveContainer.scheme; hostName = "LiveContainer"
            case .record:
                guard let kind = preferredContainer else {
                    return .failed("未检测到 zContainer 或 LiveContainer")
                }
                scheme = kind.scheme; hostName = kind.displayName
            }
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "livecontainer-launch"
        // bundle-name stays the launch key (shortcut-compatible);
        // bundle-id + source let the host identify the guest
        // (e.g. strictly-hidden → Face ID) even if the folder
        // was renamed. Extra query items are ignored by hosts
        // that don't know them.
        components.queryItems = (folder.map {
            [URLQueryItem(name: "bundle-name", value: $0)]
        } ?? []) + [
            URLQueryItem(name: "bundle-id", value: app.bundleIdentifier),
            URLQueryItem(name: "source", value: "sourcebox"),
        ]
        guard let url = components.url else {
            logOpen(app, result: "bad-url scheme=\(scheme)")
            return .failed("打开链接生成失败，请重试")
        }
        guard UIApplication.shared.canOpenURL(url) else {
            logOpen(app, result: "cannot-open scheme=\(scheme)")
            return .failed("无法打开 \(hostName)，请确认 \(hostName) 可正常打开后重试")
        }
        let opened = await UIApplication.shared.open(url)
        let fallback = folder == nil ? " no-folder-fallback" : ""
        logOpen(app, result: (opened ? "sent scheme=\(scheme)" : "open-refused scheme=\(scheme)") + fallback)
        return opened
            ? .sent
            : .failed("\(hostName) 未接受打开请求，请确认 \(hostName) 可正常打开后重试")
    }

    private func logOpen(_ app: InstalledApp, result: String) {
        let dir = SourceBoxPaths.downloads
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "engine.log", directoryHint: .notDirectory)
        let line = "\(ISO8601DateFormatter().string(from: Date())) [open] \(app.bundleIdentifier) folder=\(app.folder ?? "-") \(result)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: file, options: [.atomic])
        }
    }

    /// Uninstalls an installed guest, bundle and data.
    /// - zContainer: a Zeus "uninstall" request. The host
    ///   terminates any running window, deletes bundle +
    ///   containers + keychain, and answers with a Result.
    ///   Hosts without the kind answer failed, surfaced as an
    ///   update prompt.
    /// - LiveContainer (no Zeus channel): the box is the
    ///   foreground guest, so the target cannot be running;
    ///   delete the bundle folder and its data containers
    ///   (LCAppInfo.plist LCContainers), mirroring the host's
    ///   own uninstall minus keychain cleanup, which needs
    ///   the host process.
    func uninstallInstalledApp(_ app: InstalledApp) async -> UninstallOutcome {
        #if SOURCEBOX_ADDON
        return uninstallViaHostModel(app)
        #endif
        // Software form (1.0.115): uninstall only via the
        // current container's channel — ZC guest via Zeus true
        // uninstall, LC guest never via Zeus (private
        // Applications is unreachable in LiveProcess; the menu
        // hides the entry on LC), standalone/unknown fail
        // closed instead of trying either container.
        switch hostInfo.kind {
        case .zContainer:
            return await uninstallViaZeus(app)
        case .liveContainer:
            return .failed("请在 LiveContainer 的 App 页长按应用卸载")
        case .standalone:
            return .failed(hostInfo.containerKnown
                ? "独立运行的 SourceBox 不能卸载容器内的应用"
                : "当前容器未识别，已停止卸载")
        }
    }

    #if SOURCEBOX_ADDON
    /// Plugin true uninstall (1.0.102), replicating the host's
    /// own App-page uninstall (LCAppActions.uninstall upstream):
    /// delete the bundle at appInfo.bundlePath(), then unregister
    /// the model via LCUITweakHelper.removeApp — the step whose
    /// absence left LC's in-memory list stale and broke
    /// reinstall in 1.0.99. removeApp is a Swift static (not
    /// @objc), so it is resolved by mangled symbol with dlsym
    /// and a missing symbol fails closed BEFORE anything is
    /// deleted. Data containers + keychain go too, matching
    /// the confirmation dialog's promise.
    private func uninstallViaHostModel(_ app: InstalledApp) -> UninstallOutcome {
        func kvcString(_ object: AnyObject, _ keyPath: String) -> String? {
            var current: AnyObject = object
            for key in keyPath.split(separator: ".").map(String.init) {
                guard current.responds(to: Selector((key))),
                      let next = current.value(forKey: key) as AnyObject? else { return nil }
                current = next
            }
            return current as? String
        }
        let models = Self.addOnHostModels()
        guard let model = models.first(where: {
            kvcString($0, "appInfo.bundleIdentifier") == app.bundleIdentifier
                || kvcString($0, "bundleIdentifier") == app.bundleIdentifier
        }) else {
            return .failed("未在 LiveContainer 应用列表中找到该应用，请下拉刷新后重试")
        }
        if (model.value(forKey: "isAppRunning") as? Bool) == true {
            return .failed("该应用正在运行，请先关闭后再卸载")
        }
        guard let bundlePath = kvcString(model, "appInfo.bundlePath"), !bundlePath.isEmpty else {
            return .failed("找不到该应用的安装位置，无法卸载")
        }
        // Fail-closed identity check before deleting anything.
        let bundle = URL(fileURLWithPath: bundlePath)
        let infoURL = bundle.appending(path: "Info.plist", directoryHint: .notDirectory)
        guard let infoData = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == app.bundleIdentifier else {
            return .failed("找不到该应用的安装位置，无法卸载")
        }
        // Resolve the unregister symbol. Upstream
        // LCAppManagement.swift: removeApp is public static but
        // NOT @objc and has no internal callers, so the linker
        // dead-strips it from some host builds (Jonny 1.0.103:
        // dlsym failed, fail-closed blocked uninstall entirely).
        // Try every lookup path; if truly absent, fall back to
        // deleting on disk + tombstone + restart prompt instead
        // of refusing (bundle/data deletion is the uninstall;
        // only the host's in-memory list lags until restart).
        typealias RemoveAppFn = @convention(swift) (AnyObject, AnyClass) -> Void
        let symbolName = "$s20LiveContainerSwiftUI15LCUITweakHelperC9removeAppyyAA10LCAppModelCFZ"
        let helperClass = NSClassFromString("LCUITweakHelper")
        var symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbolName)
            ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_" + symbolName)
        if symbol == nil {
            // dlopen the host framework by path and retry.
            let frameworks = Bundle.main.bundleURL.appending(path: "Frameworks", directoryHint: .isDirectory)
            for name in ["LiveContainerSwiftUI.framework/LiveContainerSwiftUI",
                         "LiveContainerShared.framework/LiveContainerShared"] {
                if let handle = dlopen(frameworks.appending(path: name).path, RTLD_NOW) {
                    symbol = dlsym(handle, symbolName)
                    if symbol != nil { break }
                }
            }
        }
        let removeApp: RemoveAppFn? = symbol.map { unsafeBitCast($0, to: RemoveAppFn.self) }
        // Container folder names, read before the bundle goes.
        var containerNames: [String] = []
        let appInfoURL = bundle.appending(path: "LCAppInfo.plist", directoryHint: .notDirectory)
        if let data = try? Data(contentsOf: appInfoURL),
           let appInfo = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            if let containers = appInfo["LCContainers"] as? [[String: Any]] {
                for container in containers where container["bookmarkData"] == nil {
                    if let name = container["folderName"] as? String { containerNames.append(name) }
                }
            } else if let legacy = appInfo["LCDataUUID"] as? String {
                containerNames.append(legacy)
            }
        }
        let fm = FileManager.default
        do {
            try fm.removeItem(at: bundle)
        } catch {
            return .failed("卸载失败：\(error.localizedDescription)")
        }
        if let removeApp, let helperClass {
            removeApp(model, helperClass)
        }
        var stillListed = Self.addOnHostModels().contains { $0 === model }
        if stillListed {
            // 1.0.115: removeApp is dead-stripped in Jonny's
            // host build, so mutate SharedModel.apps/hiddenApps
            // directly (the host's own uninstall does exactly
            // this) and verify — no LC restart needed.
            let mutated = Self.hostRemoveFromAppLists(model)
            stillListed = Self.addOnHostModels().contains { $0 === model }
            Self.addonLog("uninstall bid=\(app.bundleIdentifier) removeAppSymbol=\(removeApp != nil) directMutation=\(mutated) stillListed=\(stillListed)")
        } else {
            Self.addonLog("uninstall bid=\(app.bundleIdentifier) removeAppSymbol=true stillListed=false")
        }
        if fm.fileExists(atPath: bundle.path) {
            return .failed("卸载未完成，请在 LiveContainer 的 App 页长按应用卸载")
        }
        // Always tombstone (1.0.113): even when removeApp
        // unregistered the model, the dispatch-record bridge
        // resurrected the card as 打开 for 120s, across an LC
        // restart inside that window.
        Self.addOnMarkUninstalled(app.bundleIdentifier)
        // Data containers live beside Applications: <Documents>/Data/Application.
        // Shared (group) bundles keep data under the group doc path;
        // derive from the bundle path either way.
        let documents = bundle.deletingLastPathComponent().deletingLastPathComponent()
        let dataRoot = documents
            .appending(path: "Data", directoryHint: .isDirectory)
            .appending(path: "Application", directoryHint: .isDirectory)
        for name in containerNames {
            let isOneFolder = !name.isEmpty && name != "." && name != ".."
                && !name.contains("/") && !name.contains("\0")
            guard isOneFolder else { continue }
            try? fm.removeItem(at: dataRoot.appending(path: name, directoryHint: .isDirectory))
            // LCUtils.removeAppKeychain replica.
            for secClass in [kSecClassGenericPassword, kSecClassInternetPassword,
                             kSecClassCertificate, kSecClassKey, kSecClassIdentity] {
                SecItemDelete([kSecClass as String: secClass, "alis": name] as CFDictionary)
            }
        }
        if stillListed {
            return .removedNeedsRestart("已卸载，重启 LiveContainer 后列表同步（重启前请勿重装该应用）")
        }
        return .removed
    }
    #endif

    private func uninstallViaZeus(_ app: InstalledApp) async -> UninstallOutcome {
        // Zeus uninstall is ZC-guest only (1.0.115).
        guard SourceBoxForm.current == .software, hostInfo.kind == .zContainer,
              let root = zeusGroupRoot() else {
            return .failed("未找到 zContainer，请确认 zContainer 可打开后重试")
        }
        let fm = FileManager.default
        let requestID = UUID()
        let requestsRoot = root
            .appending(path: "Zeus", directoryHint: .isDirectory)
            .appending(path: "Requests", directoryHint: .isDirectory)
        let staging = requestsRoot.appending(path: ".staging-" + requestID.uuidString, directoryHint: .isDirectory)
        let final = requestsRoot.appending(path: requestID.uuidString, directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let request = ZeusRequestPayload(
                format: 1,
                id: requestID.uuidString,
                kind: "uninstall",
                createdAt: Date(),
                payload: "",
                bundleIdentifier: app.bundleIdentifier,
                name: String(app.name.prefix(512)),
                replacesFolder: app.folder,
                size: nil,
                sha256: nil,
                silent: true,
                terminateRunning: true,
                deletingData: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(request).write(
                to: staging.appending(path: "request.json", directoryHint: .notDirectory),
                options: [.atomic]
            )
            try fm.moveItem(at: staging, to: final)
        } catch {
            try? fm.removeItem(at: staging)
            return .failed("卸载请求发送失败，请重试")
        }
        if let url = URL(string: "zcontainer://zeus-request?id=\(requestID.uuidString)") {
            _ = await UIApplication.shared.open(url)
        }
        for _ in 0..<20 {
            try? await Task.sleep(for: .seconds(1))
            guard let result = zeusResult(requestID: requestID) else { continue }
            if result.outcome == "completed" || result.outcome == "removed" {
                return .removed
            }
            if result.outcome == "failed" {
                // Hosts without the uninstall kind reject it as
                // unreadable; that is an upgrade prompt.
                if let message = result.message, !message.isEmpty,
                   !message.contains("无法读取") {
                    return .failed(message)
                }
                return .failed("当前 zContainer 版本不支持盒子卸载，请更新 zContainer 后重试")
            }
        }
        return .sentToHost
    }

    /// LiveContainer route: delete the bundle folder and the
    /// data containers its LCAppInfo.plist names. Fail-closed:
    /// the bundle's own Info.plist must confirm the bundle ID
    /// before anything is removed, and container folder names
    /// must be single path components (the host applies the
    /// same check). Containers in a person-picked external
    /// folder (bookmarkData) stay, as they do in the host.
    nonisolated private func uninstallViaGuestFiles(_ app: InstalledApp) -> UninstallOutcome {
        let fm = FileManager.default
        guard let folder = app.folder,
              folder.hasSuffix(".app"), !folder.contains("/"), folder != ".app" else {
            return .failed("找不到该应用的安装位置，无法卸载")
        }
        guard let (applications, _) = guestApplicationsFolder() else {
            return .failed("找不到该应用的安装位置，无法卸载")
        }
        let bundle = applications.appending(path: folder, directoryHint: .isDirectory)
        let infoURL = bundle.appending(path: "Info.plist", directoryHint: .notDirectory)
        guard let infoData = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == app.bundleIdentifier else {
            return .failed("找不到该应用的安装位置，无法卸载")
        }
        // Container folder names, read before the bundle goes.
        var containerNames: [String] = []
        let appInfoURL = bundle.appending(path: "LCAppInfo.plist", directoryHint: .notDirectory)
        if let data = try? Data(contentsOf: appInfoURL),
           let appInfo = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            if let containers = appInfo["LCContainers"] as? [[String: Any]] {
                for container in containers where container["bookmarkData"] == nil {
                    if let name = container["folderName"] as? String { containerNames.append(name) }
                }
            } else if let legacy = appInfo["LCDataUUID"] as? String {
                containerNames.append(legacy)
            }
        }
        do {
            try fm.removeItem(at: bundle)
        } catch {
            return .failed("卸载失败：\(error.localizedDescription)")
        }
        let dataRoot = applications.deletingLastPathComponent()
            .appending(path: "Data", directoryHint: .isDirectory)
            .appending(path: "Application", directoryHint: .isDirectory)
        guard !fm.fileExists(atPath: bundle.path) else {
            return .failed("卸载未完成，应用仍在，请在容器里卸载")
        }
        for name in containerNames {
            let isOneFolder = !name.isEmpty && name != "." && name != ".."
                && !name.contains("/") && !name.contains("\0")
            guard isOneFolder else { continue }
            try? fm.removeItem(at: dataRoot.appending(path: name, directoryHint: .isDirectory))
        }
        return .removed
    }

    private func dispatchViaLocalServer(fileURL: URL, container: ContainerKind, realBundleID: String?) async -> DispatchOutcome {
        // Cross-container guard (1.0.115): the install link may
        // only target the container this process is in (or, when
        // standalone-known, an external container). Inside LC
        // never zcontainer://, inside ZC never livecontainer://.
        let host = hostInfo
        let allowed = host.containerKnown && (
            host.kind == .standalone
            || (host.kind == .zContainer && container == .zContainer)
            || (host.kind == .liveContainer && container == .liveContainer))
        guard allowed else {
            return .failed("当前容器未识别或与安装通道不一致，已停止安装")
        }
        // The deep link cannot open from the background;
        // defer without starting the server (the foreground
        // retry starts it then).
        guard appIsActive else {
            return .deferred(message: Self.deferredMessage, zeusRequestID: nil, realBundleID: realBundleID)
        }
        let server = LocalFileServer(fileURL: fileURL)
        localServer = server
        do {
            let port = try await server.start()
            // Serve under the payload's real file name so
            // the host fetches exactly the file this
            // server was started for.
            let localURL = "http://127.0.0.1:\(port)/\(fileURL.lastPathComponent)"
            let encoded = localURL.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? localURL
            guard let url = URL(string: "\(container.scheme)://install?url=\(encoded)&silent=1") else {
                server.stop()
                return .failed("安装链接生成失败")
            }
            let opened = await UIApplication.shared.open(url)
            if !opened {
                server.stop()
                return .deferred(message: Self.deferredMessage, zeusRequestID: nil, realBundleID: realBundleID)
            }
            // Keep serving until the container fetched the file or timeout.
            Task { @MainActor in
                await server.waitUntilServedOrTimeout(seconds: 180)
                server.stop()
                if self.localServer === server { self.localServer = nil }
            }
            return .openedDeepLink(container: container, realBundleID: realBundleID)
        } catch {
            return .failed("本地派发服务启动失败：\(error.localizedDescription)")
        }
    }

    private func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Zeus payloads

private struct ZeusRequestPayload: Encodable {
    var format: Int
    var id: String
    var kind: String
    var createdAt: Date
    var payload: String
    var bundleIdentifier: String?
    var name: String?
    var replacesFolder: String?
    var size: Int64?
    var sha256: String?
    /// Ask the host to install without a confirmation dialog (the user
    /// already tapped 安装/更新 in SourceBox). Additive: hosts that don't
    /// know the field ignore it.
    var silent: Bool
    /// Ask the host to quit the running guest before replacing it.
    var terminateRunning: Bool
    /// Self-update protocol (SourceBox updating itself, ZC 2.0.0.9):
    /// the requester is the target. The host must copy the payload out of
    /// the group first, terminate the requesting guest (including a
    /// classic-mode running copy, not only multitasking windows), swap
    /// the bundle, write the Result, then relaunch the target so the new
    /// build can reconcile. On failure after termination the host
    /// relaunches the old build. Absent/false for ordinary installs;
    /// older hosts ignore these fields and still get silent +
    /// terminateRunning behavior.
    var selfUpdate: Bool? = nil
    var requesterBundleIdentifier: String? = nil
    var relaunchAfterInstall: Bool? = nil
    var expectedVersion: String? = nil
    var expectedBuild: String? = nil
    /// Uninstall requests (kind "uninstall"): delete the app's
    /// data containers with the bundle. Additive; hosts that
    /// don't know the kind reject the request as unreadable.
    var deletingData: Bool? = nil
}

struct ZeusResultPayload: Decodable, Sendable {
    var format: Int?
    var id: UUID
    var outcome: String
    var message: String?
    var bundleIdentifier: String?
    var version: String?
    var build: String?
    var finishedAt: Date?

    var succeeded: Bool { outcome == "added" || outcome == "replaced" }
}

private struct ZeusManifest: Decodable {
    var apps: [ZeusManifestApp]
    var withheldBundleIdentifiers: [String]
    var hostVersion: String? = nil

    private enum CodingKeys: String, CodingKey { case apps, withheldBundleIdentifiers, host }
    private enum HostKeys: String, CodingKey { case version }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apps = try c.decodeIfPresent([ZeusManifestApp].self, forKey: .apps) ?? []
        withheldBundleIdentifiers = try c.decodeIfPresent([String].self, forKey: .withheldBundleIdentifiers) ?? []
        if let host = try? c.nestedContainer(keyedBy: HostKeys.self, forKey: .host) {
            hostVersion = try? host.decodeIfPresent(String.self, forKey: .version)
        }
    }
}

private struct ZeusManifestApp: Decodable {
    var bundleIdentifier: String
    var folder: String?
    var name: String
    var version: String?
    var build: String?
    /// Host installationDate (set on install and on update),
    /// ISO8601 like the rest of the manifest.
    var installedAt: Date?
}

// MARK: - One-shot loopback file server

final class LocalFileServer: @unchecked Sendable {
    private let fileURL: URL
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.jonny.sourcebox.localserver")
    private var servedContinuation: CheckedContinuation<Void, Never>?

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !resumed {
                        resumed = true
                        continuation.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let error):
                    if !resumed {
                        resumed = true
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Waits until the host has drained the file:
    /// at least one response completed and no
    /// connection has been active for a few seconds
    /// (2.0.0.60). The host's engine probes, then
    /// opens more connections for the remaining
    /// chunks; stopping after the first response
    /// left it with a truncated package.
    func waitUntilServedOrTimeout(seconds: TimeInterval) async {
        await withCheckedContinuation { continuation in
            servedContinuation = continuation
            queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
                self?.finishWaiting()
            }
            scheduleDrainCheck()
        }
    }

    private var activeConnections = 0
    private var lastActivity = Date.distantPast
    private var completedResponses = 0

    private func scheduleDrainCheck() {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.servedContinuation != nil else { return }
            if self.completedResponses > 0, self.activeConnections == 0,
               Date().timeIntervalSince(self.lastActivity) >= 3 {
                self.finishWaiting()
                return
            }
            self.scheduleDrainCheck()
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        finishWaiting()
    }

    private func finishWaiting() {
        if let continuation = servedContinuation {
            servedContinuation = nil
            continuation.resume()
        }
    }

    /// True when the request line's path names the served
    /// file (query stripped, percent-decoded). The legacy
    /// "/app.ipa" spelling stays accepted for the LC
    /// channel-A caller, which hardcodes it.
    nonisolated static func requestTargets(_ request: String, fileName: String) -> Bool {
        guard let line = request.split(separator: "\r\n", maxSplits: 1).first
                ?? request.split(separator: "\n", maxSplits: 1).first else { return false }
        let fields = line.split(separator: " ")
        guard fields.count >= 2 else { return false }
        let rawPath = String(fields[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        let decoded = path.removingPercentEncoding ?? path
        let last = decoded.split(separator: "/").last.map(String.init) ?? ""
        return last == fileName || last == "app.ipa"
    }

    private func handle(_ connection: NWConnection) {
        activeConnections += 1
        lastActivity = Date()
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func endConnection(_ connection: NWConnection) {
        activeConnections = max(0, activeConnections - 1)
        lastActivity = Date()
        connection.cancel()
    }

    /// Reads one request head (up to the blank line),
    /// answers it, then reads the next on the same
    /// connection unless the client asked to close
    /// (2.0.0.60): the host engine reuses connections
    /// and probes with Range/HEAD before the bulk
    /// transfer.
    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            self.lastActivity = Date()
            var buffer = buffer
            if let data {
                buffer.append(data)
            }
            if error != nil || (isComplete && buffer.isEmpty) {
                self.endConnection(connection)
                return
            }
            guard let headEnd = buffer.range(of: Data("\r\n\r\n".utf8))?.upperBound else {
                if buffer.count > 65536 {
                    self.endConnection(connection)
                    return
                }
                self.receiveRequest(on: connection, buffer: buffer)
                return
            }
            let head = String(data: buffer[..<headEnd], encoding: .utf8) ?? ""
            let rest = Data(buffer[headEnd...])
            self.respond(to: head, on: connection) { keepAlive in
                if keepAlive {
                    self.receiveRequest(on: connection, buffer: rest)
                } else {
                    self.endConnection(connection)
                }
            }
        }
    }

    private func respond(to request: String, on connection: NWConnection, done: @escaping (Bool) -> Void) {
        let lines = request.split(separator: "\r\n").map(String.init)
        let fields = (lines.first ?? "").split(separator: " ").map(String.init)
        let method = fields.first ?? "GET"
        let wantsClose = lines.contains { $0.lowercased().hasPrefix("connection:") && $0.lowercased().contains("close") }
            || (fields.count >= 3 && fields[2] == "HTTP/1.0" && !lines.contains { $0.lowercased().contains("keep-alive") })
        // Serve the one file this server was started for,
        // matched by its real file name. Matching by name
        // (instead of a fixed "/app.ipa") keeps the guard
        // correct whatever the payload file is called.
        guard Self.requestTargets(request, fileName: fileURL.lastPathComponent) else {
            let response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: \(wantsClose ? "close" : "keep-alive")\r\n\r\n"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in done(!wantsClose) })
            return
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            done(false)
            return
        }
        // Range (2.0.0.60): the host engine probes with
        // a ranged GET and resumes by ranges; ignoring
        // the header handed it a whole body it then
        // mis-accounted. One range per request.
        var start: Int64 = 0
        var end: Int64 = size - 1
        var ranged = false
        if let rangeLine = lines.first(where: { $0.lowercased().hasPrefix("range:") }) {
            let spec = rangeLine.dropFirst("range:".count).trimmingCharacters(in: .whitespaces)
            if let parsed = Self.parseRange(spec, size: size) {
                start = parsed.0
                end = parsed.1
                ranged = true
            } else {
                let response = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: \(wantsClose ? "close" : "keep-alive")\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in done(!wantsClose) })
                try? handle.close()
                return
            }
        }
        let length = max(0, end - start + 1)
        var header = ranged
            ? "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(end)/\(size)\r\n"
            : "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: application/octet-stream\r\nAccept-Ranges: bytes\r\nContent-Length: \(length)\r\nConnection: \(wantsClose ? "close" : "keep-alive")\r\n\r\n"
        if method == "HEAD" {
            try? handle.close()
            connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] _ in
                self?.completedResponses += 1
                self?.lastActivity = Date()
                done(!wantsClose)
            })
            return
        }
        try? handle.seek(toOffset: UInt64(start))
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil, let self else {
                try? handle.close()
                done(false)
                return
            }
            self.sendChunks(handle: handle, remaining: length, on: connection) {
                done(!wantsClose)
            }
        })
    }

    /// Parses one `bytes=` range against the file
    /// size: `start-end`, `start-`, or `-suffix`.
    nonisolated static func parseRange(_ spec: String, size: Int64) -> (Int64, Int64)? {
        guard spec.hasPrefix("bytes=") else { return nil }
        let body = spec.dropFirst("bytes=".count)
        guard !body.contains(",") else { return nil }
        let parts = body.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let first = parts[0].trimmingCharacters(in: .whitespaces)
        let second = parts[1].trimmingCharacters(in: .whitespaces)
        if first.isEmpty {
            guard let suffix = Int64(second), suffix > 0 else { return nil }
            return (max(0, size - suffix), size - 1)
        }
        guard let start = Int64(first), start >= 0, start < size else { return nil }
        if second.isEmpty {
            return (start, size - 1)
        }
        guard let end = Int64(second), end >= start else { return nil }
        return (start, min(end, size - 1))
    }

    private func sendChunks(handle: FileHandle, remaining: Int64, on connection: NWConnection, done: @escaping () -> Void) {
        guard remaining > 0 else {
            try? handle.close()
            completedResponses += 1
            lastActivity = Date()
            done()
            return
        }
        guard let chunk = try? handle.read(upToCount: Int(min(remaining, 256 * 1024))), !chunk.isEmpty else {
            try? handle.close()
            done()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard error == nil, let self else {
                try? handle.close()
                done()
                return
            }
            self.lastActivity = Date()
            self.sendChunks(handle: handle, remaining: remaining - Int64(chunk.count), on: connection, done: done)
        })
    }
}
