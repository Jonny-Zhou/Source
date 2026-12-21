import SwiftUI
import PhotosUI
import UIKit

// 桌面（0.3.37）：壁纸、分页桌面、页点/搜索胶囊、悬浮 Dock、
// 0.3.37：Dock 玻璃换自研 Metal 玻璃（GlassLab 同款着色器，
// 参数为 Jonny 在 GlassLab 调定的一组：边缘折射/无磨砂/强
// 边缘光）；Dock 尺寸与圆角不变（iOS 实测表，15 Pro Max
// 边距 14pt/高 106pt/圆角 41pt）。壁纸/外观/尺寸变化时离屏
// 静态渲染一次（与模拟玻璃快照同刷新键），失败回退模拟玻璃；
// 页点/搜索胶囊保持模拟玻璃。实现见 DockGlassMetal.swift。
// 0.3.32 起桌面构成：
// 0.3.32：修复从图标起手滑动误入编辑模式——长按菜单出现前手指
// 移动超过静止阈值即取消长按追踪并让位给分页滚动，菜单出现后
// 移动超过拖动阈值才转编辑拾起；首次安装与重置布局改为 Dock
// Muse/抖音/QQ/微信、桌面系统应用在前且两组均按名称排序；
// 玻璃按 iOS 27 液态玻璃配方升级（更强扩散、深色内描边、顶部
// 亮高光、透明度拉满），Dock 形状与尺寸不变，0.3.31 模拟玻璃
// 已备份于 ~/workspace/mimicstore/backups/glass-simulated-0.3.31。
// 0.3.31：实时液态玻璃（UIGlassEffect/glassEffect 逐帧采样折射）
// 全部换成模拟液态玻璃——壁纸预渲染模糊快照 + 静态色调渐变 +
// 镜面边缘高光，玻璃面只贴静态纹理，抖动/morph/翻页时不再逐帧
// 采样背景（Jonny 真机反馈掉帧）。文件夹打开背景与长按菜单背景
// 改用打开瞬间捕获的桌面模糊快照。
// 0.3.25：长按菜单行参数对齐编辑模式左上「编辑」系统菜单
// （字号 14pt、行高 36pt、符号 15pt），两菜单同一设计语言。
// 0.3.24：长按菜单背景按真 iOS 主屏幕菜单改：桌面保持清晰
// （去掉整屏模糊，只留极淡变暗 ≤0.15），菜单卡紧贴图标下方
// （下排在上方）、图标浮起、符号改行首（与系统菜单一致）；
// 图标资产瘦身：种子图标转 HEIC（系统图标 200px、第三方
// 180px），删除未用的时钟/日历位图（两者代码实时绘制），
// App 图标量化压缩、默认壁纸重压缩，包体大幅减小。
// 0.3.23：长按菜单外观改回 iOS 27 系统 contextMenu 样式
// （Liquid Glass 卡片 250pt/圆角 24、图标预览浮起放大、菜单
// 自图标锚点弹簧展开；长按状态机与 0.3.22
// 完全一致）；系统应用图标换 iOS 27 官方 artwork（Apple
// iOS 27 UI Kit 提取的 Default/Dark 位图，浅/深外观自动
// 切换）；时钟图标实时走针（时/分/秒针按真实时间，桌面
// 可见时每秒更新、被应用窗口覆盖时暂停），日历图标实时
// 星期+日期（跨午夜自动更新），两者按 iOS 27 图标几何
// 代码绘制（位图含烘焙指针/日期，无法实时，故不用位图）。
// iOS 式应用打开/关闭缩放动画（圆角随缩放插值到屏幕圆角）。
// 0.3.22：左侧条结构修复 + 长按应用新行为。左侧条层级审计
// 结论：缩放覆盖层本就是根层 ZStack 中与 desktopGroup 并列的
// 兄弟节点（scaleEffect 只作用于 desktopGroup），不存在缩放
// 祖先；条的来源经排除法定位为桌面变暗层（黑 0.28）压在窗口
// 白底上的浅灰——卡片帧未到达的区域透出它（真机日志落定帧
// edgeDeltas 全 0，条只可能出现在帧外）。修法按构造消除：
// 根层底色改不透明黑（桌面缩小露出的区域不再是白底），覆盖
// 层在卡片下加全幅应用底色背板随内容淡入（内容可见后任何
// 像素都不再透出变暗层），关闭/拖动关闭时背板不参与（桌面
// 正常露出，与 iOS 一致）；落定日志新增 desktopScale/backdrop。
// 长按应用改为自研状态机（系统 contextMenu 无法感知「菜单已
// 出仍按住」与拖动接管，故替换）：长按 0.45s 出设置菜单；
// 菜单已出时继续按住不动 0.6s 或开始拖动（>12pt），菜单收起、
// 进入编辑模式并拾起该应用拖动（iOS 同款）；松手后菜单保留，
// 点菜单项执行、点空白收起；菜单内保留「编辑屏幕」入口；
// 长按空白进编辑不变。手势为单一常驻 sequenced 手势（编辑
// 与非编辑共用同一身份），编辑模式翻转不重置手势，拖动接管
// 不断触。壁纸选择器移到根层（旧菜单在非编辑时点「编辑壁纸」
// 因选择器挂在编辑顶栏内实际调不出来，一并修好）。
// 0.3.21：修复 0.3.20 交互回归（点按无反应、长按不进编辑、
// 状态栏进应用即隐藏）。0.3.20 对交互层的新增只有两处：body
// 渲染路径里逐次读 key window 安全区、挂在手势根层上的
// .task(id:) Dock 日志任务；点按/长按/状态栏绑定与 0.3.19
// 逐字一致。0.3.21 把两者移出渲染与手势路径：安全区改由
// 非交互 UIKit 探针上报到 @State（只在真实变化时更新，布局
// 不再翻转），Dock 日志改为探针上报时的一次性记录；Dock
// flush 判定改查实测表 dockInset==0，不再依赖运行时 insets
// （启动瞬间 insets 为零不再误判）。状态栏仍只绑定 editing：
// 正常模式显示、编辑模式隐藏（胶囊占状态栏位需可点）。
// 新增点按/长按/编辑切换面包屑，真机再异常可直接看日志定位。
// 0.3.20：Dock 变方形修复——0.3.17 根层改单 GeometryReader +
// ignoresSafeArea 后 geo.safeAreaInsets 真机回报为零，HomeLayout
// 误判 isDockFlush 使 Dock 圆角变 0；安全区改读 key window 的
// UIKit 值。左侧条修复：真机日志证明落定帧已贴齐（edgeDeltas
// 全 0），条是弹簧接近尾段帧差 1–3pt 时透出的变暗桌面（视频帧
// 像素量测：条色为变暗层压白底、条与卡片间可见壁纸）。修法：
// 帧曲线指数 4.5→6、落定吸附提前到 0.30s 并加兜底吸附、内容
// 淡入提前；落定后卡片背景外扩 3pt 不透明贴边、内容层全幅
// 不透明背景，吸附偶发未命中时的残差也被背景盖住。落定日志
// 新增 UIKit 卡片探针实测（渲染帧地面真相）与吸附命中记录。
// 0.3.17：缩放覆盖层改为构造上全屏——根层单个 GeometryReader 并在
// 最外层 ignoresSafeArea，容器即窗口。0.3.16 的双层 GeometryReader
// （外层尊重安全区）使覆盖层容器停留在安全区提案内，再靠 .global
// 原点换算定位，落定帧四边内缩（上≈状态栏高、下≈34pt）。目标帧
// 取容器矩形并由探针视图以 key window 的 bounds 换算核对；图标帧
// 改报 rootSpace 同系换算；落定后吸附进度到 1。
// 重置布局改为系统应用在前、其余按名称排序并逐页填满；减号徽章
// 改为 iOS 系统同款（近白色圆压图标左上角、深色减号、柔和阴影）。
// 桌面操作遵循 iOS、实现参照 ZC：长按图标出菜单（编辑屏幕进编辑模式）、
// 长按空白进编辑模式；编辑模式内按住图标拾起拖拽，图标实时让位（reflow），
// 边缘停留翻页，减号徽章移除，顶栏双胶囊 + 状态栏隐藏。
// 文件夹功能已移除（Jonny 2026-12-15：bug 太多）；拖过其他图标只做让位。
// 布局参数沿用 ZC 实测表（HomePhoneLayout / HomeMetrics）。

// MARK: - iOS 式应用打开/关闭缩放动画参数

enum AppZoomAnimation {
    static let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.86)
    static let closeSpring = Animation.spring(response: 0.40, dampingFraction: 0.88)
    /// 落定吸附时刻：0.3.20 由 0.46 提前到 0.30（吸附时帧差
    /// 已 <0.2pt，跳变不可见）；兜底吸附在此后 0.45s。
    static let settleDelay: TimeInterval = 0.30
    static let settleBackstopDelay: TimeInterval = 0.45
    /// 关闭动画后卸载覆盖层的等待（独立于落定吸附时刻，恢复
    /// 0.3.19 的 0.46s：关闭弹簧 response 0.40，0.30s 卸载会
    /// 在弹簧走完前切掉覆盖层）。
    static let closeUnmountDelay: TimeInterval = 0.46
    /// 落定后卡片背景外扩量：盖住吸附未命中时的残差与边缘
    /// 抗锯齿，外扩部分被物理屏幕圆角裁掉，不可见。
    static let settlePaintExpansion: CGFloat = 3
    static let desktopScale: CGFloat = 0.95
    static let desktopDim: Double = 0.28
    static let windowIconSize: CGFloat = 88
    static let iconCenterYOffset: CGFloat = -45
    static let contentFadeStart: CGFloat = 0.35
    static let contentFadeEnd: CGFloat = 0.70
    static let dragCloseDistance: CGFloat = 320
    /// 图标圆角比例（与图标渲染一致：0.2237 × 边长，连续曲率）。
    static let iconCornerRatio: CGFloat = 0.2237
    /// 帧进度曲线指数：帧插值领先弹簧进度，边缘提前到位。
    /// 弹簧 ease-out 尾段很长，若帧与进度线性绑定，卡片边缘会爬行
    /// 最后一段，左侧留一条桌面图标条迟迟不消（0.3.14 实测）。
    /// 0.3.19：3.0 → 4.5。0.3.20：4.5 → 6.0。真机日志证明
    /// 落定帧贴齐（edgeDeltas 全 0），但视频帧像素量测显示
    /// 弹簧 p≈0.67 时四边仍差 1–3pt（与单一 q 精确吻合），
    /// 透出的变暗桌面即左侧条。指数 6 时 p=0.5 帧差 <0.6pt、
    /// p=0.6 时 <0.1pt，条只在动画前 0.25s 内可见。
    static let frameProgressExponent: CGFloat = 6.0

    /// 帧进度：由弹簧进度 p 映射，q(0)=0、q(1)=1 且全程领先 p；
    /// p 接近 1 时直接吸附到 1，保证落定后窗口严丝合缝全屏。
    static func frameProgress(_ p: CGFloat) -> CGFloat {
        let clamped = min(max(p, 0), 1)
        if clamped >= 0.999 { return 1 }
        return 1 - pow(1 - clamped, frameProgressExponent)
    }

    /// 物理屏幕 bounds，仅作日志对照。正式目标帧是覆盖层容器矩形
    /// （根层全屏 GeometryReader，容器即窗口），并由 ZoomWindowProbe
    /// 以 key window 的 bounds 换算核对（见 appZoomOverlay）。
    static var screenBounds: CGRect { UIScreen.main.bounds }

    /// 设备屏幕圆角半径（全屏窗口的落点圆角，iOS 同款）。
    /// 读 UIScreen 的实际值，读不到时回退到刘海/灵动岛机型常见值。
    static let screenCornerRadius: CGFloat = {
        let screen = UIScreen.main
        let key = "_displayCornerRadius"
        if screen.responds(to: NSSelectorFromString(key)),
           let value = screen.value(forKey: key) as? CGFloat, value > 0 {
            return value
        }
        return 55
    }()
}

// MARK: - 缩放窗口几何探针（窗口 bounds → 覆盖层坐标系）

/// 探针记录的窗口几何快照，供日志核对落定帧是否与窗口严丝合缝。
struct ZoomWindowGeometry {
    var windowBounds: CGRect = .zero
    var windowFrame: CGRect = .zero
    var sceneBounds: CGRect = .zero
    /// 覆盖层容器原点在窗口坐标系中的位置。
    var containerOriginInWindow: CGPoint = .zero
    /// 覆盖层容器自身尺寸（探针视图 bounds，与窗口 bounds 对照）。
    var containerSize: CGSize = .zero
    /// key window 的 bounds 换算到覆盖层容器坐标系后的目标帧。
    var targetInContainer: CGRect = .zero
}

/// 持有探针 UIView 的弱引用，提供容器↔窗口坐标换算与几何快照。
/// 覆盖层容器构造上等于窗口，但不靠假设：目标帧以 UIView 的
/// convert(window.bounds) 为准，日志同时记录容器矩形与窗口
/// bounds 的差值，落定是否贴齐可直接看数字核对。
final class ZoomProbeStore {
    weak var view: UIView?
    private(set) var geometry: ZoomWindowGeometry?

    /// 探针布局变化时刷新快照；目标帧变化时回调（已切回主队列异步）。
    func refresh(onTargetChange: @escaping (CGRect) -> Void) {
        guard let view, let window = view.window else { return }
        let target = view.convert(window.bounds, from: window)
        let snapshot = ZoomWindowGeometry(
            windowBounds: window.bounds,
            windowFrame: window.frame,
            sceneBounds: window.windowScene?.coordinateSpace.bounds ?? window.screen.bounds,
            containerOriginInWindow: view.convert(CGPoint.zero, to: nil),
            containerSize: view.bounds.size,
            targetInContainer: target
        )
        let changed = geometry?.targetInContainer != target
        geometry = snapshot
        if changed {
            DispatchQueue.main.async { onTargetChange(target) }
        }
    }

    /// 把覆盖层容器坐标系中的矩形换算到窗口坐标系（日志核对用）。
    func rectInWindow(_ rect: CGRect) -> CGRect? {
        view?.convert(rect, to: nil)
    }
}

/// 铺满覆盖层容器的透明探针视图：只做坐标换算，不参与绘制与触摸。
struct ZoomWindowProbe: UIViewRepresentable {
    let store: ZoomProbeStore
    let onTargetChange: (CGRect) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.store = store
        view.onTargetChange = onTargetChange
        store.view = view
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onTargetChange = onTargetChange
        store.view = view
        store.refresh(onTargetChange: onTargetChange)
    }

    final class ProbeView: UIView {
        weak var store: ZoomProbeStore?
        var onTargetChange: ((CGRect) -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            if let onTargetChange { store?.refresh(onTargetChange: onTargetChange) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let onTargetChange { store?.refresh(onTargetChange: onTargetChange) }
        }
    }
}

// MARK: - 卡片帧 UIKit 探针（渲染帧独立实测）

/// 持有卡片探针 UIView 的弱引用。探针作为卡片视图的 background
/// 与卡片同帧同位，measure() 以 UIView.convert(bounds, to: nil)
/// 直接量出卡片在窗口坐标系中的真实帧——不经过 SwiftUI 的
/// .global / rootSpace 换算，与容器探针互相独立对照，落定日志以此核对渲染帧是否贴边。
final class ZoomCardProbeStore {
    weak var view: UIView?

    /// 卡片当前在窗口坐标系中的帧与窗口 bounds；探针未上窗口时 nil。
    func measure() -> (cardInWindow: CGRect, windowBounds: CGRect)? {
        guard let view, let window = view.window else { return nil }
        return (view.convert(view.bounds, to: nil), window.bounds)
    }
}

/// 与卡片同帧的透明探针视图：只做坐标测量，不参与绘制与触摸。
struct ZoomCardProbe: UIViewRepresentable {
    let store: ZoomCardProbeStore

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        store.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        store.view = view
    }
}

// MARK: - 窗口安全区探针（非交互，布局与状态栏的地面真相）

/// 铺满根层的透明探针：把 key window 的 safeAreaInsets 上报
/// 给 SwiftUI @State。0.3.20 在 body 里逐次读 window 安全区
/// 并在手势根层挂 .task(id:) 日志，0.3.21 改为探针上报：
/// 渲染路径不再读 UIKit 状态，布局只在 insets 真实变化时
/// 更新一次。探针不参与触摸（isUserInteractionEnabled=false），
/// 也不绘制任何内容。
struct WindowSafeAreaProbe: UIViewRepresentable {
    let onInsetsChange: (EdgeInsets) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onInsetsChange = onInsetsChange
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onInsetsChange = onInsetsChange
        view.report()
    }

    final class ProbeView: UIView {
        var onInsetsChange: ((EdgeInsets) -> Void)?
        private var lastReported: EdgeInsets?
        /// 常驻窗口弱引用（0.3.31）：模拟玻璃捕获桌面快照用，
        /// 不依赖应用缩放覆盖层的探针是否存在。
        static weak var currentWindow: UIWindow?

        func report() {
            guard let window else { return }
            Self.currentWindow = window
            let i = window.safeAreaInsets
            let insets = EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
            guard lastReported != insets else { return }
            lastReported = insets
            DispatchQueue.main.async { [onInsetsChange] in onInsetsChange?(insets) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }
    }
}

// MARK: - 编辑/拖拽参数（ZC HomeDesign 同款数值）

enum EditDesign {
    /// 编辑模式内拖动拾起的最小移动距离（0.3.34：触摸落下即
    /// 开始追踪，移动达到此距离才拾起，点按不拾起）。
    static let editPickupDistance = 6.0
    /// 拾起后手指移动超过此距离算拖动。
    static let tapSlop = 10.0
    /// 拾起图标的放大倍数。
    static let liftedScale = 1.12
    /// 图标让位动画与延迟。
    static let reflow = Animation.spring(response: 0.35, dampingFraction: 0.82)
    static let reflowDelay: TimeInterval = 0.11
    /// 落点飞行动画。
    static let drop = Animation.spring(response: 0.4, dampingFraction: 0.82)
    /// 边缘翻页：距边距离与停留时长（持续停留则连续翻页）。
    static let pageTurnEdge = 28.0
    static let pageTurnDelay: TimeInterval = 0.55
    /// 编辑模式进出动画。
    static let modeChange = Animation.spring(response: 0.3, dampingFraction: 0.9)
    /// 长按菜单关闭后进编辑模式的等待（避免菜单预览下图标先抖起来）。
    static let menuCloseDelay: TimeInterval = 0.4
    /// 长按出菜单的静止时长（自触摸落下起算，0.3.34 改为
    /// 单段静止计时：全程移动不超静止阈值才出菜单，合计约
    /// 0.45s，与 iOS 一致）。
    static let longPressMenuDelay: TimeInterval = 0.45
    /// 菜单已出后继续按住不动多久转为编辑模式拾起（Jonny 规格）。
    static let menuHoldToEditDelay: TimeInterval = 0.6
    /// 长按后手指移动超过此距离即转为编辑模式拖动（菜单收起）。
    static let dragTransitionDistance = 12.0
    /// 长按静止阈值（0.3.34：自触摸落下起算的全程累计移动）：
    /// 菜单出现前累计移动超过此距离，判定为滑动翻页而非长按，
    /// 立即让位给分页滚动且本次触摸不再出菜单。菜单出现后，
    /// 移动超过 dragTransitionDistance 才转编辑拖动。
    static let longPressStillnessDistance = 6.0
    /// 让位速度阈值（pt/s）：菜单出现前手指瞬时速度超过此值
    /// 即判定为甩动翻页，立即让位（不等累计距离达标）。
    static let pressYieldVelocity = 150.0
    /// 文件夹合并两级判定（0.3.27 修复：旧版让位在合并判定前
    /// 就把目标挤走——落点在半格距处翻转、110ms 后目标移走，
    /// 而武装区半宽仅 13.6pt，慢拖永远进不去）：
    /// 候选级——拖动图标与目标图标重叠面积比达到此值即成为
    /// 候选并冻结让位（慢速或已进武装区时），目标不再被挤走；
    /// 武装级——拖动中心进入目标帧中央区（每边内缩此比例）
    /// 并停留 mergeHoverDelay 后武装，松手成夹。
    static let mergeCandidateOverlapRatio = 0.20
    static let mergeZoneInsetRatio = 0.15
    static let mergeHoverDelay: TimeInterval = 0.25
    /// 武装保持迟滞：中心离开武装区超过此距离才解除武装。
    static let mergeDisarmMargin = 12.0
    /// 候选冻结让位的速度上限（pt/s）：快速扫过不冻结，
    /// 慢速接近/停留才冻结，与 iOS 悬停成夹手感一致。
    static let mergeFreezeSpeed = 180.0
    /// 文件夹面板（0.3.29 起逐项照抄 ZC HomeFolderMetrics /
    /// HomeDesign 的文件夹参数，不再自创数值）：3×3 分页，
    /// 图标与桌面同尺寸同间距，面板边距等于图标间距，
    /// 圆角为图标边长的 40/64，名称在面板上方大字左对齐
    /// 第一列，页点区恒留 12pt。几何公式见 FolderPanelMetrics。
    static let folderGridColumns = 3
    static let folderGridRows = 3
    static var folderAppsPerPage: Int { folderGridColumns * folderGridRows }
    /// ZC HomeDesign 文件夹常量（原样抄录）。
    static let folderCornerRatio = 40.0 / 64.0
    static let folderPageDotsRoom = 12.0
    static let folderTitleSize = 34.0
    static let folderTitleGap = 26.67
    static let folderTitleOverhang = 4.5
    static let folderShortScreenMargin = 16.0
    /// 文件夹背景变暗：0.3.30 由 0.3 提到 0.42——iOS 27
    /// 打开文件夹时桌面压得更暗、面板玻璃更清透，磨砂感
    /// 主要来自背景层而非面板本身发白。
    static let folderDim = 0.42
    static let folderPageDotSize = 7.0
    static let folderPageDotSpacing = 8.0
    static let folderPageDotDimming = 0.35
    static let folderPageDotsInset = 10.0
    static let folderNameFieldPadding = 16.0
    static let folderNameFieldVerticalPadding = 4.0
    static let folderNameClearSize = 28.0
    static let folderNameFieldCornerRadius = 22.0
    /// ZC 图标名称参数（文件夹内图标与桌面同一规格）。
    static let folderLabelSpacing = 5.0
    static let folderLabelFontSize = 12.0
    static let folderLabelLineHeight = 14.3
    /// ZC 文件夹内减号徽章：直径 22，圆心距图标左上角 3pt。
    static let folderMinusBadgeSize = 22.0
    static let folderMinusBadgeInset = 3.0
    /// 文件夹内拖出判定：手指越出面板外扩此距离即交接桌面拖拽。
    static let folderDragOutMargin = 8.0
    /// 文件夹内拖动边缘翻页停留时长。
    static let folderPageTurnDelay: TimeInterval = 0.55
    /// 减号徽章（iOS 系统同款，Jonny 真机参考图实测：68pt 图标上
    /// 直径约 27pt、圆心正压图标左上角点、近白色圆 + 深色减号 +
    /// 柔和阴影）。直径按图标边长比例缩放。
    static let minusBadgeDiameterRatio = 0.41
    static let minimumTouchSize = 44.0
    /// 红色角标（iOS 主屏幕同款，0.3.41）：高度按图标边长
    /// 比例（68pt 图标上约 20pt），白字 semibold，圆心压在
    /// 图标右上角外侧；文件夹角标为成员之和。
    static let badgeHeightRatio = 0.29
    static let badgeFontRatio = 0.65
    static let badgeOffsetRatio = 0.10
    // 抖动（SpringBoard 参数）
    static let jiggleTilt = 0.03
    static let jiggleShift = 0.4
    static let jiggleTiltDuration = 0.128
    static let jiggleShiftXDuration = 0.134
    static let jiggleShiftYDuration = 0.142
    static let jiggleSettle = Animation.easeOut(duration: 0.3)
}

// MARK: - 拖拽面包屑日志（Documents/MimicDrag.log，真机异常时可定位）

enum MimicDragLog {
    /// 包内版本号（日志带版本，真机日志可确认出自哪一版）。
    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    static func write(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) \(message)\n"
        guard let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MimicDrag.log"),
              let data = line.data(using: .utf8) else { return }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = (attrs[.size] as? NSNumber)?.intValue, size > 256_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            // 立即落盘：闪退时面包屑不丢。
            try? handle.synchronize()
        } else {
            try? data.write(to: url)
        }
    }
}

// MARK: - 帧上报（缩放动画起终点）

struct IconFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - iPhone 主屏幕实测布局（与 ZC HomePhoneLayout 同表）

struct PhoneLayout {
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

    func dockCornerRadius(scale: Double) -> Double {
        guard dockInset > 0 else { return 0 }
        let aroundIcons = iconSize * 0.26 + sideInset - dockInset
        let aroundScreen = displayCornerRadius - dockInset
        let radius = max(aroundIcons, aroundScreen) + dockCornerAdjustment
        return scale > 0 ? (radius * scale).rounded() / scale : radius
    }

    static func portrait(_ size: CGSize) -> PhoneLayout {
        let width = Double(min(size.width, size.height))
        let height = Double(max(size.width, size.height))
        if let m = measured.first(where: { abs($0.width - width) < 0.5 && abs($0.height - height) < 0.5 }) {
            return m.layout
        }
        let nearest = measured.min { abs($0.width - width) < abs($1.width - width) }!
        let across = width / nearest.width
        let down = height / nearest.height
        let l = nearest.layout
        return PhoneLayout(
            iconSize: l.iconSize * min(across, down),
            sideInset: l.sideInset * across,
            firstRowTop: l.firstRowTop * down,
            rowPitch: l.rowPitch * down,
            dockInset: l.dockInset * across,
            dockHeight: l.dockHeight * min(across, down),
            dockPitch: l.dockPitch * across,
            pillAboveDock: l.pillAboveDock * down,
            dockCornerAdjustment: l.dockCornerAdjustment,
            displayCornerRadius: l.displayCornerRadius
        )
    }

