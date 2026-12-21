import Foundation
import SwiftUI

// MARK: - 小组件玻璃参数（0.3.45 液态玻璃九档）
//
// 与 GlassLab（玻璃实验室）同构：参数组、参数码导出/导入
// 完全互通。着色器已换 v2 模型（iOS 27 真机实测对齐，
// 深研二轮）：内向采样幂曲线折叠、双路磨砂、上下双瓣
// 边缘光、轮廓外侧暗线、染色罩。预设只留液态玻璃
// 1–9 号九档（2026-12-22 定版），旧预设全删：
// 三组投影（1/2/3 无投影、4/5/6 轻投影 0.10、
// 7/8/9 小组件档投影 0.3）× 三档透度
// （1/4/7 透度 100% 最透、2/5/8 透度 50%、
// 3/6/9 透度 0% 最不透）。透度按深度滑杆公式落档：
// 透度 100%→染色罩浅 0.30/深 0.28、锐利路 0.38、
// 宽模糊 4.6；透度 0%→浅 0.52/深 0.41、锐利路
// 0.29、宽模糊 5.2（与 S 仓 LiquidGlass/params
// 九档 JSON 的基准值一致）；50% 取中点。
// 默认与复位目标为液态玻璃9号（色调端实测基准）。

/// 折射模式：径向弯曲（旧，卡片向中心拉）、边缘折射（v2 模型）、关闭（只磨砂染色）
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
/// 默认值即液态玻璃9号（iOS 27 真机实测模型，色调端基准）。
struct WidgetGlassParams: Codable, Equatable {
    /// 折射模式（径向弯曲/边缘折射/关闭）
    var refractionMode: WidgetRefractionMode = .radial
    /// 弯曲量（边缘向中心拉力，0...0.6；v2 边缘模式下仅峰值位移为 0 时推导用）
    var bend: Double = 16.0 / 60.0
    /// 弯曲衰减指数（径向模式用）
    var decay: Double = 12
    /// 磨砂（锐利路 mip 层级，0=清晰）
    var frost: Double = 0
    /// 饱和度
    var saturation: Double = 1.09
    /// 染色覆盖（旧染色，染色罩兜底）
    var tint: Double = 0
    /// 边缘光线强度
    var rim: Double = 0.52
    /// 内阴影强度
    var innerShadow: Double = 0.16
    /// 顶部反射强度
    var topRefl: Double = 0.10
    /// 底部暖焦散强度
    var caustic: Double = 0
    /// 色散强度（iOS 27 实测为零，参数保留）
    var dispersion: Double = 0
    /// 环境镜面反射增益（折叠已给出镜像带，默认关）
    var mirrorGain: Double = 0
    /// 镜面反射取景距离（×模块高）
    var mirrorReach: Double = 0.55
    /// 菲涅尔边缘增亮
    var fresnel: Double = 0.35
    /// 投影强度
    var shadow: Double = 0.30
    /// 折射带宽（pt，v2 斜面带宽）
    var bevel: Double = 30
    /// 字色迟滞上阈值（亮度高于此用深字）
    var hiThresh: Double = 0.52
    /// 字色迟滞下阈值（亮度低于此用浅字）
    var loThresh: Double = 0.42
    /// 文字光晕强度
    var halo: Double = 0.35
    /// 本模块圆角覆盖开关（Dock 不用：圆角走 iOS 实测表）
    var radiusOverride: Bool = false
    /// 本模块圆角覆盖值（pt）
    var radiusValue: Double = 24
    /// 填充颜色（玻璃本体色，独立填充层；透明度为 0 时不生效）
    var fillColorHex: String = "#FFFFFF"
    /// 填充透明度（0=不填充，1=纯色玻璃）
    var fillOpacity: Double = 0
    /// 峰值位移（pt，边缘折射 v2；0=由弯曲×带宽推导）
    var peakDisp: Double = 16
    /// 位移曲线指数（|D|=M(1−深度/带宽)^p，iOS 27 实测约 2.2）
    var profileP: Double = 2.2
    /// 双路磨砂锐利路占比（iOS 27 实测约 0.29，深色自动 +0.05）
    var sharpFrac: Double = 0.29
    /// 宽模糊路 mip 层级（σ≈15pt 对应约 5.2）
    var wideFrost: Double = 5.2
    /// 浅色染色罩（中性 245，iOS 27 实测约 0.52；0=不用，走旧染色）
    var veilLight: Double = 0.52
    /// 深色染色罩（中性 77，iOS 27 实测约 0.41）
    var veilDark: Double = 0.41
    /// 轮廓外侧暗线强度（iOS 27 深色边，1=实测值）
    var contour: Double = 1.0

