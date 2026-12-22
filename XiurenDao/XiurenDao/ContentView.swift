// 秀人岛 — 四页签根视图（深色优先）
import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            NavigationStack {
                FeedView(feedKey: "home", listPath: "/", title: "热点", isHome: true)
            }
            .tabItem { Label("热点", systemImage: "flame") }

            NavigationStack {
                CategoryView()
            }
            .tabItem { Label("分类", systemImage: "square.grid.2x2") }

            NavigationStack {
                DownloadedView()
            }
            .tabItem { Label("已下载", systemImage: "arrow.down.circle") }

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(XTheme.accent)
        .preferredColorScheme(.dark)
        .background(HomeTabDoubleTapInstaller())
    }
}


extension Notification.Name {
    static let xiurenHomeDoubleTap = Notification.Name("xiuren.homeDoubleTap")
}

/// SwiftUI TabView 没有双击事件：给底层 UITabBar 挂双击手势，命中第一个（热点）按钮时发通知。
struct HomeTabDoubleTapInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = InstallerView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { Self.install(from: uiView) }
    }

    final class InstallerView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { HomeTabDoubleTapInstaller.install(from: self) }
        }
    }

    static func install(from view: UIView) {
        guard let window = view.window,
              let tabBar = findTabBar(in: window) else { return }
        let alreadyInstalled = tabBar.gestureRecognizers?.contains {
            ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
                && $0.delegate === Coordinator.shared
        } ?? false
        if alreadyInstalled { return }
        let tap = UITapGestureRecognizer(target: Coordinator.shared,
                                         action: #selector(Coordinator.handle(_:)))
        tap.numberOfTapsRequired = 2
        tap.cancelsTouchesInView = false
        tap.delegate = Coordinator.shared
        tabBar.addGestureRecognizer(tap)
    }

    private static func findTabBar(in view: UIView) -> UITabBar? {
        if let tabBar = view as? UITabBar { return tabBar }
        for sub in view.subviews {
            if let found = findTabBar(in: sub) { return found }
        }
        return nil
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        static let shared = Coordinator()

        @objc func handle(_ gesture: UITapGestureRecognizer) {
            guard let tabBar = gesture.view else { return }
            let point = gesture.location(in: tabBar)
            let buttons = tabBar.subviews
                .filter { String(describing: type(of: $0)).contains("TabBarButton") }
                .sorted { $0.frame.minX < $1.frame.minX }
            if let first = buttons.first {
                guard first.frame.contains(point) else { return }
            } else {
                guard point.x < tabBar.bounds.width / 4 else { return }
            }
            NotificationCenter.default.post(name: .xiurenHomeDoubleTap, object: nil)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
