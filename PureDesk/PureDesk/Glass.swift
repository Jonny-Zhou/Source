import SwiftUI

// 系统玻璃：iOS 26+ 用系统 glassEffect，低系统回退系统材质（Jonny 定案：全调用系统组件）。
struct SystemGlass: ViewModifier {
    var cornerRadius: CGFloat = 24
    var interactive: Bool = false
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular,
                                in: .rect(cornerRadius: cornerRadius))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        }
    }
}

extension View {
    func systemGlass(cornerRadius: CGFloat = 24, interactive: Bool = false) -> some View {
        modifier(SystemGlass(cornerRadius: cornerRadius, interactive: interactive))
    }
}

// 玻璃胶囊按钮（编辑/完成/搜索等），系统玻璃 + 系统按钮手感。
struct GlassCapsuleButton: View {
    var title: String
    var systemImage: String? = nil
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .systemGlass(cornerRadius: 20, interactive: true)
    }
}