    private static let measured: [(width: Double, height: Double, layout: PhoneLayout)] = [
        (375, 667, PhoneLayout(iconSize: 60, sideInset: 28, firstRowTop: 30, rowPitch: 86,
                               dockInset: 0, dockHeight: 92, dockPitch: 86, pillAboveDock: 14,
                               dockCornerAdjustment: 0, displayCornerRadius: 0)),
        (375, 812, PhoneLayout(iconSize: 64, sideInset: 24.67, firstRowTop: 67, rowPitch: 95,
                               dockInset: 10, dockHeight: 93.33, dockPitch: 87, pillAboveDock: 27.5,
                               dockCornerAdjustment: 0, displayCornerRadius: 39)),
        (390, 844, PhoneLayout(iconSize: 64, sideInset: 28, firstRowTop: 67, rowPitch: 98,
                               dockInset: 12, dockHeight: 96, dockPitch: 90, pillAboveDock: 32.83,
                               dockCornerAdjustment: 0, displayCornerRadius: 47.33)),
        (393, 852, PhoneLayout(iconSize: 64, sideInset: 28.17, firstRowTop: 80, rowPitch: 98.67,
                               dockInset: 12, dockHeight: 109.33, dockPitch: 86.33, pillAboveDock: 33,
                               dockCornerAdjustment: -2, displayCornerRadius: 55)),
        (402, 874, PhoneLayout(iconSize: 64, sideInset: 30.17, firstRowTop: 90, rowPitch: 100.33,
                               dockInset: 17, dockHeight: 103.33, dockPitch: 88, pillAboveDock: 35,
                               dockCornerAdjustment: -6, displayCornerRadius: 62)),
        (414, 896, PhoneLayout(iconSize: 64, sideInset: 33, firstRowTop: 70, rowPitch: 102.5,
                               dockInset: 12, dockHeight: 106, dockPitch: 94.5, pillAboveDock: 33.75,
                               dockCornerAdjustment: 0, displayCornerRadius: 41.5)),
        (420, 912, PhoneLayout(iconSize: 68, sideInset: 30.67, firstRowTop: 96, rowPitch: 104.67,
                               dockInset: 17, dockHeight: 108.67, dockPitch: 92.33, pillAboveDock: 35,
                               dockCornerAdjustment: -6, displayCornerRadius: 62)),
        (428, 926, PhoneLayout(iconSize: 68, sideInset: 32.17, firstRowTop: 72, rowPitch: 106.33,
                               dockInset: 14, dockHeight: 104.67, dockPitch: 98.33, pillAboveDock: 40.17,
                               dockCornerAdjustment: 0, displayCornerRadius: 53.33)),
        (430, 932, PhoneLayout(iconSize: 68, sideInset: 33, firstRowTop: 84, rowPitch: 106.67,
                               dockInset: 14, dockHeight: 106, dockPitch: 98.67, pillAboveDock: 40.17,
                               dockCornerAdjustment: 0, displayCornerRadius: 55)),
        (440, 956, PhoneLayout(iconSize: 68, sideInset: 35, firstRowTop: 94, rowPitch: 108.67,
                               dockInset: 17, dockHeight: 117.33, dockPitch: 96, pillAboveDock: 43,
                               dockCornerAdjustment: -6, displayCornerRadius: 62)),
    ]
}

// MARK: - 桌面度量（ZC HomeMetrics 的 iPhone 竖屏路径，精简版）

struct HomeLayout {
    let size: CGSize
    let iconSize: Double
    let pitch: CGSize
    let firstIconCenter: CGPoint
    let dockFrame: CGRect
    let dockPitch: Double
    let dockCornerRadius: Double
    let isDockFlush: Bool
    let pillCenter: CGPoint
    /// 编辑模式顶栏（ZC HomeMetrics 同款）：胶囊中心纵坐标、左右边距、胶囊尺寸。
    let editControlsCenterY: Double
    let editControlsInset: Double
    let editCapsuleSize: CGSize

    init(size: CGSize, safeArea: EdgeInsets) {
        self.size = size
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let portrait = size.height >= size.width
        // flush 判定查实测表（无 Home 指示条机型的 dockInset 为 0），
        // 不依赖运行时 safeArea.bottom：启动瞬间 insets 可能为零，
        // 0.3.17–0.3.19 曾因此误判 flush 使 Dock 圆角变 0。
        isDockFlush = isPhone && portrait && PhoneLayout.portrait(size).dockInset == 0
        // 窗口窄于 360pt（ZC 分屏/小窗）时走公式布局：网格与
        // Dock 按当前窗口宽度重排，不再套全屏实测表（0.3.39）
        if isPhone && portrait && size.width >= 360 {
            let layout = PhoneLayout.portrait(size)
            iconSize = layout.iconSize
            pitch = CGSize(width: layout.columnPitch(screenWidth: size.width), height: layout.rowPitch)
            firstIconCenter = CGPoint(x: layout.sideInset + iconSize / 2, y: layout.firstRowTop + iconSize / 2)
            dockFrame = CGRect(
                x: layout.dockInset,
                y: size.height - layout.dockInset - layout.dockHeight,
                width: size.width - layout.dockInset * 2,
                height: layout.dockHeight
            )
            dockCornerRadius = isDockFlush ? 0 : layout.dockCornerRadius(scale: Double(UIScreen.main.scale))
            dockPitch = layout.dockPitch
            pillCenter = CGPoint(x: size.width / 2, y: dockFrame.minY - layout.pillAboveDock)
            editCapsuleSize = CGSize(width: 66, height: 28)
            // 独立运行：编辑时真藏状态栏，胶囊占状态栏位置（iOS
            // 同款）；ZC 客体运行时状态栏归宿主藏不掉，胶囊下移
            // 到安全区下方不重叠（0.3.41 真机截图修复）
            editControlsCenterY = HostBridge.isGuestInZC
                ? safeArea.top + editCapsuleSize.height / 2 + 6
                : max(safeArea.top * 0.53, editCapsuleSize.height / 2 + 4)
            editControlsInset = max(size.width * (39.0 / 402.0), 16)
        } else {
            // 公式布局（横屏/平板/窄窗口）：全部按当前窗口尺寸算
            let dockHeight = min(107.0, max(72.0, size.width * 0.25))
            let dockBottom = 8.0
            dockFrame = CGRect(x: 8, y: size.height - dockBottom - dockHeight, width: size.width - 16, height: dockHeight)
            dockCornerRadius = 32
            let sidePad = min(24.0, max(10.0, size.width * 0.05))
            let left = max(safeArea.leading, sidePad)
            let right = size.width - max(safeArea.trailing, sidePad)
            let pitchW = (right - left) / Double(DesktopMetrics.columns)
            let top = max(safeArea.top, 20) + 24.8
            pillCenter = CGPoint(x: size.width / 2, y: dockFrame.minY - 30)
            let bottom = pillCenter.y - 15 - 4
            let pitchH = (bottom - top) / Double(DesktopMetrics.rows)
            pitch = CGSize(width: pitchW, height: pitchH)
            iconSize = max(min(68, pitchH - 19.3 - 12, pitchW - 14), 20)
            // Dock 图标间距按窗口宽收紧，4 个图标不溢出
            dockPitch = min(98.67, max(iconSize + 8, (dockFrame.width - iconSize - 24) / 3))
            firstIconCenter = CGPoint(x: left + pitchW / 2, y: top + (pitchH - iconSize - 19.3) / 2 + iconSize / 2)
            editCapsuleSize = CGSize(width: 59.5, height: 25.5)
            editControlsCenterY = (HostBridge.isGuestInZC ? max(safeArea.top, 16) + 6 : 16)
                + editCapsuleSize.height / 2
            editControlsInset = max(safeArea.leading, safeArea.trailing) + 16
        }
    }

    func slotCenter(page: Int, slot: Int) -> CGPoint {
        let column = slot % DesktopMetrics.columns
        let row = slot / DesktopMetrics.columns
        return CGPoint(
            x: firstIconCenter.x + Double(column) * pitch.width,
            y: firstIconCenter.y + Double(row) * pitch.height
        )
    }

    /// 某格图标的帧（图标本体，不含下方名称）。
    func iconFrame(slot: Int) -> CGRect {
        let center = slotCenter(page: 0, slot: slot)
        return CGRect(
            x: center.x - iconSize / 2,
            y: center.y - iconSize / 2,
            width: iconSize, height: iconSize
        )
    }

    /// Dock 图标中心：按实际个数居中排布（iOS Dock 无空隙）。
    func dockIconCenter(index: Int, count: Int) -> CGPoint {
        CGPoint(
            x: dockFrame.midX + (Double(index) - Double(max(count, 1) - 1) / 2) * dockPitch,
            y: dockFrame.midY
        )
    }

    func center(of target: DropTarget, dockCount: Int) -> CGPoint {
        switch target {
        case .dock(let i): return dockIconCenter(index: i, count: dockCount)
        case .page(let p, let s): return slotCenter(page: p, slot: s)
        }
    }
}

// MARK: - 拖拽状态（ZC HomeDrag 同构）

struct DragState {
    var item: DesktopItem
    var source: DragSource
    /// 手指到图标中心的偏移，拾起时图标不跳到指尖下。
    var grabOffset: CGSize
    /// 拾起图标当前中心（跟随手指）。
    var center: CGPoint
    /// 当前落点（预览已让位到此）。
    var target: DropTarget?
    /// 当前预览布局。
    var preview: DesktopStore.LayoutPreview
    /// 手指是否移动超过点按容差。
    var hasMoved = false
    /// 第二根手指点按加入的图标（iOS 多选拖拽）。
    var extras: [DesktopItem] = []
    /// 落点飞行中。
    var isDropping = false

    var items: [DesktopItem] { [item] + extras }
}

/// 长按菜单呈现上下文（菜单条目与按住转编辑路径按此分支）。
enum MenuContext: Equatable {
    case desktop
    case folderTile
    case folderApp(folderID: String)
}

/// 文件夹内拖拽状态：中心为 rootSpace 坐标（与桌面拖拽同系，
/// 拖出交接时可直接沿用手指位置与抓取偏移）。
struct FolderDragState {
    var appID: String
    var grabOffset: CGSize
    var center: CGPoint
    /// 当前插入序号（工作顺序中的落点）。
    var targetIndex: Int
    var hasMoved = false
    var isDropping = false
}

/// 拖出交接记录：桌面拖拽被取消时据此恢复文件夹原状。
struct FolderHandoffRecord {
    var appID: String
    var folderBefore: DesktopItem
    var folderTarget: DropTarget
}

// MARK: - 桌面

struct DesktopView: View {
    @StateObject private var store = DesktopStore()
    /// 桌面小组件超级编辑器状态（0.3.38）：模块布局/参数/Dock 参数
    @StateObject private var widgetStore = WidgetStore()
    @State private var showWidgetDebug = false
    @State private var editingWidgetID: UUID?
    /// 搜索浮层（0.3.39：搜索胶囊真可用）
    @State private var showSearch = false
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    /// 上次窗口尺寸（尺寸变化重排/重吸附用）
    @State private var lastWindowSize: CGSize = .zero
    @State private var currentPage: Int? = 0
    /// 自定义分页的拖动偏移（全系统统一走自定义分页手势，
    /// 不再用 ScrollView：图标上的 DragGesture 会抢占
    /// ScrollView 的平移，导致从图标起手滑不动桌面）。
    @State private var pageDragX: CGFloat = 0
    /// 本次触摸的分页平移是否已判定为水平滑动（判定后
    /// 图标按压让位，松手不触发点按）。
    @State private var pagePanEngaged = false
    /// 上次分页滑动结束时刻：滑动后短时间内忽略图标点按。
    @State private var lastPageSwipeAt = Date.distantPast
    /// 文件夹分页平移的水平判定与滑动结束时刻（同桌面）。
    @State private var folderPanEngaged = false
    @State private var lastFolderSwipeAt = Date.distantPast
    @State private var openedApp: TestApp?
    @State private var iconFrames: [String: CGRect] = [:]
    @State private var sourceFrame: CGRect?
    @State private var zoomProgress: CGFloat = 0
    @State private var editing = false
    @State private var drag: DragState?
    @State private var pendingTarget: DropTarget?
    @State private var pendingRemoval: DesktopItem?
    @State private var closeWork: DispatchWorkItem?
    @State private var zoomSettleLogWork: DispatchWorkItem?
    @State private var zoomSettleSnapWork: DispatchWorkItem?
    /// 探针换算出的窗口目标帧（覆盖层容器坐标系）；nil 时用容器矩形。
    @State private var zoomTargetInContainer: CGRect?
    @State private var zoomProbeStore = ZoomProbeStore()
    /// 覆盖层容器在 rootSpace 中的原点（构造上为零，实测记录）。
    @State private var zoomContainerRootOrigin: CGPoint = .zero
    /// 落定吸附标志：true 时卡片帧直接取目标帧，切断弹簧尾段。
    @State private var zoomSettled = false
    /// 兜底吸附工作项（主吸附未命中时补吸附，见 scheduleZoomSettleSnap）。
    @State private var zoomSettleBackstopWork: DispatchWorkItem?
    /// 卡片 UIKit 探针（落定日志的渲染帧实测来源）。
    @State private var zoomCardProbeStore = ZoomCardProbeStore()
    /// 关闭进行中（点按关闭或上滑拖动关闭）：全幅背板不参与，
    /// 卡片缩小时桌面正常露出（iOS 同款）。打开时复位。
    @State private var zoomClosing = false
    /// 长按菜单当前条目（nil = 菜单未呈现）。自研菜单替代系统
    /// contextMenu：系统菜单无法感知「菜单已出仍按住」与拖动
    /// 接管，Jonny 的长按规格需要自研状态机。
    @State private var longPressMenuItem: DesktopItem?
    /// 长按菜单锚点帧（图标在 rootSpace 中的帧，菜单与预览定位用）。
    @State private var longPressMenuFrame: CGRect = .zero
    /// 菜单内「外观」子项是否展开。
    @State private var menuAppearanceExpanded = false
    /// 菜单呈现动画标志：true 时卡片/预览/背景处于展开态；
    /// 收起先动画到 false 再卸载覆盖层（系统同款进出动画）。
    @State private var menuVisible = false
    @State private var menuDismissWork: DispatchWorkItem?
    /// 当前长按追踪：条目 id、手指是否仍按下、菜单是否已出、
    /// 拖动起点与最近手指位置（按住转编辑拾起时用）。
    @State private var pressItemID: String?
    @State private var pressActive = false
    @State private var pressMenuShown = false
    @State private var pressStartLocation: CGPoint?
    @State private var pressLastFinger: CGPoint?
    /// 触摸落下时刻与最近采样（速度让位判定用，0.3.34）。
    @State private var pressTouchDownTime: Date?
    @State private var pressLastSampleLocation: CGPoint?
    @State private var pressLastSampleTime: Date?
    /// 本次触摸已让位给滚动：菜单计时作废，后续移动全部忽略。
    @State private var pressYielded = false
    @State private var pressMenuWork: DispatchWorkItem?
    @State private var pressHoldWork: DispatchWorkItem?
    @State private var reflowWork: DispatchWorkItem?
    @State private var pageTurnWork: DispatchWorkItem?
    @State private var pageTurnDirection = 0
    @State private var dropWatchdog: DispatchWorkItem?
    @State private var dragEndedAt = Date.distantPast
    @State private var wallpaperPickerItem: PhotosPickerItem?
    @State private var showWallpaperPicker = false
    @State private var showResetLayoutConfirm = false
    /// 文件夹合并候选（拖动中悬停的目标条目 id）与武装标志：
    /// 候选出现后冻结让位，停留 mergeHoverDelay 后武装，松手
    /// 即合并（新建文件夹或并入已有文件夹）。
    @State private var mergeCandidateID: String?
    @State private var mergeArmed = false
    @State private var mergeWork: DispatchWorkItem?
    /// 拖动中心当前是否在候选的武装区内（武装停留计时依据）。
    @State private var mergeInArmZone = false
    /// 拖动速度（pt/s，平滑值）与上一采样点：候选冻结让位
    /// 只在慢速/停留时生效，快速扫过不冻结（iOS 同款）。
    @State private var mergeSpeed: Double = 0
    @State private var mergeLastCenter: CGPoint?
    @State private var mergeLastTime: Date?
    /// 当前是否因合并候选冻结让位。
    private var mergeFrozen: Bool {
        mergeCandidateID != nil && (mergeArmed || mergeInArmZone || mergeSpeed < EditDesign.mergeFreezeSpeed)
    }
    /// 合并落点提交后要自动打开的文件夹 id（iOS 机制：仅新建
    /// 文件夹时自动打开供命名；并入已有文件夹静默合并，
    /// 只给贴片一个脉冲确认，不打开）。
    @State private var pendingMergeFolderID: String?
    /// 静默合并后的贴片脉冲确认：落点时记 pending，提交后
    /// 转为 mergePulseFolderID 触发贴片缩放脉冲，收尾工作项清除。
    @State private var pendingMergePulseID: String?
    @State private var mergePulseFolderID: String?
    @State private var mergePulseWork: DispatchWorkItem?
    /// 长按菜单上下文：桌面条目 / 文件夹贴片 / 文件夹内应用。
    @State private var menuContext: MenuContext = .desktop
    /// 打开中的文件夹（id）与展开进度（0 收起 → 1 展开）。
    @State private var openedFolderID: String?
    @State private var folderProgress: CGFloat = 0
    @State private var folderSourceFrame: CGRect?
    @State private var folderClosing = false
    @State private var folderCloseWork: DispatchWorkItem?
    /// 文件夹是否已落定：落定前图标由 morph 层绘制（自贴片
    /// 迷你位连续长到面板位），落定后面板图标接管（ZC
    /// HomeFolderContent/HomeFolderZoom 同款交接，0.3.30）。
    @State private var folderSettled = false
    @State private var folderSettleWork: DispatchWorkItem?
    @State private var folderSettleBackstopWork: DispatchWorkItem?
    @State private var folderPage: Int? = 0
    /// iOS 16 文件夹分页兜底的拖动偏移。
    @State private var folderDragX: CGFloat = 0
    /// 文件夹面板渲染的成员快照（打开时取、内部操作时同步；
    /// 拖出交接期间冻结，使被拖应用的格子手势不中断）。
    @State private var folderDisplayApps: [String] = []
    /// 文件夹内拖拽状态（与桌面 DragState 独立）。
    @State private var folderDrag: FolderDragState?
    @State private var folderPageTurnWork: DispatchWorkItem?
    @State private var folderPageTurnDirection = 0
    /// 拖出交接中：文件夹覆盖层隐藏、桌面拖拽接管同一触摸；
    /// 取消时按交接记录恢复文件夹。
    @State private var folderHandoff = false
    @State private var folderHandoffRecord: FolderHandoffRecord?
    /// 文件夹改名编辑状态。
    @State private var folderRenaming = false
    @FocusState private var folderNameFocused: Bool
    /// 窗口真实安全区（WindowSafeAreaProbe 上报）；nil 时回退 geo。
    /// 只在 insets 真实变化时更新，布局不翻转。
    @State private var windowSafeArea: EdgeInsets?
    /// 模拟玻璃的壁纸模糊快照（0.3.31）：壁纸/外观/尺寸变化时
    /// 预渲染一次，文件夹贴片、Dock、胶囊按自身帧裁切贴用。
    @State private var glassBackdrop: SimulatedGlassBackdrop?
    /// Dock 自研玻璃的 Metal 静态渲染帧（0.3.37）：与壁纸模糊
    /// 快照同一刷新键预渲染，Dock 按自身帧裁切贴用；nil 时
    /// Dock 回退模拟玻璃。
    @State private var dockGlassBackdrop: SimulatedGlassBackdrop?
    /// 文件夹打开背景：打开瞬间捕获的桌面模糊快照（静态纹理，
    /// morph 期间只做缩放/淡入，不再实时模糊整屏）。
    @State private var folderBackdrop: SimulatedGlassBackdrop?
    /// 长按菜单卡背景：菜单出现瞬间捕获的桌面模糊快照。
    @State private var menuBackdrop: SimulatedGlassBackdrop?
    @Environment(\.colorScheme) private var colorScheme

    static let rootSpace = "DesktopRoot"

    /// 正在显示的布局：拖动中为预览（图标已让位），否则为已提交布局。
    private var shown: DesktopStore.LayoutPreview {
        drag?.preview ?? store.currentPreview
    }

    private var shownPageCount: Int { max(shown.pages.count, widgetStore.maxPage + 1, 1) }

    /// 当前需要实时渲染的玻璃表面：编辑调参选中的表面，
    /// 或文件夹展开/收起动画中的文件夹表面；其余静态烘焙。
    private var surfaceLiveSurface: GlassSurface? {
        if editing, let surface = widgetStore.selectedSurface { return surface }
        if openedFolderID != nil && !folderSettled { return .folder }
        return nil
    }

