import Foundation

/// 玻璃全部可调参数。默认值来自 bilalgursen/liquid-glass（MIT，源自 Glass-HQ）
/// 的卡片/控件配方与 Atrium 简报，按报告 §7 组合：卡片=径向弯曲+磨砂+饱和1.2+染色0.4+迟滞字色。
struct GlassParams: Codable, Equatable {
    /// 径向弯曲量（边缘向中心拉力，0...0.6）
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

    // MARK: 预设

    static var card: GlassParams {
        var p = GlassParams()
        p.bend = 0.22; p.decay = 12; p.frost = 1.2; p.saturation = 1.2; p.tint = 0.4
        p.rim = 0.25; p.innerShadow = 0.2; p.topRefl = 0.1; p.caustic = 0.04
        p.dispersion = 0.4; p.mirrorGain = 0.8; p.fresnel = 0.15; p.shadow = 0.25
        return p
    }

    static var control: GlassParams {
        var p = GlassParams()
        p.bend = 0.3; p.decay = 8; p.frost = 0.6; p.saturation = 1.15; p.tint = 0.25
        p.rim = 0.55; p.innerShadow = 0.35; p.topRefl = 0.3; p.caustic = 0.08
        p.dispersion = 0.5; p.mirrorGain = 1.8; p.fresnel = 0.3; p.shadow = 0.2
        return p
    }

    static var liquid: GlassParams {
        var p = GlassParams()
        p.bend = 0.35; p.decay = 6; p.frost = 0.3; p.saturation = 1.25; p.tint = 0.12
        p.rim = 0.8; p.innerShadow = 0.3; p.topRefl = 0.35; p.caustic = 0.1
        p.dispersion = 0.7; p.mirrorGain = 2.2; p.fresnel = 0.45; p.shadow = 0.2
        return p
    }

    static var frosted: GlassParams {
        var p = GlassParams()
        p.bend = 0.06; p.decay = 12; p.frost = 2.6; p.saturation = 1.1; p.tint = 0.5
        p.rim = 0.2; p.innerShadow = 0.15; p.topRefl = 0.08; p.caustic = 0.03
        p.dispersion = 0.15; p.mirrorGain = 0.4; p.fresnel = 0.1; p.shadow = 0.25
        return p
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