    // MARK: 预设（液态玻璃1–9号，2026-12-22 定版；旧预设全删）

    /// 推荐起步与复位目标：液态玻璃9号（色调端实测基准）
    static var recommended: WidgetGlassParams { liquidGlass9 }

    /// 九档同源基底（iOS 27 真机实测模型，深研二轮小组件档），
    /// 仅投影强度与透度不同。透度 t：0=透度 100%（最透）、
    /// 0.5=透度 50%、1=透度 0%（最不透，色调端基准，
    /// 与 LiquidGlass/params 九档 JSON 一致）。
    private static func liquidGlassBase(shadow: Double, depth t: Double) -> WidgetGlassParams {
        var p = WidgetGlassParams()
        p.refractionMode = .radial
        p.bevel = 30
        p.peakDisp = 16
        p.bend = 16.0 / 60.0
        p.profileP = 2.2
        p.decay = 12
        p.frost = 0
        p.sharpFrac = 0.38 - 0.09 * t
        p.wideFrost = 4.6 + 0.6 * t
        p.saturation = 1.09
        p.tint = 0.30 + 0.22 * t
        p.veilLight = 0.30 + 0.22 * t
        p.veilDark = 0.28 + 0.13 * t
        p.rim = 0.52
        p.innerShadow = 0.16
        p.topRefl = 0.10
        p.caustic = 0
        p.dispersion = 0
        p.mirrorGain = 0
        p.mirrorReach = 0.55
        p.fresnel = 0.35
        p.shadow = shadow
        p.contour = 1.0
        p.hiThresh = 0.52
        p.loThresh = 0.42
        p.halo = 0.35
        p.radiusOverride = false
        p.radiusValue = 24
        return p
    }

    /// 液态玻璃1号（无投影 · 透度100%）
    static var liquidGlass1: WidgetGlassParams { liquidGlassBase(shadow: 0, depth: 0) }
    /// 液态玻璃2号（无投影 · 透度50%）
    static var liquidGlass2: WidgetGlassParams { liquidGlassBase(shadow: 0, depth: 0.5) }
    /// 液态玻璃3号（无投影 · 透度0%）
    static var liquidGlass3: WidgetGlassParams { liquidGlassBase(shadow: 0, depth: 1) }
    /// 液态玻璃4号（轻投影 · 透度100%）
    static var liquidGlass4: WidgetGlassParams { liquidGlassBase(shadow: 0.10, depth: 0) }
    /// 液态玻璃5号（轻投影 · 透度50%）
    static var liquidGlass5: WidgetGlassParams { liquidGlassBase(shadow: 0.10, depth: 0.5) }
    /// 液态玻璃6号（轻投影 · 透度0%）
    static var liquidGlass6: WidgetGlassParams { liquidGlassBase(shadow: 0.10, depth: 1) }
    /// 液态玻璃7号（小组件档 · 透度100%）
    static var liquidGlass7: WidgetGlassParams { liquidGlassBase(shadow: 0.3, depth: 0) }
    /// 液态玻璃8号（小组件档 · 透度50%）
    static var liquidGlass8: WidgetGlassParams { liquidGlassBase(shadow: 0.3, depth: 0.5) }
    /// 液态玻璃9号（小组件档 · 透度0%，色调端基准）
    static var liquidGlass9: WidgetGlassParams { liquidGlassBase(shadow: 0.3, depth: 1) }

