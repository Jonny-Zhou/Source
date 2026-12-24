// WallGo（壁纸走起）— 四页根视图，Dock 收起模板（盒子基准，Jonny 2026-12-24 定版）：
// 高 68、圆角 34、底距 24、左右 20、图标 22、页名 11、高亮胶囊高 58、
// 4 按钮均分（屏宽-40）、上滑收成 Ø68 圆左下、spring(0.32/0.86)、
// 56pt 纵向占优窗口级手势（学秀人岛 1.0.38）、点圆第一下只展开、详情页无 Dock。
// iOS 26+ 系统液态玻璃；iOS 16/17 ultraThinMaterial + 解析覆盖层 B 近似
// （Jonny GlassLab 参数原数值，见 LowGlassOverlay）。
import SwiftUI
import UIKit

extension Notification.Name {
    /// 窗口 pan 拖动超过 12pt（1.0.15）：收起选项展开区/长按胶囊。
    static let wallGoScrollDrag = Notification.Name("wallGoScrollDrag")
    /// 详情页出现/翻图（object = 壁纸 id）：网格记返回锚点。
    static let wallGoDetailOpened = Notification.Name("wallGoDetailOpened")
}

/// 当前页标记（1.0.16）：常驻页里只有当前页的窗口级长按 recognizer
/// 能接收触摸，非当前页 opacity 0 但 frame 与当前页重叠，不挡会误触发。
private struct WallGoPageActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var wallGoPageActive: Bool {
        get { self[WallGoPageActiveKey.self] }
        set { self[WallGoPageActiveKey.self] = newValue }
    }
}

struct ContentView: View {
    @State private var selectedTab = 0
    /// 已访问页常驻（1.0.16，盒子式交叉淡化）：访问过的页留在
    /// ZStack 里淡入淡出、切回不重建；没访问过的不提前建——
    /// 收藏页缩略图 task、设置页缓存统计 onAppear 不在启动时全触发，
    /// 探索页默认不加载图、首页加载逻辑不变，避免启动重复请求。
    @State private var visitedTabs: Set<Int> = [0]
    @State private var requestedTab = 0
    @State private var dockCollapsed = false
    @State private var collapseAmount: CGFloat = 0
    @State private var scrollTokens: [Int: Int] = [:]
    @StateObject private var dockState = DockState()
    @State private var keyboardVisible = false
    @Namespace private var dockNamespace

    private struct DockTab {
        let title: String
        let icon: String
        let dockIcon: String
    }

    private let tabs: [DockTab] = [
        DockTab(title: "首页", icon: "house", dockIcon: "house.fill"),
        DockTab(title: "探索", icon: "safari", dockIcon: "safari.fill"),
        DockTab(title: "收藏", icon: "heart", dockIcon: "heart.fill"),
        DockTab(title: "设置", icon: "gearshape", dockIcon: "gearshape.fill"),
    ]

