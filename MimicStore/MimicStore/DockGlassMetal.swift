import SwiftUI
import MetalKit
import CoreImage

// MARK: - Dock 自研玻璃（0.3.37，0.3.45 换 v2 模型）
//
// GlassLab 同款 Metal 着色器 v2（Shaders.metal，iOS 27
// 真机实测模型）移植到 Dock：静态帧参数为液态玻璃9号
// （色调端实测基准）；编辑调参走 WidgetGlassParams
// 实时层。Dock 尺寸与圆角不走
// 参数里的 radiusValue，继续用 HomeLayout 的 iOS 实测表
// （15 Pro Max 430×932：边距 14pt、高 106pt、连续圆角 41pt）。
//
// 渲染方式：壁纸/外观/尺寸变化时离屏静态渲染一次整屏玻璃帧
// （与 0.3.31 模拟玻璃快照同一刷新键），Dock 按自身帧裁切
// 贴用；日常翻页/抖动只变换静态纹理，零逐帧 GPU 开销。
// Metal 不可用或渲染失败时回退 0.3.34 模拟玻璃。

/// Dock 玻璃参数（液态玻璃9号，iOS 27 实测基准，2026-12-22 定版）。
/// halo/hiThresh/loThresh 是 GlassLab 的字色迟滞参数，
/// Dock 无文字，不参与渲染，仅随参数组一并记录。
struct DockGlassParams {
    var refractionMode: Double = 0      // 径向弯曲（2026-12-22 九档定版）
    var bend: Double = 16.0 / 60.0
    var decay: Double = 12
    var frost: Double = 0
    var saturation: Double = 1.09
    var tint: Double = 0.52
    var rim: Double = 0.52
    var innerShadow: Double = 0.16
    var topRefl: Double = 0.10
    var caustic: Double = 0
    var dispersion: Double = 0
    var mirrorGain: Double = 0
    var mirrorReach: Double = 0.55
    var fresnel: Double = 0.35
    var shadow: Double = 0.30
    var bevel: Double = 30
    var hiThresh: Double = 0.52
    var loThresh: Double = 0.42
    var halo: Double = 0.35
    var peakDisp: Double = 16
    var profileP: Double = 2.2
    var sharpFrac: Double = 0.29
    var wideFrost: Double = 5.2
    var veilLight: Double = 0.52
    var veilDark: Double = 0.41
    var contour: Double = 1.0

    static let liquidGlass9 = DockGlassParams()
}

// MARK: - 与着色器对齐的结构体（与 GlassLab 同布局）

private struct DockGlassUniforms {
    var resolution: SIMD2<Float> = .zero
    var uvScale: SIMD2<Float> = SIMD2(1, 1)
    var uvOffset: SIMD2<Float> = .zero
    var bend: Float = 0
    var decay: Float = 0
    var frost: Float = 0
    var saturation: Float = 0
    var tint: Float = 0
    var rim: Float = 0
    var innerShadow: Float = 0
    var topRefl: Float = 0
    var caustic: Float = 0
    var dispersion: Float = 0
    var mirrorGain: Float = 0
    var mirrorReach: Float = 0
    var fresnel: Float = 0
    var shadow: Float = 0
    var bevel: Float = 0
    var darkMode: Float = 0
    var moduleCount: Int32 = 0
    var refractionMode: Float = 0
}

private struct DockModuleUniform {
    var rect: SIMD4<Float> = .zero      // x, y, w, h
    var p0: SIMD4<Float> = .zero        // radius, bend, decay, frost
    var p1: SIMD4<Float> = .zero        // saturation, tint, rim, innerShadow
    var p2: SIMD4<Float> = .zero        // topRefl, caustic, dispersion, mirrorGain
    var p3: SIMD4<Float> = .zero        // mirrorReach, fresnel, shadow, bevel
    var p4: SIMD4<Float> = .zero        // refractionMode, 0, 0, 0
    var p5: SIMD4<Float> = .zero        // fillR, fillG, fillB, fillOpacity（填充层，本参数组不用）
    var p6: SIMD4<Float> = .zero        // peakDisp, profileP, sharpFrac, wideFrost（v2）
    var p7: SIMD4<Float> = .zero        // veilLight, veilDark, contour, 0（v2）
}

