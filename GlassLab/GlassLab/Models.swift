import SwiftUI

// MARK: - 数据模型

enum ItemKind: String, Codable {
    case icon
    case text
}

enum TextColorMode: String, Codable {
    case auto   // 跟随壁纸亮度（双阈值迟滞）
    case custom
}

/// 模块内内容横向对齐
enum ContentHAlign: String, Codable, CaseIterable {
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
enum ContentVAlign: String, Codable, CaseIterable {
    case top, middle, bottom
    var title: String {
        switch self {
        case .top: return "上"
        case .middle: return "中"
        case .bottom: return "下"
        }
    }
}

struct ModuleItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var kind: ItemKind
    var iconName: String? = nil
    var text: String? = nil
    var fontSize: Double = 17
    var colorMode: TextColorMode = .auto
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

struct GlassModule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var x: Double = 40
    var y: Double = 160
    var w: Double = 200
    var h: Double = 150
    var cornerRadius: Double = 24
    var items: [ModuleItem] = []
    /// 本模块独立玻璃参数快照；nil 表示旧数据，运行时回退全局模板，首次调参时物化
    var params: GlassParams? = nil
    /// 图标边长（pt）；nil 用默认 46
    var iconSize: Double? = nil
    /// 内容九宫格对齐；nil 用默认左上
    var contentHAlign: ContentHAlign? = nil
    var contentVAlign: ContentVAlign? = nil

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    var effectiveIconSize: Double { iconSize ?? 46 }
    var hAlign: ContentHAlign { contentHAlign ?? .leading }
    var vAlign: ContentVAlign { contentVAlign ?? .top }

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

enum WallpaperKind: String, Codable {
    case system  // 跟随系统深浅：浅白深黑
    case image
    case video
}

struct PersistedState: Codable {
    var modules: [GlassModule] = []
    var params: GlassParams = GlassParams()
    var wallpaperKind: WallpaperKind = .system
    /// 坐标系版本：0=安全区坐标（1.0.0），1=全屏坐标（1.0.1 起，与玻璃着色器一致）
    var coordVersion: Int = 0
}

/// 拖动/拉伸中的实时矩形盒：不走 @Published，渲染器 draw 时直接读，
/// 避免手势每帧触发 SwiftUI 全量更新与写盘（抖动根源之一）。
final class LiveRectBox: @unchecked Sendable {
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
    func clearMatching(modules: [GlassModule]) {
        lock.lock()
        for m in modules where rects[m.id] == m.rect { rects[m.id] = nil }
        lock.unlock()
    }
}

let presetIcons: [(asset: String, name: String)] = [
    ("wechat", "微信"), ("qq", "QQ"), ("alipay", "支付宝"), ("douyin", "抖音"),
    ("taobao", "淘宝"), ("jd", "京东"), ("pinduoduo", "拼多多"), ("weibo", "微博"),
    ("red", "小红书"), ("bilibili", "B站"), ("kuaishou", "快手"), ("meituan", "美团"),
    ("amap", "高德地图"), ("netease", "网易云音乐"), ("zhihu", "知乎"),
]

// MARK: - 全局状态

@MainActor
final class AppState: ObservableObject {
    @Published var modules: [GlassModule] = []
    @Published var params: GlassParams = GlassParams()
    @Published var wallpaperKind: WallpaperKind = .system
    @Published var selectedID: UUID? = nil
    /// 拖动吸附辅助线（全屏坐标）：竖线 x 列表 / 横线 y 列表，拖动结束清空
    @Published var snapVerticalGuides: [Double] = []
    @Published var snapHorizontalGuides: [Double] = []
    /// 每模块的壁纸平均亮度（0...1），字色迟滞判定用
    @Published var moduleLuminance: [UUID: Double] = [:]
    /// 字色迟滞状态：true=深字，false=浅字
    private var darkTextState: [UUID: Bool] = [:]
    /// 壁纸版本计数：变化时渲染器重载纹理
    @Published var wallpaperVersion: Int = 0
    /// 拖动/拉伸实时矩形（非发布通道，渲染器直读）
    nonisolated let liveRectBox = LiveRectBox()
    /// 实时矩形变化回调：渲染器挂 setNeedsDisplay，与手势同帧重绘（仅主线程读写）
    nonisolated(unsafe) var onLiveRectChange: (() -> Void)?
    /// 持久化坐标系版本（见 PersistedState.coordVersion）
    private var coordVersion: Int = 1
    /// 旧坐标系数据待迁移（ContentView 拿到安全区后调用 migrateCoordinates）
    private(set) var needsCoordMigration = false

    private var saveTask: Task<Void, Never>?

