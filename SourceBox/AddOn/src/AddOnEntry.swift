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
    @State private var newerVersion: String?

    var body: some View {
        ZStack(alignment: .top) {
            WallpaperBackdrop()
            RootView(pendingTab: $pendingTab)
            if let newerVersion {
                Text("SourceBox 有新版 \(newerVersion)，请手动替换插件后重启 LiveContainer")
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
            }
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
            store.refreshInstalled()
            store.autoRefreshIfNeeded()
            await checkPluginUpdate()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                store.refreshInstalled()
                downloads.resumeAfterForeground()
                DispatchCoordinator.shared.checkPendingResults(store: store, downloads: downloads)
                store.autoRefreshIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            downloads.handleAppBackground()
        }
    }

    /// Version reminder only (first version): compare against
    /// the merged source's SourceBox entry; no self-overwrite
    /// until the dylib signing path is verified on device.
    private func checkPluginUpdate() async {
        let url = URL(string: "https://raw.githubusercontent.com/Jonny-Zhou/Source/release/apps.json")!
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let entry = apps.first(where: { ($0["bundleIdentifier"] as? String) == "com.jonny.sourcebox" }),
              let versions = entry["versions"] as? [[String: Any]],
              let latest = versions.first?["version"] as? String else { return }
        if VersionCompare.isNewer(version: latest, build: nil,
                                  than: SourceBoxPaths.addOnVersion,
                                  installedBuild: SourceBoxPaths.addOnBuild) {
            newerVersion = latest
        }
    }
}
