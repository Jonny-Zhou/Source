//
//  Design.swift
//  PureDesk
//
//  iOS 27 主屏幕的实测参数。布局表逐机型量测自 iOS 26.5/27 的 SpringBoard
//  （与 zContainer 桌面同源互证），其余尺寸按 SpringBoard 的 SBHIconImageInfo、
//  _SBHDefaultDockMetrics、SBHIconEditingSettings 等系统参数取值。
//

import SwiftUI
import UIKit

enum PDDesign {
    // MARK: 图标
    /// 图标边长（参考机 68）。
    static let iconSize = 68.0
    /// 图标圆角占边长比例：iOS 图标形状规范的 squircle 参数半径 22.37%
    /// （连续圆角，系统遮罩同款）。
    static let iconCornerFraction = 0.2237
    /// 图标边缘内侧光边：两层白 3.5%，宽 1 与 0.5，plusLighter。
    static let iconRimOpacity = 0.035
    static let iconRimWidth = 1.0
    /// 图标与名称间距。
    static let labelSpacing = 5.0
    /// 名称字号（主屏幕恒定 12，不随动态字体）。
    static let labelFontSize = 12.0
    static let labelLineHeight = 14.3
    static let labelShadowOpacity = 0.45
    static let labelShadowRadius = 2.0
    /// 按压变暗（亮度 -0.3）。
    static let pressBrightness = -0.3

    // MARK: 角标
    /// 红色角标：高 26.4、字 16.3 semibold、#FF383D、水平内边距 6.8。
    static let badgeHeight = 26.4
    static let badgeFontSize = 16.3
    static let badgePadding = 6.8
    static let badgeColor = Color(red: 1.0, green: 56.0 / 255.0, blue: 61.0 / 255.0)
    /// 角标相对图标右上角的外伸（右 11.3、上 11.6）。
    static let badgeOutsetX = 11.3
    static let badgeOutsetY = 11.6
    /// 编辑删除钮：Ø22、圆心距图标左上角 3、白 0.85 圆、黑减号。
    static let minusBadgeSize = 22.0
    static let minusBadgeInset = 3.0

    // MARK: 搜索胶囊与页点
    static let pillHeight = 30.0
    static let pillPadding = 11.5
    static let pillSpacing = 3.17
    static let pillFontSize = 12.0
    static let pillGlyphSize = 9.6
    static let pillContentRaise = 1.0 / 3
    static let pillTextColor = Color(white: 0.75)
    static let pillDarkTextColor = Color.black.opacity(0.55)
    static let brightBackdrop = 0.55
    static let pillBackdropWidth = 80.0
    /// 页点 Ø6.33、间距 7.67（中心距 14）、两端留白 21、非当前不透明度 0.45。
    static let pageDotSize = 6.33
    static let pageDotSpacing = 7.67
    static let pageDotsPadding = 21.0
    static let pageDotOtherOpacity = 0.45
    /// 翻页停止后页点停留 900ms 再回「搜索」。
    static let pageDotsLinger = Duration.milliseconds(900)
    /// 沿页点拖动每 20pt 翻一页。
    static let pageScrubStep = 20.0

    // MARK: 玻璃
    /// 浅色模式下 Dock/胶囊 clear 玻璃的白光 12%。
    static let lightModeClearGlassTint = Color.white.opacity(0.12)
    /// 无液态玻璃时的回退填充（黑壁纸上玻璃的灰）。
    static let fallbackGlassFill = Color(white: 0.067)
    static let fallbackGlassRim = LinearGradient(
        colors: [Color(white: 0.42), Color(white: 0.12), Color(white: 0.24)],
        startPoint: .top, endPoint: .bottom)
    /// 文件夹玻璃回退光边。
    static let folderGlassRim = Color.white.opacity(0.16)
    static let folderGlassRimWidth = 0.75
    /// 深色模式壁纸压暗 22%。
    static let wallpaperDimming = 0.22