    var body: some View {
        // 根层单个 GeometryReader 并在最外层 ignoresSafeArea：
        // geo.size 即窗口尺寸。安全区取 WindowSafeAreaProbe 上报的
        // 窗口值（geo.safeAreaInsets 在 ignoresSafeArea 后真机回报
        // 为零）；探针未上报前回退 geo，Dock flush 判定不依赖
        // insets（查实测表），首帧布局不会误判。渲染路径不读
        // UIKit 状态，避免 0.3.20 的逐次读取与布局翻转。
        // 0.3.16 的双层 GeometryReader（外层尊重安全区）使内层
        // ignoresSafeArea 只能在安全区提案内展开，覆盖层容器因此
        // 不是可靠的全屏层，缩放落定帧四边内缩。
        GeometryReader { geo in
            let safeArea = windowSafeArea ?? geo.safeAreaInsets
            let layout = HomeLayout(size: geo.size, safeArea: safeArea)
            // 布局坐标系在 rootSpace 中的原点（ZStack 铺满 geo，
            // 正常为零）；图标帧与缩放起终帧统一在 rootSpace 换算。
            let layoutOrigin = geo.frame(in: .named(Self.rootSpace)).origin
            ZStack {
                // 根层底色不透明黑：缩放时桌面缩小（0.95）露出的
                // 区域垫黑底，变暗层压黑底只会更暗，不再与窗口
                // 白底叠成浅灰条（0.3.22 左侧条结构修复之一；
                // 壁纸正常铺满全屏，此底色仅缩放期间可见）。
                Color.black
                desktopGroup(layout, layoutOrigin: layoutOrigin)
                Color.black.opacity(desktopDimOpacity)
                    .allowsHitTesting(false)
                if let app = openedApp {
                    appZoomOverlay(app, layout)
                        .zIndex(10)
                }
                if openedFolderID != nil {
                    folderOverlay(layout)
                        .zIndex(15)
                }
                if longPressMenuItem != nil {
                    longPressMenuOverlay(layout)
                        .zIndex(25)
                }
                if editing {
                    editControls(layout)
                        .zIndex(28)
                        .transition(.opacity)
                }
                if showSearch {
                    searchOverlay(layout)
                        .zIndex(27)
                        .transition(.opacity)
                }
                // 玻璃调试浮层（超级编辑器）：模块与 Dock 保持可见，
                // 滑杆一动着色器实时重绘（0.3.38）。
                if editing && showWidgetDebug {
                    VStack {
                        Spacer()
                        WidgetDebugPanel(store: widgetStore, isPresented: $showWidgetDebug,
                                         maxHeight: geo.size.height * 0.78,
                                         wallpaperImage: store.wallpaperImage ?? WallpaperImageProvider.defaultImage,
                                         viewSize: geo.size,
                                         dark: colorScheme == .dark)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(29)
                }
                if let drag {
                    liftedIcon(drag, layout)
                        .zIndex(30)
                }
            }
            // 壁纸选择器挂根层：长按菜单（非编辑）与编辑顶栏
            // 都能调出。0.3.21 前它挂在编辑顶栏内，非编辑时
            // 点菜单「编辑壁纸」实际调不出来。
            .photosPicker(isPresented: $showWallpaperPicker, selection: $wallpaperPickerItem, matching: .images)
            .coordinateSpace(name: Self.rootSpace)
            // 模拟玻璃壁纸快照注入环境：各玻璃面按自身帧裁切。
            .environment(\.simulatedGlassBackdrop, glassBackdrop)
            .environment(\.dockGlassBackdrop, dockGlassBackdrop)
            .environment(\.surfaceGlassContext, SurfaceGlassContext(
                wallpaper: store.wallpaperImage ?? WallpaperImageProvider.defaultImage,
                viewSize: geo.size,
                folderParams: widgetStore.params(for: .folder),
                editPanelParams: widgetStore.params(for: .editPanel),
                menuParams: widgetStore.params(for: .menu),
                liveSurface: surfaceLiveSurface
            ))
            .task(id: GlassBackdropKey(
                wallpaperID: store.wallpaperImage.map { ObjectIdentifier($0) },
                width: Int(geo.size.width.rounded()),
                height: Int(geo.size.height.rounded()),
                dark: colorScheme == .dark
            )) {
                await refreshGlassBackdrop(size: geo.size)
            }
            .onPreferenceChange(IconFramePreferenceKey.self) { iconFrames = $0 }
            // 小组件字色亮度：壁纸/外观/模块变化时重算（拖动中跳过，
            // 提交后重算，避免中途字色翻转引起重渲染抖动）
            .onChange(of: widgetStore.modules) { _ in refreshWidgetLuminance(size: geo.size) }
            .onChange(of: store.wallpaperImage.map { ObjectIdentifier($0) }) { _ in refreshWidgetLuminance(size: geo.size) }
            .onChange(of: colorScheme) { _ in refreshWidgetLuminance(size: geo.size) }
            .onAppear { refreshWidgetLuminance(size: geo.size) }
            .sheet(item: Binding(get: { editingWidgetID.map { WidgetIDBox(id: $0) } },
                                 set: { editingWidgetID = $0?.id })) { box in
                WidgetModuleEditor(store: widgetStore, moduleID: box.id)
            }
            .onChange(of: shownPageCount) { count in
                if let page = currentPage, page >= count { currentPage = count - 1 }
            }
            // 窗口安全区探针（非交互）：上报真实 insets 供布局使用；
            // 上报时顺带记一行 Dock 几何面包屑（圆角/安全区异常时
            // 日志可直接核对）。0.3.20 的 .task(id:) 日志任务已移除，
            // 手势根层不再有任务重启与日志写入。
            .background {
                WindowSafeAreaProbe { insets in
                    guard windowSafeArea != insets else { return }
                    windowSafeArea = insets
                    let dockLayout = HomeLayout(size: geo.size, safeArea: insets)
                    MimicDragLog.write(
                        "dock frame=\(Self.rectText(dockLayout.dockFrame)) "
                        + "radius=\(String(format: "%.1f", dockLayout.dockCornerRadius)) flush=\(dockLayout.isDockFlush) "
                        + "safeTop=\(String(format: "%.1f", insets.top)) safeBottom=\(String(format: "%.1f", insets.bottom)) "
                        + "size=\(Self.rectText(CGRect(origin: .zero, size: geo.size)))"
                    )
                }
                .allowsHitTesting(false)
            }
            .onAppear {
                MimicDragLog.write("desktop appear editing=\(editing) openedApp=\(openedApp?.id ?? "nil")")
                // 小组件拖动实时矩形 → Metal 视图同帧重绘
                widgetStore.onLiveRectChange = { WidgetGlassEngine.shared.redrawAll() }
            }
            // 窗口尺寸变化（ZC 分屏/小窗/旋转）：布局按新尺寸
            // 重排，分页重吸附到当前页，小组件钳制回窗口内
            .onChange(of: geo.size) { newSize in
                guard newSize != lastWindowSize else { return }
                let first = lastWindowSize == .zero
                lastWindowSize = newSize
                MimicDragLog.write("window size=\(Self.rectText(CGRect(origin: .zero, size: newSize))) first=\(first)")
                widgetStore.clampToScreen(newSize)
                if !first, let page = currentPage {
                    var transaction = Transaction()
                    transaction.animation = nil
                    withTransaction(transaction) { currentPage = page }
                }
            }
            // 独立桌面（0.3.40）：不拉宿主快照，布局走自有持久化；
            // 在 ZC 里运行时同样独立（启动走 URL scheme）
            .task {
                MimicDragLog.write("standalone desktop: host bridge disabled=\(!HostBridge.enabled)")
            }
            .onChange(of: editing) { value in
                // 独立运行真藏状态栏：SwiftUI statusBarHidden 之外
                // 再驱动根控制器重查外观（0.3.41 双保险）；ZC 客体
                // 时状态栏归宿主，胶囊已按安全区下移避让
                let root = UIApplication.shared.connectedScenes
                    .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
                    .first
                root?.setNeedsStatusBarAppearanceUpdate()
                MimicDragLog.write("editing changed=\(value) statusBarHidden=\(value) guest=\(HostBridge.isGuestInZC) safeTop=\(windowSafeArea?.top ?? -1)")
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(store.appearanceMode.colorScheme)
        .modifier(StatusBarSchemeModifier(dark: openedApp == nil || colorScheme == .dark, hidden: editing))
        // 状态栏只绑定编辑模式（Jonny 规则）：正常模式显示，
        // 仅编辑模式隐藏——编辑胶囊占状态栏位置，需可点左上
        // 「编辑」与右上「完成」。与 ZC 一致；statusBarHidden
        // 全版本有效（ZC 实测 iOS 27 的 toolbarVisibility 在
        // 无工具栏层级里不生效）。
        .statusBarHidden(editing)
        .onChange(of: wallpaperPickerItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run { store.setWallpaper(image) }
                }
            }
        }
        .confirmationDialog(
            pendingRemoval.map { "移除“\($0.displayName)”？" } ?? "",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button("从主屏幕移除", role: .destructive) {
                if let item = pendingRemoval {
                    MimicDragLog.write("remove item=\(item.id)")
                    store.removeFromDesktop(item)
                }
                pendingRemoval = nil
            }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        }
        .confirmationDialog("重置主屏幕布局？", isPresented: $showResetLayoutConfirm, titleVisibility: .visible) {
            Button("重置布局", role: .destructive) {
                store.resetLayout()
                exitEditMode()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("图标将恢复为初始排列。")
        }
    }

    private var desktopDimOpacity: Double {
        store.zoomAnimationEnabled ? AppZoomAnimation.desktopDim * Double(zoomProgress) : 0
    }

    private var desktopScaleFactor: CGFloat {
        // 文件夹展开时桌面同样后退（iOS 同款），与应用缩放取
        // 较大进度；走帧领先曲线与面板帧同步（0.3.30）。
        let progress = max(zoomProgress, folderProgress)
        return store.zoomAnimationEnabled
            ? 1 - (1 - AppZoomAnimation.desktopScale) * AppZoomAnimation.frameProgress(progress)
            : 1
    }

    // MARK: 桌面组（壁纸 + 分页 + Dock + 胶囊）

    private func desktopGroup(_ layout: HomeLayout, layoutOrigin: CGPoint) -> some View {
        Group {
            wallpaperView(size: layout.size)
            pages(layout)
            dock(layout)
            pill(layout, layoutOrigin: layoutOrigin)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .scaleEffect(desktopScaleFactor)
        .allowsHitTesting(openedApp == nil)
    }

    // MARK: 模拟玻璃快照（0.3.31）

    /// 壁纸模糊快照的刷新键：壁纸图、外观、窗口尺寸任一变化即重渲染。
    private struct GlassBackdropKey: Equatable {
        let wallpaperID: ObjectIdentifier?
        let width: Int
        let height: Int
        let dark: Bool
    }

    /// 预渲染壁纸模糊快照（后台渲染，只在键变化时跑一次）。
    private func refreshGlassBackdrop(size: CGSize) async {
        guard size.width > 0, size.height > 0 else { return }
        let source = store.wallpaperImage ?? WallpaperImageProvider.defaultImage
        guard let source else { return }
        let dark = colorScheme == .dark
        let safeArea = windowSafeArea ?? EdgeInsets()
        let rendered = await Task.detached(priority: .userInitiated) {
            SimulatedGlassRenderer.blurredWallpaper(source: source, size: size, dark: dark)
        }.value
        guard !Task.isCancelled, let rendered else { return }
        glassBackdrop = SimulatedGlassBackdrop(image: rendered, size: size)
        // Dock 自研玻璃帧（0.3.37）：同一刷新键离屏渲染一次，
        // Dock 几何取 HomeLayout 实测表（尺寸/圆角与系统一致）。
        let dockLayout = HomeLayout(size: size, safeArea: safeArea)
        let dockFrame = dockLayout.dockFrame
        let dockRadius = dockLayout.dockCornerRadius
        let dockRendered = await Task.detached(priority: .userInitiated) {
            DockGlassMetalRenderer.render(wallpaper: source, size: size,
                                          dockFrame: dockFrame, cornerRadius: dockRadius,
                                          dark: dark)
        }.value
        guard !Task.isCancelled else { return }
        dockGlassBackdrop = dockRendered.map { SimulatedGlassBackdrop(image: $0, size: size) }
    }

    /// 小组件字色亮度重算：引擎按壁纸缩略图算每模块平均亮度，
    /// 供文字双阈值迟滞判定。拖动中跳过（实时矩形盒非空）。
    private func refreshWidgetLuminance(size: CGSize) {
        guard widgetStore.liveRectBox.snapshot().isEmpty else { return }
        let source = store.wallpaperImage ?? WallpaperImageProvider.defaultImage
        WidgetGlassEngine.shared.syncWallpaper(image: source, dark: colorScheme == .dark)
        var result: [UUID: Double] = [:]
        for m in widgetStore.modules {
            if let lum = WidgetGlassEngine.shared.luminance(forRect: m.rect, viewSize: size) {
                result[m.id] = lum
            }
        }
        // 无条件赋值：纹理刚载入时也要触发一次重渲染，
        // 让玻璃层从回退材质切到 Metal 实时层
        widgetStore.moduleLuminance = result
    }

    /// 捕获当前窗口画面并降采样模糊（文件夹打开背景、菜单卡
    /// 背景用）：0.5px/pt 渲染 + 高斯模糊，静态纹理后续只做
    /// 变换，不再逐帧采样。捕获失败返回 nil，玻璃面回退纯色调。
    private func captureBlurredDesktopBackdrop(blurRadius: CGFloat) -> SimulatedGlassBackdrop? {
        guard let window = WindowSafeAreaProbe.ProbeView.currentWindow ?? zoomProbeStore.view?.window else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 0.5
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: window.bounds.size, format: format)
        let snapshot = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard let blurred = SimulatedGlassRenderer.blurred(snapshot, radius: blurRadius, saturation: 1.08) else { return nil }
        return SimulatedGlassBackdrop(image: blurred, size: window.bounds.size)
    }

    private func wallpaperView(size: CGSize) -> some View {
        Group {
            if let image = store.wallpaperImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                DefaultWallpaperView()
            }
        }
        // 按当前窗口尺寸裁切铺满（分屏/小窗下壁纸跟随窗口，
        // 不再按图片固有尺寸溢出拼缝；0.3.39）
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay {
            if colorScheme == .dark {
                Color.black.opacity(0.22)
            }
        }
        .ignoresSafeArea()
        .onTapGesture { if editing { exitEditMode() } }
        .onLongPressGesture(minimumDuration: 0.4, maximumDistance: 6) {
            MimicDragLog.write("longpress blank(wallpaper) editing=\(editing)")
            if !editing { enterEditMode() }
        }
    }

    // MARK: 分页（按预览布局渲染，图标让位带 reflow 动画）

    @ViewBuilder
    private func pages(_ layout: HomeLayout) -> some View {
        customPager(layout)
    }

    /// 自定义分页（0.3.43 全系统统一）：横排页 + 偏移吸附。
    /// 分页平移走 simultaneousGesture 与图标手势同时识别，
    /// 水平占优才接管分页并让图标按压让位——从图标上起手
    /// 也能滑桌面，点按/长按不受影响。编辑模式不接管平移，
    /// 拖图标到边缘走 updatePageTurn 程序化翻页（偏移由
    /// currentPage 驱动，翻页动画始终生效）。
    private func customPager(_ layout: HomeLayout) -> some View {
        let pageWidth = layout.size.width
        let count = max(shownPageCount, 1)
        let page = min(max(currentPage ?? 0, 0), count - 1)
        let base = -CGFloat(page) * pageWidth
        let minX = -CGFloat(count - 1) * pageWidth
        let offsetX = min(max(base + pageDragX, minX - pageWidth * 0.3), pageWidth * 0.3)
        return HStack(spacing: 0) {
            ForEach(0..<shownPageCount, id: \.self) { page in
                pageContent(page, layout)
                    .frame(width: pageWidth, height: layout.size.height)
            }
        }
        .offset(x: offsetX)
        .frame(width: pageWidth, height: layout.size.height, alignment: .leading)
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: currentPage)
        .simultaneousGesture(pagePanGesture(pageWidth: pageWidth, count: count, base: base))
    }

