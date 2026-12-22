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
