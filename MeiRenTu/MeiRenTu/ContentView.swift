// 美人图 — 根视图：五页 ZStack 常驻交叉淡化（盒子式，Jonny 2026-12-24），
// Dock 为自绘单元素玻璃栏。已访问页常驻：首次点到才挂载（避免启动时
// 首页/精选/合集三路网络加载+封面图并发），挂载后不卸载，切页纯淡化。
// Dock 形变收起（Jonny 2026-12-23 1.0.8 真机反馈后定）：一个 Dock 本体收起——
// 左边缘与底边锚定不动、高度 68pt 不变，宽度连续缩到 Ø68pt 圆形（当前页图标
// 22pt + 页名 11pt），其他页签随收缩汇聚淡出；展开反向拉宽。禁止藏系统栏+叠
// 独立圆钮的双元素切换（1.0.8 就是这么被否的：无缩放动画、位置不跟随 Dock）。
// 上滑收起、下滑展开；收起时点圆第一下只展开，不触发重点击；展开后重点击
// 当前页：多级逐级返回，到首页后再点回顶部；单级点回顶部。详情页无 Dock。
import SwiftUI
import UIKit
import Combine

struct ContentView: View {
    @State private var tab: AppTab = .home
    /// 已访问页集合：首次访问挂载后常驻（盒子式交叉淡化前提），
    /// 未访问页不挂载，其 .task/onAppear 不在启动时触发。
    @State private var visitedTabs: Set<AppTab> = [.home]
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var scrollTokens: [AppTab: Int] = [:]
    @State private var dockCollapsed = false
    @State private var keyboardVisible = false
    @State private var collapseAmount: CGFloat = 0
    @StateObject private var dockState = DockState()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // 盒子式页面切换（照 SourceBox RootView.page()）：已访问页
        // 常驻 ZStack，纯交叉淡入淡出，无滑动缩放；各页导航栈独立保留。
        ZStack {
            ForEach(AppTab.allCases) { t in
                if visitedTabs.contains(t) {
                    page(t) { stack(for: t) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(MTheme.text(scheme))
        .environmentObject(dockState)
        .background(DockScrollInstaller { collapse in
            setDockCollapsed(collapse)
        })
        .overlay { morphDock }
        // Dock 键盘规则（Jonny 2026-12-24 模板）：键盘弹起 Dock 隐藏、不浮在
        // 键盘上方，收起恢复。全局监听，覆盖搜索输入框等一切文本输入处。
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in
            if !keyboardVisible {
                keyboardVisible = true
                AppLog.shared.log("dock keyboard hide")
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in
            if keyboardVisible {
                keyboardVisible = false
                AppLog.shared.log("dock keyboard show")
            }
        }
    }

    /// 页面切换纯交叉淡化（参数照盒子原样）：整页合成一层再做
    /// opacity 动画，GPU 单 quad 淡化；非当前页不接点击/手势。
    private func page<Content: View>(_ item: AppTab,
                                     @ViewBuilder content: () -> Content) -> some View {
        let active = tab == item
        return content()
            .compositingGroup()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .zIndex(active ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: tab)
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
                    SettingsView(scrollTopToken: scrollTokens[t] ?? 0,
                                 isActive: tab == .settings)
                }
            }
            .toolbar(.hidden, for: .tabBar)
            .navigationDestination(for: GalleryItem.self) { item in
                DetailView(item: item)
            }
            .navigationDestination(for: String.self) { keyword in
                FeedView(kind: .search(keyword), title: keyword,
                         path: pathBinding(for: t))
                    .toolbar(.hidden, for: .tabBar)
            }
            .navigationDestination(for: GroupRoute.self) { group in
                FeedView(kind: .group(group), title: group.name,
                         path: pathBinding(for: t))
                    .toolbar(.hidden, for: .tabBar)
            }
            .navigationDestination(for: DownloadedSet.self) { set in
                LocalDetailView(set: set)
            }
        }
    }

    // MARK: - 单元素形变 Dock

