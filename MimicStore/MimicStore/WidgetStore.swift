import SwiftUI

// MARK: - 桌面小组件（超级编辑器，0.3.38）
//
// GlassLab 编辑器搬进 MimicStore 桌面：小组件以 2×2 / 4×2
// 网格尺寸添加（占桌面网格位），编辑模式内实时编辑——
// 拖动（吸附网格线与其它模块）、角部自由缩放（高级）、
// 图标大小与自由摆放、文字自编辑、填充色、每模块独立
// 玻璃参数。Dock 同样纳入编辑器（只调玻璃参数，尺寸
// 圆角保持 iOS 实测表）。布局与参数持久化在
// Documents/mimic-widgets.json。

enum WidgetItemKind: String, Codable {
    case icon
    case text
}

enum WidgetTextColorMode: String, Codable {
    case auto   // 跟随壁纸亮度（双阈值迟滞）
    case custom
}

/// 模块内内容横向对齐
enum WidgetContentHAlign: String, Codable, CaseIterable {
    case leading, center, trailing
    var title: String {
        switch self {
        case .leading: return "左"
        case .center: return "中"
        case .trailing: return "右"
        }
    }
}

/// 模块内内容纵向对齐
enum WidgetContentVAlign: String, Codable, CaseIterable {
    case top, middle, bottom
    var title: String {
        switch self {
        case .top: return "上"
        case .middle: return "中"
        case .bottom: return "下"
        }
    }
}

/// 添加时的网格尺寸档位（2×2 / 4×2，iOS 小组件规格）
enum WidgetSizeKind: String, Codable, CaseIterable {
    case twoByTwo = "2×2"
    case fourByTwo = "4×2"

    var columns: Int { self == .twoByTwo ? 2 : 4 }
    var rows: Int { 2 }
    var title: String { rawValue }
}

struct WidgetItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var kind: WidgetItemKind
    /// 图标条目的应用 id（TestAppCatalog）；文字条目为空
    var appID: String? = nil
    var text: String? = nil
    var fontSize: Double = 17
    var colorMode: WidgetTextColorMode = .auto
    var colorHex: String? = nil
    /// 自由摆放中心（模块内坐标，点）：两者都有值时脱离网格/九宫格排列，自由摆放优先
    var freeCenterX: Double? = nil
    var freeCenterY: Double? = nil

    var isFreePlaced: Bool { freeCenterX != nil && freeCenterY != nil }
    var freeCenter: CGPoint? {
        guard let fx = freeCenterX, let fy = freeCenterY else { return nil }
        return CGPoint(x: fx, y: fy)
    }
}

struct WidgetModule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    /// 所在桌面页（0 起）
    var page: Int = 0
    /// 页面坐标系矩形（与 HomeLayout 同原点：窗口左上角）
    var x: Double = 24
    var y: Double = 120
    var w: Double = 170
    var h: Double = 170
    var cornerRadius: Double = 24
    /// 添加时的网格档位（自由缩放后仍记录来源档位）
    var sizeKind: WidgetSizeKind = .twoByTwo
    var items: [WidgetItem] = []
    /// 本模块独立玻璃参数快照；nil 表示旧数据，运行时回退全局模板
    var params: WidgetGlassParams? = nil
    /// 图标边长（pt）；nil 用默认 46
    var iconSize: Double? = nil
    /// 内容九宫格对齐；nil 用默认左上
    var contentHAlign: WidgetContentHAlign? = nil
    var contentVAlign: WidgetContentVAlign? = nil

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    var effectiveIconSize: Double { iconSize ?? 46 }
    var hAlign: WidgetContentHAlign { contentHAlign ?? .leading }
    var vAlign: WidgetContentVAlign { contentVAlign ?? .top }

    /// 内容区在模块内的对齐（九宫格 → SwiftUI Alignment）
    var contentAlignment: Alignment {
        let h: HorizontalAlignment
        switch hAlign {
        case .leading: h = .leading
        case .center: h = .center
        case .trailing: h = .trailing
        }
        let v: VerticalAlignment
        switch vAlign {
        case .top: v = .top
        case .middle: v = .center
        case .bottom: v = .bottom
        }
        return Alignment(horizontal: h, vertical: v)
    }
}