    /// 分页平移手势：水平位移占优（|dx| ≥ |dy|×1.15 且
    /// |dx| ≥ 12）才接管；接管瞬间让图标按压让位（取消
    /// 长按计时），松手按预测落点吸附到页并记录滑动时刻
    /// 供点按守卫。编辑/打开应用/菜单/文件夹打开时不接管。
    private func pagePanGesture(pageWidth: CGFloat, count: Int, base: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named(Self.rootSpace))
            .onChanged { value in
                guard !editing, openedApp == nil, longPressMenuItem == nil, openedFolderID == nil, drag == nil else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if !pagePanEngaged {
                    guard abs(dx) >= 12, abs(dx) >= abs(dy) * 1.15 else { return }
                    pagePanEngaged = true
                    yieldPressToPageSwipe()
                    MimicDragLog.write("page pan engaged dx=\(Int(dx)) dy=\(Int(dy))")
                }
                pageDragX = dx
            }
            .onEnded { value in
                let engaged = pagePanEngaged
                pagePanEngaged = false
                guard engaged, !editing, openedApp == nil, longPressMenuItem == nil, openedFolderID == nil, drag == nil else {
                    pageDragX = 0
                    return
                }
                let projected = base + value.predictedEndTranslation.width
                let target = min(max(Int((-projected / pageWidth).rounded()), 0), count - 1)
                lastPageSwipeAt = Date()
                withAnimation(.easeInOut(duration: 0.3)) {
                    currentPage = target
                    pageDragX = 0
                }
                MimicDragLog.write("page pan ended target=\(target)")
            }
    }

    /// 分页滑动接管时让图标按压让位：取消长按菜单/按住转
    /// 编辑计时，本次触摸不再出菜单或拾起图标。
    private func yieldPressToPageSwipe() {
        guard pressActive else { return }
        pressYielded = true
        pressMenuWork?.cancel(); pressMenuWork = nil
        pressHoldWork?.cancel(); pressHoldWork = nil
        MimicDragLog.write("press yielded to page pan item=\(pressItemID ?? "nil")")
    }

    private func pageContent(_ page: Int, _ layout: HomeLayout) -> some View {
        let slots = page < shown.pages.count ? shown.pages[page] : []
        return ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { if editing { exitEditMode() } }
                .onLongPressGesture(minimumDuration: 0.4, maximumDistance: 6) {
                    MimicDragLog.write("longpress blank(page) editing=\(editing)")
                    if !editing { enterEditMode() }
                }
            // 小组件玻璃层（0.3.39）：壁纸之上、图标之下。
            // 编辑时实时渲染；非编辑静态烘焙（参数/壁纸/尺寸
            // 不变只渲染一次，省电）；Metal 不可用回退材质。
            if WidgetGlassEngine.shared.available {
                if editing {
                    WidgetPageMetalView(
                        page: page,
                        modules: widgetStore.modules(onPage: page),
                        globalParams: widgetStore.params,
                        wallpaperImage: store.wallpaperImage ?? WallpaperImageProvider.defaultImage,
                        dark: colorScheme == .dark,
                        liveRectBox: widgetStore.liveRectBox,
                        radiusFor: { widgetStore.effectiveRadius($0) }
                    )
                    .frame(width: layout.size.width, height: layout.size.height)
                    .allowsHitTesting(false)
                } else {
                    bakedWidgetPageView(page: page, layout: layout)
                }
            } else {
                ForEach(widgetStore.modules(onPage: page)) { m in
                    RoundedRectangle(cornerRadius: widgetStore.effectiveRadius(m), style: .continuous)
                        .fill(.ultraThinMaterial)
                        .frame(width: m.w, height: m.h)
                        .position(x: m.x + m.w / 2, y: m.y + m.h / 2)
                        .allowsHitTesting(false)
                }
            }
            ForEach(anchorItems(slots), id: \.item.id) { entry in
                itemCell(entry.item, source: .page(page, entry.slot), layout: layout)
                    .position(cellPosition(page: page, slot: entry.slot, item: entry.item, layout: layout))
            }
            // 小组件内容与编辑手势层（图标之上；非编辑时不拦截手势）
            ForEach(widgetStore.modules(onPage: page)) { m in
                WidgetModuleOverlay(store: widgetStore, module: m, layout: layout, editing: editing) {
                    editingWidgetID = m.id
                }
            }
            // 拖动吸附辅助线
            if editing {
                ForEach(widgetStore.snapVerticalGuides, id: \.self) { x in
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.85))
                        .frame(width: 1.5, height: layout.size.height)
                        .position(x: x, y: layout.size.height / 2)
                        .allowsHitTesting(false)
                }
                ForEach(widgetStore.snapHorizontalGuides, id: \.self) { y in
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.85))
                        .frame(width: layout.size.width, height: 1.5)
                        .position(x: layout.size.width / 2, y: y)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// 非编辑态小组件玻璃：整页模块一次烘焙成图，按模块
    /// 圆角并集裁切显示（深研 §9.4 静态烘焙省电）。
    @ViewBuilder
    private func bakedWidgetPageView(page: Int, layout: HomeLayout) -> some View {
        let modules = widgetStore.modules(onPage: page)
        if modules.isEmpty {
            Color.clear
        } else if let baked = bakedWidgetPageImage(page: page, modules: modules, layout: layout) {
            Image(uiImage: baked)
                .resizable()
                .frame(width: layout.size.width, height: layout.size.height)
                .mask {
                    ZStack {
                        ForEach(modules) { m in
                            RoundedRectangle(cornerRadius: widgetStore.effectiveRadius(m), style: .continuous)
                                .frame(width: m.w, height: m.h)
                                .position(x: m.x + m.w / 2, y: m.y + m.h / 2)
                        }
                    }
                }
                .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
                .allowsHitTesting(false)
        } else {
            WidgetPageMetalView(
                page: page,
                modules: modules,
                globalParams: widgetStore.params,
                wallpaperImage: store.wallpaperImage ?? WallpaperImageProvider.defaultImage,
                dark: colorScheme == .dark,
                liveRectBox: widgetStore.liveRectBox,
                radiusFor: { widgetStore.effectiveRadius($0) }
            )
            .frame(width: layout.size.width, height: layout.size.height)
            .allowsHitTesting(false)
        }
    }

    private func bakedWidgetPageImage(page: Int, modules: [WidgetModule], layout: HomeLayout) -> UIImage? {
        let engine = WidgetGlassEngine.shared
        let wallpaper = store.wallpaperImage ?? WallpaperImageProvider.defaultImage
        engine.syncWallpaper(image: wallpaper, dark: colorScheme == .dark)
        guard engine.available else { return nil }
        let list = modules.map { m in
            (rect: m.rect, params: widgetStore.effectiveParams(for: m), radius: widgetStore.effectiveRadius(m))
        }
        let moduleKey = modules.map { m in
            "\(m.id.uuidString)|\(Int(m.x)),\(Int(m.y)),\(Int(m.w)),\(Int(m.h))|\(widgetStore.effectiveParams(for: m).exportJSON().hashValue)|\(widgetStore.effectiveRadius(m))"
        }.joined(separator: ";")
        let key = "page|\(page)|\(colorScheme == .dark)|\(Int(layout.size.width))x\(Int(layout.size.height))|\(wallpaper.map { ObjectIdentifier($0).hashValue } ?? 0)|\(moduleKey)"
        return engine.bake(modules: list, size: layout.size, dark: colorScheme == .dark, key: key)
    }

    /// 页面上所有条目（空格跳过）。
    private func anchorItems(_ slots: [DesktopItem?]) -> [(slot: Int, item: DesktopItem)] {
        slots.enumerated().compactMap { index, item in
            item.map { (slot: index, item: $0) }
        }
    }

    private func cellPosition(page: Int, slot: Int, item: DesktopItem, layout: HomeLayout) -> CGPoint {
        let frame = layout.iconFrame(slot: slot)
        // 格子 = 图标 + 下方名称；定位点取图标中心下方半个名称高。
        return CGPoint(x: frame.midX, y: frame.midY + 9)
    }

    // MARK: Dock（图标居中排布，无空隙）

    private func dock(_ layout: HomeLayout) -> some View {
        let items = shown.dock.compactMap { $0 }
        return ZStack {
            // Dock 玻璃（0.3.39）：自研玻璃，尺寸圆角走实测表
            // 不动；编辑调参时实时渲染，非编辑静态烘焙省电。
            if WidgetGlassEngine.shared.available {
                SurfaceGlassView(
                    rect: layout.dockFrame,
                    cornerRadius: layout.dockCornerRadius,
                    params: widgetStore.dockParams,
                    wallpaperImage: store.wallpaperImage ?? WallpaperImageProvider.defaultImage,
                    dark: colorScheme == .dark,
                    viewSize: layout.size,
                    live: editing && (widgetStore.dockSelected || widgetStore.selectedSurface == .dock)
                )
                .frame(width: layout.size.width, height: layout.size.height)
                .allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: layout.dockCornerRadius, style: .continuous)
                    .fill(.clear)
                    .frame(width: layout.dockFrame.width, height: layout.dockFrame.height)
                    .modifier(DockGlass(cornerRadius: layout.dockCornerRadius))
                    .position(x: layout.dockFrame.midX, y: layout.dockFrame.midY)
                    .allowsHitTesting(false)
            }
            RoundedRectangle(cornerRadius: layout.dockCornerRadius, style: .continuous)
                .fill(.clear)
                .frame(width: layout.dockFrame.width, height: layout.dockFrame.height)
                .contentShape(RoundedRectangle(cornerRadius: layout.dockCornerRadius, style: .continuous))
                .position(x: layout.dockFrame.midX, y: layout.dockFrame.midY)
                .onTapGesture {
                    // 编辑模式点 Dock 空白处：选中 Dock 调玻璃参数
                    if editing {
                        widgetStore.selectDock()
                        showWidgetDebug = true
                    }
                }
                .onLongPressGesture(minimumDuration: 0.4, maximumDistance: 6) {
                    MimicDragLog.write("longpress blank(dock) editing=\(editing)")
                    if !editing { enterEditMode() }
                }
            // Dock 选中框（编辑模式调参时）
            if editing && widgetStore.dockSelected {
                RoundedRectangle(cornerRadius: layout.dockCornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .frame(width: layout.dockFrame.width, height: layout.dockFrame.height)
                    .position(x: layout.dockFrame.midX, y: layout.dockFrame.midY)
                    .allowsHitTesting(false)
                Text("Dock · \(widgetStore.dockParams.presetName) · \(widgetStore.dockParams.keySummary)")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                    .position(x: layout.dockFrame.minX + 70, y: layout.dockFrame.minY - 14)
                    .allowsHitTesting(false)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                dockCell(item, layout: layout)
                    .position(layout.dockIconCenter(index: index, count: items.count))
            }
        }
    }

    // MARK: 胶囊（第一页「搜索」，其余页页点，与 iOS 26 一致）

    /// 搜索胶囊/页点胶囊的桌面坐标矩形（表面玻璃采样用）
    private func pillRect(_ layout: HomeLayout) -> CGRect {
        let showSearch = (currentPage ?? 0) == 0 && !editing && openedApp == nil
        let w: Double = showSearch
            ? 86
            : Double(shownPageCount) * 6.33 + Double(max(shownPageCount - 1, 0)) * 7.67 + 42
        return CGRect(x: layout.pillCenter.x - w / 2, y: layout.pillCenter.y - 15, width: w, height: 30)
    }

    private func pill(_ layout: HomeLayout, layoutOrigin: CGPoint) -> some View {
        let showSearchPill = (currentPage ?? 0) == 0 && !editing && openedApp == nil
        let rect = pillRect(layout)
        return ZStack {
            // 表面玻璃（0.3.39）：自研玻璃，编辑器可调；
            // Metal 不可用回退模拟玻璃
            if WidgetGlassEngine.shared.available {
                SurfaceGlassView(rect: rect, cornerRadius: 15,
                                 params: widgetStore.params(for: .pill),
                                 wallpaperImage: store.wallpaperImage ?? WallpaperImageProvider.defaultImage,
                                 dark: colorScheme == .dark,
                                 viewSize: layout.size,
                                 live: editing && widgetStore.selectedSurface == .pill)
                    .frame(width: layout.size.width, height: layout.size.height)
            } else {
                Capsule()
                    .fill(.clear)
                    .frame(width: rect.width, height: rect.height)
                    .modifier(DockGlass(cornerRadius: 15, capsule: true))
                    .position(x: rect.midX, y: rect.midY)
            }
            Group {
                if showSearchPill {
                    Button {
                        searchText = ""
                        withAnimation(.easeOut(duration: 0.22)) { showSearch = true }
                        searchFocused = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                            Text("搜索")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .frame(width: rect.width, height: 30)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 7.67) {
                        ForEach(0..<shownPageCount, id: \.self) { page in
                            Circle()
                                .fill(page == (currentPage ?? 0) ? Color.white : Color.white.opacity(0.45))
                                .frame(width: 6.33, height: 6.33)
                        }
                    }
                    .frame(width: rect.width, height: 30)
                    .contentShape(Capsule())
                    .onTapGesture {
                        // 编辑模式点页点胶囊：选中该表面调玻璃
                        if editing {
                            widgetStore.selectSurface(.pill)
                            showWidgetDebug = true
                        }
                    }
                }
            }
            .position(x: rect.midX, y: rect.midY)
            if editing && widgetStore.selectedSurface == .pill {
                Capsule()
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .animation(.easeInOut(duration: 0.25), value: currentPage)
        .animation(.easeInOut(duration: 0.25), value: showSearchPill)
    }

    /// 搜索胶囊在 rootSpace 中的帧（缩放动画起点，须与图标帧同系）。
    private func pillFrame(_ layout: HomeLayout, layoutOrigin: CGPoint) -> CGRect {
        CGRect(
            x: layoutOrigin.x + layout.pillCenter.x - 40,
            y: layoutOrigin.y + layout.pillCenter.y - 15,
            width: 80, height: 30
        )
    }

    // MARK: 搜索（0.3.39：搜索胶囊真可用）

    private var searchResults: [TestApp] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = TestAppCatalog.effectiveAll
        guard !q.isEmpty else { return all }
        return all.filter { app in
            app.name.localizedCaseInsensitiveContains(q)
                || app.id.localizedCaseInsensitiveContains(q)
                || (app.bundleId?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    private func closeSearch() {
        searchFocused = false
        withAnimation(.easeOut(duration: 0.18)) { showSearch = false }
    }

    private func searchOverlay(_ layout: HomeLayout) -> some View {
        let cardWidth = min(520, max(240, layout.size.width - 32))
        let cardHeight = min(max(340, layout.size.height - 190), 620)
        let cardRect = CGRect(
            x: (layout.size.width - cardWidth) / 2,
            y: 64,
            width: cardWidth,
            height: cardHeight
        )
        let columns = max(3, min(4, Int(cardWidth / 78)))
        let grid = Array(repeating: GridItem(.flexible(), spacing: 12), count: columns)
        return ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.34 : 0.22)
                .ignoresSafeArea()
                .onTapGesture { closeSearch() }
            if WidgetGlassEngine.shared.available {
                SurfaceGlassView(
                    rect: cardRect,
                    cornerRadius: 28,
                    params: widgetStore.params(for: .menu),
                    wallpaperImage: store.wallpaperImage ?? WallpaperImageProvider.defaultImage,
                    dark: colorScheme == .dark,
                    viewSize: layout.size,
                    live: false
                )
                .frame(width: layout.size.width, height: layout.size.height)
            } else {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .frame(width: cardRect.width, height: cardRect.height)
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                    .position(x: cardRect.midX, y: cardRect.midY)
            }
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("搜索应用", text: $searchText)
                            .font(.system(size: 16))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($searchFocused)
                            .submitLabel(.search)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清空搜索")
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), in: Capsule())
                    Button("取消") { closeSearch() }
                        .font(.system(size: 15, weight: .semibold))
                        .buttonStyle(.plain)
                }
                if searchResults.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("没有找到应用")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVGrid(columns: grid, spacing: 18) {
                            ForEach(searchResults) { app in
                                Button {
                                    let target = app
                                    closeSearch()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                        openApp(target, frame: nil)
                                    }
                                } label: {
                                    VStack(spacing: 6) {
                                        TestAppIcon(app: app, size: min(58, layout.iconSize), live: true)
                                        Text(app.name)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(16)
            .frame(width: cardRect.width, height: cardRect.height)
            .position(x: cardRect.midX, y: cardRect.midY)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .onAppear { searchFocused = true }
    }

    // MARK: 条目格（网格 / Dock）

    private func itemCell(_ item: DesktopItem, source: DragSource, layout: HomeLayout) -> some View {
        let isDragged = drag?.items.contains(where: { $0.id == item.id }) == true
        return VStack(spacing: 5) {
            cellIcon(item, layout: layout)
                .brightness(pressItemID == item.id && pressActive && !editing ? -0.12 : 0)
                .background(frameReporter(item.id))
                .overlay(alignment: .topLeading) {
                    if editing, isRemovable(item) {
                        MinusBadge(title: item.displayName, diameter: layout.iconSize * EditDesign.minusBadgeDiameterRatio) { pendingRemoval = item }
                            // 圆心正压图标左上角点（iOS 同款，纵向实测低约 2pt）。
                            .offset(x: -EditDesign.minimumTouchSize / 2,
                                    y: -EditDesign.minimumTouchSize / 2 + 2)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    // 红色角标（0.3.41）：编辑抖动时照常显示（iOS 同款）
                    if store.badgeCount(item: item) > 0 {
                        AppBadge(count: store.badgeCount(item: item), iconSize: layout.iconSize)
                            .offset(x: layout.iconSize * EditDesign.badgeOffsetRatio,
                                    y: -layout.iconSize * EditDesign.badgeOffsetRatio)
                    }
                }
            Text(item.displayName)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                .lineLimit(1)
                .frame(width: layout.pitch.width)
        }
        .opacity(isDragged ? 0 : cellOpacity(item))
        .modifier(JiggleModifier(isActive: editing && !isDragged, seed: Self.seed(item.id)))
        .contentShape(Rectangle())
        .onTapGesture { tapItem(item) }
        // 与分页 ScrollView 同时识别（0.3.34）：落下即追踪移动，
        // 菜单出现前移动超静止阈值/速度阈值即让位滚动；
        // 菜单出现后滚动被锁定，拖动转编辑拾起。
        .simultaneousGesture(iconPressGesture(itemID: item.id, layout: layout))
        .animation(EditDesign.reflow, value: shown)
    }

    private func dockCell(_ item: DesktopItem, layout: HomeLayout) -> some View {
        let isDragged = drag?.items.contains(where: { $0.id == item.id }) == true
        return cellIcon(item, layout: layout)
            .brightness(pressItemID == item.id && pressActive && !editing ? -0.12 : 0)
            .background(frameReporter(item.id))
            .overlay(alignment: .topLeading) {
                if editing, isRemovable(item) {
                    MinusBadge(title: item.displayName, diameter: layout.iconSize * EditDesign.minusBadgeDiameterRatio) { pendingRemoval = item }
                        .offset(x: -EditDesign.minimumTouchSize / 2,
                                y: -EditDesign.minimumTouchSize / 2 + 2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if store.badgeCount(item: item) > 0 {
                    AppBadge(count: store.badgeCount(item: item), iconSize: layout.iconSize)
                        .offset(x: layout.iconSize * EditDesign.badgeOffsetRatio,
                                y: -layout.iconSize * EditDesign.badgeOffsetRatio)
                }
            }
            .opacity(isDragged ? 0 : cellOpacity(item))
            .modifier(JiggleModifier(isActive: editing && !isDragged, seed: Self.seed(item.id)))
            .contentShape(Rectangle())
            .onTapGesture { tapItem(item) }
            .simultaneousGesture(iconPressGesture(itemID: item.id, layout: layout))
            .animation(EditDesign.reflow, value: shown)
    }

    /// 减号徽章只给普通应用（设置不可移除；文件夹无徽章，
    /// iOS 同款：空文件夹自动解散，不直接删文件夹）。
    private func isRemovable(_ item: DesktopItem) -> Bool {
        !item.isFolder && item.appID != "settings"
    }

    private func cellOpacity(_ item: DesktopItem) -> Double {
        if let openedApp, item.appID == openedApp.id {
            return max(0, 1 - Double(zoomProgress) * 3)
        }
        return 1
    }

    /// 格子图标：合并武装时目标格渲染文件夹预览贴片；候选悬停
    /// 时目标轻微放大（iOS 同款成夹反馈）；文件夹渲染贴片。
    @ViewBuilder
    private func cellIcon(_ item: DesktopItem, layout: HomeLayout) -> some View {
        if mergeArmed, item.id == mergeCandidateID, let drag {
            FolderTileView(appIDs: Array((item.memberAppIDs + drag.items.flatMap(\.memberAppIDs)).prefix(9)),
                           size: layout.iconSize)
                .scaleEffect(1.1)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: mergeArmed)
        } else if item.isFolder {
            FolderTileView(appIDs: Array((item.folderApps ?? []).prefix(9)), size: layout.iconSize)
                .scaleEffect(item.id == mergePulseFolderID ? 1.14 : (item.id == mergeCandidateID ? 1.06 : 1))
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: mergeCandidateID)
                .animation(.spring(response: 0.22, dampingFraction: 0.6), value: mergePulseFolderID)
        } else {
            itemIcon(item, layout: layout)
                .scaleEffect(item.id == mergeCandidateID ? 1.06 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: mergeCandidateID)
        }
    }

    @ViewBuilder
    private func itemIcon(_ item: DesktopItem, layout: HomeLayout) -> some View {
        if item.isFolder {
            FolderTileView(appIDs: Array((item.folderApps ?? []).prefix(9)), size: layout.iconSize)
        } else if let app = item.app {
            TestAppIcon(app: app, size: layout.iconSize, live: openedApp == nil)
        }
    }

    private func frameReporter(_ itemID: String) -> some View {
        GeometryReader { geo in
            // rootSpace 坐标：与覆盖层容器同系，缩放起点帧换算到
            // 容器本地坐标后与窗口目标帧插值，不经 .global 中转。
            Color.clear.preference(key: IconFramePreferenceKey.self, value: [itemID: geo.frame(in: .named(DesktopView.rootSpace))])
        }
    }

    // MARK: 拾起的图标（跟随手指，含多选堆叠计数）

    private func liftedIcon(_ drag: DragState, _ layout: HomeLayout) -> some View {
        // 合并武装时拾起图标缩小并靠向目标中心（iOS 成夹 morph）。
        let armedMorph = mergeArmed
        let armedCenter = armedMorph ? mergeCandidateCenter(layout: layout) : nil
        let displayCenter = armedCenter.map {
            CGPoint(x: Self.lerp(drag.center.x, $0.x, 0.65), y: Self.lerp(drag.center.y, $0.y, 0.65))
        } ?? drag.center
        return ZStack {
            if drag.extras.count >= 2 {
                liftedTile(drag.extras[1], layout: layout)
                    .scaleEffect(EditDesign.liftedScale)
                    .offset(x: 7, y: -7)
                    .opacity(0.7)
            }
            if let extra = drag.extras.first {
                liftedTile(extra, layout: layout)
                    .scaleEffect(EditDesign.liftedScale)
                    .offset(x: 4, y: -4)
                    .opacity(0.85)
            }
            liftedTile(drag.item, layout: layout)
                .scaleEffect(EditDesign.liftedScale)
            if !drag.extras.isEmpty {
                Text("\(drag.items.count)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Color(hex: 0xFF3B30), in: .circle)
                    .offset(x: layout.iconSize / 2 * EditDesign.liftedScale - 4,
                            y: -layout.iconSize / 2 * EditDesign.liftedScale + 4)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .scaleEffect(armedMorph ? 0.55 : 1)
        .opacity(armedMorph ? 0.9 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: mergeArmed)
        .position(displayCenter)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func liftedTile(_ item: DesktopItem, layout: HomeLayout) -> some View {
        if item.isFolder {
            FolderTileView(appIDs: Array((item.folderApps ?? []).prefix(9)), size: layout.iconSize)
        } else if let app = item.app {
            TestAppIcon(app: app, size: layout.iconSize, live: openedApp == nil)
        }
    }

    // MARK: 编辑模式顶栏（参考 ZC HomeEditControls：左「编辑」菜单、右「完成」）

    private func editControls(_ layout: HomeLayout) -> some View {
        HStack {
            Menu {
                Section {
                    Menu {
                        if store.removedApps.isEmpty {
                            Text("无可添加的应用")
                        } else {
                            ForEach(store.removedApps) { app in
                                Button(app.name) {
                                    store.addToDesktop(appID: app.id, preferredPage: currentPage ?? 0)
                                }
                            }
                        }
                    } label: {
                        Label("添加应用", systemImage: "plus")
                    }
                    Button("编辑壁纸", systemImage: "camera.macro") {
                        wallpaperPickerItem = nil
                        showWallpaperPicker = true
                    }
                    Button("恢复默认壁纸", systemImage: "photo") {
                        store.restoreDefaultWallpaper()
                    }
                    .disabled(store.wallpaperImage == nil)
                }
                Section {
                    Menu {
                        Button("小组件 2×2") {
                            widgetStore.addModule(kind: .twoByTwo, page: currentPage ?? 0, layout: layout)
                        }
                        Button("小组件 4×2") {
                            widgetStore.addModule(kind: .fourByTwo, page: currentPage ?? 0, layout: layout)
                        }
                    } label: {
                        Label("添加小组件", systemImage: "square.grid.2x2")
                    }
                    Button("玻璃调试", systemImage: "slider.horizontal.3") {
                        showWidgetDebug.toggle()
                    }
                }
                Section {
                    Menu {
                        Picker("外观", selection: $store.appearanceMode) {
                            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("外观", systemImage: "paintbrush")
                    }
                }
                Section {
                    Button("重置主屏幕布局", systemImage: "arrow.counterclockwise", role: .destructive) {
                        showResetLayoutConfirm = true
                    }
                }
            } label: {
                EditCapsule(title: "编辑", size: layout.editCapsuleSize)
            }
            .tint(.primary)
            Spacer()
            Button {
                exitEditMode()
            } label: {
                EditCapsule(title: "完成", size: layout.editCapsuleSize)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, layout.editControlsInset)
        .frame(width: layout.size.width)
        .position(x: layout.size.width / 2, y: layout.editControlsCenterY)
    }

    // MARK: 长按菜单（自研，iOS 式；Jonny 2026-12-15 规格）
    //
    // 系统 contextMenu 无法感知「菜单已出仍按住」与拖动接管，
    // 也不能编程收起，故 0.3.22 改为自研菜单 + 长按状态机：
    // 长按约 0.45s 出菜单；菜单已出时继续按住不动 0.6s 或开始
    // 拖动（>12pt），菜单收起、进入编辑模式并拾起该应用拖动；
    // 松手后菜单保留，点菜单项执行、点空白收起。菜单内保留
    // 「编辑屏幕」入口。长按空白进编辑不变。

    /// 长按菜单覆盖层（真 iOS 主屏幕菜单样式，0.3.24 按
    /// Jonny 的真机参考图修正）：桌面保持清晰——不加整屏
    /// 模糊，只压极淡变暗（浅色 0.10 / 深色 0.15，点按
    /// 收起）；图标预览原位浮起放大；Liquid Glass 菜单卡
    /// （250pt、连续圆角 24、顶部镜面高光）紧贴图标下方
    /// 8pt（下排翻到上方）、按列对齐，符号在行首；菜单自
    /// 图标锚点弹簧展开/收起。状态机见下文，未改动。
    /// 0.3.25：行参数对齐编辑模式左上「编辑」系统菜单
    /// （真机截图实测：字号 14pt、行高 36pt、符号 15pt、
    /// 符号中心距卡边 37pt、文字起点 58pt、卡上下内距
    /// 8pt），两菜单同一套设计语言。
    private func longPressMenuOverlay(_ layout: HomeLayout) -> some View {
        let item = longPressMenuItem
        let frame = longPressMenuFrame
        let cardWidth: CGFloat = 250
        let rowHeight: CGFloat = 36
        let rowCount = menuRowCount(item)
        let cardHeight = rowHeight * CGFloat(rowCount) + CGFloat(max(rowCount - 1, 0)) + 16
        // 水平锚定：左半屏菜单左缘贴图标左缘，右半屏右缘贴
        // 图标右缘（系统同款列对齐），再钳制到屏幕边距内。
        let cardMinX: CGFloat
        if frame.midX <= layout.size.width / 2 {
            cardMinX = max(12, frame.minX - 6)
        } else {
            cardMinX = min(layout.size.width - 12 - cardWidth, frame.maxX + 6 - cardWidth)
        }
        let cardX = cardMinX + cardWidth / 2
        let belowY = frame.maxY + 8 + cardHeight / 2
        let aboveY = frame.minY - 8 - cardHeight / 2
        let fitsBelow = frame.maxY + 8 + cardHeight <= layout.size.height - 40
        let cardY = fitsBelow ? belowY : aboveY
        let anchor = UnitPoint(
            x: min(max((frame.midX - cardMinX) / cardWidth, 0), 1),
            y: fitsBelow ? 0 : 1
        )
        return ZStack {
            // 真 iOS 同款背景：桌面保持清晰（不模糊），只压
            // 一层极淡变暗，点按收起（0.3.24）。
            Color.black.opacity(colorScheme == .dark ? 0.15 : 0.10)
                .opacity(menuVisible ? 1 : 0)
                .onTapGesture { dismissLongPressMenu(reason: "outside-tap") }
            if let item {
                // 图标预览：原位浮起放大 1.12×（盖住原图标，
                // 名称保留，与系统预览一致）；文件夹预览贴片。
                Group {
                    if item.isFolder {
                        FolderTileView(appIDs: Array((item.folderApps ?? []).prefix(9)), size: layout.iconSize)
                    } else if let app = item.app {
                        TestAppIcon(app: app, size: layout.iconSize, live: true)
                    }
                }
                .scaleEffect(menuVisible ? 1.12 : 1.0)
                .shadow(color: .black.opacity(0.38), radius: 16, y: 7)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
            }
            if let item {
                VStack(spacing: 0) {
                    menuRow(title: "编辑屏幕", systemImage: "apps.iphone") {
                        dismissLongPressMenu(reason: "edit-screen")
                        enterEditModeAfterMenu()
                    }
                    if case .folderTile = menuContext {
                        menuDivider
                        menuRow(title: "重命名", systemImage: "pencil") {
                            dismissLongPressMenu(reason: "folder-rename")
                            renameFolderFromMenu(item)
                        }
                    } else if case .folderApp(let folderID) = menuContext {
                        menuDivider
                        menuRow(title: "从文件夹移除", systemImage: "minus.circle", destructive: true) {
                            dismissLongPressMenu(reason: "folder-remove")
                            removeAppFromFolderUI(appID: item.appID, folderID: folderID)
                        }
                    } else if item.appID == "settings" {
                        menuDivider
                        menuRow(title: "编辑壁纸", systemImage: "camera.macro") {
                            dismissLongPressMenu(reason: "wallpaper")
                            wallpaperPickerItem = nil
                            showWallpaperPicker = true
                        }
                        menuDivider
                        menuRow(title: "外观", systemImage: "paintbrush", chevron: true) {
                            withAnimation(.easeInOut(duration: 0.2)) { menuAppearanceExpanded.toggle() }
                        }
                        if menuAppearanceExpanded {
                            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                                menuDivider
                                Button {
                                    store.appearanceMode = mode
                                    dismissLongPressMenu(reason: "appearance")
                                } label: {
                                    HStack(spacing: 10) {
                                        // 系统单选子菜单：对勾在行首槽位。
                                        Group {
                                            if store.appearanceMode == mode {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(.primary)
                                            }
                                        }
                                        .frame(width: 24)
                                        Text(mode.title)
                                            .font(.system(size: 14))
                                            .foregroundStyle(.primary)
                                        Spacer()
                                    }
                                    .padding(.leading, 24)
                                    .padding(.trailing, 20)
                                    .frame(height: rowHeight)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(ContextMenuRowButtonStyle())
                            }
                        }
                    } else {
                        menuDivider
                        menuRow(title: "从主屏幕移除", systemImage: "minus.circle", destructive: true) {
                            dismissLongPressMenu(reason: "remove")
                            pendingRemoval = item
                        }
                    }
                }
                .padding(.vertical, 8)
                .frame(width: cardWidth)
                .modifier(ContextMenuGlass(backdrop: menuBackdrop ?? glassBackdrop))
                .scaleEffect(menuVisible ? 1 : 0.82, anchor: anchor)
                .opacity(menuVisible ? 1 : 0)
                .position(x: cardX, y: cardY)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }

    private func menuRowCount(_ item: DesktopItem?) -> Int {
        guard let item else { return 0 }
        if case .desktop = menuContext, item.appID == "settings" {
            return menuAppearanceExpanded ? 6 : 3
        }
        return 2
    }

    private var menuDivider: some View {
        Divider()
            .padding(.leading, 32)
            .opacity(0.7)
    }

    private func menuRow(title: String, systemImage: String, destructive: Bool = false, chevron: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                // 真 iOS 主屏幕菜单：符号在行首（0.3.24）。
                // 0.3.25 参数对齐编辑菜单：符号 15pt 居 24pt
                // 槽、左内距 24（符号中心距卡边 36pt）、
                // 文字 14pt 起点 58pt、行高 36pt。
                Image(systemName: systemImage)
                    .font(.system(size: 15))
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                Spacer()
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(menuAppearanceExpanded ? 90 : 0))
                }
            }
            .padding(.leading, 24)
            .padding(.trailing, 20)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(ContextMenuRowButtonStyle())
    }

    private func dismissLongPressMenu(reason: String) {
        guard longPressMenuItem != nil else { return }
        MimicDragLog.write("longpress menu dismissed reason=\(reason) item=\(longPressMenuItem?.id ?? "nil")")
        pressMenuShown = false
        menuAppearanceExpanded = false
        pressMenuWork?.cancel(); pressMenuWork = nil
        pressHoldWork?.cancel(); pressHoldWork = nil
        // 先播收起动画（卡片缩回图标锚点、背景淡出），再卸载。
        withAnimation(.easeOut(duration: 0.18)) { menuVisible = false }
        menuDismissWork?.cancel()
        let work = DispatchWorkItem { longPressMenuItem = nil }
        menuDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    // MARK: 长按状态机（菜单 → 按住/拖动转编辑拾起）

    /// 取消长按追踪（0.3.29 点按误入编辑修复）：点按打开应用/
    /// 文件夹时调用。普通点按已排队出菜单/按住转编辑两个延迟
    /// 工作项，点按打开文件夹后覆盖层出现、原格子手势的
    /// onEnded 可能不再送达，工作项便在手指抬起后继续触发、
    /// 把界面带进编辑模式。点按路径与 openFolder 都先取消
    /// 追踪，工作项再无机会在点按之后触发。
    private func cancelPressTracking(reason: String) {
        let hadTracking = pressActive || pressMenuWork != nil || pressHoldWork != nil
        pressMenuWork?.cancel(); pressMenuWork = nil
        pressHoldWork?.cancel(); pressHoldWork = nil
        pressActive = false
        pressMenuShown = false
        pressYielded = false
        pressItemID = nil
        pressStartLocation = nil
        pressLastFinger = nil
        pressTouchDownTime = nil
        pressLastSampleLocation = nil
        pressLastSampleTime = nil
        if hadTracking {
            MimicDragLog.write("press tracking cancelled reason=\(reason)")
        }
    }

    /// ZC renameFolderFromMenu 同款：菜单收起后进编辑模式、
    /// 打开文件夹并聚焦名称字段（名称字段只在编辑模式出现）。
    private func renameFolderFromMenu(_ item: DesktopItem) {
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.menuCloseDelay) {
            enterEditMode()
            openFolder(item, rename: true)
        }
    }

    /// 触摸落下（0.3.34）：自落下起追踪累计移动与速度。
    /// 非编辑模式排队静止计时（longPressMenuDelay 全程静止
    /// 才出菜单）；编辑模式不计时，移动达拾起距离即拾起。
    /// 另一触摸正在追踪时忽略（第二指点按加入堆叠走点按路径）。
    private func beginTouchTracking(itemID: String, location: CGPoint, layout: HomeLayout) {
        guard openedApp == nil, openedFolderID == nil else { return }
        if let current = pressItemID, current != itemID { return }
        menuContext = .desktop
        pressItemID = itemID
        pressActive = true
        pressMenuShown = false
        pressYielded = false
        pressStartLocation = location
        pressLastFinger = location
        pressTouchDownTime = Date()
        pressLastSampleLocation = location
        pressLastSampleTime = Date()
        pressMenuWork?.cancel(); pressMenuWork = nil
        MimicDragLog.write("touch down item=\(itemID) editing=\(editing)")
        guard !editing else { return }
        let work = DispatchWorkItem { showLongPressMenu(itemID: itemID, layout: layout) }
        pressMenuWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.longPressMenuDelay, execute: work)
    }

    /// 触摸移动分发（0.3.34）：首个事件即触摸落下，先建追踪；
    /// 后续按采样算瞬时速度，交给 pressDragged 仲裁。
    private func touchChanged(itemID: String, value: DragGesture.Value, layout: HomeLayout) {
        if pressItemID != itemID || !pressActive {
            beginTouchTracking(itemID: itemID, location: value.startLocation, layout: layout)
            guard pressItemID == itemID, pressActive else { return }
        }
        var velocity = 0.0
        if let lastLocation = pressLastSampleLocation, let lastTime = pressLastSampleTime {
            let dt = value.time.timeIntervalSince(lastTime)
            if dt > 0.004 {
                velocity = hypot(value.location.x - lastLocation.x,
                                 value.location.y - lastLocation.y) / dt
            }
        }
        pressLastSampleLocation = value.location
        pressLastSampleTime = value.time
        let start = pressStartLocation ?? value.startLocation
        pressDragged(itemID: itemID, finger: value.location, start: start, velocity: velocity, layout: layout)
    }

    private func showLongPressMenu(itemID: String, layout: HomeLayout) {
        // openedFolderID 守卫：点按已打开文件夹后，排队中的
        // 出菜单工作项不得再触发（0.3.29）。
        guard pressActive, pressItemID == itemID, !pressYielded, !editing, openedApp == nil, openedFolderID == nil else { return }
        // 静止复检（0.3.34）：计时触发瞬间若累计移动已超阈值
        // （移动事件与计时同轮竞态），不出菜单并让位滚动。
        if let start = pressStartLocation, let finger = pressLastFinger {
            let distance = hypot(finger.x - start.x, finger.y - start.y)
            if distance > EditDesign.longPressStillnessDistance {
                MimicDragLog.write("menu suppressed (moved) item=\(itemID) distance=\(String(format: "%.1f", distance))")
                pressYielded = true
                return
            }
        }
        guard let resolved = resolveDragItem(itemID) else { return }
        menuDismissWork?.cancel(); menuDismissWork = nil
        // 菜单卡模拟玻璃背景：菜单出现前捕获桌面模糊快照。
        menuBackdrop = captureBlurredDesktopBackdrop(blurRadius: 7)
        menuContext = resolved.item.isFolder ? .folderTile : .desktop
        longPressMenuItem = resolved.item
        longPressMenuFrame = iconFrames[itemID] ?? CGRect(
            x: layout.size.width / 2 - layout.iconSize / 2,
            y: layout.size.height / 2 - layout.iconSize / 2,
            width: layout.iconSize, height: layout.iconSize
        )
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { menuVisible = true }
        pressMenuShown = true
        menuAppearanceExpanded = false
        MimicDragLog.write("longpress menu shown item=\(itemID)")
        // 菜单已出仍按住不动 0.6s → 转编辑拾起（Jonny 规格）。
        pressHoldWork?.cancel()
        let hold = DispatchWorkItem {
            guard pressActive, pressMenuShown, pressItemID == itemID,
                  openedApp == nil, openedFolderID == nil else { return }
            let finger = pressLastFinger ?? longPressMenuFrame.center
            let start = pressStartLocation ?? finger
            transitionToEditDrag(itemID: itemID, finger: finger, start: start, layout: layout, reason: "hold")
        }
        pressHoldWork = hold
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.menuHoldToEditDelay, execute: hold)
    }

    /// 菜单收起、进入编辑模式并拾起该应用，同一触摸继续拖动。
    private func transitionToEditDrag(itemID: String, finger: CGPoint, start: CGPoint, layout: HomeLayout, reason: String) {
        MimicDragLog.write("longpress->edit item=\(itemID) reason=\(reason)")
        pressMenuWork?.cancel(); pressMenuWork = nil
        pressHoldWork?.cancel(); pressHoldWork = nil
        dismissLongPressMenu(reason: "to-edit-\(reason)")
        enterEditMode()
        dragChanged(itemID: itemID, finger: finger, start: start, layout: layout)
    }

    /// 拖动更新（0.3.34 仲裁）：距离自触摸落下起算。编辑模式
    /// 移动达拾起距离即拾起；非编辑模式菜单未出时，累计移动
    /// 超静止阈值或速度超让位阈值即让位滚动（本次触摸作废）；
    /// 菜单已出后移动超转编辑距离才转编辑拖动。
    private func pressDragged(itemID: String, finger: CGPoint, start: CGPoint, velocity: Double, layout: HomeLayout) {
        if itemID.hasPrefix("folderapp:") {
            folderPressDragged(appID: String(itemID.dropFirst("folderapp:".count)), finger: finger, start: start, velocity: velocity, layout: layout)
            return
        }
        guard pressActive, pressItemID == itemID else { return }
        pressLastFinger = finger
        if pressYielded { return }
        let distance = hypot(finger.x - start.x, finger.y - start.y)
        if editing {
            if drag != nil || distance >= EditDesign.editPickupDistance {
                dragChanged(itemID: itemID, finger: finger, start: start, layout: layout)
            }
            return
        }
        guard openedApp == nil, openedFolderID == nil else { return }
        if !pressMenuShown {
            // 菜单未出先移动：这是滑动翻页，不是长按。让位后
            // 出菜单计时作废，同一触摸由分页滚动接管（手势与
            // ScrollView 同时识别，滚动从未被阻断）。
            if distance > EditDesign.longPressStillnessDistance || velocity > EditDesign.pressYieldVelocity {
                MimicDragLog.write("press yielded to scroll item=\(itemID) distance=\(String(format: "%.1f", distance)) velocity=\(Int(velocity))")
                pressYielded = true
                pressMenuWork?.cancel(); pressMenuWork = nil
                pressHoldWork?.cancel(); pressHoldWork = nil
            }
            return
        }
        if distance > EditDesign.dragTransitionDistance {
            transitionToEditDrag(itemID: itemID, finger: finger, start: start, layout: layout, reason: "drag")
        }
    }

    /// 手指抬起：编辑模式落点；非编辑模式取消计时，菜单若已
    /// 出则保留呈现（iOS 同款：松手菜单不消失，点项执行）。
    private func pressEnded(itemID: String, layout: HomeLayout) {
        // 另一条目正在追踪时忽略（第二指的抬起不打扰拖拽中触摸）。
        if let current = pressItemID, current != itemID { return }
        if itemID.hasPrefix("folderapp:") {
            folderPressEnded(appID: String(itemID.dropFirst("folderapp:".count)), layout: layout)
            return
        }
        pressMenuWork?.cancel(); pressMenuWork = nil
        pressHoldWork?.cancel(); pressHoldWork = nil
        pressActive = false
        if editing, drag?.item.id == itemID {
            // 仅本次按压真正拾起过才落点；快速点按（未拾起）
            // 不得刷新 dragEndedAt，否则第二指点按加入堆叠被挡。
            iconReleased(itemID: itemID, layout: layout)
        } else if !editing, pressMenuShown {
            MimicDragLog.write("longpress menu presented item=\(itemID)")
        }
        pressItemID = nil
        pressStartLocation = nil
        pressLastFinger = nil
        pressYielded = false
        pressTouchDownTime = nil
        pressLastSampleLocation = nil
        pressLastSampleTime = nil
    }

    // MARK: 编辑模式进出

    private func enterEditMode() {
        guard !editing else { return }
        dismissLongPressMenu(reason: "enter-edit")
        MimicDragLog.write("enter edit mode")
        withAnimation(EditDesign.modeChange) { editing = true }
    }

    /// 从长按菜单进编辑模式：等菜单收起后再抖，避免菜单预览落在已倾斜的图标上。
    private func enterEditModeAfterMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.menuCloseDelay) { enterEditMode() }
    }

    private func exitEditMode() {
        guard editing else { return }
        // ZC 同款：退出编辑时结束文件夹改名（空名回退默认名）。
        if let folderID = openedFolderID { finishFolderRename(folderID: folderID) }
        if drag != nil { commitDrop() }
        // 文件夹内拖拽进行中退出编辑：同步提交当前顺序。
        if let fd = folderDrag, let folderID = openedFolderID {
            let order = folderWorkingApps
            store.setFolderApps(id: folderID, apps: order)
            folderDisplayApps = order
            folderDrag = nil
            MimicDragLog.write("folder drop (exit edit) app=\(fd.appID)")
        }
        folderPageTurnWork?.cancel(); folderPageTurnWork = nil
        folderPageTurnDirection = 0
        stopPageTurn()
        // 退出编辑：小组件取消选中、调试浮层收起（参数已实时保存）
        widgetStore.clearSelection()
        showWidgetDebug = false
        MimicDragLog.write("exit edit mode")
        withAnimation(EditDesign.modeChange) { editing = false }
    }

    private func tapItem(_ item: DesktopItem) {
        MimicDragLog.write("tap item=\(item.id) editing=\(editing) openedApp=\(openedApp?.id ?? "nil")")
        // 长按菜单呈现中（含手指在菜单下抬起的瞬间）不触发点按
        // 打开，与 iOS 一致；菜单由点空白或点菜单项收起。
        guard longPressMenuItem == nil else { return }
        guard Date().timeIntervalSince(dragEndedAt) > 0.3 else { return }
        // 分页滑动进行中/刚结束：本次抬起是滑动收尾，不是点按
        guard !pagePanEngaged, Date().timeIntervalSince(lastPageSwipeAt) > 0.3 else { return }
        // 点按已成立：先取消长按追踪，排队中的出菜单/按住
        // 转编辑工作项不得在点按打开之后再触发（0.3.29）。
        cancelPressTracking(reason: "tap")
        if editing {
            // 拖拽中点按另一图标：加入堆叠一起移动（iOS 多选拖拽）。
            if let current = drag, current.item.id != item.id, !current.isDropping {
                joinDrag(item)
                return
            }
            // 编辑模式点按文件夹：打开文件夹（保持编辑模式，
            // ZC tappedWhileEditing 同款）；点按应用不打开。
            if drag == nil, item.isFolder {
                openFolder(item)
            }
            return
        }
        if item.isFolder {
            openFolder(item)
            return
        }
        if let app = item.app {
            openApp(app, frame: iconFrames[item.id])
        }
    }

    // MARK: 编辑模式拖拽（按住拾起 → 跟随 → 让位/合成/翻页 → 落点飞行）

    /// 图标常驻按压手势（0.3.34 重构）：单一 DragGesture 自
    /// 触摸落下即上报移动，与分页 ScrollView 同时识别——
    /// 滚动从不被阻断，长按只是「全程静止满时长」的计时
    /// 判定（见 touchChanged / pressDragged）。旧版长按+拖动
    /// 序列手势在长按成功（0.15s）前不上报移动，慢起手滑动
    /// 会先触发长按、菜单出现后又被转编辑，静止门控形同虚设。
    /// 手势只捕获 itemID：预览变化时手势值不变，拖动不会被
    /// 取消；来源在拾起时按当前布局解析。
    private func iconPressGesture(itemID: String, layout: HomeLayout) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.rootSpace))
            .onChanged { value in
                touchChanged(itemID: itemID, value: value, layout: layout)
            }
            .onEnded { _ in
                pressEnded(itemID: itemID, layout: layout)
            }
    }

    private func resolveDragItem(_ itemID: String) -> (item: DesktopItem, source: DragSource)? {
        for (pageIndex, page) in shown.pages.enumerated() {
            if let slot = page.firstIndex(where: { $0?.id == itemID }), let item = page[slot] {
                return (item, .page(pageIndex, slot))
            }
        }
        if let slot = shown.dock.firstIndex(where: { $0?.id == itemID }), let item = shown.dock[slot] {
            return (item, .dock(slot))
        }
        return nil
    }

    private func dragChanged(itemID: String, finger: CGPoint, start: CGPoint, layout: HomeLayout) {
        guard editing, openedApp == nil else { return }
        if let current = drag, current.item.id != itemID {
            cancelDrag()
        }
        if drag == nil {
            guard let resolved = resolveDragItem(itemID) else { return }
            let item = resolved.item
            let source = resolved.source
            let origin = store.slot(of: item) ?? source.target
            let center = iconCenter(of: origin, item: item, layout: layout)
            let grabOffset = CGSize(width: center.x - start.x, height: center.y - start.y)
            drag = DragState(item: item, source: source, grabOffset: grabOffset, center: center,
                             target: origin, preview: store.currentPreview)
            mergeSpeed = 0
            mergeLastCenter = center
            mergeLastTime = Date()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            MimicDragLog.write("pickup item=\(item.id) source=\(source) center=\(Self.pointText(center))")
        }
        guard var current = drag, current.item.id == itemID, !current.isDropping else { return }
        if !current.hasMoved, hypot(finger.x - start.x, finger.y - start.y) > EditDesign.tapSlop {
            current.hasMoved = true
        }
        current.center = CGPoint(x: finger.x + current.grabOffset.width, y: finger.y + current.grabOffset.height)
        // 拖动速度采样（合并候选冻结让位的速度门控）。
        let now = Date()
        if let lastCenter = mergeLastCenter, let lastTime = mergeLastTime {
            let dt = now.timeIntervalSince(lastTime)
            if dt > 0.001 {
                let instant = hypot(current.center.x - lastCenter.x, current.center.y - lastCenter.y) / dt
                mergeSpeed = mergeSpeed * 0.6 + instant * 0.4
            }
        }
        mergeLastCenter = current.center
        mergeLastTime = now
        drag = current
        followOnDesktop(finger: finger, layout: layout)
    }

    private func iconCenter(of target: DropTarget, item: DesktopItem, layout: HomeLayout) -> CGPoint {
        switch target {
        case .dock:
            let items = shown.dock.compactMap { $0 }
            let index = items.firstIndex(where: { $0.id == item.id }) ?? 0
            return layout.dockIconCenter(index: index, count: items.count)
        case .page(let page, let slot):
            return layout.slotCenter(page: page, slot: slot)
        }
    }

    private func followOnDesktop(finger: CGPoint, layout: HomeLayout) {
        guard let current = drag else { return }
        let wasFrozen = mergeFrozen
        updateMergeCandidate(layout: layout)
        if mergeFrozen != wasFrozen {
            MimicDragLog.write("merge freeze=\(mergeFrozen) target=\(mergeCandidateID ?? "nil") speed=\(Int(mergeSpeed))")
        }
        // 边缘翻页优先于合并冻结（iOS 同款）：手指进入边缘
        // 区先解除合并候选，翻页照常触发；非边缘时合并
        // 候选冻结让位，目标不被挤走。
        let inEdgeZone = !layout.dockFrame.insetBy(dx: -6, dy: -16).contains(finger)
            && (finger.x < EditDesign.pageTurnEdge || finger.x > layout.size.width - EditDesign.pageTurnEdge)
        if inEdgeZone {
            if mergeCandidateID != nil { clearMergeCandidate() }
            cancelReflow()
            updatePageTurn(finger: finger, layout: layout)
        } else if mergeFrozen {
            cancelReflow()
            updatePageTurn(finger: finger, layout: layout)
        } else {
            scheduleReflow(to: dropTarget(at: current.center, layout: layout), layout: layout)
            updatePageTurn(finger: finger, layout: layout)
        }
    }

    // MARK: 文件夹合并候选（悬停成夹）

    /// 合并候选评估结果：目标条目、重叠比、是否在武装区/保持区。
    private struct MergeEvaluation {
        let item: DesktopItem
        let overlap: Double
        let inArmZone: Bool
        let inHoldZone: Bool
    }

    /// 更新合并候选（两级判定）：重叠达标即成为候选并冻结
    /// 让位（慢速/武装区内）；中心进武装区停留 mergeHoverDelay
    /// 后武装；离开保持区解除武装。拖动堆叠含文件夹时不合并。
    private func updateMergeCandidate(layout: HomeLayout) {
        guard let current = drag, !current.isDropping,
              current.items.allSatisfy({ !$0.isFolder }) else {
            clearMergeCandidate()
            return
        }
        let evaluation = nearestMergeCandidate(at: current.center, layout: layout,
                                               excluding: Set(current.items.map(\.id)))
        let candidateID = evaluation?.item.id
        if candidateID != mergeCandidateID {
            if let old = mergeCandidateID {
                MimicDragLog.write("merge candidate exit target=\(old)")
            }
            mergeWork?.cancel(); mergeWork = nil
            mergeArmed = false
            mergeInArmZone = false
            mergeCandidateID = candidateID
            if let evaluation {
                MimicDragLog.write("merge candidate enter target=\(evaluation.item.id) overlap=\(String(format: "%.2f", evaluation.overlap)) center=\(Self.pointText(current.center)) speed=\(Int(mergeSpeed))")
            }
        }
        guard let evaluation else { return }
        // 武装区进出与停留计时。
        if evaluation.inArmZone != mergeInArmZone {
            mergeInArmZone = evaluation.inArmZone
            MimicDragLog.write("merge armzone=\(mergeInArmZone) target=\(evaluation.item.id)")
            if mergeInArmZone {
                startMergeArmTimer(targetID: evaluation.item.id, layout: layout)
            } else {
                mergeWork?.cancel(); mergeWork = nil
            }
        } else if mergeInArmZone, !mergeArmed, mergeWork == nil {
            startMergeArmTimer(targetID: evaluation.item.id, layout: layout)
        }
        // 武装保持迟滞：中心离开保持区才解除武装。
        if mergeArmed, !evaluation.inHoldZone {
            mergeArmed = false
            MimicDragLog.write("merge disarmed target=\(evaluation.item.id) center=\(Self.pointText(current.center))")
        }
    }

    private func startMergeArmTimer(targetID: String, layout: HomeLayout) {
        mergeWork?.cancel()
        let work = DispatchWorkItem {
            guard drag != nil, mergeCandidateID == targetID, mergeInArmZone else { return }
            mergeArmed = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            MimicDragLog.write("merge armed target=\(targetID)")
            // 0.3.29：武装后停留多久都不打开文件夹——往已有
            // 文件夹添加应用永不弹窗，松手静默合并（Jonny 规则，
            // spring-loading 已整体移除）。
        }
        mergeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.mergeHoverDelay, execute: work)
    }

    /// 合并候选条目（拖动预览布局中定位）。
    private func mergeCandidateItem() -> DesktopItem? {
        guard let current = drag, let id = mergeCandidateID else { return nil }
        let items = current.preview.dock.compactMap { $0 }
            + current.preview.pages.flatMap { $0.compactMap { $0 } }
        return items.first { $0.id == id }
    }

    private func clearMergeCandidate() {
        if let old = mergeCandidateID {
            MimicDragLog.write("merge candidate exit target=\(old) (clear)")
        }
        mergeWork?.cancel(); mergeWork = nil
        mergeCandidateID = nil
        mergeArmed = false
        mergeInArmZone = false
        mergeSpeed = 0
        mergeLastCenter = nil
        mergeLastTime = nil
    }

    /// 与拖动图标重叠最多的合并候选：查当前页与 Dock 的预览
    /// 槽位（与渲染一致），重叠比达到阈值才算候选。
    private func nearestMergeCandidate(at center: CGPoint, layout: HomeLayout, excluding: Set<String>) -> MergeEvaluation? {
        guard let current = drag else { return nil }
        let size = layout.iconSize
        let armHalf = size * (0.5 - EditDesign.mergeZoneInsetRatio)
        let holdHalf = armHalf + EditDesign.mergeDisarmMargin
        var best: MergeEvaluation?
        func consider(_ item: DesktopItem, _ itemCenter: CGPoint) {
            let dx = abs(center.x - itemCenter.x)
            let dy = abs(center.y - itemCenter.y)
            let overlapW = max(0, size - dx)
            let overlapH = max(0, size - dy)
            let overlap = overlapW * overlapH / (size * size)
            guard overlap >= EditDesign.mergeCandidateOverlapRatio else { return }
            if let existing = best, existing.overlap >= overlap { return }
            best = MergeEvaluation(item: item, overlap: overlap,
                                   inArmZone: dx <= armHalf && dy <= armHalf,
                                   inHoldZone: dx <= holdHalf && dy <= holdHalf)
        }
        let dockItems = current.preview.dock.compactMap { $0 }
        for (index, item) in dockItems.enumerated() where !excluding.contains(item.id) {
            consider(item, layout.dockIconCenter(index: index, count: dockItems.count))
        }
        let page = currentPage ?? 0
        guard current.preview.pages.indices.contains(page) else { return best }
        for (slot, item) in current.preview.pages[page].enumerated() {
            guard let item, !excluding.contains(item.id) else { continue }
            consider(item, layout.slotCenter(page: page, slot: slot))
        }
        return best
    }

    /// 合并候选在预览布局中的图标中心（拾起图标靠向与落点飞行用）。
    private func mergeCandidateCenter(layout: HomeLayout) -> CGPoint? {
        guard let current = drag, let candidateID = mergeCandidateID else { return nil }
        let dockItems = current.preview.dock.compactMap { $0 }
        if let index = dockItems.firstIndex(where: { $0.id == candidateID }) {
            return layout.dockIconCenter(index: index, count: dockItems.count)
        }
        let page = currentPage ?? 0
        guard current.preview.pages.indices.contains(page),
              let slot = current.preview.pages[page].firstIndex(where: { $0?.id == candidateID }) else { return nil }
        return layout.slotCenter(page: page, slot: slot)
    }

    // MARK: 落点判定

    /// 拖动图标当前中心对应的落点：Dock 内为 Dock 插入位，否则为最近格子。
    /// 拖过其他图标只触发让位（文件夹已移除，不再合成）。
    private func dropTarget(at center: CGPoint, layout: HomeLayout) -> DropTarget {
        guard let current = drag else { return .page(currentPage ?? 0, 0) }
        if layout.dockFrame.insetBy(dx: -6, dy: -16).contains(center) {
            let items = current.preview.dock.compactMap { $0 }
            var bestIndex = items.count
            var bestDistance = Double.greatestFiniteMagnitude
            for index in 0...items.count {
                let c = layout.dockIconCenter(index: index, count: max(items.count, 1))
                let d = abs(center.x - c.x)
                if d < bestDistance { bestDistance = d; bestIndex = index }
            }
            return .dock(min(bestIndex, DesktopMetrics.dockSlots - 1))
        }
        return dropTargetOnPage(currentPage ?? 0, center: center, layout: layout)
    }

    // MARK: 让位 / 翻页调度

    private func scheduleReflow(to target: DropTarget, layout: HomeLayout) {
        guard target != pendingTarget else { return }
        pendingTarget = target
        reflowWork?.cancel(); reflowWork = nil
        guard target != drag?.target else { return }
        let work = DispatchWorkItem { movePreview(to: target, layout: layout) }
        reflowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.reflowDelay, execute: work)
    }

    private func movePreview(to target: DropTarget, layout: HomeLayout) {
        guard var current = drag else { return }
        if let preview = store.previewMoving(item: current.item, extras: current.extras, to: target) {
            current.target = target
            current.preview = preview
            withAnimation(EditDesign.reflow) { drag = current }
            MimicDragLog.write("reflow target=\(target)")
        }
    }

    private func cancelReflow() {
        pendingTarget = nil
        reflowWork?.cancel(); reflowWork = nil
    }

    private func updatePageTurn(finger: CGPoint, layout: HomeLayout) {
        let edge = EditDesign.pageTurnEdge
        let direction: Int
        if layout.dockFrame.insetBy(dx: -6, dy: -16).contains(finger) {
            direction = 0
        } else if finger.x < edge {
            direction = -1
        } else if finger.x > layout.size.width - edge {
            direction = 1
        } else {
            direction = 0
        }
        guard direction != pageTurnDirection else { return }
        stopPageTurn()
        pageTurnDirection = direction
        guard direction != 0 else { return }
        schedulePageTurn(direction: direction, layout: layout)
    }

    private func schedulePageTurn(direction: Int, layout: HomeLayout) {
        let work = DispatchWorkItem {
            turnPage(by: direction, layout: layout)
            if pageTurnDirection == direction {
                schedulePageTurn(direction: direction, layout: layout)
            }
        }
        pageTurnWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.pageTurnDelay, execute: work)
    }

    private func stopPageTurn() {
        pageTurnWork?.cancel(); pageTurnWork = nil
        pageTurnDirection = 0
    }

    private func turnPage(by direction: Int, layout: HomeLayout) {
        // 边缘翻页不被合并冻结挡住（进入边缘区时已解除候选）。
        guard let current = drag else { return }
        let next = (currentPage ?? 0) + direction
        guard next >= 0 else { return }
        if next >= current.preview.pages.count {
            let lastHasOthers = current.preview.pages.last?.compactMap({ $0 }).contains { $0.id != current.item.id } ?? false
            guard next == current.preview.pages.count, lastHasOthers else { return }
        }
        withAnimation(.easeInOut(duration: 0.3)) { currentPage = next }
        MimicDragLog.write("page turn to \(next)")
        pendingTarget = nil
        movePreview(to: dropTargetOnPage(next, center: current.center, layout: layout), layout: layout)
    }

    private func dropTargetOnPage(_ page: Int, center: CGPoint, layout: HomeLayout) -> DropTarget {
        let column = Int(((center.x - layout.firstIconCenter.x) / layout.pitch.width).rounded())
        let row = Int(((center.y - layout.firstIconCenter.y) / layout.pitch.height).rounded())
        let clampedColumn = min(max(column, 0), DesktopMetrics.columns - 1)
        let clampedRow = min(max(row, 0), DesktopMetrics.rows - 1)
        return .page(page, clampedRow * DesktopMetrics.columns + clampedColumn)
    }

    // MARK: 松手落点

    private func iconReleased(itemID: String, layout: HomeLayout) {
        dragEndedAt = Date()
        guard let current = drag, current.item.id == itemID else { return }
        drop(layout: layout)
    }

    private func drop(layout: HomeLayout) {
        stopPageTurn()
        cancelReflow()
        guard var current = drag, !current.isDropping else { return }
        startDropWatchdog(itemID: current.item.id, layout: layout)
        // 合并武装：松手成夹（或并入已有文件夹）。iOS 机制：
        // 仅新建文件夹时提交后自动打开供命名；并入已有文件夹
        // 静默合并，提交后贴片脉冲确认、停留在桌面。
        if mergeArmed, let candidateID = mergeCandidateID,
           let merged = DesktopStore.merging(dragged: current.items, onto: candidateID, in: store.currentPreview) {
            let destination = mergeCandidateCenter(layout: layout) ?? current.center
            current.preview = merged.preview
            current.isDropping = true
            if merged.created {
                pendingMergeFolderID = merged.folder.id
            } else {
                pendingMergePulseID = merged.folder.id
            }
            drag = current
            withAnimation(EditDesign.drop) { drag?.center = destination }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { commitDrop() }
            MimicDragLog.write("merge drop folder=\(merged.folder.id) name=\(merged.folder.displayName) apps=\(merged.folder.memberAppIDs.count) created=\(merged.created)")
            return
        }
        if let candidateID = mergeCandidateID {
            MimicDragLog.write("merge drop missed candidate=\(candidateID) armed=\(mergeArmed) inArmZone=\(mergeInArmZone) speed=\(Int(mergeSpeed)) center=\(Self.pointText(current.center))")
        }
        clearMergeCandidate()
        // 落点与当前预览不一致时先对齐预览再飞过去。
        let target = dropTarget(at: current.center, layout: layout)
        if target != current.target,
           let preview = store.previewMoving(item: current.item, extras: current.extras, to: target) {
            current.target = target
            current.preview = preview
        }
        let destination = dropDestination(current, layout: layout)
        current.isDropping = true
        drag = current
        withAnimation(EditDesign.drop) { drag?.center = destination }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { commitDrop() }
        MimicDragLog.write("drop item=\(current.item.id) target=\(String(describing: current.target))")
    }

    private func dropDestination(_ current: DragState, layout: HomeLayout) -> CGPoint {
        guard let target = current.target else { return current.center }
        switch target {
        case .dock:
            let items = current.preview.dock.compactMap { $0 }
            let index = items.firstIndex(where: { $0.id == current.item.id }) ?? 0
            return layout.dockIconCenter(index: index, count: items.count)
        case .page(let page, let slot):
            return layout.slotCenter(page: page, slot: slot)
        }
    }

    private func commitDrop() {
        dropWatchdog?.cancel(); dropWatchdog = nil
        guard let current = drag else { return }
        store.commit(current.preview)
        finishDrag()
        // 合并落点：仅新建文件夹自动打开并聚焦改名（iOS 机制）；
        // 并入已有文件夹只给贴片脉冲确认，不打开。
        if let folderID = pendingMergeFolderID {
            pendingMergeFolderID = nil
            if let folder = store.item(id: folderID) {
                openFolder(folder, rename: true)
            }
        } else if let pulseID = pendingMergePulseID {
            pendingMergePulseID = nil
            triggerMergePulse(folderID: pulseID)
        }
    }

    /// 静默合并确认：贴片轻微放大再回落（iOS 并入文件夹的落点反馈）。
    private func triggerMergePulse(folderID: String) {
        mergePulseWork?.cancel()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) {
            mergePulseFolderID = folderID
        }
        let work = DispatchWorkItem {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                mergePulseFolderID = nil
            }
        }
        mergePulseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
        MimicDragLog.write("merge pulse folder=\(folderID)")
    }

    private func finishDrag() {
        drag = nil
        pendingTarget = nil
        clearMergeCandidate()
        // 拖出交接落点完成：文件夹覆盖层正式卸载。
        if folderHandoff {
            folderHandoff = false
            folderHandoffRecord = nil
            openedFolderID = nil
            folderDisplayApps = []
            folderProgress = 0
        }
    }

    private func cancelDrag() {
        stopPageTurn()
        cancelReflow()
        dropWatchdog?.cancel(); dropWatchdog = nil
        drag = nil
        clearMergeCandidate()
        pendingMergeFolderID = nil
        pendingMergePulseID = nil
        // 拖出交接被取消：应用放回文件夹，覆盖层恢复可见。
        if folderHandoff, let record = folderHandoffRecord {
            store.restoreFolderApp(appID: record.appID, folderBefore: record.folderBefore, at: record.folderTarget)
            folderHandoff = false
            folderHandoffRecord = nil
            folderDisplayApps = store.item(id: record.folderBefore.id)?.folderApps ?? record.folderBefore.folderApps ?? []
            MimicDragLog.write("folder handoff restored app=\(record.appID)")
        }
    }

    /// 落点动画完成回调丢失时兜底提交，避免拖拽卡死（ZC 2.0.0.43 同款看门狗）。
    private func startDropWatchdog(itemID: String, layout: HomeLayout) {
        dropWatchdog?.cancel()
        let work = DispatchWorkItem {
            guard let current = drag, current.isDropping, current.item.id == itemID else { return }
            MimicDragLog.write("drop watchdog fired item=\(itemID)")
            commitDrop()
        }
        dropWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    /// 第二根手指点按图标加入堆叠（iOS 多选拖拽）。
    private func joinDrag(_ item: DesktopItem) {
        guard var current = drag, !current.isDropping, item.id != current.item.id,
              !current.extras.contains(where: { $0.id == item.id }) else { return }
        current.extras.append(item)
        if let target = current.target,
           let preview = store.previewMoving(item: current.item, extras: current.extras, to: target) {
            current.preview = preview
        }
        withAnimation(EditDesign.reflow) { drag = current }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        MimicDragLog.write("join drag item=\(item.id) stack=\(current.items.count)")
    }

    private static func pointText(_ point: CGPoint) -> String {
        String(format: "(%.0f,%.0f)", point.x, point.y)
    }

    // MARK: 打开 / 关闭应用（iOS 缩放）

    private func openApp(_ app: TestApp, frame: CGRect?) {
        guard openedApp == nil else { return }
        // 打开清零角标（iOS 同款，0.3.41）
        store.clearBadge(appID: app.id)
        // 种子桌面（0.3.41）：不真启动，点按走演示缩放窗口；
        // HostBridge.launch 保留但默认关（realLaunchEnabled）
        if HostBridge.launch(app: app) {
            MimicDragLog.write("real launch app=\(app.id)")
            return
        }
        closeWork?.cancel(); closeWork = nil
        zoomSettleLogWork?.cancel(); zoomSettleLogWork = nil
        zoomSettleSnapWork?.cancel(); zoomSettleSnapWork = nil
        zoomSettleBackstopWork?.cancel(); zoomSettleBackstopWork = nil
        sourceFrame = frame ?? iconFrames["app:\(app.id)"]
        // 几何面包屑：source 为 rootSpace 帧；目标帧与窗口几何在
        // 落定日志里以窗口坐标核对（探针需等覆盖层首帧布局）。
        MimicDragLog.write(
            "zoom open app=\(app.id) ver=\(MimicDragLog.appVersion) source(root)=\(Self.rectText(sourceFrame)) "
            + "screen=\(Self.rectText(AppZoomAnimation.screenBounds)) "
            + "corner=\(String(format: "%.1f", AppZoomAnimation.screenCornerRadius))"
        )
        zoomSettled = false
        zoomClosing = false
        zoomProgress = 0
        openedApp = app
        DispatchQueue.main.async {
            withAnimation(store.zoomAnimationEnabled ? AppZoomAnimation.openSpring : .easeInOut(duration: 0.2)) {
                zoomProgress = 1
            }
        }
        scheduleZoomSettleSnap(for: app)
        let settleLog = DispatchWorkItem { logZoomSettled(app) }
        zoomSettleLogWork = settleLog
        DispatchQueue.main.asyncAfter(deadline: .now() + AppZoomAnimation.settleDelay + AppZoomAnimation.settleBackstopDelay + 0.15, execute: settleLog)
    }

    /// 落定吸附：弹簧尾段把呈现值渐近到目标，吸附时刻直接切到
    /// 精确目标帧并把进度钉到 1（此时帧差 <0.2pt，跳变不可见）。
    /// 0.3.19 真机日志有 settled=false 的落定（饿了么残差
    /// 0.7–2.6pt、支付宝中途帧）：主吸附被拖动取消/重排后日志
    /// 先于吸附到达。0.3.20 加兜底吸附：主吸附后 0.45s 若仍
    /// 未落定且应用仍打开、进度 >0.9，补吸附并记日志原因。
    private func scheduleZoomSettleSnap(for app: TestApp) {
        zoomSettleSnapWork?.cancel()
        zoomSettleBackstopWork?.cancel()
        let snap = DispatchWorkItem {
            guard openedApp?.id == app.id, !zoomSettled else { return }
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                zoomProgress = 1
                zoomSettled = true
            }
            MimicDragLog.write("zoom settle snap app=\(app.id) pass=main")
        }
        zoomSettleSnapWork = snap
        DispatchQueue.main.asyncAfter(deadline: .now() + AppZoomAnimation.settleDelay, execute: snap)
        let backstop = DispatchWorkItem {
            guard openedApp?.id == app.id, !zoomSettled else { return }
            let p = zoomProgress
            MimicDragLog.write(
                "zoom settle snap app=\(app.id) pass=backstop p=\(String(format: "%.3f", p)) "
                + "reason=main-snap-missed"
            )
            guard p > 0.9 else { return }
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                zoomProgress = 1
                zoomSettled = true
            }
        }
        zoomSettleBackstopWork = backstop
        DispatchQueue.main.asyncAfter(
            deadline: .now() + AppZoomAnimation.settleDelay + AppZoomAnimation.settleBackstopDelay,
            execute: backstop
        )
    }

    /// 落定几何日志：卡片帧换算到窗口坐标，与 window.bounds 逐边
    /// 对差；四边差值全为 0 即贴齐。SwiftUI 探针（意图帧换算）
    /// 与 UIKit 卡片探针（渲染帧实测）双路记录，另含进度、落定
    /// 圆角与容器尺寸；settled=false 时附未命中原因，下次截图
    /// 可直接与数字核对。
    private func logZoomSettled(_ app: TestApp) {
        let geometry = zoomProbeStore.geometry
        let target = zoomTargetInContainer ?? geometry?.targetInContainer
        let sourceLocal = sourceFrame.map {
            $0.offsetBy(dx: -zoomContainerRootOrigin.x, dy: -zoomContainerRootOrigin.y)
        }
        let cardLocal: CGRect?
        if zoomSettled {
            cardLocal = target
        } else if let sourceLocal, let target {
            let p = min(max(zoomProgress, 0), 1)
            let q = store.zoomAnimationEnabled ? AppZoomAnimation.frameProgress(p) : 1
            cardLocal = Self.lerpRect(sourceLocal, target, q)
        } else {
            cardLocal = nil
        }
        let cardInWindow = cardLocal.flatMap { zoomProbeStore.rectInWindow($0) }
        var deltas = "n/a"
        if let cardInWindow, let geometry {
            let wb = geometry.windowBounds
            deltas = String(
                format: "L%.1f R%.1f T%.1f B%.1f",
                cardInWindow.minX - wb.minX, wb.maxX - cardInWindow.maxX,
                cardInWindow.minY - wb.minY, wb.maxY - cardInWindow.maxY
            )
        }
        // UIKit 卡片探针实测（独立于 SwiftUI 换算的地面真相）。
        var uikitText = "uikitCard=nil uikitDeltas=n/a"
        if let measured = zoomCardProbeStore.measure() {
            let card = measured.cardInWindow
            let wb = measured.windowBounds
            uikitText = "uikitCard=\(Self.rectText(card)) uikitDeltas="
                + String(
                    format: "L%.1f R%.1f T%.1f B%.1f",
                    card.minX - wb.minX, wb.maxX - card.maxX,
                    card.minY - wb.minY, wb.maxY - card.maxY
                )
        }
        MimicDragLog.write(
            "zoom settled app=\(app.id) settled=\(zoomSettled) "
            + "p=\(String(format: "%.3f", min(max(zoomProgress, 0), 1))) "
            + (zoomSettled ? "" : "settleMissed=backstop-pending-or-dragging ")
            + "card(container)=\(Self.rectText(cardLocal)) target=\(Self.rectText(target)) "
            + "cardInWindow=\(Self.rectText(cardInWindow)) "
            + "windowBounds=\(Self.rectText(geometry?.windowBounds)) "
            + "windowFrame=\(Self.rectText(geometry?.windowFrame)) "
            + "sceneBounds=\(Self.rectText(geometry?.sceneBounds)) "
            + "containerOriginInWindow=\(Self.pointText(geometry?.containerOriginInWindow ?? .zero)) "
            + "containerSize=\(geometry.map { String(format: "%.0fx%.0f", $0.containerSize.width, $0.containerSize.height) } ?? "nil") "
            + "containerRootOrigin=\(Self.pointText(zoomContainerRootOrigin)) "
            + "radius=\(String(format: "%.1f", AppZoomAnimation.screenCornerRadius)) "
            + "paintExpansion=\(zoomSettled ? String(format: "%.0f", AppZoomAnimation.settlePaintExpansion) : "0") "
            + "desktopScale=\(String(format: "%.3f", desktopScaleFactor)) "
            + "backdrop=\(String(format: "%.2f", zoomClosing ? 0 : (store.zoomAnimationEnabled ? Self.fade(min(max(zoomProgress, 0), 1), from: AppZoomAnimation.contentFadeStart, to: AppZoomAnimation.contentFadeEnd) : Double(min(max(zoomProgress, 0), 1))))) "
            + "closing=\(zoomClosing) "
            + "edgeDeltas=\(deltas) \(uikitText)"
        )
    }

    private static func rectText(_ rect: CGRect?) -> String {
        guard let rect else { return "nil" }
        return String(
            format: "(%.0f,%.0f,%.0fx%.0f)",
            rect.minX, rect.minY, rect.width, rect.height
        )
    }

    private func closeApp() {
        guard openedApp != nil else { return }
        closeWork?.cancel()
        zoomSettleLogWork?.cancel(); zoomSettleLogWork = nil
        zoomSettleSnapWork?.cancel(); zoomSettleSnapWork = nil
        zoomSettleBackstopWork?.cancel(); zoomSettleBackstopWork = nil
        zoomSettled = false
        zoomClosing = true
        withAnimation(store.zoomAnimationEnabled ? AppZoomAnimation.closeSpring : .easeInOut(duration: 0.18)) {
            zoomProgress = 0
        }
        let work = DispatchWorkItem { openedApp = nil; sourceFrame = nil }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppZoomAnimation.closeUnmountDelay, execute: work)
    }

    private func appZoomOverlay(_ app: TestApp, _ layout: HomeLayout) -> some View {
        // 覆盖层容器构造上等于窗口（根层全屏 GeometryReader）。
        // 全部帧在容器本地坐标内排版：目标帧取探针换算的窗口
        // bounds（探针未回报时取容器矩形），起点帧由 rootSpace
        // 换算到容器本地。不经 .global 中转，不假设容器原点。
        return GeometryReader { geo in
            let containerRootOrigin = geo.frame(in: .named(Self.rootSpace)).origin
            let target = zoomTargetInContainer ?? CGRect(origin: .zero, size: geo.size)
            let sourceRoot = sourceFrame ?? CGRect(
                x: target.midX - layout.iconSize / 2, y: target.midY - layout.iconSize / 2,
                width: layout.iconSize, height: layout.iconSize
            )
            let source = sourceRoot.offsetBy(dx: -containerRootOrigin.x, dy: -containerRootOrigin.y)
            let p = min(max(zoomProgress, 0), 1)
            let zoom = store.zoomAnimationEnabled
            // 帧与圆角走领先曲线：边缘提前到位；落定吸附后帧直接
            // 取目标帧。圆角由图标圆角插值到屏幕圆角（iOS 同款）。
            let q = zoom ? AppZoomAnimation.frameProgress(p) : 1
            let frame = zoomSettled ? target : (zoom ? Self.lerpRect(source, target, q) : target)
            let radius = zoomSettled
                ? AppZoomAnimation.screenCornerRadius
                : Self.lerp(source.width * AppZoomAnimation.iconCornerRatio, AppZoomAnimation.screenCornerRadius, q)
            let dark = colorScheme == .dark
            let isSettings = app.id == "settings"
            let iconFinalCenter = CGPoint(
                x: target.midX,
                y: isSettings ? target.midY : target.midY + AppZoomAnimation.iconCenterYOffset
            )
            let iconCenter = zoomSettled ? iconFinalCenter : CGPoint(
                x: Self.lerp(source.midX, iconFinalCenter.x, q),
                y: Self.lerp(source.midY, iconFinalCenter.y, q)
            )
            let iconSize = zoomSettled
                ? (isSettings ? 120 : AppZoomAnimation.windowIconSize)
                : Self.lerp(source.width, isSettings ? 120 : AppZoomAnimation.windowIconSize, q)
            let iconOpacity = isSettings ? 1 - Self.fade(p, from: 0.4, to: 0.75) : 1
            let contentOpacity = zoom
                ? Self.fade(p, from: AppZoomAnimation.contentFadeStart, to: AppZoomAnimation.contentFadeEnd)
                : Double(p)
            // 落定后绘制帧外扩：背景与裁剪一并外扩 3pt 不透明
            // 贴边，盖住吸附未命中时的帧残差与边缘抗锯齿；
            // 外扩部分被物理屏幕圆角裁掉，不可见。动画中不外扩，
            // 保持图标 morph 的原始轮廓。
            let paintFrame = zoomSettled
                ? frame.insetBy(dx: -AppZoomAnimation.settlePaintExpansion, dy: -AppZoomAnimation.settlePaintExpansion)
                : frame
            ZStack {
                // 全幅应用底色背板（0.3.22 左侧条结构修复）：随
                // 内容淡入铺满目标帧。内容可见后，卡片帧未到达
                // 的任何像素都由背板盖住，不再透出桌面变暗层
                // （浅灰条的来源）。关闭/拖动关闭时背板退出，
                // 卡片缩小时桌面正常露出，与 iOS 一致。
                Rectangle()
                    .fill(dark ? Color.black : Color.white)
                    .frame(width: target.width, height: target.height)
                    .position(x: target.midX, y: target.midY)
                    .opacity(zoomClosing ? 0 : contentOpacity)
                    .allowsHitTesting(false)
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(dark ? Color.black : Color.white)
                    Group {
                        if isSettings {
                            SettingsView(store: store)
                        } else {
                            TestAppWindowContent(app: app, onClose: closeApp)
                        }
                    }
                    .frame(width: target.width, height: target.height)
                    // 内容层全幅不透明背景：内容自身背景不依赖
                    // 安全区/内边距，铺满目标帧，与卡片填充同色。
                    .background { Rectangle().fill(dark ? Color.black : Color.white) }
                    .offset(x: target.midX - paintFrame.midX, y: target.midY - paintFrame.midY)
                    .opacity(contentOpacity)
                    .allowsHitTesting(p > 0.85)
                }
                .frame(width: paintFrame.width, height: paintFrame.height)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                // 卡片 UIKit 探针：与绘制帧同帧同位，落定日志以它
                // 实测渲染帧在窗口坐标中的位置（不经 SwiftUI 换算）；
                // 落定后差值约 -3 即外扩覆盖生效。探针永不参与触摸：
                // 探针视图本身已关交互，这里再在 SwiftUI 层关一层，
                // 外扩绘制帧也只在卡片打开期间存在。
                .background { ZoomCardProbe(store: zoomCardProbeStore).allowsHitTesting(false) }
                .position(x: paintFrame.midX, y: paintFrame.midY)
                if zoom {
                    TestAppIcon(app: app, size: iconSize, live: false)
                        .opacity(iconOpacity)
                        .position(x: iconCenter.x, y: iconCenter.y)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background {
                ZoomWindowProbe(store: zoomProbeStore) { rect in
                    if zoomTargetInContainer != rect { zoomTargetInContainer = rect }
                }
            }
            .task(id: containerRootOrigin) { zoomContainerRootOrigin = containerRootOrigin }
        }
        .opacity(store.zoomAnimationEnabled ? 1 : Double(min(max(zoomProgress, 0), 1)))
        .contentShape(Rectangle())
        .gesture(closeDragGesture)
    }

    private var closeDragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard store.zoomAnimationEnabled else { return }
                let t = value.translation.height
                if t < 0 {
                    if zoomSettled {
                        MimicDragLog.write("zoom drag unsettle t=\(String(format: "%.0f", t))")
                    }
                    zoomSettled = false
                    zoomClosing = true
                    zoomSettleSnapWork?.cancel(); zoomSettleSnapWork = nil
                    zoomSettleBackstopWork?.cancel(); zoomSettleBackstopWork = nil
                    zoomProgress = max(0, 1 + t / AppZoomAnimation.dragCloseDistance)
                }
            }
            .onEnded { value in
                if value.translation.height < -70 || value.predictedEndTranslation.height < -140 {
                    closeApp()
                } else {
                    zoomClosing = false
                    withAnimation(AppZoomAnimation.openSpring) { zoomProgress = 1 }
                    if let app = openedApp {
                        scheduleZoomSettleSnap(for: app)
                        zoomSettleLogWork?.cancel()
                        let settleLog = DispatchWorkItem { logZoomSettled(app) }
                        zoomSettleLogWork = settleLog
                        DispatchQueue.main.asyncAfter(deadline: .now() + AppZoomAnimation.settleDelay + AppZoomAnimation.settleBackstopDelay + 0.15, execute: settleLog)
                    }
                }
            }
    }

    // MARK: 文件夹（1×1，iOS 27 行为：打开展开面板、改名、拖出解散）

    private func openFolder(_ item: DesktopItem, rename: Bool = false) {
        guard openedApp == nil, item.isFolder else { return }
        // 打开文件夹即终结长按追踪：点按路径若漏了 onEnded，
        // 排队工作项也不得在文件夹打开后触发（0.3.29）。
        cancelPressTracking(reason: "folder-open")
        folderCloseWork?.cancel(); folderCloseWork = nil
        // 打开前捕获桌面模糊快照作背景（0.3.31 模拟玻璃）：
        // 覆盖层出现后窗口画面已含覆盖层，必须先捕获。
        folderBackdrop = captureBlurredDesktopBackdrop(blurRadius: 9)
        folderSettled = false
        openedFolderID = item.id
        folderDisplayApps = item.folderApps ?? []
        folderSourceFrame = iconFrames[item.id]
        folderPage = 0
        folderClosing = false
        folderHandoff = false
        folderHandoffRecord = nil
        if folderSourceFrame == nil {
            // 新建文件夹刚提交、贴片帧尚未上报：等一帧再展开，
            // 保证面板自贴片位置生长（合并落点自动打开走此路）。
            folderProgress = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                guard openedFolderID == item.id else { return }
                folderSourceFrame = iconFrames[item.id]
                withAnimation(AppZoomAnimation.openSpring) { folderProgress = 1 }
                scheduleFolderSettleSnap()
            }
        } else {
            withAnimation(AppZoomAnimation.openSpring) { folderProgress = 1 }
            scheduleFolderSettleSnap()
        }
        MimicDragLog.write("folder open id=\(item.id) name=\(item.displayName) apps=\(folderDisplayApps.count) editing=\(editing)")
        if rename {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { beginFolderRename() }
        }
    }

    private func closeFolder() {
        guard openedFolderID != nil, !folderClosing else { return }
        if let folderID = openedFolderID { finishFolderRename(folderID: folderID) }
        folderClosing = true
        // 关闭即交回 morph 层：面板图标隐去，图标沿同一组
        // 插值缩回贴片迷你位（0.3.30）。
        folderSettled = false
        folderSettleWork?.cancel(); folderSettleWork = nil
        folderSettleBackstopWork?.cancel(); folderSettleBackstopWork = nil
        dismissLongPressMenu(reason: "folder-close")
        withAnimation(AppZoomAnimation.closeSpring) { folderProgress = 0 }
        folderCloseWork?.cancel()
        let work = DispatchWorkItem {
            openedFolderID = nil
            folderClosing = false
            folderDrag = nil
            folderDisplayApps = []
            folderRenaming = false
            folderNameFocused = false
            folderBackdrop = nil
        }
        folderCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppZoomAnimation.closeUnmountDelay, execute: work)
        MimicDragLog.write("folder close id=\(openedFolderID ?? "nil")")
    }

    /// 落定吸附（与应用缩放同一时刻表）：弹簧近到位时把
    /// 进度钉到 1 并交棒面板图标，兜底吸附防中断 overtaken。
    private func scheduleFolderSettleSnap() {
        folderSettleWork?.cancel()
        folderSettleBackstopWork?.cancel()
        let snap = DispatchWorkItem {
            guard openedFolderID != nil, !folderClosing else { return }
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                folderProgress = 1
                folderSettled = true
            }
            MimicDragLog.write("folder settled")
        }
        folderSettleWork = snap
        DispatchQueue.main.asyncAfter(deadline: .now() + AppZoomAnimation.settleDelay, execute: snap)
        let backstop = DispatchWorkItem {
            guard openedFolderID != nil, !folderClosing, folderProgress > 0.9 else { return }
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                folderProgress = 1
                folderSettled = true
            }
            MimicDragLog.write("folder settled backstop")
        }
        folderSettleBackstopWork = backstop
        DispatchQueue.main.asyncAfter(
            deadline: .now() + AppZoomAnimation.settleDelay + AppZoomAnimation.settleBackstopDelay,
            execute: backstop
        )
    }

    /// 文件夹面板几何（ZC HomeFolderMetrics 原样移植，0.3.29）：
    /// 图标与桌面同尺寸同间距；面板左右边距等于图标间距
    /// （pitch − iconSize）；上下边距同左右，短屏时收窄但不
    /// 小于页点所需 17pt；面板高含恒定的 12pt 页点区；
    /// 圆角 = 图标边长 × 40/64；名称基线在面板上方 26.67pt、
    /// 左缘对齐第一列再左移 4.5pt；面板居中，短屏时下移
    /// 至名称下方。Mimic 与 ZC 的桌面 iconSize/pitch 同表
    /// （HomePhoneLayout 实测值），故数值无需缩放直接照抄。
    private struct FolderPanelMetrics {
        let panel: CGRect
        let cornerRadius: Double
        let iconSize: Double
        let cellWidth: Double
        let cellHeight: Double
        let pitch: CGSize
        let inset: Double
        let verticalInset: Double

        init(_ layout: HomeLayout) {
            iconSize = layout.iconSize
            cellHeight = iconSize + EditDesign.folderLabelSpacing + EditDesign.folderLabelLineHeight
            cellWidth = max(layout.pitch.width - 6, iconSize)
            pitch = layout.pitch
            inset = max(pitch.width - iconSize, 0)
            cornerRadius = iconSize * EditDesign.folderCornerRatio
            let columns = Double(EditDesign.folderGridColumns)
            let width = 2 * inset + (columns - 1) * pitch.width + iconSize
            let rowsHeight = (columns - 1) * pitch.height + cellHeight
            let titleRoom = EditDesign.folderTitleGap + EditDesign.folderTitleSize
                + EditDesign.folderNameFieldVerticalPadding
            let room = layout.size.height - titleRoom - EditDesign.folderShortScreenMargin
            let leastInset = EditDesign.folderPageDotsInset + EditDesign.folderPageDotSize
            verticalInset = min(inset, max((room - rowsHeight) / 2, leastInset))
            let height = 2 * verticalInset + rowsHeight + EditDesign.folderPageDotsRoom
            panel = CGRect(
                x: (layout.size.width - width) / 2,
                y: max((layout.size.height - height) / 2, titleRoom),
                width: width,
                height: height
            )
        }

        func localIconCenter(at index: Int) -> CGPoint {
            let column = index % EditDesign.folderGridColumns
            let row = index / EditDesign.folderGridColumns
            return CGPoint(
                x: inset + iconSize / 2 + Double(column) * pitch.width,
                y: verticalInset + iconSize / 2 + Double(row) * pitch.height
            )
        }

        func localCellCenter(at index: Int) -> CGPoint {
            let icon = localIconCenter(at: index)
            return CGPoint(x: icon.x, y: icon.y - iconSize / 2 + cellHeight / 2)
        }

        func iconCenter(at index: Int) -> CGPoint {
            let local = localIconCenter(at: index)
            return CGPoint(x: panel.minX + local.x, y: panel.minY + local.y)
        }

        /// 距屏幕点最近的页内序号（ZC index(nearest:) 同款）。
        func index(nearest point: CGPoint) -> Int {
            let first = iconCenter(at: 0)
            let column = Int(((point.x - first.x) / pitch.width).rounded())
            let row = Int(((point.y - first.y) / pitch.height).rounded())
            let last = EditDesign.folderGridColumns - 1
            return min(max(row, 0), last) * EditDesign.folderGridColumns + min(max(column, 0), last)
        }

        var titleLeading: Double { panel.minX + inset - EditDesign.folderTitleOverhang }
        var titleBaseline: Double { panel.minY - EditDesign.folderTitleGap }
    }

    private func folderMetrics(_ layout: HomeLayout) -> FolderPanelMetrics {
        FolderPanelMetrics(layout)
    }

    /// 文件夹格子图标中心（rootSpace）：index 为成员全局序号。
    private func folderCellRootCenter(index: Int, layout: HomeLayout) -> CGPoint {
        folderMetrics(layout).iconCenter(at: index % EditDesign.folderAppsPerPage)
    }

    /// 文件夹内当前显示顺序（拖动中为插入预览顺序）。
    private var folderWorkingApps: [String] {
        guard let fd = folderDrag else { return folderDisplayApps }
        var apps = folderDisplayApps
        guard let from = apps.firstIndex(of: fd.appID) else { return apps }
        apps.remove(at: from)
        apps.insert(fd.appID, at: min(max(fd.targetIndex, 0), apps.count))
        return apps
    }

    private var folderPageCount: Int {
        max(1, (folderWorkingApps.count + EditDesign.folderAppsPerPage - 1) / EditDesign.folderAppsPerPage)
    }

    private func folderOverlay(_ layout: HomeLayout) -> some View {
        let metrics = folderMetrics(layout)
        let panel = metrics.panel
        let tile = folderSourceFrame ?? panel
        let p = min(max(folderProgress, 0), 1)
        let q = AppZoomAnimation.frameProgress(p)
        let frame = Self.lerpRect(tile, panel, q)
        let radius = Self.lerp(tile.width * AppZoomAnimation.iconCornerRatio, metrics.cornerRadius, q)
        let contentFade = Self.fade(p, from: AppZoomAnimation.contentFadeStart, to: AppZoomAnimation.contentFadeEnd)
        // 名称在展开后段淡入并轻微上滑落位（iOS 同款时序）；
        // 页点在落定附近淡入（见 folderPanelContent）。
        let titleFade = Self.fade(p, from: 0.62, to: 0.95)
        // 落定前图标由 morph 层绘制、面板图标隐去；落定后
        // 面板接管（ZC HomeFolderContent 同款交接，0.3.30）。
        let showsPanel = folderSettled && !folderClosing
        return ZStack(alignment: .topLeading) {
            // 背景：打开瞬间捕获的桌面模糊快照 + 变暗（0.3.31
            // 模拟玻璃：静态纹理随桌面同步后退缩放，不再实时
            // 模糊整屏；0.3.30 变暗 0.42 保留），点按关闭。
            Group {
                if let backdrop = folderBackdrop ?? glassBackdrop {
                    Image(uiImage: backdrop.image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.black
                }
            }
            .frame(width: layout.size.width, height: layout.size.height)
            .scaleEffect(desktopScaleFactor)
            .overlay(Color.black.opacity(EditDesign.folderDim))
            .opacity(Double(p))
            .contentShape(Rectangle())
            .onTapGesture { if !folderHandoff { closeFolder() } }
            // 名称：面板上方大字（ZC HomeFolderTitle 同款位置）。
            folderTitle(metrics: metrics, layout: layout)
                .opacity(titleFade)
                .offset(y: (1 - titleFade) * 12)
            // 面板玻璃：自贴片帧展开到面板帧（与应用缩放同一
            // 动画语言），材质与贴片同一 FolderGlassBackground；
            // 无描边环（0.3.34 去掉边缘描边）。
            Color.clear
                .frame(width: frame.width, height: frame.height)
                .background { FolderGlassBackground(cornerRadius: radius, backdrop: folderBackdrop) }
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
            folderPanelContent(metrics: metrics, layout: layout)
                .frame(width: panel.width, height: panel.height)
                .opacity(showsPanel ? 1 : 0)
                .animation(nil, value: showsPanel)
                .clipShape(RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous))
                .position(x: panel.midX, y: panel.midY)
                // 落定前不接手势；文件夹内拖拽中始终保留
                // （拖出交接的格子手势活在面板里）。
                .allowsHitTesting(showsPanel || folderDrag != nil)
            // morph 层：图标自贴片迷你位连续长到面板位，
            // 关闭时原路缩回（见 folderMorphLayer）。
            folderMorphLayer(metrics: metrics, layout: layout, tile: tile, q: q, contentFade: contentFade)
                .opacity(showsPanel ? 0 : 1)
                .animation(nil, value: showsPanel)
            if let fd = folderDrag, let app = TestAppCatalog.app(fd.appID) {
                TestAppIcon(app: app, size: metrics.iconSize, shadow: false, folderStyle: true, live: false)
                    .scaleEffect(EditDesign.liftedScale)
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                    .position(fd.center)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .opacity(folderHandoff ? 0 : 1)
    }

    /// 文件夹图标 morph 层（ZC HomeFolderZoom 同款机制，
    /// 0.3.30）：展开/收起期间，每个成员图标沿帧领先曲线
    /// 自贴片上的迷你位（FolderThumbnailLayout，与贴片渲染
    /// 同一几何源）连续移动并放大到面板格位，名称在内容
    /// 淡入段显现；贴片上没露出的成员（序号 ≥9）自贴片
    /// 中心淡入放大。落定后面板图标在同一位置接管。
    private func folderMorphLayer(metrics: FolderPanelMetrics, layout: HomeLayout,
                                  tile: CGRect, q: CGFloat, contentFade: Double) -> some View {
        let apps = folderWorkingApps
        let page = min(max(folderPage ?? 0, 0), max(folderPageCount - 1, 0))
        let pageApps = Array(apps.dropFirst(page * EditDesign.folderAppsPerPage).prefix(EditDesign.folderAppsPerPage))
        let thumb = FolderThumbnailLayout(tileSize: tile.width)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(pageApps.enumerated()), id: \.element) { localIndex, appID in
                let globalIndex = page * EditDesign.folderAppsPerPage + localIndex
                let start = thumb.placement(at: globalIndex)
                let startCenter = CGPoint(x: tile.minX + start.center.x, y: tile.minY + start.center.y)
                let endCenter = metrics.iconCenter(at: localIndex)
                let center = CGPoint(
                    x: Self.lerp(startCenter.x, endCenter.x, q),
                    y: Self.lerp(startCenter.y, endCenter.y, q)
                )
                let scale = Self.lerp(start.size / metrics.iconSize, 1, q)
                let app = TestAppCatalog.app(appID)
                VStack(spacing: EditDesign.folderLabelSpacing) {
                    if let app {
                        TestAppIcon(app: app, size: metrics.iconSize, shadow: false, folderStyle: true, live: false)
                    }
                    Text(app?.name ?? "")
                        .font(.system(size: EditDesign.folderLabelFontSize, weight: .medium))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 0.5)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(height: EditDesign.folderLabelLineHeight)
                        .opacity(contentFade)
                }
                .frame(width: metrics.cellWidth, height: metrics.cellHeight, alignment: .top)
                .scaleEffect(scale, anchor: UnitPoint(x: 0.5, y: metrics.iconSize / 2 / metrics.cellHeight))
                .opacity(folderDrag?.appID == appID ? 0 : start.opacity + (1 - start.opacity) * contentFade)
                .position(x: center.x, y: center.y - metrics.iconSize / 2 + metrics.cellHeight / 2)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 文件夹名称（ZC HomeFolderTitle 原样移植）：非编辑时
    /// 34pt 粗体白字，基线在面板上方 26.67pt、左缘对齐第一
    /// 列左移 4.5pt；编辑时为整面板宽的玻璃输入框（圆角
    /// 22、左内距对齐标题、右侧清除按钮），输入即改名、
    /// 失焦/提交收尾（空名回退「文件夹」）。
    @ViewBuilder
    private func folderTitle(metrics: FolderPanelMetrics, layout: HomeLayout) -> some View {
        let folder = openedFolderID.flatMap { store.item(id: $0) }
        let name = folder?.folderName ?? ""
        Group {
            if editing {
                TextField("文件夹名称", text: folderNameBinding)
                    .font(.system(size: EditDesign.folderTitleSize, weight: .bold))
                    .foregroundStyle(.white)
                    .submitLabel(.done)
                    .focused($folderNameFocused)
                    .onSubmit { if let id = openedFolderID { finishFolderRename(folderID: id) } }
                    .padding(.leading, metrics.titleLeading - metrics.panel.minX)
                    .padding(.trailing, EditDesign.folderNameFieldPadding + EditDesign.folderNameClearSize)
                    .padding(.vertical, EditDesign.folderNameFieldVerticalPadding)
                    .background { FolderGlassBackground(cornerRadius: EditDesign.folderNameFieldCornerRadius, backdrop: folderBackdrop) }
                    .overlay(alignment: .trailing) {
                        if !name.isEmpty {
                            Button("清除文件夹名称", systemImage: "xmark.circle.fill") {
                                if let id = openedFolderID { store.updateFolderName(id: id, name: "") }
                                folderNameFocused = true
                            }
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: EditDesign.minimumTouchSize, height: EditDesign.minimumTouchSize)
                        }
                    }
                    .onAppear { if folderRenaming { folderNameFocused = true } }
                    .onChange(of: folderRenaming) { renaming in
                        if renaming { folderNameFocused = true }
                    }
                    .onChange(of: folderNameFocused) { focused in
                        if !focused, let id = openedFolderID { finishFolderRename(folderID: id) }
                    }
            } else {
                Text(verbatim: name)
                    .font(.system(size: EditDesign.folderTitleSize, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .frame(width: editing ? metrics.panel.width : metrics.panel.width - metrics.inset, alignment: .leading)
        .alignmentGuide(VerticalAlignment.bottom) { $0[.lastTextBaseline] }
        .frame(width: layout.size.width, height: max(metrics.titleBaseline, 0), alignment: .bottomLeading)
        .offset(x: editing ? metrics.panel.minX : metrics.titleLeading)
    }

    private var folderNameBinding: Binding<String> {
        Binding {
            openedFolderID.flatMap { store.item(id: $0)?.folderName } ?? ""
        } set: { newName in
            if let id = openedFolderID { store.updateFolderName(id: id, name: newName) }
        }
    }

    /// 文件夹面板（ZC HomeFolderPanel 同款结构）：分页滚动层
    /// 只承载页框，图标在同一覆盖层按页横排（拖动中格子
    /// 不换层、同一触摸不断续）；页点在底部内距 10pt 处，
    /// 多于一页才显示。
    private func folderPanelContent(metrics: FolderPanelMetrics, layout: HomeLayout) -> some View {
        Group {
            customFolderPager(metrics: metrics, layout: layout)
        }
        .onChange(of: folderPageCount) { count in
            if let page = folderPage, page >= count { folderPage = count - 1 }
        }
        .frame(width: metrics.panel.width, height: metrics.panel.height)
        // 编辑模式点文件夹面板：选中文件夹表面调玻璃
        // （调试面板打开时目标随之切换到文件夹）
        .simultaneousGesture(TapGesture().onEnded {
            if editing { widgetStore.selectSurface(.folder) }
        })
        .overlay(alignment: .bottom) {
            if folderPageCount > 1 {
                HStack(spacing: EditDesign.folderPageDotSpacing) {
                    ForEach(0..<folderPageCount, id: \.self) { page in
                        Circle()
                            .fill(.white.opacity(page == (folderPage ?? 0) ? 1 : EditDesign.folderPageDotDimming))
                            .frame(width: EditDesign.folderPageDotSize, height: EditDesign.folderPageDotSize)
                    }
                }
                .padding(.bottom, EditDesign.folderPageDotsInset)
            }
        }
    }

    /// 文件夹自定义分页（全系统统一，同桌面 customPager）：
    /// 页框横排 + 图标层同宽横排，整体偏移吸附到页；分页
    /// 平移走 simultaneousGesture 水平占优接管（从图标起手
    /// 也能翻页），拖拽图标期间不翻页，边缘翻页走
    /// folderPage 程序化切换。
    private func customFolderPager(metrics: FolderPanelMetrics, layout: HomeLayout) -> some View {
        let pageWidth = metrics.panel.width
        let count = max(folderPageCount, 1)
        let page = min(max(folderPage ?? 0, 0), count - 1)
        let base = -CGFloat(page) * pageWidth
        let minX = -CGFloat(count - 1) * pageWidth
        let offsetX = min(max(base + folderDragX, minX - pageWidth * 0.3), pageWidth * 0.3)
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(0..<folderPageCount, id: \.self) { _ in
                    Color.clear
                        .frame(width: pageWidth, height: metrics.panel.height)
                }
            }
            folderIconsLayer(metrics: metrics, layout: layout)
        }
        .offset(x: offsetX)
        .frame(width: pageWidth, height: metrics.panel.height, alignment: .leading)
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: folderPage)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .named(Self.rootSpace))
                .onChanged { value in
                    guard folderDrag == nil else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if !folderPanEngaged {
                        guard abs(dx) >= 12, abs(dx) >= abs(dy) * 1.15 else { return }
                        folderPanEngaged = true
                        if pressActive {
                            pressYielded = true
                            pressMenuWork?.cancel(); pressMenuWork = nil
                            pressHoldWork?.cancel(); pressHoldWork = nil
                        }
                    }
                    folderDragX = dx
                }
                .onEnded { value in
                    let engaged = folderPanEngaged
                    folderPanEngaged = false
                    guard engaged, folderDrag == nil else {
                        folderDragX = 0
                        return
                    }
                    let projected = base + value.predictedEndTranslation.width
                    let target = min(max(Int((-projected / pageWidth).rounded()), 0), count - 1)
                    lastFolderSwipeAt = Date()
                    withAnimation(.easeInOut(duration: 0.3)) {
                        folderPage = target
                        folderDragX = 0
                    }
                }
        )
    }

    private func folderIconsLayer(metrics: FolderPanelMetrics, layout: HomeLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(folderWorkingApps.enumerated()), id: \.element) { index, appID in
                let page = index / EditDesign.folderAppsPerPage
                let cell = metrics.localCellCenter(at: index % EditDesign.folderAppsPerPage)
                folderCell(appID: appID, metrics: metrics, layout: layout)
                    .position(x: Double(page) * metrics.panel.width + cell.x, y: cell.y)
            }
        }
        .frame(width: metrics.panel.width * Double(folderPageCount),
               height: metrics.panel.height, alignment: .topLeading)
        .animation(EditDesign.reflow, value: folderWorkingApps)
    }

    private func folderCell(appID: String, metrics: FolderPanelMetrics, layout: HomeLayout) -> some View {
        let app = TestAppCatalog.app(appID)
        let isDragged = folderDrag?.appID == appID
        let iconLeft = (metrics.cellWidth - metrics.iconSize) / 2
        return VStack(spacing: EditDesign.folderLabelSpacing) {
            Group {
                if let app {
                    TestAppIcon(app: app, size: metrics.iconSize, shadow: false, folderStyle: true, live: openedApp == nil)
                }
            }
            .brightness(pressItemID == "folderapp:\(appID)" && pressActive && !editing ? -0.12 : 0)
            .background(frameReporter("folderapp:\(appID)"))
            .overlay(alignment: .topTrailing) {
                if store.badgeCount(appID: appID) > 0 {
                    AppBadge(count: store.badgeCount(appID: appID), iconSize: metrics.iconSize)
                        .offset(x: metrics.iconSize * EditDesign.badgeOffsetRatio,
                                y: -metrics.iconSize * EditDesign.badgeOffsetRatio)
                }
            }
            Text(app?.name ?? "")
                .font(.system(size: EditDesign.folderLabelFontSize, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 2, y: 0.5)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(height: EditDesign.folderLabelLineHeight)
        }
        .frame(width: metrics.cellWidth, height: metrics.cellHeight, alignment: .top)
        .overlay(alignment: .topLeading) {
            if editing, !isDragged, let folderID = openedFolderID {
                FolderMinusBadge(title: app?.name ?? "") {
                    removeAppFromFolderUI(appID: appID, folderID: folderID)
                }
                .position(x: iconLeft + EditDesign.folderMinusBadgeInset,
                          y: EditDesign.folderMinusBadgeInset)
            }
        }
        .opacity(isDragged ? 0 : 1)
        .modifier(JiggleModifier(isActive: editing && !isDragged, seed: Self.seed(appID)))
        .contentShape(Rectangle())
        .onTapGesture { folderTapApp(appID) }
        .simultaneousGesture(folderPressGesture(appID: appID, layout: layout))
    }

    // MARK: 文件夹内交互（点按打开 / 长按菜单 / 拖拽重排与拖出）

    private func folderTapApp(_ appID: String) {
        // 文件夹分页滑动进行中/刚结束：本次抬起是滑动收尾，不是点按
        guard !folderPanEngaged, Date().timeIntervalSince(lastFolderSwipeAt) > 0.3 else { return }
        guard !editing, openedFolderID != nil, let app = TestAppCatalog.app(appID) else { return }
        guard Date().timeIntervalSince(dragEndedAt) > 0.3 else { return }
        // 点按成立即取消长按追踪，与桌面 tapItem 同理（0.3.29）。
        cancelPressTracking(reason: "folder-app-tap")
        let frame = iconFrames["folderapp:\(appID)"]
        MimicDragLog.write("folder open app=\(appID)")
        // 文件夹即时收起，应用缩放自文件夹内图标位置接管（iOS 同款）。
        folderCloseWork?.cancel(); folderCloseWork = nil
        folderSettleWork?.cancel(); folderSettleWork = nil
        folderSettleBackstopWork?.cancel(); folderSettleBackstopWork = nil
        folderSettled = false
        openedFolderID = nil
        folderProgress = 0
        folderDisplayApps = []
        folderRenaming = false
        folderNameFocused = false
        openApp(app, frame: frame)
    }

    private func folderPressGesture(appID: String, layout: HomeLayout) -> some Gesture {
        // 与桌面同一仲裁（0.3.34）：落下即追踪，静止满时长才出菜单。
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.rootSpace))
            .onChanged { value in
                folderTouchChanged(appID: appID, value: value, layout: layout)
            }
            .onEnded { _ in
                pressEnded(itemID: "folderapp:\(appID)", layout: layout)
            }
    }

    private func folderTouchChanged(appID: String, value: DragGesture.Value, layout: HomeLayout) {
        let itemID = "folderapp:\(appID)"
        if pressItemID != itemID || !pressActive {
            folderBeginTouchTracking(appID: appID, location: value.startLocation, layout: layout)
            guard pressItemID == itemID, pressActive else { return }
        }
        var velocity = 0.0
        if let lastLocation = pressLastSampleLocation, let lastTime = pressLastSampleTime {
            let dt = value.time.timeIntervalSince(lastTime)
            if dt > 0.004 {
                velocity = hypot(value.location.x - lastLocation.x,
                                 value.location.y - lastLocation.y) / dt
            }
        }
        pressLastSampleLocation = value.location
        pressLastSampleTime = value.time
        let start = pressStartLocation ?? value.startLocation
        pressDragged(itemID: itemID, finger: value.location, start: start, velocity: velocity, layout: layout)
    }

    private func folderBeginTouchTracking(appID: String, location: CGPoint, layout: HomeLayout) {
        guard openedFolderID != nil, openedApp == nil, !folderHandoff else { return }
        let itemID = "folderapp:\(appID)"
        if let current = pressItemID, current != itemID { return }
        pressItemID = itemID
        pressActive = true
        pressMenuShown = false
        pressYielded = false
        pressStartLocation = location
        pressLastFinger = location
        pressTouchDownTime = Date()
        pressLastSampleLocation = location
        pressLastSampleTime = Date()
        pressMenuWork?.cancel(); pressMenuWork = nil
        MimicDragLog.write("touch down item=\(itemID) editing=\(editing)")
        guard !editing else { return }
        let work = DispatchWorkItem { showFolderMenu(appID: appID, layout: layout) }
        pressMenuWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.longPressMenuDelay, execute: work)
    }

    private func showFolderMenu(appID: String, layout: HomeLayout) {
        guard pressActive, pressItemID == "folderapp:\(appID)", !pressYielded, !editing, !folderClosing,
              let folderID = openedFolderID else { return }
        // 静止复检（0.3.34），与桌面 showLongPressMenu 同理。
        if let start = pressStartLocation, let finger = pressLastFinger {
            let distance = hypot(finger.x - start.x, finger.y - start.y)
            if distance > EditDesign.longPressStillnessDistance {
                MimicDragLog.write("menu suppressed (moved) item=folderapp:\(appID) distance=\(String(format: "%.1f", distance))")
                pressYielded = true
                return
            }
        }
        menuDismissWork?.cancel(); menuDismissWork = nil
        menuBackdrop = captureBlurredDesktopBackdrop(blurRadius: 7)
        menuContext = .folderApp(folderID: folderID)
        longPressMenuItem = DesktopItem.app(appID)
        longPressMenuFrame = iconFrames["folderapp:\(appID)"] ?? CGRect(
            x: layout.size.width / 2 - layout.iconSize / 2,
            y: layout.size.height / 2 - layout.iconSize / 2,
            width: layout.iconSize, height: layout.iconSize
        )
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { menuVisible = true }
        pressMenuShown = true
        menuAppearanceExpanded = false
        MimicDragLog.write("longpress menu shown item=folderapp:\(appID)")
        pressHoldWork?.cancel()
        let hold = DispatchWorkItem {
            guard pressActive, pressMenuShown, pressItemID == "folderapp:\(appID)",
                  openedFolderID == folderID, !folderClosing else { return }
            let finger = pressLastFinger ?? longPressMenuFrame.center
            let start = pressStartLocation ?? finger
            folderTransitionToEditDrag(appID: appID, finger: finger, start: start, layout: layout, reason: "hold")
        }
        pressHoldWork = hold
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.menuHoldToEditDelay, execute: hold)
    }

    private func folderTransitionToEditDrag(appID: String, finger: CGPoint, start: CGPoint, layout: HomeLayout, reason: String) {
        MimicDragLog.write("longpress->edit item=folderapp:\(appID) reason=\(reason)")
        pressMenuWork?.cancel(); pressMenuWork = nil
        pressHoldWork?.cancel(); pressHoldWork = nil
        dismissLongPressMenu(reason: "to-edit-\(reason)")
        enterEditMode()
        folderDragChanged(appID: appID, finger: finger, start: start, layout: layout)
    }

    private func folderPressDragged(appID: String, finger: CGPoint, start: CGPoint, velocity: Double, layout: HomeLayout) {
        if folderHandoff {
            dragChanged(itemID: "app:\(appID)", finger: finger, start: start, layout: layout)
            return
        }
        guard pressActive, pressItemID == "folderapp:\(appID)" else { return }
        pressLastFinger = finger
        if pressYielded { return }
        let distance = hypot(finger.x - start.x, finger.y - start.y)
        if editing {
            if folderDrag != nil || distance >= EditDesign.editPickupDistance {
                folderDragChanged(appID: appID, finger: finger, start: start, layout: layout)
            }
            return
        }
        guard openedFolderID != nil, !folderClosing else { return }
        if !pressMenuShown {
            if distance > EditDesign.longPressStillnessDistance || velocity > EditDesign.pressYieldVelocity {
                MimicDragLog.write("press yielded to scroll item=folderapp:\(appID) distance=\(String(format: "%.1f", distance)) velocity=\(Int(velocity))")
                pressYielded = true
                pressMenuWork?.cancel(); pressMenuWork = nil
                pressHoldWork?.cancel(); pressHoldWork = nil
            }
            return
        }
        if distance > EditDesign.dragTransitionDistance {
            folderTransitionToEditDrag(appID: appID, finger: finger, start: start, layout: layout, reason: "drag")
        }
    }

    private func folderPressEnded(appID: String, layout: HomeLayout) {
        pressMenuWork?.cancel(); pressMenuWork = nil
        pressHoldWork?.cancel(); pressHoldWork = nil
        pressActive = false
        if folderHandoff {
            iconReleased(itemID: "app:\(appID)", layout: layout)
        } else if editing, folderDrag?.appID == appID {
            folderDrop(layout: layout)
        } else if !editing, pressMenuShown {
            MimicDragLog.write("longpress menu presented item=folderapp:\(appID)")
        }
        pressItemID = nil
        pressStartLocation = nil
        pressLastFinger = nil
        pressYielded = false
        pressTouchDownTime = nil
        pressLastSampleLocation = nil
        pressLastSampleTime = nil
    }

    private func folderDragChanged(appID: String, finger: CGPoint, start: CGPoint, layout: HomeLayout) {
        guard editing, openedFolderID != nil, !folderHandoff else { return }
        let metrics = folderMetrics(layout)
        let panel = metrics.panel
        if folderDrag == nil {
            guard let index = folderDisplayApps.firstIndex(of: appID) else { return }
            let center = folderCellRootCenter(index: index, layout: layout)
            folderDrag = FolderDragState(
                appID: appID,
                grabOffset: CGSize(width: center.x - start.x, height: center.y - start.y),
                center: center, targetIndex: index
            )
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            MimicDragLog.write("folder pickup app=\(appID) index=\(index)")
        }
        guard var current = folderDrag, current.appID == appID, !current.isDropping else { return }
        if !current.hasMoved, hypot(finger.x - start.x, finger.y - start.y) > EditDesign.tapSlop {
            current.hasMoved = true
        }
        current.center = CGPoint(x: finger.x + current.grabOffset.width, y: finger.y + current.grabOffset.height)
        folderDrag = current
        // 拖出面板：交接桌面拖拽（同一触摸继续，覆盖层隐藏保手势）。
        if !panel.insetBy(dx: -EditDesign.folderDragOutMargin, dy: -EditDesign.folderDragOutMargin).contains(finger) {
            folderHandoffToDesktop(appID: appID, finger: finger, start: start, layout: layout)
            return
        }
        // 目标序号：距图标中心最近的格子（ZC index(nearest:)
        // 同款），当前页内换算为全局序号。
        let page = folderPage ?? 0
        let local = metrics.index(nearest: current.center)
        let target = min(max(page * EditDesign.folderAppsPerPage + local, 0), max(folderDisplayApps.count - 1, 0))
        if target != current.targetIndex {
            current.targetIndex = target
            withAnimation(EditDesign.reflow) { folderDrag = current }
            MimicDragLog.write("folder reflow app=\(appID) target=\(target)")
        }
        updateFolderPageTurn(finger: finger, panel: panel)
    }

    private func updateFolderPageTurn(finger: CGPoint, panel: CGRect) {
        let direction = finger.x < panel.minX + 24 ? -1 : (finger.x > panel.maxX - 24 ? 1 : 0)
        guard direction != folderPageTurnDirection else { return }
        folderPageTurnWork?.cancel(); folderPageTurnWork = nil
        folderPageTurnDirection = direction
        guard direction != 0 else { return }
        let work = DispatchWorkItem {
            let next = (folderPage ?? 0) + direction
            guard next >= 0, next < folderPageCount else { return }
            withAnimation(.easeInOut(duration: 0.3)) { folderPage = next }
            MimicDragLog.write("folder page turn to \(next)")
            if folderPageTurnDirection == direction {
                updateFolderPageTurn(finger: finger, panel: panel)
            }
        }
        folderPageTurnWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EditDesign.folderPageTurnDelay, execute: work)
    }

    private func folderDrop(layout: HomeLayout) {
        folderPageTurnWork?.cancel(); folderPageTurnWork = nil
        folderPageTurnDirection = 0
        dragEndedAt = Date()
        guard var current = folderDrag, !current.isDropping, let folderID = openedFolderID else { return }
        current.isDropping = true
        folderDrag = current
        let order = folderWorkingApps
        let destination = folderCellRootCenter(index: current.targetIndex, layout: layout)
        // 同步提交顺序（异步提交会在快速二次拾起时丢顺序）；
        // 拾起图标飞向落点期间格子保持隐藏，飞完再清拖拽状态。
        store.setFolderApps(id: folderID, apps: order)
        folderDisplayApps = order
        MimicDragLog.write("folder drop app=\(current.appID) order=\(order.count)")
        withAnimation(EditDesign.drop) { folderDrag?.center = destination }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) {
            if folderDrag?.appID == current.appID { folderDrag = nil }
        }
    }

    /// 拖出文件夹交接：应用先移出文件夹落到桌面空位（文件夹变空
    /// 则解散），再以桌面拖拽接管同一触摸；覆盖层隐藏但保持
    /// 挂载，被拖格子的手势不断续。取消时按记录恢复。
    private func folderHandoffToDesktop(appID: String, finger: CGPoint, start: CGPoint, layout: HomeLayout) {
        guard let folderID = openedFolderID, let folder = store.item(id: folderID),
              let current = folderDrag else { return }
        folderPageTurnWork?.cancel(); folderPageTurnWork = nil
        folderPageTurnDirection = 0
        let record = FolderHandoffRecord(
            appID: appID, folderBefore: folder,
            folderTarget: store.slot(of: folder) ?? .page(currentPage ?? 0, 0)
        )
        folderHandoffRecord = record
        let dissolved = store.removeAppFromFolder(appID: appID, folderID: folderID)
        folderHandoff = true
        folderDrag = nil
        let item = DesktopItem.app(appID)
        let origin = store.slot(of: item) ?? record.folderTarget
        let source: DragSource
        switch origin {
        case .dock(let i): source = .dock(i)
        case .page(let p, let s): source = .page(p, s)
        }
        drag = DragState(item: item, source: source, grabOffset: current.grabOffset,
                         center: current.center, target: origin,
                         preview: store.currentPreview, hasMoved: true)
        MimicDragLog.write("folder drag out app=\(appID) dissolved=\(dissolved)")
        followOnDesktop(finger: finger, layout: layout)
    }

    /// 文件夹内减号徽章/菜单移除：应用回桌面，文件夹变空则解散并关闭。
    private func removeAppFromFolderUI(appID: String, folderID: String) {
        let dissolved = store.removeAppFromFolder(appID: appID, folderID: folderID)
        MimicDragLog.write("folder remove app=\(appID) dissolved=\(dissolved)")
        if dissolved {
            closeFolder()
        } else {
            folderDisplayApps = store.item(id: folderID)?.folderApps ?? []
        }
    }

    // MARK: 文件夹改名

    private func beginFolderRename() {
        guard openedFolderID != nil else { return }
        folderRenaming = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { folderNameFocused = true }
    }

    /// 结束改名（ZC finishRenaming 同款）：去空白，空名回退
    /// 「文件夹」；输入过程中的原始文本由 updateFolderName
    /// 实时保存，这里只做收尾归一。
    private func finishFolderRename(folderID: String) {
        guard folderRenaming || folderNameFocused else { return }
        store.finishFolderRename(id: folderID)
        folderRenaming = false
        folderNameFocused = false
        MimicDragLog.write("folder rename id=\(folderID) name=\(store.item(id: folderID)?.displayName ?? "")")
    }

    // MARK: 插值工具

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    static func lerpRect(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(
            x: lerp(a.minX, b.minX, t), y: lerp(a.minY, b.minY, t),
            width: lerp(a.width, b.width, t), height: lerp(a.height, b.height, t)
        )
    }

    static func fade(_ p: CGFloat, from: CGFloat, to: CGFloat) -> Double {
        Double(min(max((p - from) / (to - from), 0), 1))
    }

    static func seed(_ id: String) -> Int {
        id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

// MARK: - 编辑抖动（ZC HomeJiggle 同款：三轴正弦摆动，视图结构恒定不闪烁）

struct JiggleModifier: ViewModifier {
    let isActive: Bool
    let seed: Int
    @State private var motion = JiggleMotion.rest

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: nil, paused: !isActive)) { timeline in
            content
                .rotationEffect(.radians(motion.tilt))
                .offset(x: motion.x, y: motion.y)
                .onChange(of: timeline.date) { date in
                    if isActive {
                        motion = JiggleMotion(time: date.timeIntervalSinceReferenceDate, seed: seed)
                    }
                }
        }
        .onChange(of: isActive) { active in
            if !active {
                withAnimation(EditDesign.jiggleSettle) { motion = .rest }
            }
        }
        .onDisappear { motion = .rest }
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
        tilt = -EditDesign.jiggleTilt * Self.swing(time + Self.start(seed, motion: 0), oneWay: EditDesign.jiggleTiltDuration)
        x = EditDesign.jiggleShift * Self.swing(time + Self.start(seed, motion: 1), oneWay: EditDesign.jiggleShiftXDuration)
        y = EditDesign.jiggleShift * Self.swing(time + Self.start(seed, motion: 2), oneWay: EditDesign.jiggleShiftYDuration)
    }

    private static func swing(_ time: Double, oneWay: Double) -> Double {
        let cycle = (time / oneWay).truncatingRemainder(dividingBy: 2)
        if cycle < 1 {
            return 1 - 2 * bezierValue(at: cycle)
        }
        return -1 + 2 * bezierValue(at: cycle - 1)
    }

    /// Cubic-bezier(0.36, 0, 0.63, 1) evaluated at x (the curve
    /// UnitCurve.bezier provided on iOS 17+; solved by bisection
    /// so iOS 16 gets the identical swing).
    private static func bezierValue(at x: Double) -> Double {
        let x1 = 0.36, y1 = 0.0, x2 = 0.63, y2 = 1.0
        func bx(_ t: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t
        }
        func by(_ t: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if bx(mid) < x { lo = mid } else { hi = mid }
        }
        return by((lo + hi) / 2)
    }

    private static func start(_ seed: Int, motion: UInt64) -> Double {
        var hash = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 &+ (motion &+ 1) &* 0xBF58_476D_1CE4_E5B9
        hash ^= hash >> 31
        hash = hash &* 0x94D0_49BB_1331_11EB
        hash ^= hash >> 29
        return Double(hash % 100) / 100
    }
}