    // MARK: 编辑
    /// 抖动：倾斜 0.03 rad、位移 0.4pt、三路单程时长、同一条缓动曲线。
    static let jiggleTilt = 0.03
    static let jiggleShift = 0.4
    static let jiggleTiltDuration = 0.128
    static let jiggleShiftXDuration = 0.134
    static let jiggleShiftYDuration = 0.142
    /// 抖动缓动：三次贝塞尔 (0.36, 0) → (0.63, 1)。
    static func jiggleEase(_ t: Double) -> Double {
        cubicBezier(t, x1: 0.36, y1: 0, x2: 0.63, y2: 1)
    }

    static func cubicBezier(_ t: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        func sample(_ u: Double, _ a: Double, _ b: Double) -> Double {
            let v = 1 - u
            return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
        }
        var lo = 0.0, hi = 1.0, u = t
        for _ in 0..<24 {
            let x = sample(u, x1, x2)
            if abs(x - t) < 0.0001 { break }
            if x < t { lo = u } else { hi = u }
            u = (lo + hi) / 2
        }
        return sample(u, y1, y2)
    }
    static let jiggleSettle = Animation.easeOut(duration: 0.3)
    /// 编辑模式按住 0.15s 才拾起，快速滑动仍翻页。
    static let pickUpDelay = 0.15
    /// 非编辑模式长按 0.45s 进编辑（中央触摸分发的长按计时）。
    static let longPressEditDelay = 0.45
    static let tapSlop = 10.0
    /// 长按菜单关闭耗时，编辑主屏幕等它走完才开始抖动。
    static let menuCloseDuration = Duration.milliseconds(400)
    /// 拖动图标放大 1.12、阴影 0.4/12/6。
    static let liftedScale = 1.12
    static let liftedShadowOpacity = 0.4
    static let liftedShadowRadius = 12.0
    static let liftedShadowOffset = 6.0
    /// 边缘 28pt 内停留 550ms 翻页。
    static let pageTurnEdge = 28.0
    static let pageTurnDelay = Duration.milliseconds(550)
    /// 悬停 110ms 后图标让位。
    static let reflowDelay = Duration.milliseconds(110)
    /// 编辑胶囊 66×28、字 15、内边距 12。
    static let editCapsuleWidth = 66.0
    static let editCapsuleHeight = 28.0
    static let editCapsuleFontSize = 15.0
    static let editCapsulePadding = 12.0
    /// 胶囊中心在状态栏高度的 53% 处，外端距屏边屏宽的 39/402。
    static let editControlsCenterFraction = 0.53
    static let editControlsInsetFraction = 39.0 / 402.0

    // MARK: 文件夹
    /// 文件夹小图标 13、间距 3（按图标大小等比放大）。
    static func folderMini(iconSize: Double) -> (size: Double, gap: Double) {
        let scale = max(iconSize / 68, 1)
        return (13 * scale, 3 * scale)
    }
    /// 打开面板圆角 = 图标 × 40/64。
    static let folderCornerRatio = 40.0 / 64.0
    static let folderPageDotsRoom = 12.0
    /// 文件夹名 34pt、基线距面板 26.67、左伸 4.5。
    static let folderTitleSize = 34.0
    static let folderTitleGap = 26.67
    static let folderTitleOverhang = 4.5
    static let folderShortScreenMargin = 16.0
    /// 打开文件夹时背景压暗 0.3。
    static let folderDim = 0.3
    static let folderDragMargin = 24.0
    static let folderLeaveDelay = Duration.milliseconds(500)
    /// 合并判定区为图标的 0.4（中心距），悬停 350ms 成文件夹、650ms 打开文件夹。
    static let mergeZone = 0.4
    static let mergeDelay = Duration.milliseconds(350)
    static let folderHoverOpenDelay = Duration.milliseconds(650)
    static let mergeTileScale = 1.25
    static let mergeIconScale = 0.82
    static let mergeFolderScale = 1.12
    static let intoFolderScale = 0.3
    /// 文件夹内页点 Ø7、间距 8、非当前 0.35、距面板底 10。
    static let folderPageDotSize = 7.0
    static let folderPageDotSpacing = 8.0
    static let folderPageDotDimming = 0.35
    static let folderPageDotsInset = 10.0
    static let folderNameFieldPadding = 16.0
    static let folderNameFieldVerticalPadding = 4.0
    static let folderNameFieldCornerRadius = 22.0

