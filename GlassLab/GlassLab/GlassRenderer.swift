import SwiftUI
import MetalKit
import AVFoundation
import CoreVideo
import CoreImage

// MARK: - 与着色器对齐的结构体

struct GlassUniforms {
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

/// 每模块独立参数（与着色器 ModuleUniform 严格同布局，float4 打包）
struct ModuleUniform {
    var rect: SIMD4<Float> = .zero      // x, y, w, h
    var p0: SIMD4<Float> = .zero        // radius, bend, decay, frost
    var p1: SIMD4<Float> = .zero        // saturation, tint, rim, innerShadow
    var p2: SIMD4<Float> = .zero        // topRefl, caustic, dispersion, mirrorGain
    var p3: SIMD4<Float> = .zero        // mirrorReach, fresnel, shadow, bevel
    var p4: SIMD4<Float> = .zero        // refractionMode, 0, 0, 0
    var p5: SIMD4<Float> = .zero        // fillR, fillG, fillB, fillOpacity（填充层）
    var p6: SIMD4<Float> = .zero        // peakDisp, profileP, sharpFrac, wideFrost
    var p7: SIMD4<Float> = .zero        // veilLight, veilDark, contour, 0

    init(module m: GlassModule, params p: GlassParams, rect r: CGRect, radius: Double) {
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

// MARK: - SwiftUI 桥

struct GlassMetalView: UIViewRepresentable {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) var scheme
    @Environment(\.scenePhase) var scenePhase

    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = context.coordinator.device
        view.delegate = context.coordinator
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.colorPixelFormat = .bgra8Unorm
        view.contentScaleFactor = UIScreen.main.scale
        view.backgroundColor = .black
        context.coordinator.attach(view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let c = context.coordinator
        c.sync(params: state.params, modules: state.modules,
               radius: { state.effectiveRadius($0) },
               dark: scheme == .dark,
               wallpaperKind: state.wallpaperKind,
               wallpaperVersion: state.wallpaperVersion,
               sceneActive: scenePhase == .active)
        view.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let state: AppState
        let device: MTLDevice
        private let queue: MTLCommandQueue
        private var pipeline: MTLRenderPipelineState?
        private weak var view: MTKView?

        private var wallpaperTexture: MTLTexture?
        private var textureCache: CVMetalTextureCache?
        private var solidDark: Bool? = nil
        private var loadedKind: WallpaperKind? = nil
        private var loadedVersion: Int = -1

        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var videoOutput: AVPlayerItemVideoOutput?
        private var displayLink: CADisplayLink?
        private var lastLuminanceAt: CFTimeInterval = 0

        private var params = GlassParams()
        private var modules: [GlassModule] = []
        private var radiusFn: (GlassModule) -> Double = { $0.cornerRadius }
        private var dark = false
        private var sceneActive = true
        /// 32×32 亮度缩略图（行优先）
        private var luminanceGrid: [Float] = []
        private var gridW = 0, gridH = 0
        /// 壁纸宽高比（w/h），aspect-fill 用
        private var wallpaperAspect: CGFloat = 0

        init(state: AppState) {
            self.state = state
            guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else {
                fatalError("Metal unavailable")
            }
            device = dev
            queue = q
            super.init()
            buildPipeline()
            CVMetalTextureCacheCreate(nil, nil, dev, nil, &textureCache)
            NotificationCenter.default.addObserver(self, selector: #selector(powerChanged),
                                                   name: .NSProcessInfoPowerStateDidChange, object: nil)
        }

        func attach(_ v: MTKView) {
            view = v
            // 手势实时矩形变化时同帧重绘（不经 SwiftUI 发布通道）
            state.onLiveRectChange = { [weak v] in v?.setNeedsDisplay() }
        }

        private func buildPipeline() {
            guard let lib = device.makeDefaultLibrary(),
                  let vfn = lib.makeFunction(name: "glassVertex"),
                  let ffn = lib.makeFunction(name: "glassFragment") else { return }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: desc)
        }

        // MARK: 状态同步

        func sync(params: GlassParams, modules: [GlassModule], radius: @escaping (GlassModule) -> Double,
                  dark: Bool, wallpaperKind: WallpaperKind, wallpaperVersion: Int, sceneActive: Bool) {
            self.params = params
            self.modules = modules
            state.liveRectBox.clearMatching(modules: modules)
            self.radiusFn = radius
            self.sceneActive = sceneActive
            let darkChanged = dark != self.dark
            self.dark = dark
            if wallpaperKind != loadedKind || wallpaperVersion != loadedVersion || (wallpaperKind == .system && darkChanged) {
                loadedKind = wallpaperKind
                loadedVersion = wallpaperVersion
                reloadWallpaper(kind: wallpaperKind)
            }
            updatePlayback()
            recomputeLuminance()
        }

        @objc private func powerChanged() {
            DispatchQueue.main.async { [weak self] in self?.updatePlayback() }
        }

        private var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

        private func updatePlayback() {
            guard loadedKind == .video, let player else { stopLink(); return }
            if sceneActive && !lowPower {
                player.play()
                startLink()
            } else {
                player.pause()
                stopLink()
                view?.setNeedsDisplay()
            }
        }

        private func startLink() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopLink() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func tick() {
            pullVideoFrame()
            view?.setNeedsDisplay()
        }

        // MARK: 壁纸加载

        private func reloadWallpaper(kind: WallpaperKind) {
            stopLink()
            player?.pause()
            player = nil; looper = nil; videoOutput = nil
            switch kind {
            case .system:
                makeSolidTexture(dark: dark)
                setSolidLuminance(dark: dark)
            case .image:
                if let img = UIImage(contentsOfFile: state.wallpaperImageURL.path) {
                    makeImageTexture(img)
                    setImageLuminance(img)
                } else {
                    makeSolidTexture(dark: dark)
                    setSolidLuminance(dark: dark)
                }
            case .video:
                startVideo(url: state.wallpaperVideoURL)
            }
            view?.setNeedsDisplay()
        }

        private func makeSolidTexture(dark: Bool) {
            solidDark = dark
            wallpaperAspect = 0
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 4, height: 4, mipmapped: true)
            desc.usage = [.shaderRead, .renderTarget]
            guard let tex = device.makeTexture(descriptor: desc) else { return }
            let v: UInt8 = dark ? 0 : 255
            var px = [UInt8](repeating: v, count: 4 * 4 * 4)
            for i in stride(from: 3, to: px.count, by: 4) { px[i] = 255 }
            tex.replace(region: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0, withBytes: px, bytesPerRow: 16)
            generateMipmaps(tex)
            wallpaperTexture = tex
        }