// MARK: - 文件夹贴片（iOS 27 同款：液态玻璃贴片 + 3×3 迷你图标）

/// 文件夹玻璃（0.3.31 起为模拟液态玻璃）：贴片与打开面板
/// 共用同一模拟材质。玻璃一律以 background 形式垫在内容
/// 之下（0.3.30 结构保留：同级 ZStack 时实时玻璃的背景
/// 采样曾把迷你图标放大成模糊色块）。
struct FolderGlassBackground: View {
    let cornerRadius: CGFloat
    /// 面板/改名框传文件夹桌面快照；贴片不传，走环境壁纸快照。
    var backdrop: SimulatedGlassBackdrop? = nil

    var body: some View {
        SurfaceGlassLocalBackground(
            surface: .folder,
            cornerRadius: cornerRadius,
            fallbackStyle: .clear,
            backdropOverride: backdrop
        )
    }
}

/// 以 background 形式垫在内容下的自研表面玻璃（0.3.39）：
/// 按自身在 rootSpace 中的帧裁切采样；Metal 不可用或
/// 上下文未就绪时回退模拟玻璃。
struct SurfaceGlassLocalBackground: View {
    let surface: GlassSurface
    var cornerRadius: CGFloat
    var capsule = false
    var backdropImage: UIImage? = nil
    var fallbackStyle: SimulatedGlassStyle = .clear
    var backdropOverride: SimulatedGlassBackdrop? = nil

