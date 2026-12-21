import SwiftUI
import MetalKit
import CoreImage

// MARK: - 小组件玻璃实时渲染（0.3.38）
//
// GlassLab 同款 Metal 着色器（Shaders.metal，与 Dock 共用）
// 实时渲染桌面小组件与 Dock：MTKView 暂停态 + 按需重绘——
// 调参滑杆一动，参数经 @Published 触发 SwiftUI 更新 →
// updateUIView → setNeedsDisplay，着色器同帧重绘（实时）；
// 不调参时零逐帧开销（静态等效，省电）。拖动/拉伸走
// LiveRectBox 直读通道，与手势同帧对齐（GlassLab 同款）。
// Metal 不可用时 available=false，视图层回退材质/静态帧。

// MARK: - 与着色器对齐的结构体（与 GlassLab/Dock 同布局）

private struct WidgetGlassUniforms {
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

private struct WidgetModuleUniform {
    var rect: SIMD4<Float> = .zero      // x, y, w, h
    var p0: SIMD4<Float> = .zero        // radius, bend, decay, frost
    var p1: SIMD4<Float> = .zero        // saturation, tint, rim, innerShadow
    var p2: SIMD4<Float> = .zero        // topRefl, caustic, dispersion, mirrorGain
    var p3: SIMD4<Float> = .zero        // mirrorReach, fresnel, shadow, bevel
    var p4: SIMD4<Float> = .zero        // refractionMode, 0, 0, 0
    var p5: SIMD4<Float> = .zero        // fillR, fillG, fillB, fillOpacity（填充层）
    var p6: SIMD4<Float> = .zero        // peakDisp, profileP, sharpFrac, wideFrost（v2）
    var p7: SIMD4<Float> = .zero        // veilLight, veilDark, contour, 0（v2）

    init(params p: WidgetGlassParams, rect r: CGRect, radius: Double) {
        rect = SIMD4(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height))
        p0 = SIMD4(Float(radius), Float(p.bend), Float(p.decay), Float(p.frost))
        p1 = SIMD4(Float(p.saturation), Float(p.tint), Float(p.rim), Float(p.innerShadow))
        p2 = SIMD4(Float(p.topRefl), Float(p.caustic), Float(p.dispersion), Float(p.mirrorGain))
        p3 = SIMD4(Float(p.mirrorReach), Float(p.fresnel), Float(p.shadow), Float(p.bevel))
        p4 = SIMD4(Float(p.refractionMode.rawValue), 0, 0, 0)
        let rgb = Self.rgb(p.fillColorHex)
        p5 = SIMD4(rgb.x, rgb.y, rgb.z, Float(p.fillOpacity))
        p6 = SIMD4(Float(p.peakDisp), Float(p.profileP), Float(p.sharpFrac), Float(p.wideFrost))
        p7 = SIMD4(Float(p.veilLight), Float(p.veilDark), Float(p.contour), 0)
    }

    /// #RRGGBB → RGB（0...1），解析失败回退白色
    private static func rgb(_ hex: String) -> SIMD3<Float> {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        guard Scanner(string: s).scanHexInt64(&v), s.count == 6 else { return SIMD3(1, 1, 1) }
        return SIMD3(Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
    }

    init() {}
}

// MARK: - 共享引擎（设备/管线/壁纸纹理/亮度网格全局一份）

final class WidgetGlassEngine {
    static let shared = WidgetGlassEngine()

    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var wallpaperTexture: MTLTexture?
    private var wallpaperAspect: CGFloat = 0
    private var loadedWallpaperID: ObjectIdentifier?
    private var loadedDark: Bool?
    private var luminanceGrid: [Float] = []
    private var gridW = 0, gridH = 0
    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    var available: Bool { pipeline != nil && wallpaperTexture != nil }

    /// 已挂载的 Metal 视图（弱引用表）：拖动实时矩形变化时同帧重绘
    private var liveViews: [ObjectIdentifier: WeakMTKView] = [:]

    private final class WeakMTKView {
        weak var view: MTKView?
        init(_ v: MTKView) { view = v }
    }

    func register(_ view: MTKView) {
        liveViews[ObjectIdentifier(view)] = WeakMTKView(view)
    }

    /// 全部 Metal 视图立即重绘（拖动/拉伸与手势同帧）
    func redrawAll() {
        liveViews = liveViews.filter { $0.value.view != nil }
        for box in liveViews.values { box.view?.setNeedsDisplay() }
    }

