// 秀人岛 — 四页签根视图（浅深跟系统），页面 ZStack 常驻交叉淡化（盒子式，
// Jonny 2026-12-24），Dock 为自绘单元素玻璃栏。已访问页常驻：首次点到
// 才挂载（避免启动时热点流+分类预取并发），挂载后不卸载，切页纯淡化。
// Dock 形变收起（Jonny 2026-12-23 批准同步美人图 1.0.9 定稿）：一个 Dock
// 本体收起——左边缘（20pt）与底边（24pt，盒子基准）锚定不动、高度 68pt 不变，
// 宽度连续缩到 Ø68pt 圆形（当前页图标 22pt + 页名 11pt），其他页签随收缩汇聚
// 淡出；展开反向拉宽。禁止藏系统栏+叠独立圆钮的双元素切换（美人图 1.0.8
// 就是这么被否的：无缩放动画、位置不跟随 Dock）。
// 上滑收起、下滑展开（56pt 累计纵向占优）；收起时点圆第一下只展开，不触发
// 回顶/逐级返回；展开后重点击当前页：热点回顶部，分类子流逐级返回。
// 详情页无 Dock。iOS 26+ 系统液态玻璃 glassEffect 同一玻璃体形变，
// iOS 16/17 ultraThinMaterial 回退。
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var selectedTab = 0
    /// 已访问页集合：首次访问挂载后常驻（盒子式交叉淡化前提），
    /// 未访问页不挂载，其 .task/onAppear 不在启动时触发。
    @State private var visitedTabs: Set<Int> = [0]
    @State private var dockCollapsed = false
    @State private var keyboardVisible = false
    @State private var collapseAmount: CGFloat = 0
    @StateObject private var dockState = DockState()
    @Namespace private var dockNamespace

    private struct DockTab {
        let title: String
        let icon: String       // 系统栏图标（栏已隐藏，仅作页签标识）
        let dockIcon: String   // Dock 图标（filled，与美人图一致）
    }

    private let tabs: [DockTab] = [
        DockTab(title: "热点", icon: "flame", dockIcon: "flame.fill"),
        DockTab(title: "分类", icon: "square.grid.2x2", dockIcon: "square.grid.2x2.fill"),
        DockTab(title: "已下载", icon: "arrow.down.circle", dockIcon: "arrow.down.circle.fill"),
        DockTab(title: "设置", icon: "gearshape", dockIcon: "gearshape.fill"),
    ]

    var body: some View {
        // 盒子式页面切换（照 SourceBox RootView.page()）：已访问页
        // 常驻 ZStack，纯交叉淡入淡出，无滑动缩放；各页导航栈独立保留。
        ZStack {
            if visitedTabs.contains(0) {
                page(0) {
                    NavigationStack {
                        FeedView(feedKey: "home", listPath: "/", title: "热点", isHome: true)
                            .toolbar(.hidden, for: .tabBar)
                    }
                }
            }
            if visitedTabs.contains(1) {
                page(1) {
                    NavigationStack {
                        CategoryView()
                            .toolbar(.hidden, for: .tabBar)
                    }
                }
            }
            if visitedTabs.contains(2) {
                page(2) {
                    NavigationStack {
                        DownloadedView()
                            .toolbar(.hidden, for: .tabBar)
                    }
                }
            }
            if visitedTabs.contains(3) {
                page(3) {
                    NavigationStack {
                        SettingsView(isActive: selectedTab == 3)
                            .toolbar(.hidden, for: .tabBar)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(XTheme.accent)
        .environmentObject(dockState)
        .background(DockScrollInstaller { collapse in
            setDockCollapsed(collapse)
        })
        .overlay { morphDock }
        // Dock 键盘规则（Jonny 2026-12-24 模板）：键盘弹起 Dock 隐藏、不浮在
        // 键盘上方，收起恢复。全局监听，覆盖搜索/跳页等一切文本输入处。
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in
            if !keyboardVisible {
                keyboardVisible = true
                XRDLog.write("dock keyboard hide")
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in
            if keyboardVisible {
                keyboardVisible = false
                XRDLog.write("dock keyboard show")
            }
        }
    }

    /// 页面切换纯交叉淡化（参数照盒子原样）：整页合成一层再做
    /// opacity 动画，GPU 单 quad 淡化；非当前页不接点击/手势。
    private func page<Content: View>(_ idx: Int,
                                     @ViewBuilder content: () -> Content) -> some View {
        let active = selectedTab == idx
        return content()
            .compositingGroup()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .zIndex(active ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: selectedTab)
    }

    // MARK: - 单元素形变 Dock

    /// 当前页胶囊（与盒子/美人图统一，Jonny 2026-12-25）：恒深色
    /// 0.07/0.07/0.09 不透明度 0.88 + 白字，iOS 26+ 叠 tint 黑 0.30
    /// 交互式玻璃并 matchedGeometry 滑动；低系统同色胶囊。
    @ViewBuilder
    private var selectionPill: some View {
        if #available(iOS 26.0, *) {
            Capsule()
                .fill(Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.88))
                .glassEffect(.regular.tint(Color.black.opacity(0.30)).interactive(), in: Capsule())
                .glassEffectID("dockSelection", in: dockNamespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            Capsule()
                .fill(Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.88))
                .matchedGeometryEffect(id: "dockSelection", in: dockNamespace)
        }
    }

    /// 同一条玻璃 Dock 本体形变：左边缘（20pt）与底边（24pt，盒子基准）锚定，
    /// 高度 68pt 不变，宽度随 collapseAmount 在整条与 Ø68 圆之间连续变化；页签位置随
    /// 形变汇聚到圆心，非当前页淡出，当前页图标+页名留在圆内。
    private var morphDock: some View {
        GeometryReader { geo in
            let expandedWidth = max(geo.size.width - 40, 68)
            let width = expandedWidth + (68 - expandedWidth) * collapseAmount
            let itemWidth = expandedWidth / CGFloat(tabs.count)
            dockBar(width: width, itemWidth: itemWidth)
            .padding(.leading, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .opacity(dockState.detailCount == 0 && !keyboardVisible ? 1 : 0)
        .allowsHitTesting(dockState.detailCount == 0 && !keyboardVisible)
        .animation(nil, value: dockState.detailCount)
        .animation(.easeInOut(duration: 0.25), value: keyboardVisible)
        .accessibilityLabel(dockCollapsed ? "展开 Dock，当前页\(tabs[selectedTab].title)" : "Dock")
    }

    /// 与盒子统一：GlassEffectContainer(spacing: 6) 包 Dock 本体+选中胶囊，
    /// 本体 .regular 玻璃 Capsule；低系统 B 近似。阴影黑 0.14/18/6 同盒子。
    @ViewBuilder
    private func dockBar(width: CGFloat, itemWidth: CGFloat) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 6) {
                    dockContent(width: width, itemWidth: itemWidth)
                        .glassEffect(.regular, in: Capsule())
                }
            } else {
                dockContent(width: width, itemWidth: itemWidth)
                    .modifier(DockGlassModifier())
            }
        }
        .frame(width: width, height: 68, alignment: .leading)
        .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
    }

    private func dockContent(width: CGFloat, itemWidth: CGFloat) -> some View {
        ZStack {
            selectionPill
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
                .foregroundColor(idx == selectedTab ? Color.white
                                 : Color.primary.opacity(0.62))
                .frame(width: itemWidth, height: 68)
                .scaleEffect(idx == selectedTab ? 1 : 1 - collapseAmount * 0.2)
                .opacity(idx == selectedTab ? 1 : max(0, 1 - collapseAmount * 1.6))
                .position(x: dockItemX(idx, itemWidth: itemWidth), y: 34)
            }
        }
        .frame(width: width, height: 68)
        .clipShape(Capsule())
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0).onEnded { value in
            dockTapped(at: value.location, itemWidth: itemWidth)
        })
    }

    /// 页签中心 x：展开时均分，收起时全部汇聚到圆心 34（当前页留下，其余淡出）
    private func dockItemX(_ idx: Int, itemWidth: CGFloat) -> CGFloat {
        let expandedX = (CGFloat(idx) + 0.5) * itemWidth
        return expandedX + (34 - expandedX) * collapseAmount
    }

    /// Dock 点按：收起态第一下只展开；展开态点当前页重点击、点其他页切页
    private func dockTapped(at location: CGPoint, itemWidth: CGFloat) {
        if dockCollapsed || collapseAmount > 0.5 {
            setDockCollapsed(false)
            return
        }
        let idx = min(max(Int(location.x / max(itemWidth, 1)), 0), tabs.count - 1)
        if idx == selectedTab {
            retap(idx)
        } else if visitedTabs.contains(idx) {
            XRDLog.write("page switch tab=\(tabs[idx].title)")
            // spring 只驱动 Dock 高亮胶囊滑动（照盒子）；页面淡化
            // 由 page() 的 easeInOut(0.25) 接管，互不干扰。
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                selectedTab = idx
            }
        } else {
            // 首次访问：先挂载（opacity 0 一帧，.task 此时启动加载），
            // 下一帧再切页，才能走完整的交叉淡入而不是直接弹出。
            visitedTabs.insert(idx)
            XRDLog.write("page switch tab=\(tabs[idx].title) first-visit")
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    selectedTab = idx
                }
            }
        }
    }

    private func setDockCollapsed(_ collapse: Bool) {
        guard dockState.detailCount == 0, !keyboardVisible else { return }
        guard collapse != dockCollapsed else { return }
        XRDLog.write("dock \(collapse ? "collapse" : "expand") tab=\(tabs[selectedTab].title)")
        dockCollapsed = collapse
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            collapseAmount = collapse ? 1 : 0
        }
    }

    /// 重点击当前页图标：热点回顶部（原有行为）；分类在子流时逐级返回一层
    /// （详情页无 Dock，不会从详情触发）；其余页根部重点击无动作（原有行为）。
    private func retap(_ idx: Int) {
        switch idx {
        case 0:
            NotificationCenter.default.post(name: .xiurenHomeRetap, object: nil)
        case 1:
            NotificationCenter.default.post(name: .xiurenCategoryRetap, object: nil)
        default:
            break
        }
    }
}