    @Environment(\.surfaceGlassContext) private var context
    @Environment(\.colorScheme) private var colorScheme

    private var params: WidgetGlassParams {
        switch surface {
        case .folder: return context.folderParams
        case .editPanel: return context.editPanelParams
        case .menu: return context.menuParams
        case .dock, .pill: return context.menuParams
        }
    }

    var body: some View {
        GeometryReader { geo in
            let rect = geo.frame(in: .named(DesktopView.rootSpace))
            let radius = capsule ? min(geo.size.width, geo.size.height) / 2 : cornerRadius
            let wallpaper = backdropImage ?? context.wallpaper
            let engineReady: Bool = {
                let engine = WidgetGlassEngine.shared
                engine.syncWallpaper(image: wallpaper, dark: colorScheme == .dark)
                return engine.available
            }()
            Group {
                if context.viewSize != .zero && engineReady {
                    SurfaceGlassCropView(
                        rect: rect,
                        cornerRadius: radius,
                        params: params,
                        wallpaperImage: wallpaper,
                        dark: colorScheme == .dark,
                        viewSize: context.viewSize,
                        live: context.liveSurface == surface
                    )
                } else {
                    SimulatedGlassBackground(
                        cornerRadius: cornerRadius,
                        capsule: capsule,
                        style: fallbackStyle,
                        backdropOverride: backdropOverride
                    )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 模拟玻璃（0.3.34：回滚 0.3.31 磨砂配方并移除描边环——Jonny 真机判定液态玻璃的内描边/镜面描边像一圈边框）

/// 模拟玻璃的背景快照：预渲染模糊图 + 其对应的屏幕尺寸
/// （pt）。玻璃面按自身在 rootSpace 中的帧裁切对应区域，
/// 动画时只变换静态纹理，不再逐帧采样/折射背景。
struct SimulatedGlassBackdrop {
    let image: UIImage
    let size: CGSize
}

private struct SimulatedGlassBackdropKey: EnvironmentKey {
    static let defaultValue: SimulatedGlassBackdrop? = nil
}

/// 自研表面玻璃的共享上下文（0.3.39）：文件夹/编辑胶囊/
/// 菜单卡等以 background 垫底的玻璃面按自身 rootSpace 帧
/// 裁切采样。liveSurface 非 nil 时该表面实时渲染（编辑
/// 调参中或文件夹展开动画中），其余表面静态烘焙省电。
struct SurfaceGlassContext {
    var wallpaper: UIImage? = nil
    var viewSize: CGSize = .zero
    var folderParams: WidgetGlassParams = WidgetGlassParams()
    var editPanelParams: WidgetGlassParams = WidgetGlassParams()
    var menuParams: WidgetGlassParams = WidgetGlassParams()
    var liveSurface: GlassSurface? = nil
}

private struct SurfaceGlassContextKey: EnvironmentKey {
    static let defaultValue = SurfaceGlassContext()
}

extension EnvironmentValues {
    var simulatedGlassBackdrop: SimulatedGlassBackdrop? {
        get { self[SimulatedGlassBackdropKey.self] }
        set { self[SimulatedGlassBackdropKey.self] = newValue }
    }

    var surfaceGlassContext: SurfaceGlassContext {
        get { self[SurfaceGlassContextKey.self] }
        set { self[SurfaceGlassContextKey.self] = newValue }
    }
}

enum SimulatedGlassStyle {
    /// 清透玻璃：文件夹贴片/面板、编辑胶囊（原 UIGlassEffect clear）。
    case clear
    /// 菜单卡：原 glassEffect regular，色调更实以保证文字可读。
    case regular
    /// Dock 与页点/搜索胶囊（原 clear + 白 0.12 tint）。
    case dock
    /// 无快照的材质面（设置搜索栏）：半实色调模拟磨砂。
    case material
}

/// 模拟玻璃背景（0.3.34 回滚 0.3.31 磨砂配方）：裁切预渲染
/// 模糊快照 + 色调渐变 + 底部内阴影。无描边环（0.3.32 的
/// 深色内描边与镜面描边在真机上像一圈边框，已移除）。
/// 无快照时回退半透明色调（首帧快照未就绪的极短窗口）。
/// Dock 形状/尺寸不变，只换材质。
struct SimulatedGlassBackground: View {
    var cornerRadius: CGFloat
    var capsule = false
    var style: SimulatedGlassStyle = .clear
    var backdropOverride: SimulatedGlassBackdrop? = nil

    @Environment(\.simulatedGlassBackdrop) private var environmentBackdrop
    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var backdrop: SimulatedGlassBackdrop? { backdropOverride ?? environmentBackdrop }

    var body: some View {
        GeometryReader { geo in
            let radius = capsule ? min(geo.size.width, geo.size.height) / 2 : cornerRadius
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let frame = geo.frame(in: .named(DesktopView.rootSpace))
            ZStack(alignment: .topLeading) {
                if style != .material, let backdrop {
                    Image(uiImage: backdrop.image)
                        .resizable()
                        .frame(width: backdrop.size.width, height: backdrop.size.height)
                        .position(
                            x: backdrop.size.width / 2 - frame.minX,
                            y: backdrop.size.height / 2 - frame.minY
                        )
                }
                shape.fill(tintGradient)
                // 底部内阴影：下缘轻微压暗，模拟玻璃厚度。
                shape.fill(
                    LinearGradient(
                        colors: [.clear, .clear, Color.black.opacity(dark ? 0.10 : 0.06)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                // 无描边环：玻璃面只靠模糊快照与色调成形，
                // 不再叠内描边/镜面描边（真机上像一圈边框）。
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipShape(shape)
            // 静态纹理栅格化：抖动/morph 时整块变换，不重绘内容。
            .drawingGroup(opaque: false)
        }
        .allowsHitTesting(false)
    }

    private var tintGradient: LinearGradient {
        let colors: [Color]
        switch style {
        case .clear:
            colors = dark
                ? [Color.white.opacity(0.12), Color.white.opacity(0.05), Color.black.opacity(0.05)]
                : [Color.white.opacity(0.20), Color.white.opacity(0.08), Color.white.opacity(0.03)]
        case .regular:
            colors = dark
                ? [Color.black.opacity(0.34), Color.black.opacity(0.42), Color.black.opacity(0.48)]
                : [Color.white.opacity(0.50), Color.white.opacity(0.42), Color.white.opacity(0.36)]
        case .dock:
            colors = dark
                ? [Color.white.opacity(0.10), Color.white.opacity(0.05), Color.black.opacity(0.04)]
                : [Color.white.opacity(0.18), Color.white.opacity(0.10), Color.white.opacity(0.05)]
        case .material:
            colors = dark
                ? [Color.black.opacity(0.58), Color.black.opacity(0.66)]
                : [Color.white.opacity(0.82), Color.white.opacity(0.74)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
}

/// 模拟玻璃快照渲染（CoreImage，一次性预渲染）：壁纸按
/// 屏幕尺寸 aspect-fill 裁切、提饱和、深色时压黑 0.22
/// （与壁纸层深色遮罩一致），再高斯模糊。
enum SimulatedGlassRenderer {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func blurredWallpaper(source: UIImage, size: CGSize, dark: Bool) -> UIImage? {
        guard let cg = source.cgImage else { return nil }
        let scale: CGFloat = 1.5
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        var image = CIImage(cgImage: cg)
        // aspect-fill：等比放大到覆盖目标，再居中裁切。
        let fillScale = max(target.width / image.extent.width, target.height / image.extent.height)
        image = image.transformed(by: CGAffineTransform(scaleX: fillScale, y: fillScale))
        let crop = CGRect(
            x: (image.extent.width - target.width) / 2,
            y: (image.extent.height - target.height) / 2,
            width: target.width, height: target.height
        )
        image = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        if dark {
            let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.22)).cropped(to: image.extent)
            image = black.composited(over: image)
        }
        image = image.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1.16,
            kCIInputBrightnessKey: 0.01,
            kCIInputContrastKey: 1.03,
        ])
        return renderBlurred(image, radius: 15, outputSize: target, scale: scale)
    }

    static func blurred(_ source: UIImage, radius: CGFloat, saturation: CGFloat) -> UIImage? {
        guard let cg = source.cgImage else { return nil }
        var image = CIImage(cgImage: cg)
        image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
        return renderBlurred(image, radius: radius, outputSize: image.extent.size, scale: source.scale)
    }

    private static func renderBlurred(_ image: CIImage, radius: CGFloat, outputSize: CGSize, scale: CGFloat) -> UIImage? {
        // 先钳制边缘再模糊，避免四边透出透明衰减带。
        let clamped = image.clampedToExtent()
        let blurred = clamped.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: CGRect(origin: .zero, size: outputSize))
        guard let cg = context.createCGImage(blurred, from: blurred.extent) else { return nil }
        return UIImage(cgImage: cg, scale: scale, orientation: .up)
    }
}

/// 默认壁纸图（只加载一次；0.3.31 前 DefaultWallpaperView
/// 每次 body 求值都读文件解码，顺带修掉）。
enum WallpaperImageProvider {
    static let defaultImage: UIImage? = {
        if let path = Bundle.main.path(forResource: "DefaultWallpaper", ofType: "jpg"),
           let image = UIImage(contentsOfFile: path) {
            return image
        }
        return UIImage(named: "DefaultWallpaper")
    }()
}

/// 贴片迷你网格几何（贴片渲染与打开 morph 共用同一几何源，
/// 0.3.30）：3×3、前 9 个成员，迷你边长 = 贴片边长 ×13/68、
/// 间距 = 边长 ×3/68（ZC folderMini 的 iOS 实测比例），网格
/// 在贴片内居中；序号 ≥9 的成员贴片上不露出，morph 时自
/// 贴片中心淡入（opacity 0、尺寸同迷你）。
struct FolderThumbnailLayout {
    struct Placement {
        let center: CGPoint
        let size: Double
        let opacity: Double
    }

    let miniSize: Double
    let tileCenter: CGPoint
    private let origin: CGPoint
    private let step: Double

    init(tileSize: Double) {
        let side = max(tileSize, 1)
        miniSize = side * 13 / 68
        let gap = side * 3 / 68
        step = miniSize + gap
        let gridSide = miniSize * 3 + gap * 2
        origin = CGPoint(x: (side - gridSide) / 2 + miniSize / 2,
                         y: (side - gridSide) / 2 + miniSize / 2)
        tileCenter = CGPoint(x: side / 2, y: side / 2)
    }

    func placement(at index: Int) -> Placement {
        guard index < 9 else {
            return Placement(center: tileCenter, size: miniSize, opacity: 0)
        }
        return Placement(
            center: CGPoint(x: origin.x + Double(index % 3) * step,
                            y: origin.y + Double(index / 3) * step),
            size: miniSize,
            opacity: 1
        )
    }
}

/// 文件夹贴片：与应用图标同尺寸同圆角的玻璃方块，内嵌前 9 个
/// 成员的 3×3 迷你图标网格（iOS 27 同款）。迷你图标按
/// FolderThumbnailLayout 的贴片相对坐标定位，玻璃垫在内容
/// 之下（background），整体按贴片圆角裁剪——网格/Dock/
/// 长按预览/编辑抖动/合并武装/拾起各路径几何一致。
struct FolderTileView: View {
    /// 前 9 个成员应用 id（不足补空位）。
    let appIDs: [String]
    let size: Double

    var body: some View {
        let radius = size * AppZoomAnimation.iconCornerRatio
        let layout = FolderThumbnailLayout(tileSize: size)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(appIDs.prefix(9).enumerated()), id: \.offset) { index, appID in
                if let app = TestAppCatalog.app(appID) {
                    let placement = layout.placement(at: index)
                    TestAppIcon(app: app, size: placement.size, shadow: false, live: false)
                        .position(placement.center)
                }
            }
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .background { FolderGlassBackground(cornerRadius: radius) }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
    }
}

/// 文件夹面板玻璃已与贴片统一为 FolderGlassBackground（0.3.28）：
/// 同一清透液态玻璃，面板自贴片展开时材质连续、只变几何。

// MARK: - 减号徽章（iOS 系统同款：近白色圆 + 深色减号 + 柔和阴影，
// 圆心压在图标左上角点上；直径按图标边长比例，68pt 图标约 28pt）

/// 文件夹内减号徽章（ZC HomeMinusBadge 原样：22pt、近白
/// 0.85 圆 + 黑色减号，触摸区 44pt）。桌面徽章保持
/// Jonny 真机实测的 iOS 规格，两处不混用。
struct FolderMinusBadge: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("移除\(title)", systemImage: "minus")
                .labelStyle(.iconOnly)
                .font(.system(size: EditDesign.folderMinusBadgeSize * 0.5, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: EditDesign.folderMinusBadgeSize, height: EditDesign.folderMinusBadgeSize)
                .background(Color(white: 0.85), in: .circle)
                .frame(width: EditDesign.minimumTouchSize, height: EditDesign.minimumTouchSize)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .transition(.scale.combined(with: .opacity))
    }
}

/// 红色角标（iOS 主屏幕同款，0.3.41）：系统红胶囊 + 白字，
/// 高度随图标边长缩放，数字多时横向撑开。
struct AppBadge: View {
    let count: Int
    let iconSize: Double

    var body: some View {
        let height = max(18.0, iconSize * EditDesign.badgeHeightRatio)
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: height * EditDesign.badgeFontRatio, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, height * 0.3)
            .frame(minWidth: height, minHeight: height)
            .background(Color(red: 1, green: 0.23, blue: 0.19), in: Capsule())
            .allowsHitTesting(false)
    }
}

struct MinusBadge: View {
    let title: String
    let diameter: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("移除\(title)", systemImage: "minus")
                .labelStyle(.iconOnly)
                .font(.system(size: diameter * 0.44, weight: .bold))
                .foregroundStyle(Color(white: 0.12))
                .frame(width: diameter, height: diameter)
                .background(Color(white: 0.94), in: .circle)
                .shadow(color: .black.opacity(0.22), radius: 3, x: 0, y: 1.5)
                .frame(width: EditDesign.minimumTouchSize, height: EditDesign.minimumTouchSize)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .transition(.scale.combined(with: .opacity))
    }
}

// MARK: - 编辑模式胶囊（ZC HomeEditCapsule 同款）

struct EditCapsule: View {
    let title: String
    let size: CGSize

    var body: some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minWidth: size.width, minHeight: size.height, maxHeight: size.height)
            .modifier(EditCapsuleGlass())
            .contentShape(.hoverEffect, .capsule)
            .hoverEffect(.highlight)
            .frame(minHeight: EditDesign.minimumTouchSize)
            .contentShape(.rect)
    }
}

// MARK: - 长按菜单玻璃（iOS 27 系统 contextMenu 材质克隆）

/// 菜单卡材质：模拟玻璃 regular（菜单出现瞬间捕获的桌面
/// 模糊快照裁切 + 色调渐变），连续圆角 24，柔和投影，
/// 无描边环（0.3.34 去掉顶部镜面描边）。浅/深外观由色调适配。
struct ContextMenuGlass: ViewModifier {
    var backdrop: SimulatedGlassBackdrop? = nil

