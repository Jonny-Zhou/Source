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

/// 玻璃全部可调参数。默认值来自 bilalgursen/liquid-glass（MIT，源自 Glass-HQ）
/// 的卡片/控件配方与 Atrium 简报，按报告 §7 组合：卡片=径向弯曲+磨砂+饱和1.2+染色0.4+迟滞字色。
struct GlassParams: Codable, Equatable {
    /// 折射模式（径向弯曲/边缘折射/关闭）
    var refractionMode: RefractionMode = .radial
    /// 弯曲量（边缘向中心拉力，0...0.6）
    var bend: Double = 0.22
    /// 弯曲衰减指数（越大越贴边）
    var decay: Double = 12
    /// 磨砂（mip 层级，0=清晰）
    var frost: Double = 1.2
    /// 饱和度
    var saturation: Double = 1.2
    /// 染色覆盖（浅色混白、深色混深灰）
    var tint: Double = 0.4
    /// 边缘光线强度
    var rim: Double = 0.55
    /// 内阴影强度
    var innerShadow: Double = 0.35
    /// 顶部反射强度
    var topRefl: Double = 0.3
    /// 底部暖焦散强度
    var caustic: Double = 0.08
    /// 色散强度（通道错位倍率）
    var dispersion: Double = 0.5
    /// 环境镜面反射增益
    var mirrorGain: Double = 1.8
    /// 镜面反射取景距离（×模块高）
    var mirrorReach: Double = 0.55
    /// 菲涅尔边缘增亮
    var fresnel: Double = 0.3
    /// 投影强度
    var shadow: Double = 0.25
    /// 斜面带宽（pt，内阴影/边缘带基准）
    var bevel: Double = 24
    /// 字色迟滞上阈值（亮度高于此用深字）
    var hiThresh: Double = 0.50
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
    var peakDisp: Double = 0
    /// 位移曲线指数（|D|=M(1−深度/带宽)^p，iOS 27 实测约 2.2）
    var profileP: Double = 2.2
    /// 双路磨砂锐利路占比（iOS 27 实测约 0.29，深色自动 +0.05）
    var sharpFrac: Double = 0.29
    /// 宽模糊路 mip 层级（σ≈15pt 对应约 5.2）
    var wideFrost: Double = 5.2
    /// 浅色染色罩（中性 245，iOS 27 实测约 0.52；0=不用，走旧染色）
    var veilLight: Double = 0
    /// 深色染色罩（中性 77，iOS 27 实测约 0.41）
    var veilDark: Double = 0
    /// 轮廓外侧暗线强度（iOS 27 深色边，1=实测值）
    var contour: Double = 1.0

    // MARK: 预设（液态/磨砂/纯透/控件）

    /// 推荐起步：iOS 27 小组件档（真机实测模型），复位与滑杆默认值即此档
    static var recommended: GlassParams { ios27Widget }

    static var card: GlassParams {
        var p = GlassParams()
        p.refractionMode = .radial
        p.bend = 0.22; p.decay = 12; p.frost = 1.2; p.saturation = 1.2; p.tint = 0.4
        p.rim = 0.25; p.innerShadow = 0.2; p.topRefl = 0.1; p.caustic = 0.04
        p.dispersion = 0.4; p.mirrorGain = 0.8; p.fresnel = 0.15; p.shadow = 0.25
        return p
    }

    static var control: GlassParams {
        var p = GlassParams()
        p.refractionMode = .edge
        p.bend = 0.3; p.decay = 8; p.frost = 0.6; p.saturation = 1.15; p.tint = 0.25
        p.rim = 0.55; p.innerShadow = 0.35; p.topRefl = 0.3; p.caustic = 0.08
        p.dispersion = 0.5; p.mirrorGain = 1.8; p.fresnel = 0.3; p.shadow = 0.2
        return p
    }

    static var liquid: GlassParams {
        var p = GlassParams()
        p.refractionMode = .edge
        p.bend = 0.35; p.decay = 6; p.frost = 0.3; p.saturation = 1.25; p.tint = 0.12
        p.rim = 0.8; p.innerShadow = 0.3; p.topRefl = 0.35; p.caustic = 0.1
        p.dispersion = 0.7; p.mirrorGain = 2.2; p.fresnel = 0.45; p.shadow = 0.2
        return p
    }

    static var frosted: GlassParams {
        var p = GlassParams()
        p.refractionMode = .radial
        p.bend = 0.06; p.decay = 12; p.frost = 2.6; p.saturation = 1.1; p.tint = 0.5
        p.rim = 0.2; p.innerShadow = 0.15; p.topRefl = 0.08; p.caustic = 0.03
        p.dispersion = 0.15; p.mirrorGain = 0.4; p.fresnel = 0.1; p.shadow = 0.25
        return p
    }

    // MARK: iOS 27 实测预设（2026-12-22 深研二轮）
    // 依据 iOS 27 真机标定靶直测：带宽≈0.25×短边（钳 10–30）、峰值位移≈0.29×短边（钳 8–16）、
    // 曲线 p=2.2、锐利路 0.29、宽路 mip 5.2、染色罩浅 0.52/深 0.41、色散 0、镜面 0（折叠替代）。

    private static func ios27Base(band: Double, peak: Double) -> GlassParams {
        var p = GlassParams()
        p.refractionMode = .edge
        p.bevel = band
        p.peakDisp = peak
        p.bend = peak / (2 * band)
        p.profileP = 2.2
        p.frost = 0
        p.sharpFrac = 0.29
        p.wideFrost = 5.2
        p.saturation = 1.09
        p.tint = 0
        p.veilLight = 0.52
        p.veilDark = 0.41
        p.rim = 0.52
        p.innerShadow = 0.16
        p.topRefl = 0.10
        p.caustic = 0
        p.dispersion = 0
        p.mirrorGain = 0
        p.mirrorReach = 0.55
        p.fresnel = 0.35
        p.shadow = 0.30
        p.contour = 1.0
        p.hiThresh = 0.52
        p.loThresh = 0.42
        return p
    }

    /// iOS 27 控件档（48pt 按钮/胶囊：带宽 12、位移 14，折叠深约 6.5pt 与实测一致）
    static var ios27Control: GlassParams { ios27Base(band: 12, peak: 14) }
    /// iOS 27 Dock 档（高 106：带宽 26、位移 16）
    static var ios27Dock: GlassParams { ios27Base(band: 26, peak: 16) }
    /// iOS 27 小组件档（160：带宽 30、位移 16）
    static var ios27Widget: GlassParams { ios27Base(band: 30, peak: 16) }
    /// iOS 27 大卡档（320：带宽 30、位移 16，染色罩略升保可读）
    static var ios27Card: GlassParams {
        var p = ios27Base(band: 30, peak: 16)
        p.veilLight = 0.56
        p.shadow = 0.36
        return p
    }

    /// 纯透：不磨砂、极淡染色，只留边缘光与轻折射，壁纸细节全透
    static var clear: GlassParams {
        var p = GlassParams()
        p.refractionMode = .radial
        p.bend = 0.15; p.decay = 12; p.frost = 0; p.saturation = 1.1; p.tint = 0.05
        p.rim = 0.5; p.innerShadow = 0.2; p.topRefl = 0.25; p.caustic = 0.05
        p.dispersion = 0.3; p.mirrorGain = 1.2; p.fresnel = 0.3; p.shadow = 0.2
        return p
    }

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
        if self == .ios27Control { return "iOS27控件" }
        if self == .ios27Dock { return "iOS27Dock" }
        if self == .ios27Widget { return "iOS27小组件" }
        if self == .ios27Card { return "iOS27大卡" }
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