    // MARK: 搜索
    static let searchBlur = 24.0
    static let pullToSearchDistance = 60.0
    static let searchPullRange = 140.0
    static let searchPullOffset = 36.0
    static let searchDimming = 0.35
    static let searchScale = 0.94
    /// Spotlight 版式：边距 16、标题 15 medium 白 64%、首标题高 36、后续 42。
    static let searchMargin = 16.0
    static let searchHeaderFontSize = 15.0
    static let searchHeaderOpacity = 0.64
    static let searchFirstHeaderHeight = 36.0
    static let searchHeaderHeight = 42.0
    /// 图标面板：白 10%、内边距 16、底 20、行距 16、4 列。
    static let searchPanelOpacity = 0.1
    static let searchPanelPadding = 16.0
    static let searchPanelBottomPadding = 20.0
    static let searchPanelRowSpacing = 16.0
    static let searchPanelColumns = 4
    static let searchCellLabelRoom = 14.0
    static let searchTopHitHighlightOpacity = 0.2
    static let searchTopHitHighlightOutset = 3.0
    /// 结果行：上下 16、图标距名 14、名 17 semibold；分隔线白 18%。
    static let searchRowPadding = 16.0
    static let searchRowSpacing = 14.0
    static let searchRowFontSize = 17.0
    static let searchSeparatorOpacity = 0.18
    /// 搜索框胶囊高 48、边距 35（键盘起 8）、距键盘/安全区底 3。
    static let searchFieldHeight = 48.0
    static let searchFieldMargin = 35.0
    static let searchFieldKeyboardMargin = 8.0
    static let searchFieldBottomGap = 3.0
    static let searchFieldLeadingInset = 12.0
    static let searchFieldIconSpacing = 8.0
    static let searchFieldFontSize = 17.0
    static let searchFieldPlaceholderOpacity = 0.25

    // MARK: 动画（SBHIconEditingSettings 等系统曲线）
    static let reflow = Animation.spring(duration: 0.35, bounce: 0.12)
    static let lift = Animation.spring(duration: 0.25, bounce: 0.2)
    static let drop = Animation.spring(duration: 0.4, bounce: 0.12)
    static let folderZoom = Animation.spring(duration: 0.42, bounce: 0.1)
    static let mergeHighlight = Animation.spring(duration: 0.3, bounce: 0.2)
    static let modeChange = Animation.spring(duration: 0.3)
    static let launchZoom = Animation.easeIn(duration: 0.26)
    /// 分页吸附：iOS 分页滚动同款临界阻尼弹簧。
    static let pageSnap = Animation.spring(response: 0.32, dampingFraction: 0.86)
    /// 场景焦点切换（窗口服务器式焦点填充层过渡，0.11s）。
    static let focusTransition = Animation.easeOut(duration: 0.11)
    /// 非焦点场景的填充压暗（窗口服务器焦点模型）。
    static let focusDimOpacity = 0.12
    /// 拾起判定：按住 0.15s 且位移小于此值才拾起，快速滑动走分页。
    static let pickupMoveThreshold = 12.0
    /// 分页橡皮筋阻力（首/末页外拖）。
    static let pageRubberBand = 0.35

    static let minimumTouchSize = 44.0
}

/// iOS 在各机型竖屏的实测布局（iOS 26.5 模拟器量测）。
struct PDPhoneLayout: Equatable {
    let iconSize: Double
    let sideInset: Double
    let firstRowTop: Double
    let rowPitch: Double
    let dockInset: Double
    let dockHeight: Double
    let dockPitch: Double
    let pillAboveDock: Double
    let dockCornerAdjustment: Double
    let displayCornerRadius: Double

