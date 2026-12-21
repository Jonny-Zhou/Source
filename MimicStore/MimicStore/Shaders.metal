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
    float refractionMode;   // 0=径向弯曲 1=边缘折射 2=关闭
};

struct ModuleUniform {
    float4 rect;    // x, y, w, h（点，左上原点）
    float4 p0;      // radius, bend, decay, frost
    float4 p1;      // saturation, tint, rim, innerShadow
    float4 p2;      // topRefl, caustic, dispersion, mirrorGain
    float4 p3;      // mirrorReach, fresnel, shadow, bevel
    float4 p4;      // refractionMode, 0, 0, 0
    float4 p5;      // fillR, fillG, fillB, fillOpacity（填充层）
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
        float sd = sdRoundRect(p - float2(0.0, m.rect.w * 0.16), center, halfSize, m.p0.x, n);
        float sh = clamp(1.0 - sd / (0.34 * m.rect.w), 0.0, 1.0);
        color *= (1.0 - m.p3.z * sh * sh);
    }

    // 玻璃模块（后者压前者）
    for (int i = 0; i < u.moduleCount; i++) {
        ModuleUniform m = mods[i];
        float2 center = m.rect.xy + m.rect.zw * 0.5;
        float2 halfSize = m.rect.zw * 0.5;
        float2 normal;
        float sd = sdRoundRect(p, center, halfSize, m.p0.x, normal);
        if (sd > 0.0) continue;

        float depth = -sd;
        float minHalf = min(halfSize.x, halfSize.y);
        float height = m.rect.w;

        // 折射：径向弯曲（边缘向中心拉）/ 边缘折射（斜面带内沿法线折）/ 关闭
        float t = clamp(depth / (0.7 * minHalf), 0.0, 1.0);
        float2 centerUV = (center / u.resolution) * u.uvScale + u.uvOffset;
        float2 bentUV = uv;
        float2 dirUV = normalize(centerUV - uv + 1e-6);
        float pull = 0.0;
        if (m.p4.x < 0.5) {
            pull = m.p0.y * pow(1.0 - t, m.p0.z);
            bentUV = uv + (centerUV - uv) * pull;
        } else if (m.p4.x < 1.5) {
            float band = max(m.p3.w, 1.0);
            float et = clamp(depth / band, 0.0, 1.0);
            // 边缘曲线 p=2（圆弧斜面，Snell 近似；深研 §9.4）
            pull = m.p0.y * pow(1.0 - et, 2.0);
            float2 nUV = normal * (band / u.resolution) * u.uvScale;
            bentUV = uv - nUV * pull * 2.0;
            dirUV = normalize(-normal + 1e-6);
        }
        float3 glass;
        if (pull > 0.01) {
            // 色散三采样只在有折射位移时做（省电；深研 §9.4）
            float2 off = dirUV * m.p2.z * pull * 0.02;
            glass.r = wallpaper.sample(samp, bentUV + off, level(m.p0.w)).r;
            glass.g = wallpaper.sample(samp, bentUV,       level(m.p0.w)).g;
            glass.b = wallpaper.sample(samp, bentUV - off, level(m.p0.w)).b;
        } else {
            glass = wallpaper.sample(samp, bentUV, level(m.p0.w)).rgb;
        }

        // 饱和
        glass = mix(float3(luma(glass)), glass, m.p1.x);

        // 填充颜色：玻璃本体色（透明度 0 时不生效），镜面/染色/光照在其上叠加
        glass = mix(glass, m.p5.rgb, clamp(m.p5.w, 0.0, 1.0));

        // 环境镜面反射：边缘反射周围环境（bilalgursen MIRROR）；
        // 单 mip 采样替代三采样（省电；深研 §9.4）
        float reach = clamp(m.p3.x * height, 24.0, 96.0);
        float2 nUV = normal * reach / u.resolution * u.uvScale;
        float3 env = wallpaper.sample(samp, uv + nUV * 0.7, level(2.5)).rgb;
        float mirrorBand = exp(-depth / (0.58 * minHalf));
        glass = mix(glass, env, clamp(mirrorBand * m.p2.w * 0.22, 0.0, 0.65));
        glass += max(env - base, 0.0) * mirrorBand * m.p2.w * 0.35;

        // 染色
        float3 tintColor = u.darkMode > 0.5 ? float3(0.157) : float3(1.0);
        glass = mix(glass, tintColor, m.p1.y);

        // 方向量（y 向下：normal.y>0 为下）
        float rightW = max(normal.x, 0.0);
        float leftW  = max(-normal.x, 0.0);
        float downW  = max(normal.y, 0.0);
        float upW    = max(-normal.y, 0.0);
        float fall = exp(-pow((p.y - center.y) / (0.25 * height), 2.0));

        // 内阴影三带（合并近似）：靠边压暗，方向加权
        float innerBand = pow(clamp(1.0 - depth / (0.5 * m.p3.w), 0.0, 1.0), 1.5);
        float innerDir = upW * 1.0 + leftW * 0.6 + rightW * 0.3 + downW * 0.15
                       + leftW * 0.8
                       + clamp(1.0 - abs(depth - 0.45 * m.p3.w) / (0.26 * m.p3.w), 0.0, 1.0)
                         * (rightW * 0.9 + upW * 0.5 + leftW * 0.4 + downW * 0.3) * 0.7;
        glass *= (1.0 - m.p1.w * innerBand * clamp(innerDir, 0.0, 1.6) * 0.28);

        // 顶部反射（偏冷）
        float ny = (p.y - center.y) / halfSize.y;
        float topR = (1.0 - smoothstep(-0.05, 0.75, ny)) * (1.0 - normal.x * 0.12) * 0.6 + 0.02;
        glass += topR * m.p2.x * float3(1.0, 1.0, 0.72) * 0.30;

        // 底部暖焦散
        float depthNorm = clamp(depth / minHalf, 0.0, 1.0);
        glass += smoothstep(0.72, 0.98, depthNorm) * downW * m.p2.y * float3(1.0, 0.92, 0.86);

        // 边缘光线（方向权重 studio：上 1.0 / 下 0.85 /
        // 左 0.15 / 右 0.15，iOS 上下亮、侧边暗；深研 §9.4）+ 内侧漫射
        float studio = upW * upW * 1.0 + downW * downW * 0.85
                     + leftW * leftW * 0.15 + rightW * rightW * fall * 0.15;
        float rimLine = exp(-depth / 1.4);
        float rimGlow = exp(-depth / 4.5) * 0.18;
        glass += (rimLine * studio + rimGlow) * m.p1.z * 0.55;

        // 菲涅尔边缘增亮
        float edgeF = pow(1.0 - t, 2.0);
        glass += m.p3.y * edgeF * (0.4 + 0.6 * studio) * 0.22;

        // 外缘细描边（深色时内侧白线；浅色加 0.5pt 深色发丝线，iOS 27 同款）
        float border = exp(-depth / 0.8);
        if (u.darkMode > 0.5) {
            glass += border * 0.22;
        } else {
            glass *= (1.0 - border * 0.10);
            float hairline = 1.0 - smoothstep(0.0, 0.5, depth);
            glass *= (1.0 - hairline * 0.16);
        }

        color = glass;
    }

    return float4(color, 1.0);
}