    private init() {
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        if let device, let lib = device.makeDefaultLibrary(),
           let vfn = lib.makeFunction(name: "glassVertex"),
           let ffn = lib.makeFunction(name: "glassFragment") {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: desc)
        }
        if pipeline == nil {
            MimicDragLog.write("widgetglass metal unavailable")
        }
    }

    /// 同步壁纸纹理：图或深浅变化时重载（深色压黑 0.22，与壁纸层一致）
    func syncWallpaper(image: UIImage?, dark: Bool) {
        let id = image.map { ObjectIdentifier($0) }
        guard id != loadedWallpaperID || dark != loadedDark else { return }
        loadedWallpaperID = id
        loadedDark = dark
        guard let device, let image, let cg = darkened(image, dark: dark)?.cgImage else {
            wallpaperTexture = nil
            return
        }
        wallpaperAspect = CGFloat(cg.width) / CGFloat(cg.height)
        let loader = MTKTextureLoader(device: device)
        let opts: [MTKTextureLoader.Option: Any] = [
            .generateMipmaps: true,
            .SRGB: false,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
        ]
        wallpaperTexture = try? loader.newTexture(cgImage: cg, options: opts)
        setImageLuminance(cg)
    }

    /// 深色压黑 0.22（与壁纸层 overlay、Dock 静态渲染一致）
    private func darkened(_ image: UIImage, dark: Bool) -> UIImage? {
        guard dark, let cg = image.cgImage else { return image }
        var ci = CIImage(cgImage: cg)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.22)).cropped(to: ci.extent)
        ci = black.composited(over: ci)
        guard let out = ciContext.createCGImage(ci, from: ci.extent) else { return image }
        return UIImage(cgImage: out, scale: image.scale, orientation: .up)
    }

    private func fillTransform(viewSize: CGSize) -> (scale: SIMD2<Double>, offset: SIMD2<Double>) {
        guard wallpaperAspect > 0, viewSize.width > 0, viewSize.height > 0 else {
            return (SIMD2(1, 1), SIMD2(0, 0))
        }
        let viewAspect = Double(viewSize.width / viewSize.height)
        let aspect = Double(wallpaperAspect)
        if aspect > viewAspect {
            let sx = viewAspect / aspect
            return (SIMD2(sx, 1), SIMD2((1 - sx) / 2, 0))
        } else {
            let sy = aspect / viewAspect
            return (SIMD2(1, sy), SIMD2(0, (1 - sy) / 2))
        }
    }

    // MARK: 亮度缩略图（字色迟滞用）

    private func setImageLuminance(_ cg: CGImage) {
        let w = 32, h = 32
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        gridW = w; gridH = h
        luminanceGrid = (0..<(w * h)).map { i in
            (0.299 * Float(px[i * 4]) + 0.587 * Float(px[i * 4 + 1]) + 0.114 * Float(px[i * 4 + 2])) / 255
        }
    }

    /// 模块矩形（视图坐标）→ 壁纸平均亮度
    func luminance(forRect r: CGRect, viewSize: CGSize) -> Double? {
        guard !luminanceGrid.isEmpty, viewSize.width > 0, viewSize.height > 0 else { return nil }
        let (scale, offset) = fillTransform(viewSize: viewSize)
        let bw = Double(viewSize.width), bh = Double(viewSize.height)
        let x0 = (Double(r.minX) / bw) * scale.x + offset.x
        let x1 = (Double(r.maxX) / bw) * scale.x + offset.x
        let y0 = (Double(r.minY) / bh) * scale.y + offset.y
        let y1 = (Double(r.maxY) / bh) * scale.y + offset.y
        let gx0 = max(0, Int(x0 * Double(gridW))), gx1 = min(gridW - 1, Int(x1 * Double(gridW)))
        let gy0 = max(0, Int(y0 * Double(gridH))), gy1 = min(gridH - 1, Int(y1 * Double(gridH)))
        guard gx1 >= gx0, gy1 >= gy0 else { return nil }
        var sum: Float = 0, n: Float = 0
        for gy in gy0...gy1 {
            for gx in gx0...gx1 {
                sum += luminanceGrid[gy * gridW + gx]; n += 1
            }
        }
        return Double(sum / max(n, 1))
    }

    // MARK: 绘制

    /// 渲染一组模块（rect 为视图坐标；globals 取首个模块参数作全局档，
    /// 与 GlassLab 一致：着色器逐模块读 p0–p5，全局档仅作兜底）
    func draw(in view: MTKView, modules: [(rect: CGRect, params: WidgetGlassParams, radius: Double)], dark: Bool) {
        guard let pipeline, let queue, let drawable = view.currentDrawable,
              let rpd = view.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let (scale, offset) = fillTransform(viewSize: size)
        let g = modules.first?.params ?? WidgetGlassParams()
        var u = WidgetGlassUniforms()
        u.resolution = SIMD2(Float(size.width), Float(size.height))
        u.uvScale = SIMD2(Float(scale.x), Float(scale.y))
        u.uvOffset = SIMD2(Float(offset.x), Float(offset.y))
        u.bend = Float(g.bend)
        u.decay = Float(g.decay)
        u.frost = Float(g.frost)
        u.saturation = Float(g.saturation)
        u.tint = Float(g.tint)
        u.rim = Float(g.rim)
        u.innerShadow = Float(g.innerShadow)
        u.topRefl = Float(g.topRefl)
        u.caustic = Float(g.caustic)
        u.dispersion = Float(g.dispersion)
        u.mirrorGain = Float(g.mirrorGain)
        u.mirrorReach = Float(g.mirrorReach)
        u.fresnel = Float(g.fresnel)
        u.shadow = Float(g.shadow)
        u.bevel = Float(g.bevel)
        u.darkMode = dark ? 1 : 0
        u.refractionMode = Float(g.refractionMode.rawValue)
        let capped = Array(modules.prefix(32))
        enc.setRenderPipelineState(pipeline)
        if let tex = wallpaperTexture {
            enc.setFragmentTexture(tex, index: 0)
        }
        // 按模块裁剪逐个绘制（scissor = 模块矩形 + 投影边距）：
        // 成本随玻璃面积走，不随模块数 × 全屏走（深研 §9.4）。
        // 无模块时不绘制：drawable 以透明清屏呈现，壁纸层
        // 直接透出（旧版整屏画壁纸采样，与壁纸层重复）。
        let pixelScale = view.contentScaleFactor
        let drawableSize = view.drawableSize
        if !capped.isEmpty {
            for module in capped {
                u.moduleCount = 1
                var mods = [WidgetModuleUniform(params: module.params, rect: module.rect, radius: module.radius)]
                enc.setVertexBytes(&u, length: MemoryLayout<WidgetGlassUniforms>.stride, index: 0)
                enc.setFragmentBytes(&u, length: MemoryLayout<WidgetGlassUniforms>.stride, index: 0)
                enc.setFragmentBytes(&mods, length: MemoryLayout<WidgetModuleUniform>.stride, index: 1)
                let margin: CGFloat = 28
                let sx = max(0, Int((module.rect.minX - margin) * pixelScale))
                let sy = max(0, Int((module.rect.minY - margin) * pixelScale))
                let ex = min(Int(drawableSize.width), Int((module.rect.maxX + margin) * pixelScale))
                let ey = min(Int(drawableSize.height), Int((module.rect.maxY + margin) * pixelScale))
                if ex > sx, ey > sy {
                    enc.setScissorRect(MTLScissorRect(x: sx, y: sy, width: ex - sx, height: ey - sy))
                }
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        }
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: 静态烘焙（非编辑态：参数/壁纸/尺寸不变时只渲染一次）

    private var bakeCache: [String: UIImage] = [:]

    /// 把一组模块烘焙成一张图（全视图尺寸，透明底，只含玻璃与投影）。
    /// key 相同直接回缓存，不再走 GPU（省电；深研 §9.4）。
    func bake(modules: [(rect: CGRect, params: WidgetGlassParams, radius: Double)],
              size: CGSize, dark: Bool, key: String) -> UIImage? {
        if let cached = bakeCache[key] { return cached }
        guard let device, let pipeline, let queue, size.width > 0, size.height > 0 else { return nil }
        let scale = UIScreen.main.scale
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0 else { return nil }
        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        texDesc.usage = [.renderTarget, .shaderRead]
        texDesc.storageMode = .shared
        guard let target = device.makeTexture(descriptor: texDesc) else { return nil }
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = target
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rpd.colorAttachments[0].storeAction = .store
        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return nil }
        let (uvScale, uvOffset) = fillTransform(viewSize: size)
        let g = modules.first?.params ?? WidgetGlassParams()
        var u = WidgetGlassUniforms()
        u.resolution = SIMD2(Float(size.width), Float(size.height))
        u.uvScale = SIMD2(Float(uvScale.x), Float(uvScale.y))
        u.uvOffset = SIMD2(Float(uvOffset.x), Float(uvOffset.y))
        u.bend = Float(g.bend); u.decay = Float(g.decay); u.frost = Float(g.frost)
        u.saturation = Float(g.saturation); u.tint = Float(g.tint); u.rim = Float(g.rim)
        u.innerShadow = Float(g.innerShadow); u.topRefl = Float(g.topRefl); u.caustic = Float(g.caustic)
        u.dispersion = Float(g.dispersion); u.mirrorGain = Float(g.mirrorGain); u.mirrorReach = Float(g.mirrorReach)
        u.fresnel = Float(g.fresnel); u.shadow = Float(g.shadow); u.bevel = Float(g.bevel)
        u.darkMode = dark ? 1 : 0
        u.refractionMode = Float(g.refractionMode.rawValue)
        enc.setRenderPipelineState(pipeline)
        if let tex = wallpaperTexture { enc.setFragmentTexture(tex, index: 0) }
        // 烘焙只画玻璃本体（投影在烘焙图里以透明底呈现不成立，
        // 着色器输出 alpha=1 会盖住壁纸）——烘焙图整图即玻璃采样结果，
        // 显示时按模块圆角裁切，故这里逐模块 scissor 绘制即可。
        for module in modules.prefix(32) {
            u.moduleCount = 1
            var mods = [WidgetModuleUniform(params: module.params, rect: module.rect, radius: module.radius)]
            enc.setVertexBytes(&u, length: MemoryLayout<WidgetGlassUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<WidgetGlassUniforms>.stride, index: 0)
            enc.setFragmentBytes(&mods, length: MemoryLayout<WidgetModuleUniform>.stride, index: 1)
            let margin: CGFloat = 28
            let sx = max(0, Int((module.rect.minX - margin) * scale))
            let sy = max(0, Int((module.rect.minY - margin) * scale))
            let ex = min(w, Int((module.rect.maxX + margin) * scale))
            let ey = min(h, Int((module.rect.maxY + margin) * scale))
            if ex > sx, ey > sy {
                enc.setScissorRect(MTLScissorRect(x: sx, y: sy, width: ex - sx, height: ey - sy))
            }
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        target.getBytes(&bytes, bytesPerRow: w * 4,
                        from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false,
                               intent: .defaultIntent) else { return nil }
        let image = UIImage(cgImage: cg, scale: scale, orientation: .up)
        if bakeCache.count > 24 { bakeCache.removeAll() }
        bakeCache[key] = image
        return image
    }
}

// MARK: - 每页小组件 Metal 层

/// 某页的小组件玻璃层（全页尺寸、不可交互）：参数/模块变化即重绘。
struct WidgetPageMetalView: UIViewRepresentable {
    let page: Int
    let modules: [WidgetModule]
    let globalParams: WidgetGlassParams
    let wallpaperImage: UIImage?
    let dark: Bool
    let liveRectBox: WidgetLiveRectBox
    let radiusFor: (WidgetModule) -> Double

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.delegate = context.coordinator
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.colorPixelFormat = .bgra8Unorm
        view.contentScaleFactor = UIScreen.main.scale
        view.backgroundColor = .clear
        // 透明清屏：scissor 外区域必须透明透出壁纸，默认不透明
        // 黑清屏会把整页壁纸盖成黑底（0.3.44 修）
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        context.coordinator.view = view
        WidgetGlassEngine.shared.register(view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let c = context.coordinator
        // 视图复用时也要在实时重绘注册表里（拖动同帧重绘通道）
        WidgetGlassEngine.shared.register(view)
        c.modules = modules
        c.globalParams = globalParams
        c.dark = dark
        c.liveRectBox = liveRectBox
        c.radiusFor = radiusFor
        WidgetGlassEngine.shared.syncWallpaper(image: wallpaperImage, dark: dark)
        view.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        weak var view: MTKView?
        var modules: [WidgetModule] = []
        var globalParams: WidgetGlassParams = WidgetGlassParams()
        var dark = false
        var liveRectBox: WidgetLiveRectBox?
        var radiusFor: (WidgetModule) -> Double = { $0.cornerRadius }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay()
        }

        func draw(in view: MTKView) {
            let live = liveRectBox?.snapshot() ?? [:]
            let list = modules.map { m in
                (rect: live[m.id] ?? m.rect, params: m.params ?? globalParams, radius: radiusFor(m))
            }
            WidgetGlassEngine.shared.draw(in: view, modules: list, dark: dark)
        }
    }
}