    func columnPitch(screenWidth: Double) -> Double {
        (screenWidth - sideInset * 2 - iconSize) / 3
    }

    /// Dock 圆角：与图标同心（图标圆角 0.26×边长 + 图标到 Dock 边的距离）
    /// 与屏幕圆角取大者，再加机型修正，圆整到像素（_SBHDefaultDockMetrics）。
    func dockCornerRadius(displayCornerRadius: Double, scale: Double) -> Double {
        guard dockInset > 0 else { return 0 }
        let aroundIcons = iconSize * PDDesign.iconCornerFraction + sideInset - dockInset
        let aroundScreen = displayCornerRadius - dockInset
        let radius = max(aroundIcons, aroundScreen) + dockCornerAdjustment
        return scale > 0 ? (radius * scale).rounded() / scale : radius
    }

    static func portrait(_ size: CGSize) -> PDPhoneLayout {
        let width = Double(min(size.width, size.height))
        let height = Double(max(size.width, size.height))
        if let m = measured.first(where: { abs($0.width - width) < 0.5 && abs($0.height - height) < 0.5 }) {
            return m.layout
        }
        let nearest = measured.min { abs($0.width - width) < abs($1.width - width) }!
        let across = width / nearest.width
        let down = height / nearest.height
        let l = nearest.layout
        return PDPhoneLayout(
            iconSize: l.iconSize * min(across, down),
            sideInset: l.sideInset * across,
            firstRowTop: l.firstRowTop * down,
            rowPitch: l.rowPitch * down,
            dockInset: l.dockInset * across,
            dockHeight: l.dockHeight * min(across, down),
            dockPitch: l.dockPitch * across,
            pillAboveDock: l.pillAboveDock * down,
            dockCornerAdjustment: l.dockCornerAdjustment,
            displayCornerRadius: l.displayCornerRadius)
    }

    private static let measured: [(width: Double, height: Double, layout: PDPhoneLayout)] = [
        (375, 667, PDPhoneLayout(iconSize: 60, sideInset: 28, firstRowTop: 30, rowPitch: 86,
                                 dockInset: 0, dockHeight: 92, dockPitch: 86, pillAboveDock: 14,
                                 dockCornerAdjustment: 0, displayCornerRadius: 0)),
        (375, 812, PDPhoneLayout(iconSize: 64, sideInset: 24.67, firstRowTop: 67, rowPitch: 95,
                                 dockInset: 10, dockHeight: 93.33, dockPitch: 87, pillAboveDock: 27.5,
                                 dockCornerAdjustment: 0, displayCornerRadius: 39)),
        (390, 844, PDPhoneLayout(iconSize: 64, sideInset: 28, firstRowTop: 67, rowPitch: 98,
                                 dockInset: 12, dockHeight: 96, dockPitch: 90, pillAboveDock: 32.83,
                                 dockCornerAdjustment: 0, displayCornerRadius: 47.33)),
        (393, 852, PDPhoneLayout(iconSize: 64, sideInset: 28.17, firstRowTop: 80, rowPitch: 98.67,
                                 dockInset: 12, dockHeight: 109.33, dockPitch: 86.33, pillAboveDock: 33,
                                 dockCornerAdjustment: -2, displayCornerRadius: 55)),
        (402, 874, PDPhoneLayout(iconSize: 64, sideInset: 30.17, firstRowTop: 90, rowPitch: 100.33,
                                 dockInset: 17, dockHeight: 103.33, dockPitch: 88, pillAboveDock: 35,
                                 dockCornerAdjustment: -6, displayCornerRadius: 62)),
        (414, 896, PDPhoneLayout(iconSize: 64, sideInset: 33, firstRowTop: 70, rowPitch: 102.5,
                                 dockInset: 12, dockHeight: 106, dockPitch: 94.5, pillAboveDock: 33.75,
                                 dockCornerAdjustment: 0, displayCornerRadius: 41.5)),
        (420, 912, PDPhoneLayout(iconSize: 68, sideInset: 30.67, firstRowTop: 96, rowPitch: 104.67,
                                 dockInset: 17, dockHeight: 108.67, dockPitch: 92.33, pillAboveDock: 35,
                                 dockCornerAdjustment: -6, displayCornerRadius: 62)),
        (428, 926, PDPhoneLayout(iconSize: 68, sideInset: 32.17, firstRowTop: 72, rowPitch: 106.33,
                                 dockInset: 14, dockHeight: 104.67, dockPitch: 98.33, pillAboveDock: 40.17,
                                 dockCornerAdjustment: 0, displayCornerRadius: 53.33)),
        (430, 932, PDPhoneLayout(iconSize: 68, sideInset: 33, firstRowTop: 84, rowPitch: 106.67,
                                 dockInset: 14, dockHeight: 106, dockPitch: 98.67, pillAboveDock: 40.17,
                                 dockCornerAdjustment: 0, displayCornerRadius: 55)),
        (440, 956, PDPhoneLayout(iconSize: 68, sideInset: 35, firstRowTop: 94, rowPitch: 108.67,
                                 dockInset: 17, dockHeight: 117.33, dockPitch: 96, pillAboveDock: 43,
                                 dockCornerAdjustment: -6, displayCornerRadius: 62)),
    ]
}

