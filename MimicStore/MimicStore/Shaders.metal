// GlassLab 玻璃着色器 v2（2026-12-22 深研二轮，MimicStore 0.3.45 同步直搬）
// 模型对齐 iOS 27 真机实测（liquidglass.shayxo.dev iOS 27 测量日志，iPhone 13 / iOS 27.0
// 标定靶直测）：内向采样、位移幂曲线 p≈2.2 且采样图在外侧约 7dp 处折叠、
// 双路磨砂（约 30% 零模糊锐利路 + 70% σ≈15pt 宽模糊路，深度上恒定混合）、
// 边缘光上下双瓣（峰值 +0.26、半幅深 0.8pt、左右为零）、轮廓外侧暗线（侧边最强）、
// 色散为零、合成在 sRGB 编码空间。形状为超椭圆连续圆角（n≈3.26，extent=1.528r）。
// 旧径向弯曲模式保留兼容；边缘折射模式走 v2 模型。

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
    float refractionMode;   // 0=径向弯曲（旧） 1=边缘折射（v2） 2=关闭
};

struct ModuleUniform {
    float4 rect;    // x, y, w, h（点，左上原点）
    float4 p0;      // radius, bend, decay, frost（锐利路 mip）
    float4 p1;      // saturation, tint, rim, innerShadow
    float4 p2;      // topRefl, caustic, dispersion, mirrorGain
    float4 p3;      // mirrorReach, fresnel, shadow, bevel（折射带宽 pt）
    float4 p4;      // refractionMode, 0, 0, 0
    float4 p5;      // fillR, fillG, fillB, fillOpacity（填充层）
    float4 p6;      // peakDisp（峰值位移 pt，0=由 bend 推导）, profileP, sharpFrac, wideFrost（宽路 mip）
    float4 p7;      // veilLight, veilDark, contour（外侧暗轮廓强度）, 0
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

// 超椭圆连续圆角 SDF（近似）：圆角区用 p 范数，n=3.26、extent R=1.528r（iOS 连续曲率族）
static float sdSquircle(float2 p, float2 center, float2 halfSize, float r) {
    float R = max(r * 1.528, 0.001);
    float2 d = abs(p - center) - (halfSize - R);
    float2 qc = max(d, 0.0);
    const float n = 3.26;
    float corner = pow(pow(qc.x, n) + pow(qc.y, n), 1.0 / n);
    return corner + min(max(d.x, d.y), 0.0) - R;
}

// 旧普通圆角 SDF（径向模式兼容）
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
    float dark = u.darkMode > 0.5 ? 1.0 : 0.0;

    float3 base = wallpaper.sample(samp, uv, level(0.0)).rgb;
    float3 color = base;

    // 投影：紧贴式（实测影子只在元素下方数 pt 内），偏移与衰减随高小幅缩放
    for (int i = 0; i < u.moduleCount; i++) {
        ModuleUniform m = mods[i];
        float2 center = m.rect.xy + m.rect.zw * 0.5;
        float2 halfSize = m.rect.zw * 0.5;
        float yOff = 2.0 + 0.02 * m.rect.w;
        float sd = sdSquircle(p - float2(0.0, yOff), center, halfSize, m.p0.x);
        float rad = 6.0 + 0.06 * m.rect.w;
        float sh = clamp(1.0 - sd / rad, 0.0, 1.0);
        color *= (1.0 - m.p3.z * 0.5 * sh * sh);
    }

    // 轮廓外侧暗线（iOS 27 darkened edge）：在轮廓之外约 0.5pt 宽，侧边最强、上下极点为零
    for (int i = 0; i < u.moduleCount; i++) {
        ModuleUniform m = mods[i];
        if (m.p7.z <= 0.001) continue;
        float2 center = m.rect.xy + m.rect.zw * 0.5;
        float2 halfSize = m.rect.zw * 0.5;
        float sd = sdSquircle(p, center, halfSize, m.p0.x);
        if (sd <= 0.0 || sd > 1.6) continue;
        float eps = 1.0;
        float gx = sdSquircle(p + float2(eps, 0), center, halfSize, m.p0.x)
                 - sdSquircle(p - float2(eps, 0), center, halfSize, m.p0.x);
        float gy = sdSquircle(p + float2(0, eps), center, halfSize, m.p0.x)
                 - sdSquircle(p - float2(0, eps), center, halfSize, m.p0.x);
        float2 n = normalize(float2(gx, gy) + 1e-5);
        float sideW = pow(abs(n.x), 2.2);
        float g = exp(-pow((sd - 0.08) / 0.24, 2.0));
        float strength = mix(0.31, 0.61, dark);
        color *= (1.0 - m.p7.z * sideW * g * strength);
    }