    var body: some View {
        // 页面切换照盒子（SourceBox RootView.page()，1.0.16）：
        // 常驻 ZStack 纯交叉淡入淡出，无滑动缩放，参数原样。
        ZStack {
            if visitedTabs.contains(0) {
                page(0) {
                    NavigationStack {
                        HomeView(scrollTopToken: scrollTokens[0] ?? 0)
                            .navigationDestination(for: DetailRoute.self) { DetailView(route: $0) }
                    }
                }
            }
            if visitedTabs.contains(1) {
                page(1) {
                    NavigationStack {
                        ExploreView(scrollTopToken: scrollTokens[1] ?? 0)
                            .navigationDestination(for: DetailRoute.self) { DetailView(route: $0) }
                    }
                }
            }
            if visitedTabs.contains(2) {
                page(2) {
                    NavigationStack {
                        FavoritesView()
                            .navigationDestination(for: DetailRoute.self) { DetailView(route: $0) }
                    }
                }
            }
            if visitedTabs.contains(3) {
                page(3) {
                    NavigationStack {
                        SettingsView()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
        .environmentObject(dockState)
        // Dock 模板规则（Jonny 2026-12-24）：输入法弹起 Dock 隐藏，不被顶到键盘上方
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.easeInOut(duration: 0.25)) { keyboardVisible = true }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeInOut(duration: 0.25)) { keyboardVisible = false }
        }
        .background(DockScrollInstaller { collapse in
            setDockCollapsed(collapse)
        })
        .overlay { morphDock }
    }

    /// 盒子 page() 原样（1.0.16）：compositingGroup 后整页一层
    /// 淡入淡出，非当前页不接触摸。wallGoPageActive 只给窗口级
    /// 长按 recognizer 判当前页，不改淡化参数。
    private func page<Content: View>(_ idx: Int,
                                     @ViewBuilder content: () -> Content) -> some View {
        let active = selectedTab == idx
        return content()
            .environment(\.wallGoPageActive, active)
            .compositingGroup()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .zIndex(active ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: selectedTab)
    }

    // MARK: - 单元素形变 Dock

    private var morphDock: some View {
        GeometryReader { geo in
            let expandedWidth = max(geo.size.width - 40, 68)
            let width = expandedWidth + (68 - expandedWidth) * collapseAmount
            let itemWidth = expandedWidth / CGFloat(tabs.count)
            ZStack {
                // 当前页深色胶囊（1.0.17 照盒子 GlassDock 配色），随形变收成圆内衬
                selectionPillView
                    .frame(width: (itemWidth - 6) + (60 - (itemWidth - 6)) * collapseAmount,
                           height: 58)
                    .position(x: dockItemX(selectedTab, itemWidth: itemWidth), y: 34)
                    .opacity(1 - collapseAmount * 0.45)
                ForEach(tabs.indices, id: \.self) { idx in
                    VStack(spacing: 3) {
                        Image(systemName: tabs[idx].dockIcon)
                            .font(.system(size: 22,
                                          weight: idx == selectedTab ? .semibold : .regular))
                            .frame(width: 30, height: 26)
                        Text(tabs[idx].title)
                            .font(.system(size: 11,
                                          weight: idx == selectedTab ? .bold : .regular))
                    }
                    .foregroundStyle(idx == selectedTab ? Color.white
                                     : Color.primary.opacity(0.62))
                    .frame(width: itemWidth, height: 68)
                    .scaleEffect(idx == selectedTab ? 1 : 1 - collapseAmount * 0.2)
                    .opacity(idx == selectedTab ? 1 : max(0, 1 - collapseAmount * 1.6))
                    .position(x: dockItemX(idx, itemWidth: itemWidth), y: 34)
                }
            }
            .frame(width: width, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .modifier(DockGlassModifier())
            .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                dockTapped(at: value.location, itemWidth: itemWidth)
            })
            .padding(.leading, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .opacity(dockState.detailCount == 0 && !keyboardVisible ? 1 : 0)
        .allowsHitTesting(dockState.detailCount == 0 && !keyboardVisible)
        .animation(nil, value: dockState.detailCount)
        .accessibilityLabel(dockCollapsed ? "展开 Dock，当前页\(tabs[selectedTab].title)" : "Dock")
    }

    /// 当前页胶囊（1.0.17 照盒子 GlassDock.selectionPillView 原样）：
    /// 深色底，iOS 26+ 叠系统玻璃黑 tint；Dock 本体玻璃照旧。
    @ViewBuilder
    private var selectionPillView: some View {
        let pill = Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.88)
        if #available(iOS 26.0, *) {
            Capsule(style: .continuous)
                .fill(pill)
                .glassEffect(.regular.tint(Color.black.opacity(0.30)).interactive(),
                             in: Capsule(style: .continuous))
                .glassEffectID("dockSelection", in: dockNamespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            Capsule(style: .continuous)
                .fill(pill)
                .matchedGeometryEffect(id: "dockSelection", in: dockNamespace)
        }
    }

    private func dockItemX(_ idx: Int, itemWidth: CGFloat) -> CGFloat {
        let expandedX = (CGFloat(idx) + 0.5) * itemWidth
        return expandedX + (34 - expandedX) * collapseAmount
    }

    private func dockTapped(at location: CGPoint, itemWidth: CGFloat) {
        if dockCollapsed || collapseAmount > 0.5 {
            setDockCollapsed(false)
            return
        }
        let idx = min(max(Int(location.x / max(itemWidth, 1)), 0), tabs.count - 1)
        requestedTab = idx
        if idx == selectedTab {
            scrollTokens[idx, default: 0] += 1
        } else if visitedTabs.contains(idx) {
            selectedTab = idx
        } else {
            // 首次访问：先把页建进 ZStack（opacity 0），下一帧再
            // 切过去，淡入才有起点；之后常驻，切回直接淡化。
            visitedTabs.insert(idx)
            DispatchQueue.main.async {
                guard requestedTab == idx else { return }
                selectedTab = idx
            }
        }
    }

    private func setDockCollapsed(_ collapse: Bool) {
        guard dockState.detailCount == 0 else { return }
        guard collapse != dockCollapsed else { return }
        AppLog.shared.log("dock \(collapse ? "collapse" : "expand") tab=\(tabs[selectedTab].title)")
        dockCollapsed = collapse
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            collapseAmount = collapse ? 1 : 0
        }
    }
}

