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

struct ModuleItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var kind: ItemKind
    var iconName: String? = nil
    var text: String? = nil
    var fontSize: Double = 17
    var colorMode: TextColorMode = .auto
    var colorHex: String? = nil
}

struct GlassModule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var x: Double = 40
    var y: Double = 160
    var w: Double = 200
    var h: Double = 150
    var cornerRadius: Double = 24
    var items: [ModuleItem] = []

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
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

    func textColor(for module: GlassModule, item: ModuleItem, scheme: ColorScheme) -> Color {
        if item.colorMode == .custom, let hex = item.colorHex {
            return Color(hex: hex)
        }
        let lum = moduleLuminance[module.id] ?? (scheme == .dark ? 0.1 : 0.9)
        var dark = darkTextState[module.id] ?? (lum > params.hiThresh)
        if lum > params.hiThresh { dark = true }
        else if lum < params.loThresh { dark = false }
        darkTextState[module.id] = dark
        return dark ? Color.black : Color.white
    }

    func haloColor(for module: GlassModule, item: ModuleItem, scheme: ColorScheme) -> Color {
        // 深字配白光晕、浅字配黑光晕，强度由 halo 参数控制
        let c = textColor(for: module, item: item, scheme: scheme)
        return c == .black ? Color.white.opacity(params.halo * 0.9) : Color.black.opacity(params.halo)
    }

    // MARK: 模块操作

    func addModule(screenSize: CGSize) {
        let w: Double = 200, h: Double = 150
        let x = max(12, (screenSize.width - w) / 2)
        let y = max(120, (screenSize.height - h) / 3)
        let m = GlassModule(x: x, y: y, w: w, h: h, cornerRadius: 24)
        modules.append(m)
        selectedID = m.id
        save()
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
        params.radiusOverride ? params.radiusValue : m.cornerRadius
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