extension Notification.Name {
    static let xiurenHomeRetap = Notification.Name("xiuren.homeRetap")
    static let xiurenCategoryRetap = Notification.Name("xiuren.categoryRetap")
}

/// Dock 玻璃（与美人图定稿一致）：iOS 26+ 系统 glassEffect 交互式液态玻璃，
/// 形变全程同一玻璃体随宽度连续变形；iOS 16/17 系统玻璃调不到，才用系统
/// ultraThinMaterial 磨砂回退。不自绘仿玻璃、不用普通磨砂冒充系统玻璃。
struct DockGlassModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay(LowGlassOverlay(dark: scheme == .dark, cornerRadius: 34)
                .clipShape(Capsule())
                .allowsHitTesting(false))
            .overlay(Capsule()
                .stroke(LinearGradient(
                    colors: [.black.opacity(scheme == .dark ? 0.61 : 0.31),
                             .clear, .clear,
                             .black.opacity(scheme == .dark ? 0.61 : 0.31)],
                    startPoint: .leading, endPoint: .trailing),
                    lineWidth: 1)
                .padding(-0.5)
                .allowsHitTesting(false))
            .shadow(color: Color.black.opacity(0.154), radius: 9.72, x: 0, y: 3.24)
    }
}

/// 低版本解析覆盖层（照盒子原样）：rim 1.5、innerShadow 0.36194、
/// fresnel 0.35、topRefl 0.1、bevel 30 原数值逐层描边积分。
struct LowGlassOverlay: View {
    var dark: Bool
    var cornerRadius: CGFloat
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
                let radius = max(cornerRadius - inset, 0)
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

/// 滚动方向检测：给窗口挂一个同步 pan 手势（不拦截滚动），
/// 手指累计上滑 ≥56pt 且纵向占优 → 收起；累计下滑 ≥56pt → 展开；触发后重置锚点防抖。
/// 横向翻页（查看器）纵向不占优，不误触发；详情页由 ContentView 的 detailCount 挡住。
/// 1.0.37 修复：原先逐个 UIScrollView 挂手势，靠 updateUIView 重扫；秀人岛首屏
/// 骨架 ScrollView 加载后被内容 ScrollView 替换、新页签滚动视图晚创建时，
/// ContentView 不更新就不再重扫，新滚动视图没手势 → 滑动不收回（美人图内容
/// 滚动视图首扫时已在，故正常）。改窗口级手势后与滚动视图增删无关。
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
        // 窗口可能晚一帧挂上，补装一次（已装则跳过）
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
        XRDLog.write("dock gesture installed on window")
    }

    @MainActor final class Handler: NSObject, UIGestureRecognizerDelegate {
        static let shared = Handler()
        var onDirection: ((Bool) -> Void)?
        private var anchor: CGFloat = 0

        @objc func handle(_ gesture: UIPanGestureRecognizer) {
            let t = gesture.translation(in: gesture.view)
            switch gesture.state {
            case .began:
                anchor = t.y
            case .changed:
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
