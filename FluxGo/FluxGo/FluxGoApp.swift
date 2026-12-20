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
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        manager.checkPendingSharedItems()
                    }
                }
        }
    }

    private func handleOpenURL(_ url: URL) {
        if url.scheme == "fluxgo" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let queryItems = components?.queryItems ?? []
            // The share extension sends the payload in the
            // URL itself (repeated `url` items, or one
            // `text` item): the app-group queue alone is
            // unreliable under sideload re-signing.
            let sharedURLs = queryItems
                .filter { $0.name == "url" }
                .compactMap(\.value)
                .flatMap { LinkParser.extractURLs(from: $0) }
            if !sharedURLs.isEmpty {
                if url.host == "browse", let first = sharedURLs.first {
                    NotificationCenter.default.post(name: .fluxGoBrowseURL, object: first)
                } else {
                    FluxLog.write("share-in url payload: \(sharedURLs.count)")
                    manager.routeURLs(sharedURLs)
                }
                return
            }
            if let text = queryItems.first(where: { $0.name == "text" })?.value,
               !text.isEmpty {
                FluxLog.write("share-in text payload -> search: \(text)")
                let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
                if let search = URL(string: "https://www.baidu.com/s?wd=" + query) {
                    manager.openInBrowser(search)
                }
                return
            }
            // Bare fluxgo://add: payload sits in the
            // app-group queue. Drain it now — when the
            // app was already active, no scene-phase
            // change follows.
            manager.checkPendingSharedItems()
            return
        }
        if let target = LinkParser.extractURL(from: url.absoluteString) {
            manager.routeSmart(url: target)
        }
    }
}
