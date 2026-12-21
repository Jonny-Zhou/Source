// JonnyGlass.metal
// Widget 小组件玻璃：与 GlassLab 同款 Metal 着色器（单模块版），
// 参数为 Jonny 2026-12-21 调定值（S 仓 GlassLab/params/jonny-20261221.json）：
// 边缘折射、无磨砂、无染色、强边缘光、镜面增益 2.155、饱和 1.184、圆角 24。
// 手法源自 bilalgursen/liquid-glass（MIT）：边缘折射、色散、边缘光、
// 内阴影、顶部反射、环境镜面反射、菲涅尔。

#include <metal_stdlib>
using namespace metal;

struct JonnyGlassUniforms {
    float2 resolution;   // 视图尺寸（点）
    float cornerRadius;  // 圆角（点）
    float darkMode;      // 0 浅色 1 深色
};

struct VertexOut {
    float4 position [[position]];
    float2 point;        // 点坐标（左上原点）
};

vertex VertexOut jonnyGlassVertex(uint vid [[vertex_id]],
                                  constant JonnyGlassUniforms &u [[buffer(0)]]) {
    float2 clip[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    VertexOut out;
    out.position = float4(clip[vid], 0, 1);
    float2 ndc = clip[vid];
    out.point = float2((ndc.x * 0.5 + 0.5) * u.resolution.x,
                       (0.5 - ndc.y * 0.5) * u.resolution.y);
    return out;
}

static float sdRoundRect(float2 p, float2 center, float2 halfSize, float r,
                         thread float2 &normal) {
    float2 d = p - center;
    float2 q = abs(d) - (halfSize - r);
    float2 qc = max(q, 0.0);
    float dist = length(qc) + min(max(q.x, q.y), 0.0) - r;
    float2 s = sign(d);
    if (qc.x > 0.0 || qc.y > 0.0) {
        normal = s * normalize(qc + 1e-5);
    } else {
        normal = (q.x > q.y) ? float2(s.x, 0.0) : float2(0.0, s.y);
    }
    return dist;
}

static float luma(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }

fragment float4 jonnyGlassFragment(VertexOut in [[stage_in]],
                                   constant JonnyGlassUniforms &u [[buffer(0)]],
                                   texture2d<float> backdrop [[texture(0)]]) {
    constexpr sampler samp(address::clamp_to_edge, filter::linear, mip_filter::linear);

    // Jonny 参数（jonny-20261221）
    const float bend = 0.592328;
    const float bevel = 4.0;
    const float decay = 24.0;
    const float dispersion = 0.433686;
    const float fresnel = 0.289294;
    const float innerShadow = 0.441975;
    const float mirrorGain = 2.155027;
    const float mirrorReach = 0.0;
    const float rim = 0.833069;
    const float saturation = 1.183862;
    const float topRefl = 0.251235;
    // frost = 0、tint = 0、caustic = 0、shadow 走 SwiftUI 阴影

    float2 p = in.point;
    float2 size = u.resolution;
    float2 center = size * 0.5;
    float2 halfSize = size * 0.5;
    float radius = min(u.cornerRadius, min(halfSize.x, halfSize.y));

    float2 normal;
    float sd = sdRoundRect(p, center, halfSize, radius, normal);
    if (sd > 0.0) {
        return float4(0.0);
    }

    float depth = -sd;
    float minHalf = min(halfSize.x, halfSize.y);
    float height = size.y;
    float2 uv = p / size;

    // 边缘折射：斜面带内沿法线折，中间通透（iOS 液态玻璃同型）
    float band = max(bevel, 1.0);
    float et = clamp(depth / band, 0.0, 1.0);
    float pull = bend * pow(1.0 - et, 1.6);
    float2 nUV = normal * (band / size);
    float2 bentUV = uv - nUV * pull * 2.0;
    float2 dirUV = normalize(-normal + 1e-6);
    float2 off = dirUV * dispersion * pull * 0.02;

    float3 glass;
    glass.r = backdrop.sample(samp, bentUV + off, level(0.0)).r;
    glass.g = backdrop.sample(samp, bentUV,       level(0.0)).g;
    glass.b = backdrop.sample(samp, bentUV - off, level(0.0)).b;

    // 饱和
    glass = mix(float3(luma(glass)), glass, saturation);

    // 环境镜面反射：边缘反射周围环境
    float reach = clamp(mirrorReach * height, 24.0, 96.0);
    float2 mUV = normal * reach / size;
    float3 base = backdrop.sample(samp, uv, level(0.0)).rgb;
    float3 env = backdrop.sample(samp, uv + mUV * 0.4, level(2.0)).rgb * 0.25
               + backdrop.sample(samp, uv + mUV * 0.7, level(2.0)).rgb * 0.35
               + backdrop.sample(samp, uv + mUV * 1.0, level(2.0)).rgb * 0.40;
    float mirrorBand = exp(-depth / (0.58 * minHalf));
    glass = mix(glass, env, clamp(mirrorBand * mirrorGain * 0.22, 0.0, 0.65));
    glass += max(env - base, 0.0) * mirrorBand * mirrorGain * 0.35;

    // 方向量（y 向下：normal.y>0 为下）
    float rightW = max(normal.x, 0.0);
    float leftW  = max(-normal.x, 0.0);
    float downW  = max(normal.y, 0.0);
    float upW    = max(-normal.y, 0.0);
    float fall = exp(-pow((p.y - center.y) / (0.25 * height), 2.0));

    // 内阴影：靠边压暗，方向加权
    float innerBand = pow(clamp(1.0 - depth / (0.5 * bevel), 0.0, 1.0), 1.5);
    float innerDir = upW * 1.0 + leftW * 0.6 + rightW * 0.3 + downW * 0.15
                   + leftW * 0.8
                   + clamp(1.0 - abs(depth - 0.45 * bevel) / (0.26 * bevel), 0.0, 1.0)
                     * (rightW * 0.9 + upW * 0.5 + leftW * 0.4 + downW * 0.3) * 0.7;
    glass *= (1.0 - innerShadow * innerBand * clamp(innerDir, 0.0, 1.6) * 0.28);

    // 顶部反射（偏冷）
    float ny = (p.y - center.y) / halfSize.y;
    float topR = (1.0 - smoothstep(-0.05, 0.75, ny)) * (1.0 - normal.x * 0.12) * 0.6 + 0.02;
    glass += topR * topRefl * float3(1.0, 1.0, 0.72) * 0.30;

    // 边缘光线（方向权重 studio）+ 内侧漫射
    float studio = rightW * rightW * fall * 0.9 + downW * downW * 0.2 + leftW * leftW * 0.55;
    float rimLine = exp(-depth / 1.4);
    float rimGlow = exp(-depth / 4.5) * 0.18;
    glass += (rimLine * studio + rimGlow) * rim * 0.55;

    // 菲涅尔边缘增亮
    float t = clamp(depth / (0.7 * minHalf), 0.0, 1.0);
    float edgeF = pow(1.0 - t, 2.0);
    glass += fresnel * edgeF * (0.4 + 0.6 * studio) * 0.22;

    // 外缘细描边（深色时内侧白线）
    float border = exp(-depth / 0.8);
    if (u.darkMode > 0.5) {
        glass += border * 0.22;
    } else {
        glass *= (1.0 - border * 0.10);
    }

    // 圆角边缘抗锯齿
    float alpha = clamp(0.5 - sd, 0.0, 1.0);
    return float4(glass * alpha, alpha);
}