/// 可调玻璃的桌面表面（0.3.39：能换的玻璃面全换自研；
/// 默认与复位目标为结构体默认值，预设已全删）
enum GlassSurface: String, Codable, CaseIterable {
    case dock
    case folder
    case pill
    case editPanel
    case menu

    var title: String {
        switch self {
        case .dock: return "Dock"
        case .folder: return "文件夹"
        case .pill: return "搜索胶囊"
        case .editPanel: return "编辑面板"
        case .menu: return "弹窗"
        }
    }

    /// 该表面的默认组（复位目标）：结构体默认值
    var defaultParams: WidgetGlassParams { WidgetGlassParams() }

    /// 参数码标识
    var exportID: String { rawValue }
}

struct WidgetPersistedState: Codable {
    var modules: [WidgetModule] = []
    var params: WidgetGlassParams = WidgetGlassParams()
    /// Dock 玻璃参数（尺寸圆角不走参数，走 HomeLayout 实测表）
    var dockParams: WidgetGlassParams = WidgetGlassParams()
    /// 各表面玻璃参数（0.3.39）；旧数据缺键时取复位基准
    var surfaceParams: [String: WidgetGlassParams] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modules = try c.decodeIfPresent([WidgetModule].self, forKey: .modules) ?? []
        params = try c.decodeIfPresent(WidgetGlassParams.self, forKey: .params) ?? WidgetGlassParams()
        dockParams = try c.decodeIfPresent(WidgetGlassParams.self, forKey: .dockParams) ?? WidgetGlassParams()
        surfaceParams = try c.decodeIfPresent([String: WidgetGlassParams].self, forKey: .surfaceParams) ?? [:]
    }
}

/// 拖动/拉伸中的实时矩形盒：不走 @Published，渲染器 draw 时直接读，
/// 避免手势每帧触发 SwiftUI 全量更新与写盘（GlassLab 同款）。
final class WidgetLiveRectBox: @unchecked Sendable {
    private let lock = NSLock()
    private var rects: [UUID: CGRect] = [:]

    func set(_ rect: CGRect?, for id: UUID) {
        lock.lock(); rects[id] = rect; lock.unlock()
    }

    func snapshot() -> [UUID: CGRect] {
        lock.lock(); defer { lock.unlock() }
        return rects
    }

    /// 已提交的模块矩形与盒中一致时清掉盒中条目（提交后渲染器同步时调用）
    func clearMatching(modules: [WidgetModule]) {
        lock.lock()
        for m in modules where rects[m.id] == m.rect { rects[m.id] = nil }
        lock.unlock()
    }
}

// MARK: - 网格几何（2×2 / 4×2 占位与吸附线）

enum WidgetGrid {
    /// 某格的占位矩形（图标格含名称区的整格）：以槽位中心为格心，
    /// 格宽/高取 pitch，2×2 / 4×2 尺寸由跨格并集内缩 4pt 边距。
    static func cellRect(col: Int, row: Int, layout: HomeLayout) -> CGRect {
        let center = layout.slotCenter(page: 0, slot: row * DesktopMetrics.columns + col)
        return CGRect(x: center.x - layout.pitch.width / 2,
                      y: center.y - layout.pitch.height / 2,
                      width: layout.pitch.width,
                      height: layout.pitch.height)
    }

    /// 网格档位在 (col,row) 处的模块矩形（跨格并集，内缩 4pt）
    static func moduleRect(kind: WidgetSizeKind, col: Int, row: Int, layout: HomeLayout) -> CGRect {
        let first = cellRect(col: col, row: row, layout: layout)
        let last = cellRect(col: col + kind.columns - 1, row: row + kind.rows - 1, layout: layout)
        return CGRect(x: first.minX + 4, y: first.minY + 4,
                      width: last.maxX - first.minX - 8,
                      height: last.maxY - first.minY - 8)
    }

    /// 吸附竖线：全部列格边 + 模块边距线
    static func verticalLines(layout: HomeLayout) -> [Double] {
        (0...DesktopMetrics.columns).map { col in
            let c = layout.slotCenter(page: 0, slot: min(col, DesktopMetrics.columns - 1))
            return c.x - layout.pitch.width / 2 + Double(col) * layout.pitch.width
        }
    }