        private func makeImageTexture(_ img: UIImage) {
            guard let cg = img.cgImage else { return }
            wallpaperAspect = CGFloat(cg.width) / CGFloat(cg.height)
            let loader = MTKTextureLoader(device: device)
            let opts: [MTKTextureLoader.Option: Any] = [
                .generateMipmaps: true,
                .SRGB: false,
                .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            ]
            wallpaperTexture = try? loader.newTexture(cgImage: cg, options: opts)
        }

        private func startVideo(url: URL) {
            let item = AVPlayerItem(url: url)
            let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ])
            item.add(out)
            let q = AVQueuePlayer()
            looper = AVPlayerLooper(player: q, templateItem: item)
            player = q
            videoOutput = out
            updatePlayback()
            pullVideoFrame()
        }

        private func pullVideoFrame() {
            guard let out = videoOutput, let player else { return }
            let t = player.currentTime()
            guard out.hasNewPixelBuffer(forItemTime: t),
                  let pb = out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil),
                  let cache = textureCache else { return }
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            wallpaperAspect = CGFloat(w) / CGFloat(h)
            var cvTex: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                nil, cache, pb, nil, .bgra8Unorm, w, h, 0, &cvTex)
            guard status == kCVReturnSuccess, let cvTex, let src = CVMetalTextureGetTexture(cvTex) else { return }
            ensureWallpaperTexture(width: w, height: h)
            guard let dst = wallpaperTexture, let cmd = queue.makeCommandBuffer(),
                  let blit = cmd.makeBlitCommandEncoder() else { return }
            blit.copy(from: src, sourceSlice: 0, sourceLevel: 0,
                      sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                      sourceSize: MTLSize(width: w, height: h, depth: 1),
                      to: dst, destinationSlice: 0, destinationLevel: 0,
                      destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.generateMipmaps(for: dst)
            blit.endEncoding()
            cmd.commit()
            let now = CACurrentMediaTime()
            if now - lastLuminanceAt > 0.5 {
                lastLuminanceAt = now
                setPixelBufferLuminance(pb)
            }
        }

        private func ensureWallpaperTexture(width: Int, height: Int) {
            if let t = wallpaperTexture, t.width == width, t.height == height, t.mipmapLevelCount > 1 { return }
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true)
            desc.usage = [.shaderRead, .shaderWrite]
            desc.storageMode = .private
            wallpaperTexture = device.makeTexture(descriptor: desc)
        }

        private func generateMipmaps(_ tex: MTLTexture) {
            guard let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() else { return }
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmd.commit()
        }

        // MARK: 亮度缩略图

        private func setSolidLuminance(dark: Bool) {
            gridW = 1; gridH = 1
            luminanceGrid = [dark ? 0.05 : 0.95]
        }

        private func setImageLuminance(_ img: UIImage) {
            guard let cg = img.cgImage else { return }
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
            recomputeLuminance()
        }

        private func setPixelBufferLuminance(_ pb: CVPixelBuffer) {
            let w = 32, h = 32
            let ci = CIImage(cvPixelBuffer: pb)
            let ctx = CIContext(options: [.workingColorSpace: NSNull()])
            let scaled = ci.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / ci.extent.width,
                                                              y: CGFloat(h) / ci.extent.height))
            var px = [UInt8](repeating: 0, count: w * h * 4)
            ctx.render(scaled, toBitmap: &px, rowBytes: w * 4,
                       bounds: CGRect(x: 0, y: 0, width: w, height: h),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            gridW = w; gridH = h
            luminanceGrid = (0..<(w * h)).map { i in
                (0.299 * Float(px[i * 4]) + 0.587 * Float(px[i * 4 + 1]) + 0.114 * Float(px[i * 4 + 2])) / 255
            }
            recomputeLuminance()
        }

        private func recomputeLuminance() {
            // 拖动中跳过亮度重算（避免中途字色翻转引起重渲染抖动），提交后 sync 会重算
            guard state.liveRectBox.snapshot().isEmpty else { return }
            guard !luminanceGrid.isEmpty, let view, view.bounds.width > 0 else { return }
            let bw = Double(view.bounds.width), bh = Double(view.bounds.height)
            var result: [UUID: Double] = [:]
            for m in modules {
                // 屏幕点 → aspect-fill 后的纹理归一化坐标
                let (scale, offset) = fillTransform(viewSize: view.bounds.size)
                let x0 = (m.x / bw) * scale.x + offset.x
                let x1 = ((m.x + m.w) / bw) * scale.x + offset.x
                let y0 = (m.y / bh) * scale.y + offset.y
                let y1 = ((m.y + m.h) / bh) * scale.y + offset.y
                let gx0 = max(0, Int(x0 * Double(gridW))), gx1 = min(gridW - 1, Int(x1 * Double(gridW)))
                let gy0 = max(0, Int(y0 * Double(gridH))), gy1 = min(gridH - 1, Int(y1 * Double(gridH)))
                guard gx1 >= gx0, gy1 >= gy0 else { continue }
                var sum: Float = 0, n: Float = 0
                for gy in gy0...gy1 {
                    for gx in gx0...gx1 {
                        sum += luminanceGrid[gy * gridW + gx]; n += 1
                    }
                }
                result[m.id] = Double(sum / max(n, 1))
            }
            let lum = result
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if lum != self.state.moduleLuminance {
                    self.state.moduleLuminance = lum
                }
            }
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

        // MARK: 绘制

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            recomputeLuminance()
            view.setNeedsDisplay()
        }

        func draw(in view: MTKView) {
            guard let pipeline, let drawable = view.currentDrawable,
                  let rpd = view.currentRenderPassDescriptor,
                  let cmd = queue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
            let size = view.bounds.size
            let (scale, offset) = fillTransform(viewSize: size)
            var u = GlassUniforms()
            u.resolution = SIMD2(Float(size.width), Float(size.height))
            u.uvScale = SIMD2(Float(scale.x), Float(scale.y))
            u.uvOffset = SIMD2(Float(offset.x), Float(offset.y))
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
            u.refractionMode = Float(params.refractionMode.rawValue)
            let capped = Array(modules.prefix(32))
            u.moduleCount = Int32(capped.count)
            // 拖动/拉伸中以实时矩形盒为准，与覆盖层 offset 同帧对齐
            let liveRects = state.liveRectBox.snapshot()
            var mods = capped.map { m -> ModuleUniform in
                let r = liveRects[m.id] ?? m.rect
                // 每模块独立参数：快照优先，旧数据回退全局模板
                return ModuleUniform(module: m, params: m.params ?? params, rect: r, radius: radiusFn(m))
            }
            if mods.isEmpty { mods = [ModuleUniform()] }
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBytes(&u, length: MemoryLayout<GlassUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<GlassUniforms>.stride, index: 0)
            enc.setFragmentBytes(&mods, length: MemoryLayout<ModuleUniform>.stride * mods.count, index: 1)
            if let tex = wallpaperTexture {
                enc.setFragmentTexture(tex, index: 0)
            }
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }
}