// MARK: - 离屏静态渲染

enum DockGlassMetalRenderer {
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// 渲染整屏玻璃帧：壁纸为底、Dock 为唯一玻璃模块。
    /// 返回图与屏幕同尺寸（pt），scale 2。失败返回 nil（走回退）。
    static func render(wallpaper: UIImage, size: CGSize, dockFrame: CGRect,
                       cornerRadius: Double, dark: Bool,
                       params: DockGlassParams = .liquidGlass9) -> UIImage? {
        guard size.width > 0, size.height > 0,
              let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vfn = library.makeFunction(name: "glassVertex"),
              let ffn = library.makeFunction(name: "glassFragment") else {
            MimicDragLog.write("dockglass metal unavailable")
            return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vfn
        desc.fragmentFunction = ffn
        desc.colorAttachments[0].pixelFormat = .rgba8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc) else {
            MimicDragLog.write("dockglass pipeline failed")
            return nil
        }

        // 壁纸纹理：深色时先压黑 0.22，与壁纸层深色遮罩一致。
        guard let cg = darkened(wallpaper, dark: dark)?.cgImage else { return nil }
        let loader = MTKTextureLoader(device: device)
        let opts: [MTKTextureLoader.Option: Any] = [
            .generateMipmaps: true,
            .SRGB: false,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
        ]
        guard let wallpaperTexture = try? loader.newTexture(cgImage: cg, options: opts) else {
            MimicDragLog.write("dockglass texture failed")
            return nil
        }

        let scale: CGFloat = 2
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let targetDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        targetDesc.usage = [.renderTarget]
        targetDesc.storageMode = .shared
        guard let target = device.makeTexture(descriptor: targetDesc) else { return nil }

        // aspect-fill 变换（与 GlassLab fillTransform 同式）。
        let wallpaperAspect = Double(cg.width) / Double(cg.height)
        let viewAspect = Double(size.width / size.height)
        var uvScale = SIMD2<Float>(1, 1), uvOffset = SIMD2<Float>(0, 0)
        if wallpaperAspect > viewAspect {
            let sx = Float(viewAspect / wallpaperAspect)
            uvScale = SIMD2(sx, 1); uvOffset = SIMD2((1 - sx) / 2, 0)
        } else {
            let sy = Float(wallpaperAspect / viewAspect)
            uvScale = SIMD2(1, sy); uvOffset = SIMD2(0, (1 - sy) / 2)
        }

        var u = DockGlassUniforms()
        u.resolution = SIMD2(Float(size.width), Float(size.height))
        u.uvScale = uvScale
        u.uvOffset = uvOffset
        u.bend = Float(params.bend)
        u.decay = Float(params.decay)
        u.frost = Float(params.frost)
        u.saturation = Float(params.saturation)
        u.tint = Float(params.tint)
        u.rim = Float(params.rim)
        u.innerShadow = Float(params.innerShadow)
        u.topRefl = Float(params.topRefl)
        u.caustic = Float(params.caustic)
        u.dispersion = Float(params.dispersion)
        u.mirrorGain = Float(params.mirrorGain)
        u.mirrorReach = Float(params.mirrorReach)
        u.fresnel = Float(params.fresnel)
        u.shadow = Float(params.shadow)
        u.bevel = Float(params.bevel)
        u.darkMode = dark ? 1 : 0
        u.moduleCount = 1
        u.refractionMode = Float(params.refractionMode)

        var mod = DockModuleUniform()
        mod.rect = SIMD4(Float(dockFrame.minX), Float(dockFrame.minY),
                         Float(dockFrame.width), Float(dockFrame.height))
        mod.p0 = SIMD4(Float(cornerRadius), Float(params.bend), Float(params.decay), Float(params.frost))
        mod.p1 = SIMD4(Float(params.saturation), Float(params.tint), Float(params.rim), Float(params.innerShadow))
        mod.p2 = SIMD4(Float(params.topRefl), Float(params.caustic), Float(params.dispersion), Float(params.mirrorGain))
        mod.p3 = SIMD4(Float(params.mirrorReach), Float(params.fresnel), Float(params.shadow), Float(params.bevel))
        mod.p4 = SIMD4(Float(params.refractionMode), 0, 0, 0)
        mod.p5 = SIMD4(1, 1, 1, 0)
        mod.p6 = SIMD4(Float(params.peakDisp), Float(params.profileP), Float(params.sharpFrac), Float(params.wideFrost))
        mod.p7 = SIMD4(Float(params.veilLight), Float(params.veilDark), Float(params.contour), 0)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<DockGlassUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<DockGlassUniforms>.stride, index: 0)
        enc.setFragmentBytes(&mod, length: MemoryLayout<DockModuleUniform>.stride, index: 1)
        enc.setFragmentTexture(wallpaperTexture, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed else {
            MimicDragLog.write("dockglass render status=\(cmd.status.rawValue)")
            return nil
        }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buf in
            target.getBytes(buf.baseAddress!, bytesPerRow: width * 4,
                            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let out = CGImage(width: width, height: height, bitsPerComponent: 8,
                                bitsPerPixel: 32, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false,
                                intent: .defaultIntent) else { return nil }
        MimicDragLog.write("dockglass metal ok \(width)x\(height) radius=\(String(format: "%.1f", cornerRadius)) dark=\(dark)")
        return UIImage(cgImage: out, scale: scale, orientation: .up)
    }

    /// 深色压黑 0.22（与壁纸层 overlay 一致）；浅色原样返回。
    private static func darkened(_ image: UIImage, dark: Bool) -> UIImage? {
        guard dark, let cg = image.cgImage else { return image }
        var ci = CIImage(cgImage: cg)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.22)).cropped(to: ci.extent)
        ci = black.composited(over: ci)
        guard let out = ciContext.createCGImage(ci, from: ci.extent) else { return image }
        return UIImage(cgImage: out, scale: image.scale, orientation: .up)
    }
}