/// 当前屏幕的桌面坐标系：所有位置以屏幕左上角为原点。
struct PDMetrics: Equatable {
    let size: CGSize
    let safeAreaTop: Double
    let safeAreaBottom: Double
    let isLandscape: Bool
    let columns: Int
    let rows: Int
    let iconSize: Double
    let iconCornerRadius: Double
    let cellWidth: Double
    let cellHeight: Double
    let dockFrame: CGRect
    let dockCornerRadius: Double
    let pillCenter: CGPoint
    let editControlsCenterY: Double
    let editControlsInset: Double
    private let firstIconCenter: CGPoint
    let pitch: CGSize
    private let dockPitch: Double

    init(size: CGSize, safeArea: EdgeInsets) {
        self.size = size
        safeAreaTop = safeArea.top
        safeAreaBottom = safeArea.bottom
        let labelBlock = PDDesign.labelSpacing + PDDesign.labelLineHeight
        isLandscape = size.width > size.height
        let layout = PDPhoneLayout.portrait(size)

        if !isLandscape {
            columns = 4
            rows = 6
            iconSize = layout.iconSize
            dockFrame = CGRect(
                x: layout.dockInset,
                y: size.height - layout.dockInset - layout.dockHeight,
                width: size.width - layout.dockInset * 2,
                height: layout.dockHeight)
            pillCenter = CGPoint(x: size.width / 2, y: dockFrame.minY - layout.pillAboveDock)
            pitch = CGSize(width: layout.columnPitch(screenWidth: size.width), height: layout.rowPitch)
            firstIconCenter = CGPoint(x: layout.sideInset + iconSize / 2, y: layout.firstRowTop + iconSize / 2)
            dockPitch = layout.dockPitch
            editControlsCenterY = max(safeArea.top * PDDesign.editControlsCenterFraction,
                                      PDDesign.editCapsuleHeight / 2 + 4)
            editControlsInset = max(size.width * PDDesign.editControlsInsetFraction, 16)
        } else {
            // 横屏：6×4 网格、Dock 立于右侧（可旋转主屏幕的机型同款）。
            columns = 6
            rows = 4
            let scale = min(size.height / 428, 1.2)
            iconSize = max(min(PDDesign.iconSize * scale, 68), 20)
            let edge = 14 * scale
            let thickness = 105 * scale
            dockFrame = CGRect(x: size.width - max(safeArea.trailing, edge) - thickness,
                               y: edge, width: thickness, height: size.height - edge * 2)
            let left = max(safeArea.leading, 16 * scale) + 8 * scale
            let right = dockFrame.minX - 8 * scale
            let top = max(safeArea.top, 8 * scale) + 6 * scale
            pillCenter = CGPoint(x: (left + right) / 2,
                                 y: size.height - max(safeArea.bottom, 8 * scale) - PDDesign.pillHeight / 2 - 2 * scale)
            let bottom = pillCenter.y - PDDesign.pillHeight / 2 - 4 * scale
            pitch = CGSize(width: (right - left) / 6, height: (bottom - top) / 4)
            firstIconCenter = CGPoint(
                x: left + pitch.width / 2,
                y: top + (pitch.height - iconSize - labelBlock) / 2 + iconSize / 2)
            dockPitch = min(98.6 * scale, (dockFrame.height - 24 * scale) / 4)
            editControlsCenterY = max(safeArea.top * 0.54, 24)
            editControlsInset = max(safeArea.leading, safeArea.trailing) + 16
        }

        iconCornerRadius = iconSize * PDDesign.iconCornerFraction
        cellWidth = max(pitch.width - 6, iconSize)
        cellHeight = iconSize + labelBlock
        if isLandscape {
            dockCornerRadius = 41 * min(size.height / 428, 1.2)
        } else {
            let screenCorner = Self.systemDisplayCornerRadius ?? layout.displayCornerRadius
            dockCornerRadius = layout.dockCornerRadius(
                displayCornerRadius: screenCorner, scale: Double(UIScreen.main.scale))
        }
    }

