import Foundation

/// 折射模式：径向弯曲（卡片向中心拉）、边缘折射（斜面带内沿法线折）、关闭（只磨砂染色）
enum RefractionMode: Int, Codable, CaseIterable {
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

/// 玻璃全部可调参数。默认值即液态玻璃9号（iOS 27 真机实测模型，深研二轮定版）。
struct GlassParams: Codable, Equatable {
    /// 折射模式（径向弯曲/边缘折射/关闭）
    var refractionMode: RefractionMode = .radial
    /// 弯曲量（边缘向中心拉力，0...0.6）
    var bend: Double = 16.0 / 60.0
    /// 弯曲衰减指数（越大越贴边）
    var decay: Double = 12
    /// 磨砂（mip 层级，0=清晰）
    var frost: Double = 0
    /// 饱和度
    var saturation: Double = 1.09
    /// 染色覆盖（浅色混白、深色混深灰）
    var tint: Double = 0
    /// 边缘光线强度
    var rim: Double = 0.52
    /// 内阴影强度
    var innerShadow: Double = 0.16
    /// 顶部反射强度
    var topRefl: Double = 0.10
    /// 底部暖焦散强度
    var caustic: Double = 0
    /// 色散强度（通道错位倍率）
    var dispersion: Double = 0
    /// 环境镜面反射增益
    var mirrorGain: Double = 0
    /// 镜面反射取景距离（×模块高）
    var mirrorReach: Double = 0.55
    /// 菲涅尔边缘增亮
    var fresnel: Double = 0.35
    /// 投影强度
    var shadow: Double = 0.30
    /// 斜面带宽（pt，内阴影/边缘带基准）
    var bevel: Double = 30
    /// 字色迟滞上阈值（亮度高于此用深字）
    var hiThresh: Double = 0.52
    /// 字色迟滞下阈值（亮度低于此用浅字）
    var loThresh: Double = 0.42
    /// 文字光晕强度
    var halo: Double = 0.35
    /// 全局圆角覆盖开关
    var radiusOverride: Bool = false
    /// 全局圆角值（pt）
    var radiusValue: Double = 24
    /// 填充颜色（玻璃本体色，独立填充层；透明度为 0 时不生效）
    var fillColorHex: String = "#FFFFFF"
    /// 填充透明度（0=不填充，1=纯色玻璃）
    var fillOpacity: Double = 0
    /// 峰值位移（pt，边缘折射 v2；0=由弯曲×斜面宽推导）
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

    // MARK: 预设（液态玻璃1–9号，2026-12-22 定版）

    /// 推荐起步即液态玻璃9号（小组件档原值），复位与滑杆默认值同此档
    static var recommended: GlassParams { liquidGlass9 }

    // 九档 = 投影三组 × 透度三档（iOS 27 真机实测模型，深研二轮）：
    // 投影：1/2/3 号 shadow 0、4/5/6 号 shadow 0.10、7/8/9 号 shadow 0.3。
    // 透度：1/4/7 号 100%（最透：veil 0.30/0.28、sharpFrac 0.38、wideFrost 4.6）、
    //       2/5/8 号 50%（中点）、3/6/9 号 0%（色调端：veil 0.52/0.41、sharpFrac 0.29、wideFrost 5.2）。
    // 其余同源：带宽 30、峰值位移 16、曲线 p=2.2、色散 0、镜面 0（折叠替代）。
    // 折射模式：径向弯曲（2026-12-22 Jonny 定版，九档全切）；径向模式透度由 tint 读出（= veilLight 同值），veil 字段保留供深度滑杆与切回边缘折射。
    // 参数文件：GlassLab/params/liquid-glass-{1..9}.json 与 LiquidGlass/params/ 同名文件逐字节一致

    private static func liquidGlassBase(shadow: Double, tintT: Double) -> GlassParams {
        var p = GlassParams()
        p.refractionMode = .radial
        p.bevel = 30
        p.peakDisp = 16
        p.bend = 16.0 / 60.0
        p.profileP = 2.2
        p.frost = 0
        p.sharpFrac = 0.38 - 0.09 * tintT
        p.wideFrost = 4.6 + 0.6 * tintT
        p.saturation = 1.09
        p.tint = 0.30 + 0.22 * tintT
        p.veilLight = 0.30 + 0.22 * tintT
        p.veilDark = 0.28 + 0.13 * tintT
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
        return p
    }