    /// 当前页胶囊（秀人岛 Dock 按钮玻璃，Jonny 2026-12-25 定换上）：
    /// 浅色白 0.88 玻璃 + 深字，深色 0.07/0.07/0.09 不透明度 0.88 + 白字，
    /// 与秀人岛 XTheme.dockPill / dockSelected 原值一致；iOS 26+ 再叠
    /// tint 黑 0.30 的交互式玻璃（与秀人岛同一 glassEffect）；低系统走
    /// B 近似（省电优先）：ultraThinMaterial 打底 + LowGlassOverlay 解析
    /// 覆盖层，rim/innerShadow/fresnel/topRefl 按 Jonny GlassLab 参数
    /// （模块2·自定义，2026-12-25 参数码解码核对存档一致）原数值绘制，
    /// 不冒充参数原效果。Dock 本体玻璃不变。
    // 1.0.19 修真机没生效：照秀人岛原样用动态 UIColor 按 trait 取色，
    // 不走 Environment colorScheme（容器客体里环境值与页面实际深浅
    // 可能不一致，1.0.18 浅色页仍渲染深色胶囊+白字）；浅色不再叠
    // 黑 tint（会把白玻璃压成黑胶囊），深色保留秀人岛黑 tint 0.30。
    private var selectionPillFill: Color {
        Color(UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 0.88)
                : UIColor.white.withAlphaComponent(0.88)
        })
    }

    private var selectionText: Color {
        Color(UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white
                : UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0,
                          blue: 19.0 / 255.0, alpha: 1)
        })
    }

    @ViewBuilder
    private var selectionPill: some View {
        if #available(iOS 26.0, *) {
            Capsule(style: .continuous)
                .fill(selectionPillFill)
                .glassEffect(scheme == .dark
                             ? .regular.tint(Color.black.opacity(0.30)).interactive()
                             : .regular.interactive(),
                             in: Capsule(style: .continuous))
        } else {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(Capsule(style: .continuous).fill(selectionPillFill))
                .overlay(LowGlassOverlay(dark: scheme == .dark, cornerRadius: 29)
                    .clipShape(Capsule(style: .continuous))
                    .allowsHitTesting(false))
        }
    }

    /// 同一条玻璃 Dock 本体形变：左边缘（20pt）与底边（24pt，盒子基准）锚定，
    /// 高度 68pt 不变，宽度随 collapseAmount 在整条与 Ø68 圆之间连续变化；页签位置随
    /// 形变汇聚到圆心，非当前页淡出，当前页图标+页名留在圆内。
    private var morphDock: some View {
        GeometryReader { geo in
            let expandedWidth = max(geo.size.width - 40, 68)
            let width = expandedWidth + (68 - expandedWidth) * collapseAmount
            let itemWidth = expandedWidth / CGFloat(AppTab.allCases.count)
            ZStack {
                // 当前页高亮胶囊（盒子配色，Jonny 2026-12-24），随形变收成圆内衬
                selectionPill
                    .frame(width: (itemWidth - 6) + (60 - (itemWidth - 6)) * collapseAmount,
                           height: 58)
                    .position(x: dockItemX(tab, itemWidth: itemWidth), y: 34)
                    .opacity(1 - collapseAmount * 0.45)
                ForEach(AppTab.allCases) { t in
                    VStack(spacing: 3) {
                        Image(systemName: dockIcon(t))
                            .font(.system(size: 22,
                                          weight: t == tab ? .semibold : .regular))
                            .frame(width: 30, height: 26)
                        Text(t.title)
                            .font(.system(size: 11,
                                          weight: t == tab ? .bold : .regular))
                    }
                    // 秀人岛配色：当前页浅色深字/深色白字，非当前 primary 0.62
                    .foregroundColor(t == tab ? selectionText
                                     : Color.primary.opacity(0.62))
                    .frame(width: itemWidth, height: 68)
                    .scaleEffect(t == tab ? 1 : 1 - collapseAmount * 0.2)
                    .opacity(t == tab ? 1 : max(0, 1 - collapseAmount * 1.6))
                    .position(x: dockItemX(t, itemWidth: itemWidth), y: 34)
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
        // 详情页 Dock 瞬时隐藏/恢复，不做下滑淡出动画：旧动画与导航 push/pop
        // 转场叠加，Dock 玻璃在转场帧里留重影（1.0.10 录屏）。形变动画不受影响。
        .opacity(dockState.detailCount == 0 && !keyboardVisible ? 1 : 0)
        .allowsHitTesting(dockState.detailCount == 0 && !keyboardVisible)
        .animation(nil, value: dockState.detailCount)
        .animation(.easeInOut(duration: 0.2), value: keyboardVisible)
        .accessibilityLabel(dockCollapsed ? "展开 Dock，当前页\(tab.title)" : "Dock")
    }

    /// 页签中心 x：展开时均分，收起时全部汇聚到圆心 34（当前页留下，其余淡出）
    private func dockItemX(_ t: AppTab, itemWidth: CGFloat) -> CGFloat {
        let expandedX = (CGFloat(t.rawValue) + 0.5) * itemWidth
        return expandedX + (34 - expandedX) * collapseAmount
    }

    private func dockIcon(_ t: AppTab) -> String {
        switch t {
        case .home: return "house.fill"
        case .featured: return "sparkles"
        case .collections: return "square.stack.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .settings: return "gearshape.fill"
        }
    }

    /// Dock 点按：收起态第一下只展开；展开态点当前页重点击、点其他页切页
    private func dockTapped(at location: CGPoint, itemWidth: CGFloat) {
        if dockCollapsed || collapseAmount > 0.5 {
            setDockCollapsed(false)
            return
        }
        let idx = min(max(Int(location.x / max(itemWidth, 1)), 0),
                      AppTab.allCases.count - 1)
        guard let t = AppTab(rawValue: idx) else { return }
        if t == tab {
            retap(idx)
        } else if visitedTabs.contains(t) {
            AppLog.shared.log("page switch tab=\(t.title)")
            // spring 只驱动 Dock 高亮胶囊滑动（照盒子）；页面淡化
            // 由 page() 的 easeInOut(0.25) 接管，互不干扰。
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                tab = t
            }
        } else {
            // 首次访问：先挂载（opacity 0 一帧，.task 此时启动加载），
            // 下一帧再切页，才能走完整的交叉淡入而不是直接弹出。
            visitedTabs.insert(t)
            AppLog.shared.log("page switch tab=\(t.title) first-visit")
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    tab = t
                }
            }
        }
    }

    private func setDockCollapsed(_ collapse: Bool) {
        guard dockState.detailCount == 0, !keyboardVisible else { return }
        guard collapse != dockCollapsed else { return }
        AppLog.shared.log("dock \(collapse ? "collapse" : "expand") tab=\(tab.title)")
        dockCollapsed = collapse
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            collapseAmount = collapse ? 1 : 0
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

/// Dock 玻璃（Jonny 2026-12-23：尽可能用系统液态玻璃）：iOS 26+ 系统
/// glassEffect 交互式液态玻璃，形变全程同一玻璃体随宽度连续变形；
/// iOS 16/17 走 B 近似（Jonny 2026-12-23 18:41 选定，省电优先）：
/// ultraThinMaterial 打底 + 解析覆盖层，rim/innerShadow/fresnel/topRefl/
/// contour/shadow 按他的 GlassLab 参数（模块2·自定义）原公式原数值绘制。
/// 缺外圈约 3pt bend 折射、frost 精确量与饱和度——已接受的近似，
/// 不冒充参数原效果。零滚动采样：覆盖层只随形变尺寸重绘。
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
                // contour：轮廓外侧暗线，侧边最强、上下极点为零
                // （原式 strength=mix(0.31,0.61,dark)×contour1，g 在 sd=0.08 处峰值）
                .overlay(RoundedRectangle(cornerRadius: 34.5, style: .continuous)
                    .stroke(LinearGradient(
                        colors: [.black.opacity(scheme == .dark ? 0.61 : 0.31),
                                 .clear, .clear,
                                 .black.opacity(scheme == .dark ? 0.61 : 0.31)],
                        startPoint: .leading, endPoint: .trailing),
                        lineWidth: 1)
                    .padding(-0.5)
                    .allowsHitTesting(false))
                // shadow：yOff=2+0.02×68=3.36，rad=6+0.06×68=10.08，
                // 峰值压暗 shadow0.308×0.5≈0.154（sh² 衰减近似）
                .shadow(color: Color.black.opacity(0.154), radius: 10.08, x: 0, y: 3.36)
        }
    }
}