/// Dock 玻璃：iOS 26+ 系统 glassEffect；iOS 16/17 B 近似
/// （ultraThinMaterial + 解析覆盖层，Jonny 2026-12-23 选定，省电优先；
/// 缺外圈约 3pt bend 折射、frost 精确量与饱和度，不冒充原效果）。
struct DockGlassModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(),
                                in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        } else {
            content
                .background(RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(.ultraThinMaterial))
                .overlay(LowGlassOverlay(dark: scheme == .dark)
                    .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                    .allowsHitTesting(false))
                .overlay(RoundedRectangle(cornerRadius: 34.5, style: .continuous)
                    .stroke(LinearGradient(
                        colors: [.black.opacity(scheme == .dark ? 0.61 : 0.31),
                                 .clear, .clear,
                                 .black.opacity(scheme == .dark ? 0.61 : 0.31)],
                        startPoint: .leading, endPoint: .trailing),
                        lineWidth: 1)
                    .padding(-0.5)
                    .allowsHitTesting(false))
                .shadow(color: Color.black.opacity(0.154), radius: 10.08, x: 0, y: 3.36)
        }
    }
}

/// 低版本解析覆盖层（搬美人图 1.0.13）：参数原数值 rim 1.5、
/// innerShadow 0.36194、fresnel 0.35、topRefl 0.1、bevel 30。
struct LowGlassOverlay: View {
    var dark: Bool
    var body: some View {
        Canvas { ctx, size in
            let h = size.height
            let minHalf = min(size.width, h) / 2
            let topGrad = Gradient(stops: [
                .init(color: Color(red: 1, green: 1, blue: 0.72).opacity(0.019), location: 0),
                .init(color: .clear, location: 0.875),
            ])
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(topGrad,
                                           startPoint: CGPoint(x: size.width / 2, y: 0),
                                           endPoint: CGPoint(x: size.width / 2, y: h)))
            for step in 0..<30 {
                let depth = CGFloat(step) * 0.5 + 0.25
                let inset = depth
                guard size.width > inset * 2 + 2, h > inset * 2 + 2 else { break }
                let rect = CGRect(x: inset, y: inset,
                                  width: size.width - inset * 2,
                                  height: h - inset * 2)
                let radius = max(34 - inset, 0)
                let path = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                let rimLine = exp(-depth / 1.4)
                let rimGlow = exp(-depth / 4.5) * 0.18
                let t = min(depth / (0.7 * minHalf), 1)
                let edgeF = (1 - t) * (1 - t)
                let border = exp(-depth / 0.8)
                func lightAlpha(_ studio: CGFloat) -> CGFloat {
                    var a = (rimLine * studio + rimGlow) * 1.5 * 0.55
                    a += 0.35 * edgeF * (0.4 + 0.6 * studio) * 0.22
                    if dark { a += border * 0.22 }
                    return min(a, 1) * 0.5
                }
                let rimGrad = Gradient(stops: [
                    .init(color: .white.opacity(lightAlpha(0.55)), location: 0),
                    .init(color: .white.opacity(lightAlpha(0)), location: 0.5),
                    .init(color: .white.opacity(lightAlpha(0.9)), location: 1),
                ])
                ctx.stroke(path,
                           with: .linearGradient(rimGrad,
                                                 startPoint: CGPoint(x: 0, y: h / 2),
                                                 endPoint: CGPoint(x: size.width, y: h / 2)),
                           lineWidth: 0.5)
                let innerBand = pow(max(1 - depth / 15, 0), 1.5)
                let band2 = max(1 - abs(depth - 13.5) / 7.8, 0) * 0.7
                func darkAlpha(_ dir: CGFloat, _ dir2: CGFloat) -> CGFloat {
                    var a = 0.36194 * innerBand * min(dir + band2 * dir2, 1.6) * 0.28
                    if !dark { a += border * 0.10 }
                    return min(a, 1) * 0.5
                }
                let innerGrad = Gradient(stops: [
                    .init(color: .black.opacity(darkAlpha(1.4, 0.4)), location: 0),
                    .init(color: .black.opacity(darkAlpha(1.0, 0.5)), location: 0.5),
                    .init(color: .black.opacity(darkAlpha(0.3, 0.9)), location: 1),
                ])
                ctx.stroke(path,
                           with: .linearGradient(innerGrad,
                                                 startPoint: CGPoint(x: 0, y: 0),
                                                 endPoint: CGPoint(x: size.width, y: 0)),
                           lineWidth: 0.5)
            }
        }
    }
}

