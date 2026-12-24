// 秀人岛 — 玻璃质感与主题
// 玻璃参数（Jonny 2026-12-22 02:45 CST 自己摸索的径向套）：
//   refractionMode 0, bend 0.2667, bevel 30, decay 12, frost 2.5397,
//   rim 1.5, innerShadow 0.3619, fresnel 0.35, saturation 0.9961,
//   shadow 0.3079, sharpFrac 0.29, veilLight 0, veilDark 0.28,
//   wideFrost 0, peakDisp 16, profileP 2.2, radius 24
// 回退近似映射（iOS 16–25）：
//   frost 2.5397      -> 系统 ultraThinMaterial 打底（模糊+饱和近似）
//   veilDark 0.28     -> material 上叠黑色 0.28 深色罩
//   rim 1.5           -> 1.5pt 上下 rim 高光线（上强下弱，decay 12 近似为渐变衰减）
//   bevel 30          -> rim 高光集中于边缘带，渐变中段快速衰减（sharpFrac 0.29）
//   innerShadow 0.3619-> 内侧黑色 0.3619 模糊描边
//   shadow 0.3079     -> 外投影黑色 0.3079
//   radius 24         -> 圆角 24（胶囊取高度一半时由调用方传入）
//   refractionMode 0 / bend / peakDisp / profileP / fresnel：径向折射项，
//   系统 material 无对应通道，回退路径不模拟；iOS 26+ 走系统 glassEffect。
import SwiftUI
import UIKit

/// 玻璃参数常量（Jonny 径向套，见文件头注释）
struct GlassParams {
    static let refractionMode: Double = 0
    static let bend: Double = 0.2667
    static let bevel: Double = 30
    static let decay: Double = 12
    static let frost: Double = 2.5397
    static let rim: Double = 1.5
    static let innerShadow: Double = 0.3619
    static let fresnel: Double = 0.35
    static let saturation: Double = 0.9961
    static let shadow: Double = 0.3079
    static let sharpFrac: Double = 0.29
    static let veilLight: Double = 0
    static let veilDark: Double = 0.28
    static let wideFrost: Double = 0
    static let peakDisp: Double = 16
    static let profileP: Double = 2.2
    static let radius: CGFloat = 24
}

/// 主题色板（Jonny 2026-12-24：浅色跟系统）：深色值原样保留，
/// 浅色为对应浅底深字；动态色随系统外观自动切换，不再强制深色。
/// 图上叠字/查看器黑底不走这里，保持白字黑底。
enum XTheme {
    private static func dyn(light: (Double, Double, Double),
                            dark: (Double, Double, Double)) -> Color {
        Color(UIColor { trait in
            let c = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0 / 255.0, green: c.1 / 255.0,
                           blue: c.2 / 255.0, alpha: 1)
        })
    }

    static let bg = dyn(light: (246, 246, 248), dark: (10, 10, 12))            // 浅 #F6F6F8 / 深 #0A0A0C
    static let card = dyn(light: (255, 255, 255), dark: (22, 22, 26))          // 浅白 / 深 #16161A
    static let elevated = dyn(light: (236, 236, 240), dark: (31, 31, 36))      // 浅 #ECECF0 / 深 #1F1F24
    static let text = dyn(light: (17, 17, 19), dark: (242, 242, 244))          // 浅 #111113 / 深 #F2F2F4
    static let secondary = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.6)
            : UIColor.black.withAlphaComponent(0.6)
    })
    static let accent = Color(red: 232.0 / 255.0, green: 106.0 / 255.0, blue: 146.0 / 255.0) // #E86A92 秀人粉
    static let hairline = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor.black.withAlphaComponent(0.08)
    })
    /// 玻璃深色罩：深色 veilDark 0.28 原样，浅色 veilLight 0 不压暗
    static let glassVeil = Color(UIColor { trait in
        UIColor.black.withAlphaComponent(
            trait.userInterfaceStyle == .dark ? GlassParams.veilDark : GlassParams.veilLight)
    })
    /// Dock 当前页胶囊：深色盒子原值，浅色白胶囊深字
    static let dockPill = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 0.88)
            : UIColor.white.withAlphaComponent(0.88)
    })
    static let dockSelected = dyn(light: (17, 17, 19), dark: (255, 255, 255))
}

/// 玻璃胶囊修饰器：iOS 26+ 优先系统 glassEffect，低版本用参数近似
struct GlassCapsuleModifier: ViewModifier {
    var radius: CGFloat = GlassParams.radius

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(XTheme.glassVeil)
                    }
                )
                .overlay(
                    // 内阴影 0.3619
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(Color.black.opacity(GlassParams.innerShadow), lineWidth: 8)
                        .blur(radius: 6)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                )
                .overlay(
                    // rim 1.5：上沿强高光、下沿弱回光，中段按 decay 衰减
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(0.55), location: 0),
                                    .init(color: Color.white.opacity(0.55 * (1.0 - GlassParams.sharpFrac)), location: 0.18),
                                    .init(color: Color.white.opacity(0.06), location: 0.5),
                                    .init(color: Color.white.opacity(0.22), location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: GlassParams.rim
                        )
                )
                .shadow(color: Color.black.opacity(GlassParams.shadow), radius: 12, x: 0, y: 6)
        }
    }
}

extension View {
    /// 玻璃胶囊（默认圆角 24）
    func glassCapsule(radius: CGFloat = GlassParams.radius) -> some View {
        modifier(GlassCapsuleModifier(radius: radius))
    }

    /// 玻璃底栏（大圆角浮层）
    func glassBar(radius: CGFloat = GlassParams.radius) -> some View {
        modifier(GlassCapsuleModifier(radius: radius))
    }
}

/// 模特首字圆头像
struct ModelAvatar: View {
    let model: String
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Circle().fill(XTheme.accent.opacity(0.85))
            Text(String(model.prefix(1)))
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}

/// 字节数格式化
func formatBytes(_ bytes: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowedUnits = [.useKB, .useMB, .useGB]
    return f.string(fromByteCount: bytes)
}

/// 返回位置记忆（Jonny 2026-12-24 手势模板，与美人图 1.0.14 同款）：
/// 离开本页记 contentOffset，回来若被重置才无动画恢复，位置本来保留则不动。
final class ScrollPositionKeeper: ObservableObject {
    private weak var scrollView: UIScrollView?
    private weak var markerView: UIView?
    private var savedOffset: CGPoint?

    func attach(marker: UIView) {
        markerView = marker
        if scrollView == nil { scrollView = Self.findScrollView(from: marker) }
    }

    func capture() {
        if scrollView == nil, let markerView {
            scrollView = Self.findScrollView(from: markerView)
        }
        guard let scrollView else { return }
        savedOffset = scrollView.contentOffset
    }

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
            XRDLog.write("scroll restore y=\(Int(saved.y))")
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