// MARK: - 表面玻璃（文件夹/胶囊/编辑面板/弹窗，0.3.39）

/// 任意桌面表面的自研玻璃：rect 为桌面坐标，渲染按 rect
/// 裁切采样壁纸。编辑调参时实时重绘；非编辑时静态烘焙
/// （参数/壁纸/尺寸不变只渲染一次）。Metal 不可用回退 nil，
/// 调用方走模拟玻璃/材质。
struct SurfaceGlassView: View {
    let rect: CGRect
    let cornerRadius: Double
    let params: WidgetGlassParams
    let wallpaperImage: UIImage?
    let dark: Bool
    let viewSize: CGSize
    /// true=实时渲染（编辑调参中），false=静态烘焙
    let live: Bool

    var body: some View {
        Group {
            if live {
                DockLiveMetalView(dockFrame: rect, cornerRadius: cornerRadius,
                                  params: params, wallpaperImage: wallpaperImage, dark: dark)
                    .frame(width: viewSize.width, height: viewSize.height)
                    .mask {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
            } else if let baked = bakedImage {
                Image(uiImage: baked)
                    .resizable()
                    .frame(width: viewSize.width, height: viewSize.height)
                    .mask {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                    .shadow(color: .black.opacity(0.18 * params.shadow / 0.15), radius: 10, y: 3)
            }
        }
        .allowsHitTesting(false)
    }

    private var bakedImage: UIImage? {
        let engine = WidgetGlassEngine.shared
        engine.syncWallpaper(image: wallpaperImage, dark: dark)
        guard engine.available else { return nil }
        let key = "surface|\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))|\(cornerRadius)|\(dark)|\(params.exportJSON().hashValue)|\(Int(viewSize.width))x\(Int(viewSize.height))|\(wallpaperImage.map { ObjectIdentifier($0).hashValue } ?? 0)"
        return engine.bake(modules: [(rect: rect, params: params, radius: cornerRadius)],
                           size: viewSize, dark: dark, key: key)
    }
}

/// 表面玻璃的局部裁切版：视图尺寸就是 rect 尺寸，内部把
/// 全屏渲染结果偏移到 rect 对应区域再裁切。给文件夹面板、
/// 编辑胶囊、菜单卡这类「background 垫在内容下」的玻璃面用。
struct SurfaceGlassCropView: View {
    let rect: CGRect
    let cornerRadius: Double
    let params: WidgetGlassParams
    let wallpaperImage: UIImage?
    let dark: Bool
    let viewSize: CGSize
    let live: Bool

    var body: some View {
        Group {
            if live {
                DockLiveMetalView(dockFrame: rect, cornerRadius: cornerRadius,
                                  params: params, wallpaperImage: wallpaperImage, dark: dark)
                    .frame(width: viewSize.width, height: viewSize.height)
                    .offset(x: -rect.minX, y: -rect.minY)
            } else if let baked = bakedImage {
                Image(uiImage: baked)
                    .resizable()
                    .frame(width: viewSize.width, height: viewSize.height)
                    .offset(x: -rect.minX, y: -rect.minY)
            }
        }
        .frame(width: max(rect.width, 0), height: max(rect.height, 0), alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
    }

    private var bakedImage: UIImage? {
        let engine = WidgetGlassEngine.shared
        engine.syncWallpaper(image: wallpaperImage, dark: dark)
        guard engine.available else { return nil }
        let key = "surface|\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))|\(cornerRadius)|\(dark)|\(params.exportJSON().hashValue)|\(Int(viewSize.width))x\(Int(viewSize.height))|\(wallpaperImage.map { ObjectIdentifier($0).hashValue } ?? 0)"
        return engine.bake(modules: [(rect: rect, params: params, radius: cornerRadius)],
                           size: viewSize, dark: dark, key: key)
    }
}

// MARK: - Dock 实时玻璃层

/// Dock 玻璃实时层（全屏尺寸、不可交互，SwiftUI 按 Dock 圆角裁切）：
/// 参数变化即重绘；几何走 HomeLayout 实测表，不走参数圆角。
struct DockLiveMetalView: UIViewRepresentable {
    let dockFrame: CGRect
    let cornerRadius: Double
    let params: WidgetGlassParams
    let wallpaperImage: UIImage?
    let dark: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.delegate = context.coordinator
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.colorPixelFormat = .bgra8Unorm
        view.contentScaleFactor = UIScreen.main.scale
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        WidgetGlassEngine.shared.register(view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let c = context.coordinator
        c.dockFrame = dockFrame
        c.cornerRadius = cornerRadius
        c.params = params
        c.dark = dark
        WidgetGlassEngine.shared.syncWallpaper(image: wallpaperImage, dark: dark)
        view.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        var dockFrame: CGRect = .zero
        var cornerRadius: Double = 41
        var params: WidgetGlassParams = WidgetGlassParams()
        var dark = false

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay()
        }

        func draw(in view: MTKView) {
            WidgetGlassEngine.shared.draw(
                in: view,
                modules: [(rect: dockFrame, params: params, radius: cornerRadius)],
                dark: dark)
        }
    }
}