    init() {
        load()
        if modules.isEmpty {
            var demo = GlassModule(x: 24, y: 150, w: 220, h: 170, cornerRadius: 28)
            demo.items = [
                ModuleItem(kind: .icon, iconName: "wechat"),
                ModuleItem(kind: .icon, iconName: "alipay"),
                ModuleItem(kind: .icon, iconName: "douyin"),
                ModuleItem(kind: .icon, iconName: "taobao"),
                ModuleItem(kind: .text, text: "液态玻璃实验室", fontSize: 20),
                ModuleItem(kind: .text, text: "拖我、拉我、调我", fontSize: 14),
            ]
            modules = [demo]
        }
    }

    // MARK: 字色迟滞（Atrium：L>上阈值深字、L<下阈值浅字、中间保持）

    /// 模块生效参数：独立快照优先，旧数据回退全局模板
    func effectiveParams(for module: GlassModule) -> GlassParams {
        module.params ?? params
    }

    /// 写模块参数（物化独立快照），不影响其它模块
    func setParams(_ p: GlassParams, forModuleID id: UUID) {
        guard var m = module(with: id) else { return }
        m.params = p
        updateModule(m)
    }

    /// 把一组参数应用到全部模块（每模块各存一份快照）
    func applyParamsToAll(_ p: GlassParams) {
        modules = modules.map { var m = $0; m.params = p; return m }
        save()
    }

    func textColor(for module: GlassModule, item: ModuleItem, scheme: ColorScheme) -> Color {
        if item.colorMode == .custom, let hex = item.colorHex {
            return Color(hex: hex)
        }
        let p = effectiveParams(for: module)
        let lum = moduleLuminance[module.id] ?? (scheme == .dark ? 0.1 : 0.9)
        var dark = darkTextState[module.id] ?? (lum > p.hiThresh)
        if lum > p.hiThresh { dark = true }
        else if lum < p.loThresh { dark = false }
        darkTextState[module.id] = dark
        return dark ? Color.black : Color.white
    }

    func haloColor(for module: GlassModule, item: ModuleItem, scheme: ColorScheme) -> Color {
        // 深字配白光晕、浅字配黑光晕，强度由该模块 halo 参数控制
        let p = effectiveParams(for: module)
        let c = textColor(for: module, item: item, scheme: scheme)
        return c == .black ? Color.white.opacity(p.halo * 0.9) : Color.black.opacity(p.halo)
    }

    // MARK: 模块操作

    func addModule(screenSize: CGSize) {
        let w: Double = 200, h: Double = 150
        let x = max(12, (screenSize.width - w) / 2)
        let y = max(120, (screenSize.height - h) / 3)
        var m = GlassModule(x: x, y: y, w: w, h: h, cornerRadius: 24)
        m.params = params
        modules.append(m)
        selectedID = m.id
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
        selectedID = copy.id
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

    func updateModule(_ m: GlassModule) {
        guard let i = modules.firstIndex(where: { $0.id == m.id }) else { return }
        modules[i] = m
        save()
    }

    /// 拖动/拉伸中更新实时矩形：只写盒并通知渲染器同帧重绘，不发布、不写盘
    func setLiveRect(_ rect: CGRect?, for id: UUID) {
        liveRectBox.set(rect, for: id)
        onLiveRectChange?()
    }

    /// 1.0.0 安全区坐标 → 全屏坐标：所有模块 y 加上安全区顶高，一次性迁移
    func migrateCoordinates(topInset: Double) {
        guard needsCoordMigration else { return }
        needsCoordMigration = false
        coordVersion = 1
        if topInset > 0 {
            modules = modules.map { var m = $0; m.y += topInset; return m }
        }
        save()
    }

    func deleteModule(_ id: UUID) {
        modules.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
        save()
    }

    func module(with id: UUID) -> GlassModule? {
        modules.first { $0.id == id }
    }

    func effectiveRadius(_ m: GlassModule) -> Double {
        let p = effectiveParams(for: m)
        return p.radiusOverride ? p.radiusValue : m.cornerRadius
    }

    /// 模块在列表中的序号（1 起，参数标签/导出标识用）
    func moduleIndex(_ id: UUID) -> Int? {
        modules.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    // MARK: 持久化

    private var stateURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("glasslab-state.json")
    }

    nonisolated var wallpaperImageURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("wallpaper.jpg")
    }

    nonisolated var wallpaperVideoURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("wallpaper.mp4")
    }

    func save() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled else { return }
            let snapshot = PersistedState(modules: self.modules, params: self.params, wallpaperKind: self.wallpaperKind, coordVersion: self.coordVersion)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: self.stateURL, options: .atomic)
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        modules = decoded.modules
        params = decoded.params
        wallpaperKind = decoded.wallpaperKind
        coordVersion = decoded.coordVersion
        needsCoordMigration = decoded.coordVersion < 1
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    var hexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
