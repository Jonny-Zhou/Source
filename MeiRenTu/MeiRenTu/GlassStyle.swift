// 美人图 — 全局液态玻璃（调用系统）+ 非黑即白
// iOS 26+ 走系统 glassEffect；低系统给系统磨砂材质回退，不自绘仿玻璃。
// 字体非黑即白：浅色全黑、深色全白，次要信息只靠字号字重。
import SwiftUI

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