    /// 九档列表（调试面板预设行用）：名、副标、参数
    static var liquidGlassPresets: [(name: String, sub: String, params: WidgetGlassParams)] {
        [
            ("液态玻璃1号", "无投影·透100%", .liquidGlass1),
            ("液态玻璃2号", "无投影·透50%", .liquidGlass2),
            ("液态玻璃3号", "无投影·透0%", .liquidGlass3),
            ("液态玻璃4号", "轻投影·透100%", .liquidGlass4),
            ("液态玻璃5号", "轻投影·透50%", .liquidGlass5),
            ("液态玻璃6号", "轻投影·透0%", .liquidGlass6),
            ("液态玻璃7号", "小组件·透100%", .liquidGlass7),
            ("液态玻璃8号", "小组件·透50%", .liquidGlass8),
            ("液态玻璃9号", "小组件·透0%", .liquidGlass9),
        ]
    }

    // MARK: 旧预设迁移识别（0.3.45 前的预设存档切到9号）

    /// 是否命中 0.3.45 前的旧预设签名（Jonny/微调三档/液态/磨砂/纯透/控件/卡片）。
    /// 旧存档缺 v2 新键，解码时新键取默认值，故只比旧字段签名；
    /// 用户手调过的参数不命中，原样保留（新键取9号基准）。
    var isLegacyPreset: Bool {
        // (模式, bend, bevel, dispersion, mirrorGain, tint, frost)
        let signatures: [(Int, Double, Double, Double, Double, Double, Double)] = [
            (1, 0.5923280239105224, 4, 0.4336860477924347, 2.1550265550613403, 0, 0),
            (1, 0.32, 14, 0.05, 1.0, 0, 0.5),
            (1, 0.25, 20, 0.05, 0.9, 0.04, 0.8),
            (1, 0.21, 26, 0.04, 0.8, 0.08, 1.2),
            (1, 0.35, 24, 0.7, 2.2, 0.12, 0.3),
            (0, 0.06, 24, 0.15, 0.4, 0.5, 2.6),
            (0, 0.15, 24, 0.3, 1.2, 0.05, 0),
            (1, 0.3, 24, 0.5, 1.8, 0.25, 0.6),
            (0, 0.22, 24, 0.4, 0.8, 0.4, 1.2),
        ]
        return signatures.contains { s in
            refractionMode.rawValue == s.0
                && abs(bend - s.1) < 1e-9 && abs(bevel - s.2) < 1e-9
                && abs(dispersion - s.3) < 1e-9 && abs(mirrorGain - s.4) < 1e-9
                && abs(tint - s.5) < 1e-9 && abs(frost - s.6) < 1e-9
        }
    }

    // MARK: 兼容旧版 JSON（缺新键时用9号基准）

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
        peakDisp = try c.decodeIfPresent(Double.self, forKey: .peakDisp) ?? d.peakDisp
        profileP = try c.decodeIfPresent(Double.self, forKey: .profileP) ?? d.profileP
        sharpFrac = try c.decodeIfPresent(Double.self, forKey: .sharpFrac) ?? d.sharpFrac
        wideFrost = try c.decodeIfPresent(Double.self, forKey: .wideFrost) ?? d.wideFrost
        veilLight = try c.decodeIfPresent(Double.self, forKey: .veilLight) ?? d.veilLight
        veilDark = try c.decodeIfPresent(Double.self, forKey: .veilDark) ?? d.veilDark
        contour = try c.decodeIfPresent(Double.self, forKey: .contour) ?? d.contour
    }

    // MARK: 预设识别（参数标签用）

    /// 与九档之一完全一致时返回档名，否则「自定义」
    var presetName: String {
        for preset in Self.liquidGlassPresets where self == preset.params {
            return preset.name
        }
        return "自定义"
    }

    /// 关键参数一行摘要（选中标签用）
    var keySummary: String {
        String(format: "%@ 位移%.0f 带宽%.0f 罩%.2f", refractionMode.title, peakDisp, bevel, veilLight)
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