    // 玻璃模块（后者压前者）
    for (int i = 0; i < u.moduleCount; i++) {
        ModuleUniform m = mods[i];
        float2 center = m.rect.xy + m.rect.zw * 0.5;
        float2 halfSize = m.rect.zw * 0.5;
        float minHalf = min(halfSize.x, halfSize.y);
        float height = m.rect.w;

        if (m.p4.x < 0.5) {
            // —— 旧径向弯曲模式（兼容旧预设，v1 公式原样） ——
            float2 normal;
            float sd = sdRoundRect(p, center, halfSize, m.p0.x, normal);
            if (sd > 0.0) continue;
            float depth = -sd;
            float t = clamp(depth / (0.7 * minHalf), 0.0, 1.0);
            float2 centerUV = (center / u.resolution) * u.uvScale + u.uvOffset;
            float pull = m.p0.y * pow(1.0 - t, m.p0.z);
            float2 bentUV = uv + (centerUV - uv) * pull;
            float2 dirUV = normalize(centerUV - uv + 1e-6);
            float2 off = dirUV * m.p2.z * pull * 0.02;
            // 双路磨砂 + 染色罩与边缘模式同口径：深度滑杆与九档透度（veil/sharpFrac/wideFrost）在径向模式照常生效
            float sharpFracR = clamp(m.p6.z + dark * 0.05, 0.0, 1.0);
            float wideFrostR = max(m.p6.w, m.p0.w);
            float3 sharpR;
            sharpR.r = wallpaper.sample(samp, bentUV + off, level(m.p0.w)).r;
            sharpR.g = wallpaper.sample(samp, bentUV,       level(m.p0.w)).g;
            sharpR.b = wallpaper.sample(samp, bentUV - off, level(m.p0.w)).b;
            float3 wideR;
            wideR.r = wallpaper.sample(samp, bentUV + off, level(wideFrostR)).r;
            wideR.g = wallpaper.sample(samp, bentUV,       level(wideFrostR)).g;
            wideR.b = wallpaper.sample(samp, bentUV - off, level(wideFrostR)).b;
            float3 glass = mix(wideR, sharpR, sharpFracR);
            glass = mix(float3(luma(glass)), glass, m.p1.x);
            glass = mix(glass, m.p5.rgb, clamp(m.p5.w, 0.0, 1.0));
            float reach = clamp(m.p3.x * height, 24.0, 96.0);
            float2 nUV = normal * reach / u.resolution * u.uvScale;
            float3 env = wallpaper.sample(samp, uv + nUV * 0.4, level(2.0)).rgb * 0.25
                       + wallpaper.sample(samp, uv + nUV * 0.7, level(2.0)).rgb * 0.35
                       + wallpaper.sample(samp, uv + nUV * 1.0, level(2.0)).rgb * 0.40;
            float mirrorBand = exp(-depth / (0.58 * minHalf));
            glass = mix(glass, env, clamp(mirrorBand * m.p2.w * 0.22, 0.0, 0.65));
            glass += max(env - base, 0.0) * mirrorBand * m.p2.w * 0.35;
            float veilR = dark > 0.5 ? m.p7.y : m.p7.x;
            veilR = max(veilR, m.p1.y);
            float3 veilColorR = dark > 0.5 ? float3(0.302) : float3(0.961);
            glass = mix(glass, veilColorR, clamp(veilR, 0.0, 1.0));
            float rightW = max(normal.x, 0.0);
            float leftW  = max(-normal.x, 0.0);
            float downW  = max(normal.y, 0.0);
            float upW    = max(-normal.y, 0.0);
            float fall = exp(-pow((p.y - center.y) / (0.25 * height), 2.0));
            float innerBand = pow(clamp(1.0 - depth / (0.5 * m.p3.w), 0.0, 1.0), 1.5);
            float innerDir = upW * 1.0 + leftW * 0.6 + rightW * 0.3 + downW * 0.15
                           + leftW * 0.8
                           + clamp(1.0 - abs(depth - 0.45 * m.p3.w) / (0.26 * m.p3.w), 0.0, 1.0)
                             * (rightW * 0.9 + upW * 0.5 + leftW * 0.4 + downW * 0.3) * 0.7;
            glass *= (1.0 - m.p1.w * innerBand * clamp(innerDir, 0.0, 1.6) * 0.28);
            float ny = (p.y - center.y) / halfSize.y;
            float topR = (1.0 - smoothstep(-0.05, 0.75, ny)) * (1.0 - normal.x * 0.12) * 0.6 + 0.02;
            glass += topR * m.p2.x * float3(1.0, 1.0, 0.72) * 0.30;
            float depthNorm = clamp(depth / minHalf, 0.0, 1.0);
            glass += smoothstep(0.72, 0.98, depthNorm) * downW * m.p2.y * float3(1.0, 0.92, 0.86);
            float studio = rightW * rightW * fall * 0.9 + downW * downW * 0.2 + leftW * leftW * 0.55;
            float rimLine = exp(-depth / 1.4);
            float rimGlow = exp(-depth / 4.5) * 0.18;
            glass += (rimLine * studio + rimGlow) * m.p1.z * 0.55;
            float edgeF = pow(1.0 - t, 2.0);
            glass += m.p3.y * edgeF * (0.4 + 0.6 * studio) * 0.22;
            float border = exp(-depth / 0.8);
            if (dark > 0.5) { glass += border * 0.22; } else { glass *= (1.0 - border * 0.10); }
            color = glass;
            continue;
        }

        // —— v2 边缘折射模型（iOS 27 实测对齐） ——
        float sd = sdSquircle(p, center, halfSize, m.p0.x);
        if (sd > 0.0) continue;
        float depth = -sd;

        float band = max(m.p3.w, 1.0);
        float peakDisp = m.p6.x > 0.01 ? m.p6.x : 2.0 * m.p0.y * band;
        float profileP = max(m.p6.y, 1.05);
        float sharpFrac = clamp(m.p6.z + dark * 0.05, 0.0, 1.0);
        float wideFrost = max(m.p6.w, m.p0.w);

        // 宽 ε 中心差分法线 + 中轴置信衰减（胶囊中线不断裂）
        float eps = clamp(band * 0.3, 0.5, 6.0);
        float gx = sdSquircle(p + float2(eps, 0), center, halfSize, m.p0.x)
                 - sdSquircle(p - float2(eps, 0), center, halfSize, m.p0.x);
        float gy = sdSquircle(p + float2(0, eps), center, halfSize, m.p0.x)
                 - sdSquircle(p - float2(0, eps), center, halfSize, m.p0.x);
        float2 grad = float2(gx, gy);
        float conf = length(grad) / (2.0 * eps);
        float2 normal = grad / max(length(grad), 1e-5);
        float axisFade = smoothstep(0.15, 0.80, conf);

        // 位移：幂曲线 |D| = M(1−depth/BW)^p，内向采样；M·p/BW>1 时采样图自然折叠
        float e = clamp(depth / band, 0.0, 1.0);
        float disp = (m.p4.x < 1.5) ? peakDisp * pow(1.0 - e, profileP) * axisFade : 0.0;
        float2 dispUV = normal * (disp / u.resolution) * u.uvScale;
        float2 bentUV = uv - dispUV;

        // 色散：实测为零；参数保留（×位移比例，0 时零采样差）
        float2 offUV = normal * (m.p2.z * disp * 0.06 / u.resolution) * u.uvScale;
        float3 sharp;
        sharp.r = wallpaper.sample(samp, bentUV + offUV, level(m.p0.w)).r;
        sharp.g = wallpaper.sample(samp, bentUV,         level(m.p0.w)).g;
        sharp.b = wallpaper.sample(samp, bentUV - offUV, level(m.p0.w)).b;
        float3 wide;
        wide.r = wallpaper.sample(samp, bentUV + offUV, level(wideFrost)).r;
        wide.g = wallpaper.sample(samp, bentUV,         level(wideFrost)).g;
        wide.b = wallpaper.sample(samp, bentUV - offUV, level(wideFrost)).b;

        // 双路磨砂：锐利路 + 宽模糊路，深度上恒定混合（实测无渐变）
        float3 transmitted = mix(wide, sharp, sharpFrac);
        transmitted = mix(float3(luma(transmitted)), transmitted, m.p1.x);
        transmitted = mix(transmitted, m.p5.rgb, clamp(m.p5.w, 0.0, 1.0));

        // 染色罩：浅色 α·245 / 深色 α·77（中性）；veil 优先，旧 tint 兜底
        float veil = dark > 0.5 ? m.p7.y : m.p7.x;
        veil = max(veil, m.p1.y);
        float3 veilColor = dark > 0.5 ? float3(0.302) : float3(0.961);
        float3 glass = mix(transmitted, veilColor, clamp(veil, 0.0, 1.0));

        // 可读性对比提升：硬边缘处整体抬升（实测浅色 +0.056 / 深色 +0.019，约 40pt 内衰减）
        float contrast = abs(luma(sharp) - luma(wide));
        glass += clamp(contrast * 1.4, 0.0, 0.06) * mix(1.0, 0.35, dark);

        // 菲涅尔环境反射（Schlick，F0=0.04）：斜率由位移导数代理，贡献封顶（实测边缘光与背景无关）
        float slope = (peakDisp * profileP / band) * pow(1.0 - e, profileP - 1.0) * axisFade;
        float cosT = 1.0 / sqrt(1.0 + slope * slope);
        float fres = 0.04 + 0.96 * pow(1.0 - cosT, 5.0);
        float reach = clamp(m.p3.x * height, 24.0, 96.0);
        float3 env = wallpaper.sample(samp, uv + normal * (reach * 0.5 / u.resolution) * u.uvScale, level(3.0)).rgb;
        glass += (env - glass) * clamp(fres * m.p3.y * 0.35, 0.0, 0.06);

        // 旧镜面反射（默认关；折叠已给出镜像带，此项仅作风格增益）
        if (m.p2.w > 0.001) {
            float mirrorBand = exp(-depth / (0.58 * minHalf));
            glass += max(env - base, 0.0) * mirrorBand * m.p2.w * 0.20;
        }

        // 内侧厚度暗线：受光斜面 lit≈band/5，暗线在 [lit, 2.2·lit]
        float lit = max(band / 5.0, 1.0);
        float innerLine = exp(-pow((depth - 1.6 * lit) / (0.9 * lit), 2.0));
        float innerEdge = exp(-depth / (0.5 * lit)) * 0.35;
        glass *= (1.0 - m.p1.w * (innerLine * 0.55 + innerEdge) * 0.30);

        // 顶部微反光（实测本体平坦，仅留极弱的顶部提亮）
        float ny = (p.y - center.y) / halfSize.y;
        glass += (1.0 - smoothstep(-0.05, 0.75, ny)) * m.p2.x * 0.05;

        // 底部焦散（实测无，参数保留默认 0）
        float downW = max(normal.y, 0.0);
        glass += smoothstep(0.72, 0.98, clamp(depth / minHalf, 0.0, 1.0)) * downW * m.p2.y * float3(1.0, 0.92, 0.86);

        // 边缘光：上下双瓣（光源正上、平行光），侧边为零；深度剖面按实测拟合
        float angTop = acos(clamp(-normal.y, -1.0, 1.0));
        float angBot = acos(clamp(normal.y, -1.0, 1.0));
        float wTop = pow(clamp(1.0 - angTop / 1.5707963, 0.0, 1.0), 1.3);
        float wBot = pow(clamp(1.0 - angBot / 1.5707963, 0.0, 1.0), 1.3) * 0.92;
        float lobe = max(wTop, wBot) * axisFade;
        float rimProf = 0.88 * exp(-pow(depth / 0.95, 2.0)) + 0.12 * exp(-depth / 4.5);
        glass += m.p1.z * 0.54 * rimProf * lobe;

        color = glass;
    }

    return float4(color, 1.0);
}
