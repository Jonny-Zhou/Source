import SwiftUI
import UIKit

/// Receives background URLSession relaunch events so download completion
/// handling runs even when the system wakes the app for finished transfers.
final class SourceBoxAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        DownloadEngine.backgroundCompletionHandler = completionHandler
    }
}

@main
struct SourceBoxApp: App {
    @UIApplicationDelegateAdaptor(SourceBoxAppDelegate.self) private var appDelegate
    @StateObject private var store = SourceStore()
    @StateObject private var downloads = DownloadEngine()
    @StateObject private var wallpaper = WallpaperStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingTab: SourceBoxTab?
    /// Mirror of scenePhase for the delayed inactive handoff
    /// check (environment reads inside a Task are unreliable).
    @State private var phaseMirror: ScenePhase = .active

    init() {
        URLCache.shared.memoryCapacity = 16 * 1024 * 1024
        URLCache.shared.diskCapacity = 64 * 1024 * 1024
    }

    var body: some Scene {
        WindowGroup {
            // 1.0.48: one wallpaper layer at the window root,
            // full-bleed including the status-bar safe area;
            // every page above it is transparent. (Per-page
            // backdrops were clipped to the pages' safe-area
            // bounds and left a white/black block across the
            // status bar.) With no wallpaper the layer is the
            // system grouped background, exactly as before.
            ZStack {
                WallpaperBackdrop()
                RootView(pendingTab: $pendingTab)
            }
            // 1.0.49: no preferredColorScheme — the wallpaper
            // is only a background image and light/dark
            // follows the system exactly as without one. (The
            // 1.0.48 brightness-forced scheme locked the UI
            // dark even after system dark mode was turned
            // off; Jonny 18:37 CST.)
                .environmentObject(store)
                .environmentObject(downloads)
                .environmentObject(wallpaper)
                .onOpenURL { url in
                    handleOpenURL(url)
                }
                .task {
                    downloads.onJobCompleted = { job in
                        Task { @MainActor in
                            await DispatchCoordinator.shared.dispatch(job: job, store: store, downloads: downloads)
                        }
                    }
                    DispatchCoordinator.shared.checkPendingResults(store: store, downloads: downloads)
                }
                .onChange(of: scenePhase) { phase in
                    phaseMirror = phase
                    if phase == .background {
                        // Scene-level backgrounding is the signal
                        // that fires when the box window is
                        // minimized inside zContainer/LiveContainer
                        // (the host app stays foreground, so the
                        // app-level notification alone was not
                        // enough — 1.0.33). Hand downloads to the
                        // background session synchronously.
                        downloads.handleAppBackground()
                    } else if phase == .inactive {
                        // Some container window states only
                        // deactivate the scene before suspending
                        // the process; hand off if still inactive
                        // after a grace window (transient banners
                        // return to .active and skip this).
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(3))
                            if phaseMirror != .active {
                                downloads.handleAppBackground()
                            }
                        }
                    }
                    if phase == .active {
                        // Let the first frame render from cache before
                        // reconciling installed state (resume black-screen
                        // guard: heavy work must not block first frame).
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(150))
                            store.refreshInstalled()
                            downloads.resumeAfterForeground()
                            // 1.0.57: drain anything the share
                            // extension parked while we were away
                            // (its sourcebox://share-in open may
                            // have raced suspension).
                            if let tab = ShareInbox.drain(store: store, downloads: downloads) {
                                pendingTab = tab
                            }
                            DispatchCoordinator.shared.checkPendingResults(store: store, downloads: downloads)
                            // Returning to the foreground checks for
                            // updates proactively (throttled inside);
                            // cache keeps rendering meanwhile.
                            store.autoRefreshIfNeeded()
                        }
                    }
                }
        }
    }

    /// Handles sourcebox://download?url=… deep links and IPA
    /// files opened into SourceBox from Files/share sheets. A
    /// source link shared this way is routed to source
    /// management instead of the downloader.
    private func handleOpenURL(_ url: URL) {
        if url.isFileURL {
            // 1.0.57: batch import path (card progress,
            // serial install dispatch). IPA only since
            // 1.0.70 — APK files are no longer imported.
            if downloads.enqueueLocalFiles([url]) > 0 {
                pendingTab = .downloads
            } else {
                store.globalError = "只支持 IPA 文件"
            }
            return
        }
        // Share extension wake-up (1.0.57): drain the parked
        // files/links onto the downloads page.
        if url.scheme?.lowercased() == "sourcebox",
           url.host?.lowercased() == "share-in" {
            if let tab = ShareInbox.drain(store: store, downloads: downloads) {
                pendingTab = tab
            }
            return
        }
        // Host-triggered silent update check (zContainer cold
        // start, Jonny 21:08 CST): run the check and publish
        // the count for the desktop badge — no tab switch, no
        // error surface. The background assertion lets a
        // background wake finish the round before suspension.
        if url.scheme?.lowercased() == "sourcebox",
           url.host?.lowercased() == "check-updates" {
            var backgroundID = UIBackgroundTaskIdentifier.invalid
            backgroundID = UIApplication.shared.beginBackgroundTask(
                withName: "sourcebox.host-update-check"
            ) {
                if backgroundID != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundID)
                    backgroundID = .invalid
                }
            }
            Task { @MainActor in
                await store.hostTriggeredUpdateCheck()
                if backgroundID != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundID)
                    backgroundID = .invalid
                }
            }
            return
        }
        if let tab = Self.handleSharedLink(url.absoluteString, store: store, downloads: downloads) {
            pendingTab = tab
        }
    }

    /// Shared link/text handling for deep links and the share
    /// extension queue: download links enqueue on the downloads
    /// page, source links are added as sources. Returns the
    /// landing tab, or nil when an error was surfaced instead.
    @MainActor
    static func handleSharedLink(_ raw: String, store: SourceStore, downloads: DownloadEngine) -> SourceBoxTab? {
        switch LinkDownloadParser.parse(raw) {
        case .success(let link):
            Task { @MainActor in
                var target = link
                if link.isManifest {
                    switch await LinkDownloadParser.resolveManifest(link.url) {
                    case .success(let ipaURL):
                        target = ParsedLink(url: ipaURL, isManifest: false, suggestedName: link.suggestedName, guessedVersion: link.guessedVersion)
                    case .failure(let error):
                        store.globalError = error.userMessage
                        return
                    }
                }
                downloads.enqueueLink(url: target.url, name: target.suggestedName, version: target.guessedVersion)
            }
            return .downloads
        case .failure(.looksLikeSource(let sourceURL)):
            store.addSource(urlString: sourceURL.absoluteString)
            return .sources
        case .failure(let error):
            store.globalError = error.userMessage
            return nil
        }
    }
}
