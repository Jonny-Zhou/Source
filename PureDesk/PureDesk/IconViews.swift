//
//  IconViews.swift
//  PureDesk
//
//  图标、名称、删除钮、文件夹图标、抖动——按 iOS 27 主屏幕实测参数绘制。
//

import SwiftUI

// MARK: - 图标图片

enum IconImage {
    private static var cache: [String: UIImage] = [:]

    static func image(file: String) -> UIImage? {
        if let hit = cache[file] { return hit }
        let exts = ["heic", "png", "jpg"]
        for ext in exts {
            if let url = Bundle.main.url(forResource: file, withExtension: ext, subdirectory: "SeedIcons")
                ?? Bundle.main.url(forResource: file, withExtension: ext),
               let image = UIImage(contentsOfFile: url.path) {
                cache[file] = image
                return image
            }
        }
        // 深色变体缺失时回退浅色原图（与 iOS 无深色图标应用同理）。
        if file.hasSuffix("-dark") {
            return image(file: String(file.dropLast("-dark".count)))
        }
        return nil
    }

    /// 图标跟随浅色/深色：深色优先「<file>-dark」变体（MimicStore 同款）。
    static func image(app: DeskApp, dark: Bool) -> UIImage? {
        if dark {
            if let darkFile = app.darkIconFile {
                return image(file: darkFile)
            }
            return image(file: app.iconFile + "-dark")
        }
        return image(file: app.iconFile)
    }
}

struct AppIconImage: View {
    let app: DeskApp
    let size: Double
    let cornerRadius: Double

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let image = IconImage.image(app: app, dark: colorScheme == .dark) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color(white: 0.3)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .pdIconRim(cornerRadius: cornerRadius)
    }
}

// MARK: - 名称

struct IconLabel: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: PDDesign.labelFontSize, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .shadow(color: .black.opacity(PDDesign.labelShadowOpacity),
                    radius: PDDesign.labelShadowRadius, x: 0, y: 0)
            .frame(height: PDDesign.labelLineHeight)
    }
}

// MARK: - 删除钮

/// 删除钮（纯视觉）：点按由中央触摸分发数学判定（TouchController）。
struct MinusBadge: View {
    let title: String
    var body: some View {
        Image(systemName: "minus")
            .font(.system(size: PDDesign.minusBadgeSize * 0.5, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: PDDesign.minusBadgeSize, height: PDDesign.minusBadgeSize)
            .modifier(MinusBadgeGlass())
            .frame(width: PDDesign.minimumTouchSize, height: PDDesign.minimumTouchSize)
            .contentShape(.circle)
            .accessibilityLabel("移除\(title)")
    }
}

/// 删除钮玻璃：iOS 26+ 系统液态玻璃圆钮；低系统回退 iOS 经典浅色圆钮。
struct MinusBadgeGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content.background(Color(white: 0.85), in: .circle)
        }
    }
}

// MARK: - 文件夹图标

struct FolderTile: View {
    let folder: DeskItem
    let metrics: PDMetrics
    let showsLabel: Bool

    var body: some View {
        VStack(spacing: PDDesign.labelSpacing) {
            tile
            if showsLabel {
                IconLabel(title: folder.title)
            }
        }
    }

    private var tile: some View {
        let (mini, gap) = PDDesign.folderMini(iconSize: metrics.iconSize)
        let members = Array((folder.members ?? []).prefix(9))
        return VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { col in
                        let index = row * 3 + col
                        Group {
                            if index < members.count, let app = Catalog.app(members[index]) {
                                AppIconImage(app: app, size: mini,
                                             cornerRadius: mini * PDDesign.iconCornerFraction)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(width: mini, height: mini)
                    }
                }
            }
        }
        .frame(width: metrics.iconSize, height: metrics.iconSize)
        .pdFolderGlass(cornerRadius: metrics.iconCornerRadius)
    }
}

// MARK: - 图标内容（应用 / 文件夹）