    private static let systemDisplayCornerRadius: Double? = {
        let screen = UIScreen.main
        let key = "_displayCornerRadius"
        guard screen.responds(to: NSSelectorFromString(key)) else { return nil }
        return (screen.value(forKey: key) as? NSNumber)?.doubleValue
    }()

    /// 真实安全区：全屏 GeometryReader 的 safeAreaInsets 会被 ignoresSafeArea
    /// 清零（27.0.0.1 胶囊压状态栏、搜索贴边的根源），改从窗口读。
    static var windowInsets: EdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
            ?? scenes.flatMap { $0.windows }.first
        guard let insets = window?.safeAreaInsets else { return EdgeInsets() }
        return EdgeInsets(top: insets.top, leading: insets.left,
                          bottom: insets.bottom, trailing: insets.right)
    }

    /// 状态栏当前是否真的隐藏（容器宿主可能不理会客体的隐藏请求）。
    static var statusBarHiddenActual: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first?.statusBarManager?.isStatusBarHidden ?? false
    }

    /// 编辑胶囊中心 Y：状态栏真隐藏时对齐状态栏高 53%（iOS 原生位置）；
    /// 状态栏还在（容器宿主未隐藏）时下移到状态栏底边，避开时间与首行图标。
    func editControlsY(statusBarHidden: Bool) -> Double {
        if isLandscape { return editControlsCenterY }
        if statusBarHidden {
            return max(safeAreaTop * PDDesign.editControlsCenterFraction,
                       PDDesign.editCapsuleHeight / 2 + 4)
        }
        return max(safeAreaTop, PDDesign.editCapsuleHeight / 2 + 4)
    }

    var iconsPerPage: Int { columns * rows }

    func iconCenter(at index: Int) -> CGPoint {
        CGPoint(x: firstIconCenter.x + Double(index % columns) * pitch.width,
                y: firstIconCenter.y + Double(index / columns) * pitch.height)
    }

    func cellCenter(at index: Int) -> CGPoint {
        let icon = iconCenter(at: index)
        return CGPoint(x: icon.x, y: icon.y - iconSize / 2 + cellHeight / 2)
    }

    /// 占位 (col,row) 的图标中心。
    func iconCenter(col: Int, row: Int) -> CGPoint {
        CGPoint(x: firstIconCenter.x + Double(col) * pitch.width,
                y: firstIconCenter.y + Double(row) * pitch.height)
    }

    func cellCenter(col: Int, row: Int) -> CGPoint {
        let icon = iconCenter(col: col, row: row)
        return CGPoint(x: icon.x, y: icon.y - iconSize / 2 + cellHeight / 2)
    }

    /// 小组件框架：从所占首个图标左上角到末个图标右下角。
    func widgetFrame(col: Int, row: Int, spanCols: Int, spanRows: Int) -> CGRect {
        let first = iconCenter(col: col, row: row)
        let w = Double(spanCols - 1) * pitch.width + iconSize
        let h = Double(spanRows - 1) * pitch.height + iconSize
        return CGRect(x: first.x - iconSize / 2, y: first.y - iconSize / 2, width: w, height: h)
    }

    func widgetCornerRadius() -> Double { 22 * iconSize / 68 }

    func dockIconCenter(at index: Int, count: Int) -> CGPoint {
        let offset = (Double(index) - Double(max(count, 1) - 1) / 2) * dockPitch
        if isLandscape {
            return CGPoint(x: dockFrame.midX, y: dockFrame.midY + offset)
        }
        return CGPoint(x: dockFrame.midX + offset, y: dockFrame.midY)
    }

    func gridIndex(nearest point: CGPoint) -> (col: Int, row: Int) {
        let col = Int(((point.x - firstIconCenter.x) / pitch.width).rounded())
        let row = Int(((point.y - firstIconCenter.y) / pitch.height).rounded())
        return (min(max(col, 0), columns - 1), min(max(row, 0), rows - 1))
    }

    func dockContains(_ point: CGPoint) -> Bool {
        dockFrame.insetBy(dx: -8, dy: -8).contains(point)
    }
}