    /// 吸附横线：全部行格边
    static func horizontalLines(layout: HomeLayout) -> [Double] {
        (0...DesktopMetrics.rows).map { row in
            let c = layout.slotCenter(page: 0, slot: min(row, DesktopMetrics.rows - 1) * DesktopMetrics.columns)
            return c.y - layout.pitch.height / 2 + Double(row) * layout.pitch.height
        }
    }
}

// MARK: - 拖动吸附（网格线 + 其它模块 + 屏幕中心）

enum WidgetSnapEngine {
    struct Result {
        var rect: CGRect
        var vertical: [Double] = []
        var horizontal: [Double] = []
    }

    static func snap(rect: CGRect, others: [CGRect], gridV: [Double], gridH: [Double],
                     screen: CGSize, threshold: Double = 6) -> Result {
        var r = rect
        var result = Result(rect: rect)
        let xTargets = gridV + others.flatMap { [Double($0.minX), Double($0.midX), Double($0.maxX)] } + [Double(screen.width) / 2]
        if let (delta, guide) = bestDelta(anchors: [Double(r.minX), Double(r.midX), Double(r.maxX)], targets: xTargets, threshold: threshold) {
            r.origin.x = CGFloat(Double(r.origin.x) + delta)
            result.vertical = [guide]
        }
        let yTargets = gridH + others.flatMap { [Double($0.minY), Double($0.midY), Double($0.maxY)] } + [Double(screen.height) / 2]
        if let (delta, guide) = bestDelta(anchors: [Double(r.minY), Double(r.midY), Double(r.maxY)], targets: yTargets, threshold: threshold) {
            r.origin.y = CGFloat(Double(r.origin.y) + delta)
            result.horizontal = [guide]
        }
        result.rect = r
        return result
    }

    /// 找最小吸附位移（任一锚点落到任一目标线，距离 ≤ 阈值）
    private static func bestDelta(anchors: [Double], targets: [Double], threshold: Double) -> (Double, Double)? {
        var best: (delta: Double, guide: Double)? = nil
        for a in anchors {
            for t in targets {
                let d = t - a
                if abs(d) <= threshold, best == nil || abs(d) < abs(best!.delta) {
                    best = (d, t)
                }
            }
        }
        return best
    }
}

// MARK: - 全局状态

@MainActor
final class WidgetStore: ObservableObject {
    @Published var modules: [WidgetModule] = []
    /// 全局参数模板（新模块与旧数据回退用；0.3.39 默认微调·小组件）
    @Published var params: WidgetGlassParams = WidgetGlassParams()
    /// Dock 玻璃参数（编辑器可调；尺寸圆角不动；默认微调·Dock）
    @Published var dockParams: WidgetGlassParams = WidgetGlassParams()
    /// 各表面玻璃参数（文件夹/搜索胶囊/编辑面板/弹窗）
    @Published var surfaceParams: [GlassSurface: WidgetGlassParams] = [:]
    @Published var selectedID: UUID? = nil
    /// Dock 是否被选中调参（与模块选中互斥）
    @Published var dockSelected = false
    /// 被选中调参的表面（与模块/Dock 选中互斥）
    @Published var selectedSurface: GlassSurface? = nil

    func params(for surface: GlassSurface) -> WidgetGlassParams {
        if surface == .dock { return dockParams }
        return surfaceParams[surface] ?? surface.defaultParams
    }

    func setParams(_ p: WidgetGlassParams, for surface: GlassSurface) {
        if surface == .dock {
            dockParams = p
        } else {
            surfaceParams[surface] = p
        }
        save()
    }

    func selectSurface(_ surface: GlassSurface) {
        selectedSurface = surface
        selectedID = nil
        dockSelected = surface == .dock
    }
    /// 拖动吸附辅助线（页面坐标）：竖线 x 列表 / 横线 y 列表，拖动结束清空
    @Published var snapVerticalGuides: [Double] = []
    @Published var snapHorizontalGuides: [Double] = []
    /// 每模块的壁纸平均亮度（0...1），字色迟滞判定用
    @Published var moduleLuminance: [UUID: Double] = [:]
    /// 字色迟滞状态：true=深字，false=浅字
    private var darkTextState: [UUID: Bool] = [:]
    /// 拖动/拉伸实时矩形（非发布通道，渲染器直读）
    nonisolated let liveRectBox = WidgetLiveRectBox()
    /// 实时矩形变化回调：渲染器挂 setNeedsDisplay，与手势同帧重绘
    nonisolated(unsafe) var onLiveRectChange: (() -> Void)?

