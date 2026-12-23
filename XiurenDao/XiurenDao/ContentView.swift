// 秀人岛 — 四页签根视图（深色优先），Dock 为自绘单元素玻璃栏。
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
    @State private var dockCollapsed = false
    @State private var keyboardVisible = false
    @State private var collapseAmount: CGFloat = 0
    @StateObject private var dockState = DockState()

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
        TabView(selection: $selectedTab) {
            NavigationStack {
                FeedView(feedKey: "home", listPath: "/", title: "热点", isHome: true)
                    .toolbar(.hidden, for: .tabBar)
            }
            .tabItem { Label(tabs[0].title, systemImage: tabs[0].icon) }
            .tag(0)

            NavigationStack {
                CategoryView()
                    .toolbar(.hidden, for: .tabBar)
            }
            .tabItem { Label(tabs[1].title, systemImage: tabs[1].icon) }
            .tag(1)

            NavigationStack {
                DownloadedView()
                    .toolbar(.hidden, for: .tabBar)
            }
            .tabItem { Label(tabs[2].title, systemImage: tabs[2].icon) }
            .tag(2)

            NavigationStack {
                SettingsView()
                    .toolbar(.hidden, for: .tabBar)
            }
            .tabItem { Label(tabs[3].title, systemImage: tabs[3].icon) }
            .tag(3)
        }
        .tint(XTheme.accent)
        .preferredColorScheme(.dark)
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

    // MARK: - 单元素形变 Dock

    /// 同一条玻璃 Dock 本体形变：左边缘（20pt）与底边（24pt，盒子基准）锚定，
    /// 高度 68pt 不变，宽度随 collapseAmount 在整条与 Ø68 圆之间连续变化；页签位置随
    /// 形变汇聚到圆心，非当前页淡出，当前页图标+页名留在圆内。
    private var morphDock: some View {
        GeometryReader { geo in
            let expandedWidth = max(geo.size.width - 40, 68)
            let width = expandedWidth + (68 - expandedWidth) * collapseAmount
            let itemWidth = expandedWidth / CGFloat(tabs.count)
            ZStack {
                // 当前页高亮胶囊，随形变收成圆内衬
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.16))
                    .frame(width: (itemWidth - 6) + (60 - (itemWidth - 6)) * collapseAmount,
                           height: 58)
                    .position(x: dockItemX(selectedTab, itemWidth: itemWidth), y: 34)
                    .opacity(1 - collapseAmount * 0.45)
                ForEach(tabs.indices, id: \.self) { idx in
                    VStack(spacing: 3) {
                        Image(systemName: tabs[idx].dockIcon)
                            .font(.system(size: 22))
                            .frame(width: 30, height: 26)
                        Text(tabs[idx].title)
                            .font(.system(size: 11))
                    }
                    .foregroundColor(idx == selectedTab ? XTheme.accent : XTheme.secondary)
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
        // 详情页 Dock 瞬时隐藏/恢复，不做下滑淡出动画：动画与导航 push/pop
        // 转场叠加，Dock 玻璃在转场帧里留重影（美人图 1.0.10 录屏）。形变动画不受影响。
        .opacity(dockState.detailCount == 0 && !keyboardVisible ? 1 : 0)
        .allowsHitTesting(dockState.detailCount == 0 && !keyboardVisible)
        .animation(nil, value: dockState.detailCount)
        .animation(.easeInOut(duration: 0.2), value: keyboardVisible)
        .accessibilityLabel(dockCollapsed ? "展开 Dock，当前页\(tabs[selectedTab].title)" : "Dock")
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
        } else {
            selectedTab = idx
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
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(),
                                in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        } else {
            content
                .background(RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(.ultraThinMaterial))
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .stroke(Color.white.opacity(0.22), lineWidth: 0.8))
                .shadow(color: Color.black.opacity(0.45),
                        radius: 14, x: 0, y: 6)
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
