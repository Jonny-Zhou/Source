import Foundation
import SwiftUI

// MARK: - 小组件玻璃参数（0.3.38 超级编辑器）
//
// 从 GlassLab（玻璃实验室）原样移植：参数组、预设、参数码
// 导出/导入与 GlassLab 完全同构，参数码可在两边互导。
// 默认参数为 Jonny 2026-12-21 在 GlassLab 调定的一组
// （S 仓 GlassLab/params/jonny-20261221.json）：边缘折射、
// 无磨砂、无染色、强边缘光、高镜面增益。复位键回到这组。

/// 折射模式：径向弯曲（卡片向中心拉）、边缘折射（斜面带内沿法线折）、关闭（只磨砂染色）
enum WidgetRefractionMode: Int, Codable, CaseIterable {
    case radial = 0
    case edge = 1
    case off = 2

    var title: String {
        switch self {
        case .radial: return "径向弯曲"
        case .edge: return "边缘折射"
        case .off: return "关闭"
        }
    }
}

/// 玻璃全部可调参数（与 GlassLab GlassParams 同构，JSON 互通）。
struct WidgetGlassParams: Codable, Equatable {
    /// 折射模式（径向弯曲/边缘折射/关闭）
    var refractionMode: WidgetRefractionMode = .edge
    /// 弯曲量（边缘向中心拉力，0...0.6）
    var bend: Double = 0.5923280239105224
    /// 弯曲衰减指数（越大越贴边）
    var decay: Double = 24
    /// 磨砂（mip 层级，0=清晰）
    var frost: Double = 0
    /// 饱和度
    var saturation: Double = 1.1838624477386475
    /// 染色覆盖（浅色混白、深色混深灰）
    var tint: Double = 0
    /// 边缘光线强度
    var rim: Double = 0.8330688178539276
    /// 内阴影强度
    var innerShadow: Double = 0.44197532534599304
    /// 顶部反射强度
    var topRefl: Double = 0.2512345612049103
    /// 底部暖焦散强度
    var caustic: Double = 0
    /// 色散强度（通道错位倍率）
    var dispersion: Double = 0.4336860477924347
    /// 环境镜面反射增益
    var mirrorGain: Double = 2.1550265550613403
    /// 镜面反射取景距离（×模块高）
    var mirrorReach: Double = 0
    /// 菲涅尔边缘增亮
    var fresnel: Double = 0.28929403424263
    /// 投影强度
    var shadow: Double = 0.1470899552106857
    /// 斜面带宽（pt，内阴影/边缘带基准）
    var bevel: Double = 4
    /// 字色迟滞上阈值（亮度高于此用深字）
    var hiThresh: Double = 0.47001764476299285
    /// 字色迟滞下阈值（亮度低于此用浅字）
    var loThresh: Double = 0.428881299495697
    /// 文字光晕强度
    var halo: Double = 0.9342297911643982
    /// 本模块圆角覆盖开关（Dock 不用：圆角走 iOS 实测表）
    var radiusOverride: Bool = false
    /// 本模块圆角覆盖值（pt）
    var radiusValue: Double = 24
    /// 填充颜色（玻璃本体色，独立填充层；透明度为 0 时不生效）
    var fillColorHex: String = "#FFFFFF"
    /// 填充透明度（0=不填充，1=纯色玻璃）
    var fillOpacity: Double = 0

    // MARK: 预设

    /// Jonny 调定组（原参数组，保留为预设「Jonny」；0.3.39 起
    /// 默认改走深研 §9.4 微调表，复位目标按目标面取微调组）
    static var jonny: WidgetGlassParams { WidgetGlassParams() }

    // MARK: 深研 §9.4 微调组（0.3.39 默认）
    //
    // 按表面尺寸分档：Dock bevel 14/bend 0.32、小组件
    // bevel 20/bend 0.25、大卡 bevel 26/bend 0.21；曲线
    // p=2（着色器）；dispersion 0.05；rim 三档
    // 0.55/0.50/0.45；frost 0.5–1.2。源：
    // mimic-glass-params-tuned-20261221.json。