    private var saveTask: Task<Void, Never>?

    init() { load() }

    var maxPage: Int { modules.map(\.page).max() ?? -1 }

    func modules(onPage page: Int) -> [WidgetModule] {
        modules.filter { $0.page == page }
    }

    // MARK: 参数

    /// 模块生效参数：独立快照优先，旧数据回退全局模板
    func effectiveParams(for module: WidgetModule) -> WidgetGlassParams {
        module.params ?? params
    }

    /// 写模块参数（物化独立快照），不影响其它模块
    func setParams(_ p: WidgetGlassParams, forModuleID id: UUID) {
        guard var m = module(with: id) else { return }
        m.params = p
        updateModule(m)
    }

    /// 把一组参数应用到全部模块（每模块各存一份快照）
    func applyParamsToAll(_ p: WidgetGlassParams) {
        modules = modules.map { var m = $0; m.params = p; return m }
        save()
    }

    func textColor(for module: WidgetModule, item: WidgetItem, scheme: ColorScheme) -> Color {
        if item.colorMode == .custom, let hex = item.colorHex {
            return Color(widgetHex: hex)
        }
        let p = effectiveParams(for: module)
        let lum = moduleLuminance[module.id] ?? (scheme == .dark ? 0.1 : 0.9)
        var dark = darkTextState[module.id] ?? (lum > p.hiThresh)
        if lum > p.hiThresh { dark = true }
        else if lum < p.loThresh { dark = false }
        darkTextState[module.id] = dark
        return dark ? Color.black : Color.white
    }

    func haloColor(for module: WidgetModule, item: WidgetItem, scheme: ColorScheme) -> Color {
        // 深字配白光晕、浅字配黑光晕，强度由该模块 halo 参数控制
        let p = effectiveParams(for: module)
        let c = textColor(for: module, item: item, scheme: scheme)
        return c == .black ? Color.white.opacity(p.halo * 0.9) : Color.black.opacity(p.halo)
    }

    // MARK: 模块操作

    /// 添加小组件：按网格档位落到该页第一个不重叠的网格位
    func addModule(kind: WidgetSizeKind, page: Int, layout: HomeLayout) {
        let existing = modules(onPage: page).map(\.rect)
        var placed: CGRect? = nil
        outer: for row in 0...(DesktopMetrics.rows - kind.rows) {
            for col in 0...(DesktopMetrics.columns - kind.columns) {
                let r = WidgetGrid.moduleRect(kind: kind, col: col, row: row, layout: layout)
                if !existing.contains(where: { $0.intersects(r.insetBy(dx: 2, dy: 2)) }) {
                    placed = r
                    break outer
                }
            }
        }
        let rect = placed ?? WidgetGrid.moduleRect(kind: kind, col: 0, row: 0, layout: layout)
        var m = WidgetModule(page: page, x: rect.minX, y: rect.minY,
                             w: rect.width, h: rect.height, cornerRadius: 24, sizeKind: kind)
        m.params = params
        modules.append(m)
        selectModule(m.id)
        MimicDragLog.write("widget add kind=\(kind.rawValue) page=\(page) rect=\(rect)")
        save()
    }

    /// 复制模块：同尺寸/同内容/同参数快照，偏移 24pt 防重叠（贴边时反向偏移），选中复制件
    func duplicateModule(_ id: UUID, screenSize: CGSize) {
        guard let idx = modules.firstIndex(where: { $0.id == id }) else { return }
        let src = modules[idx]
        var copy = src
        copy.id = UUID()
        copy.items = src.items.map { var it = $0; it.id = UUID(); return it }
        copy.params = effectiveParams(for: src)
        let dx: Double = src.x + 24 + src.w <= Double(screenSize.width) ? 24 : -24
        let dy: Double = src.y + 24 + src.h <= Double(screenSize.height) ? 24 : -24
        copy.x = min(max(0, src.x + dx), max(0, Double(screenSize.width) - src.w))
        copy.y = min(max(0, src.y + dy), max(0, Double(screenSize.height) - src.h))
        modules.insert(copy, at: idx + 1)
        selectModule(copy.id)
        save()
    }

