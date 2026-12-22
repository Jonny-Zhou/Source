// 美人图 — 根视图：五页系统 TabView（Dock 参考秀人岛，系统液态玻璃悬浮栏，
// iOS 26+ 滚动时自动收起）。重点击当前页图标：多级页面逐级返回，
// 到达该页首页后再点击回到顶部；单级页面点击回到顶部（Jonny 2026-12-23）。
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var tab: AppTab = .home
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var scrollTokens: [AppTab: Int] = [:]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TabView(selection: $tab) {
            ForEach(AppTab.allCases) { t in
                stack(for: t)
                    .tabItem { Label(t.title, systemImage: t.icon) }
                    .tag(t)
            }
        }
        .tint(MTheme.text(scheme))
        .background(TabRetapInstaller { retap($0) })
        .onChange(of: tab) { newValue in
            TabRetapInstaller.TapHandler.shared.currentTab = newValue.rawValue
        }
        .modifier(TabBarMinimizeModifier())
    }

    private func pathBinding(for t: AppTab) -> Binding<NavigationPath> {
        Binding(get: { paths[t] ?? NavigationPath() },
                set: { paths[t] = $0 })
    }

    @ViewBuilder
    private func stack(for t: AppTab) -> some View {
        NavigationStack(path: pathBinding(for: t)) {
            Group {
                switch t {
                case .home:
                    FeedView(kind: .home, title: "美人图", showSearch: true,
                             scrollTopToken: scrollTokens[t] ?? 0,
                             path: pathBinding(for: t))
                case .featured:
                    FeedView(kind: .featured, title: "精选",
                             scrollTopToken: scrollTokens[t] ?? 0,
                             path: pathBinding(for: t))
                case .collections:
                    CollectionsView(scrollTopToken: scrollTokens[t] ?? 0)
                case .downloads:
                    DownloadedView(scrollTopToken: scrollTokens[t] ?? 0)
                case .settings:
                    SettingsView(scrollTopToken: scrollTokens[t] ?? 0)
                }
            }
            .navigationDestination(for: GalleryItem.self) { item in
                DetailView(item: item)
            }
            .navigationDestination(for: String.self) { keyword in
                FeedView(kind: .search(keyword), title: keyword,
                         path: pathBinding(for: t))
            }
            .navigationDestination(for: GroupRoute.self) { group in
                FeedView(kind: .group(group), title: group.name,
                         path: pathBinding(for: t))
            }
            .navigationDestination(for: DownloadedSet.self) { set in
                LocalDetailView(set: set)
            }
        }
    }

    /// 重点击当前页图标：有下级页面先逐级返回，到首页后再点回顶部
    private func retap(_ raw: Int) {
        guard let t = AppTab(rawValue: raw), t == tab else { return }
        if var path = paths[t], !path.isEmpty {
            path.removeLast()
            paths[t] = path
        } else {
            scrollTokens[t, default: 0] += 1
        }
    }
}

/// iOS 26+ 系统悬浮栏滚动收起（液态玻璃 Dock 的收起形态）
struct TabBarMinimizeModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
    }
}

/// SwiftUI TabView 没有「重点击已选中页签」事件：给底层 UITabBar 挂单击手势
/// （照搬秀人岛 HomeTabRetapInstaller，推广到全部页签）。
/// 触摸落下时记录选中页与命中按钮，两者一致才算重点击。
struct TabRetapInstaller: UIViewRepresentable {
    var onRetap: (Int) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = InstallerView()
        view.isUserInteractionEnabled = false
        TapHandler.shared.onRetap = onRetap
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        TapHandler.shared.onRetap = onRetap
        DispatchQueue.main.async { Self.install(from: uiView) }
    }

    final class InstallerView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { TabRetapInstaller.install(from: self) }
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

        /// SwiftUI 侧当前选中页签（ContentView onChange 同步），触摸落下时读切换前的值
        var currentTab = 0
        var onRetap: ((Int) -> Void)?
        private var retapCandidate: Int?

        private func buttonIndex(_ point: CGPoint, in tabBar: UITabBar) -> Int? {
            let buttons = tabBar.subviews
                .filter { String(describing: type(of: $0)).contains("TabBarButton") }
                .sorted { $0.frame.minX < $1.frame.minX }
            if let idx = buttons.firstIndex(where: { $0.frame.contains(point) }) {
                return idx
            }
            let count = max(buttons.count, 5)
            let idx = Int(point.x / max(tabBar.bounds.width, 1) * CGFloat(count))
            return min(max(idx, 0), count - 1)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            guard let tabBar = gestureRecognizer.view as? UITabBar else { return true }
            let point = touch.location(in: tabBar)
            if let idx = buttonIndex(point, in: tabBar), idx == currentTab {
                retapCandidate = idx
            } else {
                retapCandidate = nil
            }
            return true
        }

        @objc func handle(_ gesture: UITapGestureRecognizer) {
            guard let idx = retapCandidate else { return }
            retapCandidate = nil
            onRetap?(idx)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
