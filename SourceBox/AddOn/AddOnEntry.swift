import SwiftUI
import UIKit

/// LiveContainer AddOn entry for SourceBox.
///
/// One codebase, two forms: the guest app enters through
/// SourceBoxApp (@main), the plugin enters here. Everything
/// below the shell — RootView, SourceStore, DownloadEngine,
/// Dispatch — is the same shared code, compiled with
/// SOURCEBOX_ADDON for the dylib form.
///
/// The constructor (AddOnConstructor.m) only registers the tab;
/// all heavy state is created lazily when the tab page is built.
/// Called by the constructor shim's tab builder block.
@MainActor
@_cdecl("SourceBoxAddOnMakeViewController")
func sourceBoxAddOnMakeViewController() -> UIViewController {
    // Same diagnostic log the constructor writes
    // (Documents/SourceBox/addon.log in the host container).
    let logURL = SourceBoxPaths.base.appending(path: "addon.log")
    let line = "\(Date()) tab view controller created\n"
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(Data(line.utf8))
        try? handle.close()
    } else {
        try? Data(line.utf8).write(to: logURL)
    }
    return UIHostingController(rootView: SourceBoxAddOnRootView())
}

/// Host shell mirroring SourceBoxApp's scene wiring: same
/// stores, same dispatch hookup, same foreground reconciliation.
struct SourceBoxAddOnRootView: View {
    @StateObject private var store = SourceStore()
    @StateObject private var downloads = DownloadEngine()
    @StateObject private var wallpaper = WallpaperStore()
    @State private var pendingTab: SourceBoxTab?

    var body: some View {
        ZStack {
            WallpaperBackdrop()
            RootView(pendingTab: $pendingTab)
        }
        .environmentObject(store)
        .environmentObject(downloads)
        .environmentObject(wallpaper)
        .task {
            downloads.onJobCompleted = { job in
                Task { @MainActor in
                    await DispatchCoordinator.shared.dispatch(job: job, store: store, downloads: downloads)
                }
            }
            DispatchCoordinator.shared.checkPendingResults(store: store, downloads: downloads)
            // 1.0.113: startup reconciliation is authoritative
            // and forced — an app uninstalled last session must
            // not paint 打开 from cache/records after LC restart.
            store.refreshInstalled(force: true)
            store.autoRefreshIfNeeded()
            // 1.0.115: no prewarm tab bounce — it ran on every
            // tab appearance (apps -> sourcebox) and made the
            // SourceBox tab need 2-3 taps with tab-bar ghosting.
            // The install receiver (LCTabView) is always alive;
            // install arms a synchronous tab guard instead.
            ContainerBridge.addonLog(
                "tab appeared \(ContainerBridge.shared.hostInfo.identityLine)")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                store.refreshInstalled(force: true)
                downloads.resumeAfterForeground()
                DispatchCoordinator.shared.checkPendingResults(store: store, downloads: downloads)
                store.autoRefreshIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            downloads.handleAppBackground()
        }
    }

}