/// 详情页可见计数：详情页不显示 Dock、也不显示收起圆钮
final class DockState: ObservableObject {
    @Published var detailCount = 0
}

/// 滚动方向检测：窗口级同步 pan（秀人岛 1.0.37 修复版，与滚动视图增删无关），
/// 累计上滑 ≥56pt 且纵向占优 → 收起；累计下滑 ≥56pt → 展开。
struct DockScrollInstaller: UIViewRepresentable {
    var onDirection: (Bool) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        Handler.shared.onDirection = onDirection
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        Handler.shared.onDirection = onDirection
        DispatchQueue.main.async { Self.install(from: uiView) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Self.install(from: uiView) }
    }

    static func install(from view: UIView) {
        guard let window = view.window else { return }
        let installed = window.gestureRecognizers?.contains {
            ($0 as? UIPanGestureRecognizer)?.delegate === Handler.shared
        } ?? false
        guard !installed else { return }
        let pan = UIPanGestureRecognizer(target: Handler.shared,
                                         action: #selector(Handler.handle(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = Handler.shared
        window.addGestureRecognizer(pan)
        AppLog.shared.log("dock gesture installed on window")
    }

    @MainActor final class Handler: NSObject, UIGestureRecognizerDelegate {
        static let shared = Handler()
        var onDirection: ((Bool) -> Void)?
        private var anchor: CGFloat = 0
        private var dragNotified = false

        @objc func handle(_ gesture: UIPanGestureRecognizer) {
            let t = gesture.translation(in: gesture.view)
            switch gesture.state {
            case .began:
                anchor = t.y
                dragNotified = false
            case .changed:
                // 滑动收起展开区/长按胶囊（1.0.15）：复用窗口 pan，
                // 不再给 ScrollView 内容挂 SwiftUI DragGesture 抢滚动。
                if !dragNotified, hypot(t.x, t.y) > 12 {
                    dragNotified = true
                    NotificationCenter.default.post(
                        name: .wallGoScrollDrag, object: nil)
                }
                let dy = t.y - anchor
                guard abs(dy) >= 56, abs(dy) > abs(t.x) * 1.2 else { return }
                anchor = t.y
                onDirection?(dy < 0)
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