    func body(content: Content) -> some View {
        return content
            .background {
                SurfaceGlassLocalBackground(
                    surface: .menu,
                    cornerRadius: 24,
                    backdropImage: backdrop?.image,
                    fallbackStyle: .regular,
                    backdropOverride: backdrop
                )
            }
            .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
    }
}

/// 菜单行按压态：系统同款整行高亮（浅色压黑 6%、深色压白 10%）。
struct ContextMenuRowButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                (colorScheme == .dark ? Color.white : Color.black)
                    .opacity(configuration.isPressed ? (colorScheme == .dark ? 0.10 : 0.06) : 0)
            )
    }
}

struct EditCapsuleGlass: ViewModifier {
    func body(content: Content) -> some View {
        // 自研编辑面板玻璃（0.3.39，编辑器可调）；按压高亮由
        // EditCapsule 的 hoverEffect 提供。
        content.background {
            SurfaceGlassLocalBackground(
                surface: .editPanel,
                cornerRadius: 0,
                capsule: true,
                fallbackStyle: .clear
            )
        }
    }
}

// MARK: - 状态栏样式（桌面上按壁纸明暗定文字颜色）
//
// 0.3.35：原实现用 iOS 27 的 toolbarColorScheme(.statusBar)，
// iOS 17–26 上是空分支（状态栏不跟壁纸明暗，深壁纸浅色模式下
// 文字对比度不足），且 .statusBar placement 不在 iOS 26 SDK 里，
// 云端构建直接编译失败。改走 UIKit preferredStatusBarStyle：
// iOS 17 起全版本同一实现，行为与原 iOS 27 分支一致
// （dark=true → 浅色文字，否则跟随系统）。

