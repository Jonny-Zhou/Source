// 秀人岛 — 四页签根视图（深色优先）
import SwiftUI

struct ContentView: View {
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                FeedView(feedKey: "home", listPath: "/", title: "热点", isHome: true)
            }
            .tabItem { Label("热点", systemImage: "flame") }
            .tag(0)

            NavigationStack {
                CategoryView()
            }
            .tabItem { Label("分类", systemImage: "square.grid.2x2") }
            .tag(1)

            NavigationStack {
                DownloadedView()
            }
            .tabItem { Label("已下载", systemImage: "arrow.down.circle") }
            .tag(2)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(3)
        }
        .tint(XTheme.accent)
        .preferredColorScheme(.dark)
        .background(HomeTabRetapInstaller())
        .onChange(of: selectedTab) { newValue in
            HomeTabRetapInstaller.TapHandler.shared.currentTab = newValue
        }
    }
}


extension Notification.Name {
    static let xiurenHomeRetap = Notification.Name("xiuren.homeRetap")
}

/// SwiftUI TabView 没有「重点击已选中页签」事件：给底层 UITabBar 挂单击手势，
/// 触摸落下时热点已是选中页、且命中第一个（热点）按钮时发通知（回顶部）。
/// 从其他页签切回热点只是切换，不回顶部，跟分类页一致。
struct HomeTabRetapInstaller: UIViewRepresentable {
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
            DispatchQueue.main.async { HomeTabRetapInstaller.install(from: self) }
        }
    }

    static func install(from view: UIView) {
        guard let window = view.window,
              let tabBar = findTabBar(in: window) else { return }
        let alreadyInstalled = tabBar.gestureRecognizers?.contains {
            ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 1
                && $0.delegate === TapHandler.shared
        } ?? false
        if alreadyInstalled { return }
        let tap = UITapGestureRecognizer(target: TapHandler.shared,
                                         action: #selector(TapHandler.handle(_:)))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delegate = TapHandler.shared
        tabBar.addGestureRecognizer(tap)
    }

    private static func findTabBar(in view: UIView) -> UITabBar? {
        if let tabBar = view as? UITabBar { return tabBar }
        for sub in view.subviews {
            if let found = findTabBar(in: sub) { return found }
        }
        return nil
    }

    @MainActor final class TapHandler: NSObject, UIGestureRecognizerDelegate {
        static let shared = TapHandler()

        /// SwiftUI 侧当前选中页签（ContentView onChange 同步），触摸落下时读的是切换前的值。
        var currentTab = 0
        /// 本次触摸落下时热点是否已选中。
        private var homeWasSelectedAtTouchDown = false

        private func isHomeButton(_ point: CGPoint, in tabBar: UITabBar) -> Bool {
            let buttons = tabBar.subviews
                .filter { String(describing: type(of: $0)).contains("TabBarButton") }
                .sorted { $0.frame.minX < $1.frame.minX }
            if let first = buttons.first {
                return first.frame.contains(point)
            }
            return point.x < tabBar.bounds.width / 4
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            guard let tabBar = gestureRecognizer.view as? UITabBar else { return true }
            let point = touch.location(in: tabBar)
            // 触摸落下时记录：此刻还没发生页签切换，currentTab 是切换前的值
            homeWasSelectedAtTouchDown = currentTab == 0 && isHomeButton(point, in: tabBar)
            return true
        }

        @objc func handle(_ gesture: UITapGestureRecognizer) {
            guard homeWasSelectedAtTouchDown else { return }
            homeWasSelectedAtTouchDown = false
            NotificationCenter.default.post(name: .xiurenHomeRetap, object: nil)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
