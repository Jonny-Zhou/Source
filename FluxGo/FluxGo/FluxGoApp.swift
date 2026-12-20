import SwiftUI
import UIKit

final class FluxGoAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if !DownloadEngine.shared.handleBackgroundEvents(identifier: identifier, completionHandler: completionHandler) {
            completionHandler()
        }
    }
}

@main
struct FluxGoApp: App {
    @UIApplicationDelegateAdaptor(FluxGoAppDelegate.self) private var appDelegate
    @StateObject private var manager = DownloadManager()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.appearanceKey) private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(manager)
                .task { await ParserRulesStore.shared.refreshIfNeeded() }
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .onOpenURL { url in
                    handleOpenURL(url)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        manager.checkPendingSharedItems()
                    }
                }
        }
    }

    private func handleOpenURL(_ url: URL) {
        if url.scheme == "fluxgo" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let value = components?.queryItems?.first(where: { $0.name == "url" })?.value,
               let target = LinkParser.extractURL(from: value) {
                if url.host == "browse" {
                    NotificationCenter.default.post(name: .fluxGoBrowseURL, object: target)
                } else {
                    manager.routeSmart(url: target)
                }
            } else {
                // fluxgo://add from the share extension:
                // the payload sits in the app-group queue.
                // Drain it now — when the app was already
                // active, no scene-phase change follows.
                manager.checkPendingSharedItems()
            }
            return
        }
        if let target = LinkParser.extractURL(from: url.absoluteString) {
            manager.routeSmart(url: target)
        }
    }
}