// MARK: - Dock 玻璃背景视图

/// Dock 玻璃帧的环境注入（与 simulatedGlassBackdrop 同通道方式）。
private struct DockGlassBackdropKey: EnvironmentKey {
    static let defaultValue: SimulatedGlassBackdrop? = nil
}

extension EnvironmentValues {
    var dockGlassBackdrop: SimulatedGlassBackdrop? {
        get { self[DockGlassBackdropKey.self] }
        set { self[DockGlassBackdropKey.self] = newValue }
    }
}

/// Dock 自研玻璃背景：按自身帧裁切 Metal 静态渲染帧，
/// 按 Dock 连续圆角裁剪，投影由 SwiftUI 补（着色器投影在
/// Dock 形状外，裁剪后不露出）。帧未就绪时回退模拟玻璃。
struct DockMetalGlassBackground: View {
    let cornerRadius: Double
    @Environment(\.dockGlassBackdrop) private var backdrop

    var body: some View {
        Group {
            if let backdrop {
                GeometryReader { geo in
                    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    let frame = geo.frame(in: .named(DesktopView.rootSpace))
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: backdrop.image)
                            .resizable()
                            .frame(width: backdrop.size.width, height: backdrop.size.height)
                            .position(
                                x: backdrop.size.width / 2 - frame.minX,
                                y: backdrop.size.height / 2 - frame.minY
                            )
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipShape(shape)
                    .drawingGroup(opaque: false)
                }
                .shadow(color: .black.opacity(0.20), radius: 12, y: 4)
            } else {
                SimulatedGlassBackground(cornerRadius: cornerRadius, style: .dock)
            }
        }
        .allowsHitTesting(false)
    }
}