    /// 清空全部模块（调用方负责二次确认）
    func clearAllModules() {
        modules = []
        selectedID = nil
        snapVerticalGuides = []
        snapHorizontalGuides = []
        save()
    }

    /// 拖动吸附辅助线更新（值不变时不发布，避免无谓重渲染）
    func setSnapGuides(vertical: [Double], horizontal: [Double]) {
        if snapVerticalGuides != vertical { snapVerticalGuides = vertical }
        if snapHorizontalGuides != horizontal { snapHorizontalGuides = horizontal }
    }

    func clearSnapGuides() {
        setSnapGuides(vertical: [], horizontal: [])
    }

    func updateModule(_ m: WidgetModule) {
        guard let i = modules.firstIndex(where: { $0.id == m.id }) else { return }
        modules[i] = m
        save()
    }

    /// 拖动/拉伸中更新实时矩形：只写盒并通知渲染器同帧重绘，不发布、不写盘
    func setLiveRect(_ rect: CGRect?, for id: UUID) {
        liveRectBox.set(rect, for: id)
        onLiveRectChange?()
    }

    func deleteModule(_ id: UUID) {
        modules.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
        save()
    }

    func module(with id: UUID) -> WidgetModule? {
        modules.first { $0.id == id }
    }

    func effectiveRadius(_ m: WidgetModule) -> Double {
        let p = effectiveParams(for: m)
        return p.radiusOverride ? p.radiusValue : m.cornerRadius
    }

    /// 模块在列表中的序号（1 起，参数标签/导出标识用）
    func moduleIndex(_ id: UUID) -> Int? {
        modules.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    // MARK: 选中（模块与 Dock 互斥）

    func selectModule(_ id: UUID?) {
        selectedID = id
        if id != nil {
            dockSelected = false
            selectedSurface = nil
        }
    }

    func selectDock() {
        dockSelected = true
        selectedID = nil
        selectedSurface = .dock
    }

    func clearSelection() {
        selectedID = nil
        dockSelected = false
        selectedSurface = nil
        clearSnapGuides()
    }

    /// 窗口尺寸变化时把模块钳制回窗口内（分屏/小窗适配）
    func clampToScreen(_ size: CGSize) {
        var changed = false
        modules = modules.map { m in
            var m = m
            let nx = min(max(0, m.x), max(0, Double(size.width) - m.w))
            let ny = min(max(0, m.y), max(0, Double(size.height) - m.h))
            if nx != m.x || ny != m.y { changed = true }
            m.x = nx; m.y = ny
            return m
        }
        if changed { save() }
    }

    // MARK: 持久化

    private var stateURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mimic-widgets.json")
    }

    func save() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled else { return }
            var snapshot = WidgetPersistedState()
            snapshot.modules = self.modules
            snapshot.params = self.params
            snapshot.dockParams = self.dockParams
            snapshot.surfaceParams = Dictionary(uniqueKeysWithValues: self.surfaceParams.map { ($0.key.rawValue, $0.value) })
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: self.stateURL, options: .atomic)
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(WidgetPersistedState.self, from: data) else { return }
        modules = decoded.modules
        params = decoded.params
        dockParams = decoded.dockParams
        surfaceParams = Dictionary(uniqueKeysWithValues: decoded.surfaceParams.compactMap { k, v in
            GlassSurface(rawValue: k).map { ($0, v) }
        })
        // 0.3.45 迁移：命中旧预设签名的存档切到复位基准
        // （旧预设已全删；用户手调过的参数不命中，原样保留，
        // v2 新键已在解码时取复位基准）
        var migrated = false
        if params.isLegacyPreset { params = WidgetGlassParams(); migrated = true }
        if dockParams.isLegacyPreset { dockParams = WidgetGlassParams(); migrated = true }
        for surface in GlassSurface.allCases {
            if let sp = surfaceParams[surface], sp.isLegacyPreset {
                surfaceParams[surface] = WidgetGlassParams(); migrated = true
            }
        }
        modules = modules.map { m in
            var m = m
            if let mp = m.params, mp.isLegacyPreset { m.params = WidgetGlassParams(); migrated = true }
            return m
        }
        if migrated { save() }
    }
}