/// 打开的文件夹面板坐标（iOS 27 实测）。
struct PDFolderMetrics: Equatable {
    let panel: CGRect
    let cornerRadius: Double
    let iconSize: Double
    let cellHeight: Double
    let pitch: CGSize
    let inset: Double
    let verticalInset: Double
    static let columns = 3

    init(_ metrics: PDMetrics) {
        iconSize = metrics.iconSize
        cellHeight = metrics.cellHeight
        pitch = metrics.pitch
        inset = max(metrics.pitch.width - metrics.iconSize, 0)
        cornerRadius = metrics.iconSize * PDDesign.folderCornerRatio
        let cols = Double(Self.columns)
        let width = 2 * inset + (cols - 1) * pitch.width + iconSize
        let rowsHeight = (cols - 1) * pitch.height + cellHeight
        let titleRoom = PDDesign.folderTitleGap + PDDesign.folderTitleSize + PDDesign.folderNameFieldVerticalPadding
        let room = metrics.size.height - titleRoom - PDDesign.folderShortScreenMargin
        let leastInset = PDDesign.folderPageDotsInset + PDDesign.folderPageDotSize
        verticalInset = min(inset, max((room - rowsHeight) / 2, leastInset))
        let height = 2 * verticalInset + rowsHeight + PDDesign.folderPageDotsRoom
        panel = CGRect(x: (metrics.size.width - width) / 2,
                       y: max((metrics.size.height - height) / 2, titleRoom),
                       width: width, height: height)
    }

    func iconCenter(at index: Int) -> CGPoint {
        CGPoint(x: panel.minX + inset + iconSize / 2 + Double(index % Self.columns) * pitch.width,
                y: panel.minY + verticalInset + iconSize / 2 + Double(index / Self.columns) * pitch.height)
    }

    func cellCenter(at index: Int) -> CGPoint {
        let icon = iconCenter(at: index)
        return CGPoint(x: icon.x, y: icon.y - iconSize / 2 + cellHeight / 2)
    }

    func index(nearest point: CGPoint) -> Int {
        let first = iconCenter(at: 0)
        let col = Int(((point.x - first.x) / pitch.width).rounded())
        let row = Int(((point.y - first.y) / pitch.height).rounded())
        let last = Self.columns - 1
        return min(max(row, 0), last) * Self.columns + min(max(col, 0), last)
    }

    func holds(_ point: CGPoint) -> Bool {
        panel.insetBy(dx: -PDDesign.folderDragMargin, dy: -PDDesign.folderDragMargin).contains(point)
    }

    var titleLeading: Double { panel.minX + inset - PDDesign.folderTitleOverhang }
    var titleBaseline: Double { panel.minY - PDDesign.folderTitleGap }
}
