import SwiftUI
import UIKit

// 图标渲染：真实商店图（heic/png），深浅随系统外观自动切换（iOS 18 图标外观档）。
enum IconLoader {
    private static var cache: [String: UIImage] = [:]
    static func image(named name: String) -> UIImage? {
        if let c = cache[name] { return c }
        for ext in ["heic", "png", "jpg"] {
            if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "SeedIcons"),
               let img = UIImage(contentsOfFile: url.path) {
                cache[name] = img; return img
            }
            if let url = Bundle.main.url(forResource: name, withExtension: ext),
               let img = UIImage(contentsOfFile: url.path) {
                cache[name] = img; return img
            }
        }
        return nil
    }
}

struct AppIconView: View {
    var app: DeskApp
    var size: CGFloat
    @EnvironmentObject var store: DeskStore
    @Environment(\.colorScheme) var scheme

    private var effectiveDark: Bool {
        switch store.settings.iconMode {
        case .dark: return true
        case .light, .tinted: return false
        case .auto: return scheme == .dark
        }
    }

    var body: some View {
        let radius = size * 0.2237
        ZStack {
            if let file = app.iconFile {
                let name = (effectiveDark ? (app.darkIconFile ?? file) : file)
                if let img = IconLoader.image(named: name) ?? IconLoader.image(named: file) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .saturation(store.settings.iconMode == .tinted ? 0 : 1)
                        .overlay {
                            if store.settings.iconMode == .tinted {
                                Color(hex: store.settings.tintHex).blendMode(.color).opacity(0.85)
                            }
                        }
                } else {
                    fallback(radius: radius)
                }
            } else {
                fallback(radius: radius)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    private func fallback(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.accentColor.gradient)
            .overlay(
                Text(String(app.name.prefix(1)))
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(.white)
            )
    }
}

// 角标（规格：高 = 图标×0.29，字 13pt 等比，中心偏移 ±0.41×边长，红 #FF3B30）
struct BadgeView: View {
    var count: Int
    var iconSize: CGFloat
    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.system(size: iconSize * 0.191, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, iconSize * 0.088)
                .frame(minWidth: iconSize * 0.294, minHeight: iconSize * 0.294)
                .background(Color(red: 1, green: 0.231, blue: 0.188), in: Capsule())
                .offset(x: iconSize * 0.41, y: -iconSize * 0.41)
        }
    }
}

// 文件夹图标（规格：系统玻璃底，3×3 小图标 16pt，间距 4pt，内边距 6pt）
struct FolderIconView: View {
    var members: [String]
    var size: CGFloat
    var body: some View {
        let radius = size * 0.2237
        let mini = size * (16.0 / 68.0)
        let gap = size * (4.0 / 68.0)
        ZStack {
            Color.clear
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(mini), spacing: gap), count: 3),
                      spacing: gap) {
                ForEach(Array(members.prefix(9)), id: \.self) { id in
                    if let app = Catalog.app(id) {
                        AppIconView(app: app, size: mini)
                    }
                }
            }
            .padding(size * (6.0 / 68.0))
        }
        .frame(width: size, height: size)
        .systemGlass(cornerRadius: radius)
    }
}