    /// 液态玻璃1号（无投影 · 透度100%）
    static var liquidGlass1: GlassParams { liquidGlassBase(shadow: 0, tintT: 0) }
    /// 液态玻璃2号（无投影 · 透度50%）
    static var liquidGlass2: GlassParams { liquidGlassBase(shadow: 0, tintT: 0.5) }
    /// 液态玻璃3号（无投影 · 透度0%）
    static var liquidGlass3: GlassParams { liquidGlassBase(shadow: 0, tintT: 1) }
    /// 液态玻璃4号（轻投影 · 透度100%）
    static var liquidGlass4: GlassParams { liquidGlassBase(shadow: 0.10, tintT: 0) }
    /// 液态玻璃5号（轻投影 · 透度50%）
    static var liquidGlass5: GlassParams { liquidGlassBase(shadow: 0.10, tintT: 0.5) }
    /// 液态玻璃6号（轻投影 · 透度0%）
    static var liquidGlass6: GlassParams { liquidGlassBase(shadow: 0.10, tintT: 1) }
    /// 液态玻璃7号（小组件档投影 · 透度100%）
    static var liquidGlass7: GlassParams { liquidGlassBase(shadow: 0.3, tintT: 0) }
    /// 液态玻璃8号（小组件档投影 · 透度50%）
    static var liquidGlass8: GlassParams { liquidGlassBase(shadow: 0.3, tintT: 0.5) }
    /// 液态玻璃9号（小组件档原值 · 透度0%）
    static var liquidGlass9: GlassParams { liquidGlassBase(shadow: 0.3, tintT: 1) }

    // MARK: 兼容旧版 JSON（缺新键时用默认值）

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GlassParams()
        refractionMode = try c.decodeIfPresent(RefractionMode.self, forKey: .refractionMode) ?? d.refractionMode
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

    /// 与预设完全一致时返回预设名，否则「自定义」
    var presetName: String {
        if self == .liquidGlass1 { return "液态玻璃1号" }
        if self == .liquidGlass2 { return "液态玻璃2号" }
        if self == .liquidGlass3 { return "液态玻璃3号" }
        if self == .liquidGlass4 { return "液态玻璃4号" }
        if self == .liquidGlass5 { return "液态玻璃5号" }
        if self == .liquidGlass6 { return "液态玻璃6号" }
        if self == .liquidGlass7 { return "液态玻璃7号" }
        if self == .liquidGlass8 { return "液态玻璃8号" }
        if self == .liquidGlass9 { return "液态玻璃9号" }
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

    static func fromJSON(_ text: String) -> GlassParams? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(GlassParams.self, from: data)
    }
}

/// 带模块标识的参数导出包：导出 JSON 与参数码都用它，导入时按 moduleID 对号入座
struct ModuleParamsExport: Codable {
    var moduleID: String
    var moduleIndex: Int
    var preset: String
    var params: GlassParams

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
        return "GlassLab参数码 GL1-\(short)（模块\(moduleIndex)·\(preset)）\nGL1.\(b64)"
    }

    func exportJSON() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    /// 导入解析：参数码 / 带标识 JSON / 裸参数 JSON 三种都认
    static func decodeImport(_ text: String) -> ModuleParamsExport? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "GL1.") {
            var b64 = String(trimmed[range.upperBound...])
                .components(separatedBy: .whitespacesAndNewlines).first ?? ""
            b64 = b64.replacingOccurrences(of: "-", with: "+")
                     .replacingOccurrences(of: "_", with: "/")
            while b64.count % 4 != 0 { b64 += "=" }
            if let data = Data(base64Encoded: b64),
               let decoded = try? JSONDecoder().decode(ModuleParamsExport.self, from: data) {
                return decoded
            }
        }
        if let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(ModuleParamsExport.self, from: data) {
            return decoded
        }
        if let bare = GlassParams.fromJSON(trimmed) {
            return ModuleParamsExport(moduleID: "", moduleIndex: 0, preset: bare.presetName, params: bare)
        }
        return nil
    }
}