/// 低版本解析覆盖层：逐层内缩描边积分原着色器径向模式的解析项。
/// 参数原数值：rim 1.5、innerShadow 0.36194、fresnel 0.35、topRefl 0.1、
/// bevel 30、halo 0.35（原式未用，不画）。depth 为距边缘深度 pt。
struct LowGlassOverlay: View {
    var dark: Bool
    /// 覆盖层圆角：Dock 本体 34，选中胶囊 29（高 58 的胶囊半径）
    var cornerRadius: CGFloat = 34
    var body: some View {
        Canvas { ctx, size in
            let h = size.height
            let minHalf = min(size.width, h) / 2
            // topRefl：glass += topR×0.1×(1,1,0.72)×0.30，
            // topR=(1-smoothstep(-0.05,0.75,ny))×0.6+0.02，峰值约 0.019
            let topGrad = Gradient(stops: [
                .init(color: Color(red: 1, green: 1, blue: 0.72).opacity(0.019), location: 0),
                .init(color: .clear, location: 0.875),
            ])
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(topGrad,
                                           startPoint: CGPoint(x: size.width / 2, y: 0),
                                           endPoint: CGPoint(x: size.width / 2, y: h)))
            // 逐层描边：depth 0…15（innerShadow 带宽 0.5×bevel=15）
            for step in 0..<30 {
                let depth = CGFloat(step) * 0.5 + 0.25
                let inset = depth
                guard size.width > inset * 2 + 2, h > inset * 2 + 2 else { break }
                let rect = CGRect(x: inset, y: inset,
                                  width: size.width - inset * 2,
                                  height: h - inset * 2)
                let radius = max(cornerRadius - inset, 0)
                let path = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                // rim：(rimLine×studio + rimGlow)×rim1.5×0.55
                // rimLine=exp(-depth/1.4)，rimGlow=exp(-depth/4.5)×0.18
                // studio 方向权重：右 0.9 / 左 0.55 / 下 0.2 / 上≈0（fall 衰减）
                let rimLine = exp(-depth / 1.4)
                let rimGlow = exp(-depth / 4.5) * 0.18
                // fresnel：0.35×(1-t)²×(0.4+0.6×studio)×0.22，t=depth/(0.7×minHalf)
                let t = min(depth / (0.7 * minHalf), 1)
                let edgeF = (1 - t) * (1 - t)
                // border：exp(-depth/0.8)，深色 +0.22 / 浅色 ×(1-0.10)
                let border = exp(-depth / 0.8)
                func lightAlpha(_ studio: CGFloat) -> CGFloat {
                    var a = (rimLine * studio + rimGlow) * 1.5 * 0.55
                    a += 0.35 * edgeF * (0.4 + 0.6 * studio) * 0.22
                    if dark { a += border * 0.22 }
                    return min(a, 1) * 0.5   // 0.5pt 步进积分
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
                // innerShadow：压暗 innerShadow0.36194×innerBand×innerDir×0.28
                // innerBand=(1-depth/15)^1.5；innerDir 上 1.0 / 左 1.4 / 右 0.3 / 下 0.15
                // （第二带项在 depth≈13.5 处小峰，一并计入近似）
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

/// 详情页可见计数：详情页不显示 Dock、也不显示收起圆钮（现行行为不变）
final class DockState: ObservableObject {
    @Published var detailCount = 0
}

/// 滚动方向检测：给窗口里每个 UIScrollView 挂同步 pan 手势（不拦截滚动），
/// 手指累计上滑 ≥56pt 且纵向占优 → 收起；累计下滑 ≥56pt → 展开；触发后重置锚点防抖。
/// 横向翻页（查看器）纵向不占优，不误触发；详情页由 ContentView 的 detailCount 挡住。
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
        // 推入页的 ScrollView 可能晚一帧出现，补扫一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Self.install(from: uiView) }
    }

    static func install(from view: UIView) {
        guard let window = view.window else { return }
        var scrollViews: [UIScrollView] = []
        collect(window, into: &scrollViews)
        for sv in scrollViews {
            let installed = sv.gestureRecognizers?.contains {
                ($0 as? UIPanGestureRecognizer)?.delegate === Handler.shared
            } ?? false
            if installed { continue }
            let pan = UIPanGestureRecognizer(target: Handler.shared,
                                             action: #selector(Handler.handle(_:)))
            pan.cancelsTouchesInView = false
            pan.delegate = Handler.shared
            sv.addGestureRecognizer(pan)
        }
    }

    private static func collect(_ view: UIView, into out: inout [UIScrollView]) {
        if let sv = view as? UIScrollView { out.append(sv) }
        for sub in view.subviews { collect(sub, into: &out) }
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