struct StatusBarSchemeModifier: ViewModifier {
    let dark: Bool
    var hidden = false
    func body(content: Content) -> some View {
        content.background(StatusBarStyleHost(dark: dark, hidden: hidden))
    }
}

private struct StatusBarStyleHost: UIViewControllerRepresentable {
    let dark: Bool
    let hidden: Bool

    func makeUIViewController(context: Context) -> StatusBarStyleViewController {
        let controller = StatusBarStyleViewController()
        controller.dark = dark
        controller.hidden = hidden
        return controller
    }

    func updateUIViewController(_ controller: StatusBarStyleViewController, context: Context) {
        guard controller.dark != dark || controller.hidden != hidden else { return }
        controller.dark = dark
        controller.hidden = hidden
        controller.setNeedsStatusBarAppearanceUpdate()
        // 根控制器一并重查，保证宿主转发链立即刷新。
        controller.view.window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
        MimicDragLog.write("statusbar dark=\(dark) hidden=\(hidden)")
    }
}

private final class StatusBarStyleViewController: UIViewController {
    var dark = false
    var hidden = false

    override var preferredStatusBarStyle: UIStatusBarStyle {
        dark ? .lightContent : .default
    }

    /// 编辑模式隐藏状态栏（UIKit 层，与 SwiftUI statusBarHidden 双保险；
    /// ZC 客体窗口里 SwiftUI 层可能被宿主转发链吞掉）
    override var prefersStatusBarHidden: Bool { hidden }

    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
}

/// 小组件编辑 sheet 的标识盒（0.3.38）
private struct WidgetIDBox: Identifiable { let id: UUID }

// MARK: - Dock 玻璃（ZC HomeGlass 的 dock 样式）

struct DockGlass: ViewModifier {
    let cornerRadius: Double
    var capsule = false

    func body(content: Content) -> some View {
        // Dock 本体（0.3.37）：自研 Metal 玻璃静态帧裁切，
        // 帧未就绪时回退模拟玻璃；页点/搜索胶囊保持模拟玻璃。
        content.background {
            if capsule {
                SimulatedGlassBackground(cornerRadius: cornerRadius, capsule: true, style: .dock)
            } else {
                DockMetalGlassBackground(cornerRadius: cornerRadius)
            }
        }
    }
}

// MARK: - 默认壁纸（Jonny 的山湖图，与 ZC 默认壁纸同一张）

struct DefaultWallpaperView: View {
    var body: some View {
        // 包内散装 jpg 优先（本地构建不依赖 Assets.car 解码），
        // 图片只加载一次（WallpaperImageProvider）。
        if let image = WallpaperImageProvider.defaultImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Image("DefaultWallpaper")
                .resizable()
                .scaledToFill()
        }
    }
}

// MARK: - 应用图标（真实 App Store 图标 / iOS 系统图标仿制 / 字形回退）

enum SeedIconCache {
    private static var cache: [String: UIImage] = [:]
    private static var missLogged: Set<String> = []
    static func image(_ name: String) -> UIImage? {
        if let cached = cache[name] { return cached }
        // 0.3.24 起种子图标为 HEIC（iOS 原生解码）；png 回退
        // 兼容旧包/漏转资产。
        for ext in ["heic", "png"] {
            if let path = Bundle.main.path(forResource: name, ofType: ext),
               let image = UIImage(contentsOfFile: path) {
                cache[name] = image
                return image
            }
        }
        // 种子图缺失留痕（真机出现占位图标时日志可定位，0.3.41）
        if !missLogged.contains(name) {
            missLogged.insert(name)
            MimicDragLog.write("seed icon miss name=\(name)")
        }
        return nil
    }
}

struct TestAppIcon: View {
    let app: TestApp
    let size: Double
    var shadow = true
    /// 文件夹内样式（0.3.29 照抄 ZC）：圆角比例 0.26、
    /// 双层 plusLighter 描边（白 0.035、宽 1/0.5）；桌面
    /// 保持 0.2237 + 单层描边不变。
    var folderStyle = false
    /// 时钟/日历实时更新开关：桌面可见时为 true；被应用窗口
    /// 覆盖时为 false，暂停每秒重绘省电（0.3.23）。
    var live = true

    var body: some View {
        let radius = size * (folderStyle ? 0.26 : 0.2237)
        Group {
            if let iconFile = app.iconFile, let image = SeedIconCache.image(iconFile) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay { iconRim(radius: radius) }
            } else if StockIconView.stockIDs.contains(app.id) {
                StockIconView(app: app, size: size, live: live)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay { iconRim(radius: radius) }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(hex: app.topHex), Color(hex: app.bottomHex)],
                            startPoint: .top, endPoint: .bottom
                        ))
                        .overlay { iconRim(radius: radius) }
                    glyph
                }
                .frame(width: size, height: size)
            }
        }
        .shadow(color: .black.opacity(shadow ? 0.18 : 0), radius: shadow ? 3 : 0, y: shadow ? 1.5 : 0)
    }

    @ViewBuilder
    private func iconRim(radius: Double) -> some View {
        if folderStyle {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.035), lineWidth: 1)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.035), lineWidth: 0.5)
            }
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private var glyph: some View {
        let image = Image(systemName: app.symbol)
            .font(.system(size: size * 0.52, weight: .medium))
        if app.multicolor {
            image.symbolRenderingMode(.multicolor)
        } else {
            image.foregroundStyle(Color(hex: app.glyphHex))
        }
    }
}

/// iOS 27 系统图标（0.3.23，0.3.24 转 HEIC 200px）：十个
/// 应用用 Apple iOS 27 UI Kit 官方 artwork 位图（Default/Dark
/// 双套，包内 stock-<id>.heic / stock-<id>-dark.heic，按外观
/// 自动切换）；时钟与日历按 iOS 27
/// 图标几何代码绘制以支持实时走针/日期（位图指针与日期是
/// 烘焙的，无法实时）。位图缺失时回退到字形渲染，不白屏。
struct StockIconView: View {
    let app: TestApp
    let size: Double
    var live = true
    @Environment(\.colorScheme) private var colorScheme

    static let stockIDs: Set<String> = [
        "settings", "photos", "camera", "clock", "weather", "maps",
        "notes", "calendar", "reminders", "files", "music", "appstore",
    ]

    var body: some View {
        Group {
            switch app.id {
            case "clock":
                LiveClockIcon(size: size, live: live, dark: colorScheme == .dark)
            case "calendar":
                LiveCalendarIcon(size: size, live: live, dark: colorScheme == .dark)
            default:
                if let image = SeedIconCache.image("stock-\(app.id)\(colorScheme == .dark ? "-dark" : "")") {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                } else {
                    ZStack {
                        Color.white
                        Image(systemName: app.symbol)
                            .font(.system(size: size * 0.52, weight: .medium))
                            .foregroundStyle(Color(hex: app.glyphHex))
                    }
                    .frame(width: size, height: size)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - iOS 27 时钟图标（实时走针）

/// 与 iOS 27 时钟图标同构图：全幅表盘（浅色白盘/深色黑盘）、
/// 60 刻度（整点刻度加长）、12/3/6/9 数字、时分针与橙色
/// 秒针。live 时 TimelineView 每秒重绘（秒针逐秒步进，时分
/// 针按真实角度）；桌面被覆盖时 live=false 只画静态一帧。
struct LiveClockIcon: View {
    let size: Double
    var live = true
    var dark = false

    var body: some View {
        if live {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                face(date: context.date)
            }
        } else {
            face(date: Date())
        }
    }

    private func face(date: Date) -> some View {
        let fg = dark ? Color.white : Color.black
        let cal = Calendar.current
        let sec = Double(cal.component(.second, from: date))
        let minute = Double(cal.component(.minute, from: date)) + sec / 60
        let hour = Double(cal.component(.hour, from: date) % 12) + minute / 60
        return ZStack {
            LinearGradient(
                colors: dark ? [Color(hex: 0x1C1C1E), Color.black] : [Color.white, Color(hex: 0xF2F2F7)],
                startPoint: .top, endPoint: .bottom
            )
            // 60 刻度：整点加长加粗，其余分钟刻度细而淡。
            ForEach(0..<60, id: \.self) { index in
                let isHour = index % 5 == 0
                Capsule()
                    .fill(fg.opacity(isHour ? 0.92 : 0.38))
                    .frame(width: size * (isHour ? 0.020 : 0.010),
                           height: size * (isHour ? 0.062 : 0.034))
                    .offset(y: -size * 0.405)
                    .rotationEffect(.degrees(Double(index) * 6))
            }
            // 12/3/6/9 数字（iOS 27 图标同款位置与字重）。
            ForEach(Array(["12", "3", "6", "9"].enumerated()), id: \.offset) { index, text in
                let angle = Double(index) * 90 * Double.pi / 180
                Text(text)
                    .font(.system(size: size * 0.155, weight: .semibold))
                    .foregroundStyle(fg)
                    .offset(x: sin(angle) * size * 0.285, y: -cos(angle) * size * 0.285)
            }
            hand(degrees: hour * 30, length: 0.240, width: 0.056, color: fg)
            hand(degrees: minute * 6, length: 0.345, width: 0.043, color: fg)
            hand(degrees: sec * 6, length: 0.380, width: 0.016, color: Color(hex: 0xFF9500), tail: 0.10)
            Circle().fill(fg).frame(width: size * 0.056, height: size * 0.056)
            Circle().fill(Color(hex: 0xFF9500)).frame(width: size * 0.024, height: size * 0.024)
        }
        .frame(width: size, height: size)
    }

    private func hand(degrees: Double, length: Double, width: Double, color: Color, tail: Double = 0.060) -> some View {
        Capsule()
            .fill(color)
            .frame(width: size * width, height: size * (length + tail))
            .offset(y: -size * (length - tail) / 2)
            .rotationEffect(.degrees(degrees))
    }
}

// MARK: - iOS 27 日历图标（实时星期+日期）

/// 与 iOS 27 日历图标同构图：红色星期（中文 星期X）在上、
/// 大号日期数字在下（浅色白底黑字/深色黑底白字）。live 时
/// 每分钟重绘，跨午夜自动换日。
struct LiveCalendarIcon: View {
    let size: Double
    var live = true
    var dark = false

    var body: some View {
        if live {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                face(date: context.date)
            }
        } else {
            face(date: Date())
        }
    }

    private func face(date: Date) -> some View {
        let weekday = DateFormatter()
        weekday.locale = Locale(identifier: "zh_CN")
        weekday.dateFormat = "EEEE"
        return ZStack {
            LinearGradient(
                colors: dark ? [Color(hex: 0x1C1C1E), Color.black] : [Color.white, Color(hex: 0xF2F2F7)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(spacing: size * 0.005) {
                Text(weekday.string(from: date))
                    .font(.system(size: size * 0.155, weight: .semibold))
                    .foregroundStyle(dark ? Color(hex: 0xFF453A) : Color(hex: 0xFF3B30))
                Text(String(Calendar.current.component(.day, from: date)))
                    .font(.system(size: size * 0.52, weight: .light))
                    .foregroundStyle(dark ? Color.white : Color.black)
            }
            .offset(y: size * 0.02)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 测试应用占位窗口内容（图标由缩放覆盖层 morph 呈现，此处留占位）

struct TestAppWindowContent: View {
    let app: TestApp
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            VStack(spacing: 18) {
                Color.clear
                    .frame(width: AppZoomAnimation.windowIconSize, height: AppZoomAnimation.windowIconSize)
                Text(app.name)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(dark ? Color.white : Color.black)
                Text("测试应用 · \(dark ? "深色" : "浅色")占位窗口")
                    .font(.system(size: 14))
                    .foregroundStyle(dark ? Color.white.opacity(0.55) : Color.black.opacity(0.5))
            }
            VStack {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(dark ? Color.white.opacity(0.75) : Color.black.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Capsule()
                    .fill(dark ? Color.white.opacity(0.6) : Color.black.opacity(0.35))
                    .frame(width: 134, height: 5)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 20)
            .padding(.top, 54)
        }
    }
}