struct IconContent: View {
    let item: DeskItem
    let metrics: PDMetrics
    let showsLabel: Bool

    var body: some View {
        Group {
            switch item.kind {
            case .app:
                if let app = Catalog.app(item.appID ?? "") {
                    VStack(spacing: PDDesign.labelSpacing) {
                        AppIconImage(app: app, size: metrics.iconSize,
                                     cornerRadius: metrics.iconCornerRadius)
                        if showsLabel {
                            IconLabel(title: app.name)
                        }
                    }
                }
            case .folder:
                FolderTile(folder: item, metrics: metrics, showsLabel: showsLabel)
            }
        }
        .frame(width: showsLabel ? metrics.cellWidth : metrics.iconSize,
               height: showsLabel ? metrics.cellHeight : metrics.iconSize,
               alignment: .top)
    }
}

// MARK: - 抖动

struct Jiggle: ViewModifier {
    let isActive: Bool
    let seed: Int
    /// 旋转锚点 Y（图标中心占格高比例）：绕图标中心抖，不绕格中心。
    var anchorY: Double = 0.39

    func body(content: Content) -> some View {
        // 全帧率直接变换：30fps 步进 + 逐帧动画是 27.0.0.1 抖动异常的来源。
        TimelineView(.animation(paused: !isActive)) { timeline in
            let motion = isActive
                ? JiggleMotion(time: timeline.date.timeIntervalSinceReferenceDate, seed: seed)
                : .rest
            content
                .rotationEffect(.radians(motion.tilt),
                                anchor: UnitPoint(x: 0.5, y: anchorY))
                .offset(x: motion.x, y: motion.y)
                .animation(isActive ? nil : PDDesign.jiggleSettle, value: motion)
        }
    }
}

struct JiggleMotion: Equatable {
    var tilt: Double
    var x: Double
    var y: Double
    static let rest = JiggleMotion(tilt: 0, x: 0, y: 0)

    init(tilt: Double, x: Double, y: Double) {
        self.tilt = tilt
        self.x = x
        self.y = y
    }

    init(time: TimeInterval, seed: Int) {
        tilt = -PDDesign.jiggleTilt * Self.swing(time + Self.start(seed, motion: 0), oneWay: PDDesign.jiggleTiltDuration)
        x = PDDesign.jiggleShift * Self.swing(time + Self.start(seed, motion: 1), oneWay: PDDesign.jiggleShiftXDuration)
        y = PDDesign.jiggleShift * Self.swing(time + Self.start(seed, motion: 2), oneWay: PDDesign.jiggleShiftYDuration)
    }

    private static func swing(_ time: Double, oneWay: Double) -> Double {
        let cycle = (time / oneWay).truncatingRemainder(dividingBy: 2)
        if cycle < 1 {
            return 1 - 2 * PDDesign.jiggleEase(cycle)
        }
        return -1 + 2 * PDDesign.jiggleEase(cycle - 1)
    }

    private static func start(_ seed: Int, motion: UInt64) -> Double {
        var hash = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 &+ (motion &+ 1) &* 0xBF58_476D_1CE4_E5B9
        hash ^= hash >> 31
        hash = hash &* 0x94D0_49BB_1331_11EB
        hash ^= hash >> 29
        return Double(hash % 100) / 100
    }

    /// 稳定种子：按条目 ID 哈希，排版变化不跳相位（旧版用格位种子，让位即跳相）。
    static func stableSeed(_ id: String) -> Int {
        var hash: UInt64 = 5381
        for byte in id.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return Int(hash % 100000)
    }
}

extension View {
    func jiggle(isActive: Bool, seed: Int, anchorY: Double = 0.39) -> some View {
        modifier(Jiggle(isActive: isActive, seed: seed, anchorY: anchorY))
    }
}

// MARK: - 按压变暗

struct IconPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? PDDesign.pressBrightness : 0)
    }
}