    /// Dock 微调组
    static var tunedDock: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .edge
        p.bend = 0.32; p.decay = 24; p.frost = 0.5; p.saturation = 1.12; p.tint = 0
        p.rim = 0.55; p.innerShadow = 0.22; p.topRefl = 0.25; p.caustic = 0
        p.dispersion = 0.05; p.mirrorGain = 1.0; p.mirrorReach = 0.55; p.fresnel = 0.25; p.shadow = 0.15
        p.bevel = 14; p.hiThresh = 0.52; p.loThresh = 0.42; p.halo = 0.9342297911643982
        p.radiusOverride = false; p.radiusValue = 41
        return p
    }

    /// 小组件微调组（新模块默认）
    static var tunedWidget: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .edge
        p.bend = 0.25; p.decay = 24; p.frost = 0.8; p.saturation = 1.12; p.tint = 0.04
        p.rim = 0.50; p.innerShadow = 0.20; p.topRefl = 0.25; p.caustic = 0
        p.dispersion = 0.05; p.mirrorGain = 0.9; p.mirrorReach = 0.55; p.fresnel = 0.25; p.shadow = 0.15
        p.bevel = 20; p.hiThresh = 0.52; p.loThresh = 0.42; p.halo = 0.9342297911643982
        p.radiusOverride = false; p.radiusValue = 24
        return p
    }

    /// 大卡微调组（文件夹面板/弹窗/搜索卡默认）
    static var tunedCard: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .edge
        p.bend = 0.21; p.decay = 24; p.frost = 1.2; p.saturation = 1.10; p.tint = 0.08
        p.rim = 0.45; p.innerShadow = 0.18; p.topRefl = 0.22; p.caustic = 0
        p.dispersion = 0.04; p.mirrorGain = 0.8; p.mirrorReach = 0.55; p.fresnel = 0.22; p.shadow = 0.18
        p.bevel = 26; p.hiThresh = 0.52; p.loThresh = 0.42; p.halo = 0.9342297911643982
        p.radiusOverride = false; p.radiusValue = 28
        return p
    }

    /// 推荐起步：卡片配方（径向弯曲+磨砂+饱和1.2+染色0.4）
    static var card: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .radial
        p.bend = 0.22; p.decay = 12; p.frost = 1.2; p.saturation = 1.2; p.tint = 0.4
        p.rim = 0.25; p.innerShadow = 0.2; p.topRefl = 0.1; p.caustic = 0.04
        p.dispersion = 0.4; p.mirrorGain = 0.8; p.mirrorReach = 0.55; p.fresnel = 0.15; p.shadow = 0.25
        p.bevel = 24; p.hiThresh = 0.50; p.loThresh = 0.42; p.halo = 0.35
        return p
    }

    static var control: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .edge
        p.bend = 0.3; p.decay = 8; p.frost = 0.6; p.saturation = 1.15; p.tint = 0.25
        p.rim = 0.55; p.innerShadow = 0.35; p.topRefl = 0.3; p.caustic = 0.08
        p.dispersion = 0.5; p.mirrorGain = 1.8; p.mirrorReach = 0.55; p.fresnel = 0.3; p.shadow = 0.2
        p.bevel = 24; p.hiThresh = 0.50; p.loThresh = 0.42; p.halo = 0.35
        return p
    }

    static var liquid: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .edge
        p.bend = 0.35; p.decay = 6; p.frost = 0.3; p.saturation = 1.25; p.tint = 0.12
        p.rim = 0.8; p.innerShadow = 0.3; p.topRefl = 0.35; p.caustic = 0.1
        p.dispersion = 0.7; p.mirrorGain = 2.2; p.mirrorReach = 0.55; p.fresnel = 0.45; p.shadow = 0.2
        p.bevel = 24; p.hiThresh = 0.50; p.loThresh = 0.42; p.halo = 0.35
        return p
    }

    static var frosted: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .radial
        p.bend = 0.06; p.decay = 12; p.frost = 2.6; p.saturation = 1.1; p.tint = 0.5
        p.rim = 0.2; p.innerShadow = 0.15; p.topRefl = 0.08; p.caustic = 0.03
        p.dispersion = 0.15; p.mirrorGain = 0.4; p.mirrorReach = 0.55; p.fresnel = 0.1; p.shadow = 0.25
        p.bevel = 24; p.hiThresh = 0.50; p.loThresh = 0.42; p.halo = 0.35
        return p
    }

    /// 纯透：不磨砂、极淡染色，只留边缘光与轻折射，壁纸细节全透
    static var clear: WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .radial
        p.bend = 0.15; p.decay = 12; p.frost = 0; p.saturation = 1.1; p.tint = 0.05
        p.rim = 0.5; p.innerShadow = 0.2; p.topRefl = 0.25; p.caustic = 0.05
        p.dispersion = 0.3; p.mirrorGain = 1.2; p.mirrorReach = 0.55; p.fresnel = 0.3; p.shadow = 0.2
        p.bevel = 24; p.hiThresh = 0.50; p.loThresh = 0.42; p.halo = 0.35
        return p
    }

    // MARK: 兼容旧版 JSON（缺新键时用 Jonny 默认组）

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = WidgetGlassParams()
        refractionMode = try c.decodeIfPresent(WidgetRefractionMode.self, forKey: .refractionMode) ?? d.refractionMode
        bend = try c.decodeIfPresent(Double.self, forKey: .bend) ?? d.bend
        decay = try c.decodeIfPresent(Double.self, forKey: .decay) ?? d.decay
        frost = try c.decodeIfPresent(Double.self, forKey: .frost) ?? d.frost
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? d.saturation
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? d.tint
        rim = try c.decodeIfPresent(Double.self, forKey: .rim) ?? d.rim
        innerShadow = try c.decodeIfPresent(Double.self, forKey: .innerShadow) ?? d.innerShadow
        topRefl = try c.decodeIfPresent(Double.self, forKey: .topRefl) ?? d.topRefl
        caustic = try c.decodeIfPresent(Double.self, forKey: .caustic) ?? d.caustic
        dispersion = try c.decodeIfPresent(Double.self, forKey: .dispersion) ?? d.dispersion
        mirrorGain = try c.decodeIfPresent(Double.self, forKey: .mirrorGain) ?? d.mirrorGain
        mirrorReach = try c.decodeIfPresent(Double.self, forKey: .mirrorReach) ?? d.mirrorReach
        fresnel = try c.decodeIfPresent(Double.self, forKey: .fresnel) ?? d.fresnel
        shadow = try c.decodeIfPresent(Double.self, forKey: .shadow) ?? d.shadow
        bevel = try c.decodeIfPresent(Double.self, forKey: .bevel) ?? d.bevel
        hiThresh = try c.decodeIfPresent(Double.self, forKey: .hiThresh) ?? d.hiThresh
        loThresh = try c.decodeIfPresent(Double.self, forKey: .loThresh) ?? d.loThresh
        halo = try c.decodeIfPresent(Double.self, forKey: .halo) ?? d.halo
        radiusOverride = try c.decodeIfPresent(Bool.self, forKey: .radiusOverride) ?? d.radiusOverride
        radiusValue = try c.decodeIfPresent(Double.self, forKey: .radiusValue) ?? d.radiusValue
        fillColorHex = try c.decodeIfPresent(String.self, forKey: .fillColorHex) ?? d.fillColorHex
        fillOpacity = try c.decodeIfPresent(Double.self, forKey: .fillOpacity) ?? d.fillOpacity
    }

    // MARK: 预设识别（参数标签用）

    /// 与预设完全一致时返回预设名，否则「自定义」
    var presetName: String {
        if self == .tunedDock { return "微调·Dock" }
        if self == .tunedWidget { return "微调·小组件" }
        if self == .tunedCard { return "微调·大卡" }
        if self == .jonny { return "Jonny" }
        if self == .liquid { return "液态" }
        if self == .frosted { return "磨砂" }
        if self == .clear { return "纯透" }
        if self == .control { return "控件" }
        if self == .card { return "卡片" }
        return "自定义"
    }

    /// 关键参数一行摘要（选中标签用）
    var keySummary: String {
        String(format: "%@ 弯曲%.2f 磨砂%.1f 染色%.2f", refractionMode.title, bend, frost, tint)
    }

    // MARK: JSON 导出/导入

    func exportJSON() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    static func fromJSON(_ text: String) -> WidgetGlassParams? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WidgetGlassParams.self, from: data)
    }
}

