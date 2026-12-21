// GlassLab 玻璃着色器
// 手法源自 bilalgursen/liquid-glass（MIT，源自 Glass-HQ/Glisse）：
// 径向弯曲、磨砂（mip）、色散、边缘光方向权重、内阴影三带、顶部反射、
// 底部焦散、环境镜面反射；字色迟滞与投影公式源自 Atrium 简报。

#include <metal_stdlib>
using namespace metal;

struct GlassUniforms {
    float2 resolution;   // 点
    float2 uvScale;      // aspect-fill
    float2 uvOffset;
    float bend;
    float decay;
    float frost;
    float saturation;
    float tint;
    float rim;
    float innerShadow;
    float topRefl;
    float caustic;
    float dispersion;
    float mirrorGain;
    float mirrorReach;
    float fresnel;
    float shadow;
    float bevel;
    float darkMode;
    int moduleCount;
    float _pad;
};

struct ModuleUniform {
    float4 rect;    // x, y, w, h（点，左上原点）
    float radius;
    float3 _pad;
};

struct VertexOut {
    float4 position [[position]];
    float2 point;   // 点坐标
};

vertex VertexOut glassVertex(uint vid [[vertex_id]],
                             constant GlassUniforms &u [[buffer(0)]]) {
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

fragment float4 glassFragment(VertexOut in [[stage_in]],
                              constant GlassUniforms &u [[buffer(0)]],
                              constant ModuleUniform *mods [[buffer(1)]],
                              texture2d<float> wallpaper [[texture(0)]]) {
    constexpr sampler samp(address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 p = in.point;
    float2 uv = (p / u.resolution) * u.uvScale + u.uvOffset;

    float3 base = wallpaper.sample(samp, uv, level(0.0)).rgb;
    float3 color = base;

    // 投影（Atrium 单公式：下移 0.16h、衰减 0.34h），先于玻璃叠加
    for (int i = 0; i < u.moduleCount; i++) {
        ModuleUniform m = mods[i];
        float2 center = m.rect.xy + m.rect.zw * 0.5;
        float2 halfSize = m.rect.zw * 0.5;
        float2 n;
        float sd = sdRoundRect(p - float2(0.0, m.rect.w * 0.16), center, halfSize, m.radius, n);
        float sh = clamp(1.0 - sd / (0.34 * m.rect.w), 0.0, 1.0);
        color *= (1.0 - u.shadow * sh * sh);
    }

    // 玻璃模块（后者压前者）
    for (int i = 0; i < u.moduleCount; i++) {
        ModuleUniform m = mods[i];
        float2 center = m.rect.xy + m.rect.zw * 0.5;
        float2 halfSize = m.rect.zw * 0.5;
        float2 normal;
        float sd = sdRoundRect(p, center, halfSize, m.radius, normal);
        if (sd > 0.0) continue;

        float depth = -sd;
        float minHalf = min(halfSize.x, halfSize.y);
        float height = m.rect.w;

        // 径向弯曲：边缘向中心拉（bilalgursen radial）
        float t = clamp(depth / (0.7 * minHalf), 0.0, 1.0);
        float pull = u.bend * pow(1.0 - t, u.decay);
        float2 centerUV = (center / u.resolution) * u.uvScale + u.uvOffset;
        float2 bentUV = uv + (centerUV - uv) * pull;

        // 色散：三通道沿弯曲方向错位采样（磨砂层级采样，先弯后糊）
        float2 dirUV = normalize(centerUV - uv + 1e-6);
        float2 off = dirUV * u.dispersion * pull * 0.02;
        float3 glass;
        glass.r = wallpaper.sample(samp, bentUV + off, level(u.frost)).r;
        glass.g = wallpaper.sample(samp, bentUV,       level(u.frost)).g;
        glass.b = wallpaper.sample(samp, bentUV - off, level(u.frost)).b;

        // 饱和
        glass = mix(float3(luma(glass)), glass, u.saturation);

        // 环境镜面反射：边缘反射周围环境（bilalgursen MIRROR）
        float reach = clamp(u.mirrorReach * height, 24.0, 96.0);
        float2 nUV = normal * reach / u.resolution * u.uvScale;
        float3 env = wallpaper.sample(samp, uv + nUV * 0.4, level(2.0)).rgb * 0.25
                   + wallpaper.sample(samp, uv + nUV * 0.7, level(2.0)).rgb * 0.35
                   + wallpaper.sample(samp, uv + nUV * 1.0, level(2.0)).rgb * 0.40;
        float mirrorBand = exp(-depth / (0.58 * minHalf));
        glass = mix(glass, env, clamp(mirrorBand * u.mirrorGain * 0.22, 0.0, 0.65));
        glass += max(env - base, 0.0) * mirrorBand * u.mirrorGain * 0.35;

        // 染色
        float3 tintColor = u.darkMode > 0.5 ? float3(0.157) : float3(1.0);
        glass = mix(glass, tintColor, u.tint);

        // 方向量（y 向下：normal.y>0 为下）
        float rightW = max(normal.x, 0.0);
        float leftW  = max(-normal.x, 0.0);
        float downW  = max(normal.y, 0.0);
        float upW    = max(-normal.y, 0.0);
        float fall = exp(-pow((p.y - center.y) / (0.25 * height), 2.0));

        // 内阴影三带（合并近似）：靠边压暗，方向加权
        float innerBand = pow(clamp(1.0 - depth / (0.5 * u.bevel), 0.0, 1.0), 1.5);
        float innerDir = upW * 1.0 + leftW * 0.6 + rightW * 0.3 + downW * 0.15
                       + leftW * 0.8
                       + clamp(1.0 - abs(depth - 0.45 * u.bevel) / (0.26 * u.bevel), 0.0, 1.0)
                         * (rightW * 0.9 + upW * 0.5 + leftW * 0.4 + downW * 0.3) * 0.7;
        glass *= (1.0 - u.innerShadow * innerBand * clamp(innerDir, 0.0, 1.6) * 0.28);

        // 顶部反射（偏冷）
        float ny = (p.y - center.y) / halfSize.y;
        float topR = (1.0 - smoothstep(-0.05, 0.75, ny)) * (1.0 - normal.x * 0.12) * 0.6 + 0.02;
        glass += topR * u.topRefl * float3(1.0, 1.0, 0.72) * 0.30;

        // 底部暖焦散
        float depthNorm = clamp(depth / minHalf, 0.0, 1.0);
        glass += smoothstep(0.72, 0.98, depthNorm) * downW * u.caustic * float3(1.0, 0.92, 0.86);

        // 边缘光线（方向权重 studio）+ 内侧漫射
        float studio = rightW * rightW * fall * 0.9 + downW * downW * 0.2 + leftW * leftW * 0.55;
        float rimLine = exp(-depth / 1.4);
        float rimGlow = exp(-depth / 4.5) * 0.18;
        glass += (rimLine * studio + rimGlow) * u.rim * 0.55;

        // 菲涅尔边缘增亮
        float edgeF = pow(1.0 - t, 2.0);
        glass += u.fresnel * edgeF * (0.4 + 0.6 * studio) * 0.22;

        // 外缘细描边（深色时内侧白线）
        float border = exp(-depth / 0.8);
        if (u.darkMode > 0.5) {
            glass += border * 0.22;
        } else {
            glass *= (1.0 - border * 0.10);
        }

        color = glass;
    }

    return float4(color, 1.0);
}
