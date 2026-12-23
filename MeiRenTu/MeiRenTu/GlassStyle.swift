// 美人图 — 全局液态玻璃（调用系统）+ 非黑即白
// iOS 26+ 走系统 glassEffect；低系统给系统磨砂材质回退，不自绘仿玻璃。
// 字体非黑即白：浅色全黑、深色全白，次要信息只靠字号字重。
import SwiftUI
import UIKit

enum MTheme {
    static func text(_ scheme: ColorScheme) -> Color { scheme == .dark ? .white : .black }
    static func bg(_ scheme: ColorScheme) -> Color { scheme == .dark ? .black : .white }
    static func placeholder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.12) : Color(white: 0.92)
    }
}

/// 系统液态玻璃修饰器
struct GlassModifier: ViewModifier {
    var radius: CGFloat = 24
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                                lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.14),
                        radius: 14, x: 0, y: 6)
        }
    }
}

extension View {
    func glass(radius: CGFloat = 24) -> some View { modifier(GlassModifier(radius: radius)) }
    func glassCapsule() -> some View { modifier(GlassModifier(radius: 999)) }
}

/// 字节数格式化
func formatBytes(_ bytes: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowedUnits = [.useKB, .useMB, .useGB]
    return f.string(fromByteCount: bytes)
}


// MARK: - 屏幕边缘返回
// 自定义顶栏隐藏系统导航栏后，系统边缘返回手势会被关掉；
// 这里把 UINavigationController 的 interactivePopGestureRecognizer 重新打开。
extension UINavigationController: UIGestureRecognizerDelegate {
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

struct EdgeSwipeBackModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.background(EdgeSwipeBackEnabler().frame(width: 0, height: 0))
    }
}

private struct EdgeSwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }
    func updateUIViewController(_ vc: UIViewController, context: Context) {
        DispatchQueue.main.async {
            var responder: UIResponder? = vc
            while let r = responder {
                if let nav = r as? UINavigationController {
                    nav.interactivePopGestureRecognizer?.isEnabled = true
                    nav.interactivePopGestureRecognizer?.delegate = nav
                    return
                }
                responder = r.next
            }
            // SwiftUI 的导航控制器不在 responder 链上时，从窗口里找
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let window = scene.windows.first(where: { $0.isKeyWindow }) {
                func findNav(_ vc: UIViewController?) -> UINavigationController? {
                    guard let vc else { return nil }
                    if let nav = vc as? UINavigationController { return nav }
                    for child in vc.children {
                        if let nav = findNav(child) { return nav }
                    }
                    return findNav(vc.presentedViewController)
                }
                if let nav = findNav(window.rootViewController) {
                    nav.interactivePopGestureRecognizer?.isEnabled = true
                    nav.interactivePopGestureRecognizer?.delegate = nav
                }
            }
        }
    }
}

extension View {
    func edgeSwipeBack() -> some View { modifier(EdgeSwipeBackModifier()) }
}

// MARK: - 返回位置记忆（Jonny 2026-12-24 看图手势模板）
// 进详情/看图前记下本页 UIScrollView 的 contentOffset，返回时若位置被
// SwiftUI 重置（跳顶部）则无动画恢复原位；位置本来就保留时不做任何事。
// 每页一个 keeper（@StateObject），标记视图挂在滚动内容 background 上，
// 沿 superview 链找最近的 UIScrollView（即本页滚动视图，不串页）。
final class ScrollPositionKeeper: ObservableObject {
    private weak var scrollView: UIScrollView?
    private weak var markerView: UIView?
    private var savedOffset: CGPoint?

    func attach(marker: UIView) {
        markerView = marker
        if scrollView == nil { scrollView = Self.findScrollView(from: marker) }
    }

    /// 离开本页（push 详情/present 看图/切页）时记下当前位置
    func capture() {
        if scrollView == nil, let markerView {
            scrollView = Self.findScrollView(from: markerView)
        }
        guard let scrollView else { return }
        savedOffset = scrollView.contentOffset
    }

    /// 回到本页时恢复：仅当当前偏移与记下位置明显不一致（被重置）才动手，
    /// 且只在布局后一帧内执行，不与用户随后的手动滚动打架。
    func restore() {
        guard let saved = savedOffset else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.scrollView == nil, let marker = self.markerView {
                self.scrollView = Self.findScrollView(from: marker)
            }
            guard let sv = self.scrollView,
                  abs(sv.contentOffset.y - saved.y) > 2 else { return }
            sv.setContentOffset(saved, animated: false)
            AppLog.shared.log("scroll restore y=\(Int(saved.y))")
        }
    }

    private static func findScrollView(from view: UIView) -> UIScrollView? {
        var current: UIView? = view
        while let v = current {
            if let sv = v as? UIScrollView { return sv }
            current = v.superview
        }
        return nil
    }
}

struct ScrollKeeperMarker: UIViewRepresentable {
    let keeper: ScrollPositionKeeper
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { keeper.attach(marker: uiView) }
    }
}

extension Color {
    /// "#RRGGBB" / "#RGB" 站点颜色
    init?(hex: String?) {
        guard var h = hex?.trimmingCharacters(in: .whitespaces), h.hasPrefix("#") else { return nil }
        h.removeFirst()
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = UInt64(h, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}