/// 带模块标识的参数导出包：导出 JSON 与参数码都用它，导入时按 moduleID 对号入座。
/// moduleID 为 "dock" 时指 Dock。参数码格式与 GlassLab 一致（GL1.），两边互导。
struct WidgetParamsExport: Codable {
    var moduleID: String
    var moduleIndex: Int
    var preset: String
    var params: WidgetGlassParams

    /// 一键参数码：短码头 + Base64URL(紧凑 JSON)，整段复制即可发给 Muse
    func exportCode() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(self) else { return exportJSON() }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let short = String(b64.prefix(8))
        let label = moduleID == "dock" ? "Dock" : "模块\(moduleIndex)"
        return "GlassLab参数码 GL1-\(short)（\(label)·\(preset)）\nGL1.\(b64)"
    }

    func exportJSON() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    /// 导入解析：参数码 / 带标识 JSON / 裸参数 JSON 三种都认
    static func decodeImport(_ text: String) -> WidgetParamsExport? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "GL1.") {
            var b64 = String(trimmed[range.upperBound...])
                .components(separatedBy: .whitespacesAndNewlines).first ?? ""
            b64 = b64.replacingOccurrences(of: "-", with: "+")
                     .replacingOccurrences(of: "_", with: "/")
            while b64.count % 4 != 0 { b64 += "=" }
            if let data = Data(base64Encoded: b64),
               let decoded = try? JSONDecoder().decode(WidgetParamsExport.self, from: data) {
                return decoded
            }
        }
        if let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(WidgetParamsExport.self, from: data) {
            return decoded
        }
        if let bare = WidgetGlassParams.fromJSON(trimmed) {
            return WidgetParamsExport(moduleID: "", moduleIndex: 0, preset: bare.presetName, params: bare)
        }
        return nil
    }
}

extension Color {
    /// #RRGGBB 字符串取色（小组件填充色/文字色用；与 Models 的 UInt32 版并存）
    init(widgetHex: String) {
        var s = widgetHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    var widgetHexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
