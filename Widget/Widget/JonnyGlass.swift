import SwiftUI
import MetalKit

/// Jonny 玻璃背景（1.0.3）：GlassLab 同款 Metal 着色器 + Jonny 2026-12-21
/// 调定参数（边缘折射、无磨砂无染色、rim 0.833、mirrorGain 2.155、
/// saturation 1.184、圆角 24），iOS 16 可用，替代系统材质背景。
/// 只在尺寸或深浅变化时重绘，不常驻渲染（省电）。Metal 不可用时回退系统材质。
struct JonnyGlassBackground: View {
    var cornerRadius: CGFloat = 24

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if JonnyGlassRenderer.isAvailable {
            JonnyGlassMetalView(cornerRadius: cornerRadius, dark: scheme == .dark)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                )
        }
    }
}

private struct JonnyGlassUniforms {
    var resolution: SIMD2<Float> = .zero
    var cornerRadius: Float = 24
    var darkMode: Float = 0
}

private struct JonnyGlassMetalView: UIViewRepresentable {
    var cornerRadius: CGFloat
    var dark: Bool

    func makeCoordinator() -> JonnyGlassRenderer { JonnyGlassRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = context.coordinator.device
        view.delegate = context.coordinator
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.colorPixelFormat = .bgra8Unorm
        view.contentScaleFactor = UIScreen.main.scale
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        context.coordinator.cornerRadius = Float(cornerRadius)
        context.coordinator.dark = dark
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.cornerRadius = Float(cornerRadius)
        context.coordinator.dark = dark
        view.setNeedsDisplay()
    }
}

/// 玻璃渲染器：底纹为程序生成的柔和彩色渐变（深浅两版），
/// 着色器在其上做边缘折射/镜面/边缘光，与 GlassLab 同一手法。
final class JonnyGlassRenderer: NSObject, MTKViewDelegate {
    static var isAvailable: Bool { MTLCreateSystemDefaultDevice() != nil }

    let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var lightTexture: MTLTexture?
    private var darkTexture: MTLTexture?

    var cornerRadius: Float = 24
    var dark = false

    override init() {
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        super.init()
        buildPipeline()
    }

    private func buildPipeline() {
        guard let device,
              let lib = device.makeDefaultLibrary(),
              let vfn = lib.makeFunction(name: "jonnyGlassVertex"),
              let ffn = lib.makeFunction(name: "jonnyGlassFragment") else { return }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vfn
        desc.fragmentFunction = ffn
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .one
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try? device.makeRenderPipelineState(descriptor: desc)
    }

    // MARK: 底纹（程序生成，512×512，柔和色块供折射采样）

    private func backdrop(dark: Bool) -> MTLTexture? {
        if dark, let darkTexture { return darkTexture }
        if !dark, let lightTexture { return lightTexture }
        guard let device else { return nil }
        let size = 512
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: true)
        desc.usage = [.shaderRead, .renderTarget]
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }

        // 色块：中心与半径（归一化），浅色版明亮、深色版压暗
        let blobs: [(x: Double, y: Double, r: Double, c: (Double, Double, Double))] = dark
            ? [(0.25, 0.30, 0.55, (0.10, 0.22, 0.45)),
               (0.78, 0.22, 0.50, (0.16, 0.10, 0.34)),
               (0.65, 0.78, 0.58, (0.05, 0.28, 0.30)),
               (0.20, 0.85, 0.45, (0.24, 0.12, 0.20))]
            : [(0.25, 0.30, 0.55, (0.62, 0.80, 1.00)),
               (0.78, 0.22, 0.50, (0.82, 0.70, 1.00)),
               (0.65, 0.78, 0.58, (0.55, 0.95, 0.88)),
               (0.20, 0.85, 0.45, (1.00, 0.78, 0.66))]
        let base: (Double, Double, Double) = dark ? (0.07, 0.08, 0.11) : (0.93, 0.95, 0.98)

        var px = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let u = Double(x) / Double(size - 1)
                let v = Double(y) / Double(size - 1)
                var r = base.0, g = base.1, b = base.2
                for blob in blobs {
                    let dx = u - blob.x, dy = v - blob.y
                    let d2 = (dx * dx + dy * dy) / (blob.r * blob.r)
                    let w = exp(-d2 * 2.2)
                    r += (blob.c.0 - r) * w * 0.85
                    g += (blob.c.1 - g) * w * 0.85
                    b += (blob.c.2 - b) * w * 0.85
                }
                let i = (y * size + x) * 4
                px[i] = UInt8(max(0, min(1, b)) * 255)
                px[i + 1] = UInt8(max(0, min(1, g)) * 255)
                px[i + 2] = UInt8(max(0, min(1, r)) * 255)
                px[i + 3] = 255
            }
        }
        tex.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0,
                    withBytes: px, bytesPerRow: size * 4)
        if let cmd = queue?.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmd.commit()
        }
        if dark { darkTexture = tex } else { lightTexture = tex }
        return tex
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        guard let pipeline, let queue,
              let drawable = view.currentDrawable,
              let rpd = view.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        var u = JonnyGlassUniforms()
        u.resolution = SIMD2(Float(view.bounds.width), Float(view.bounds.height))
        u.cornerRadius = cornerRadius
        u.darkMode = dark ? 1 : 0
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<JonnyGlassUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<JonnyGlassUniforms>.stride, index: 0)
        if let tex = backdrop(dark: dark) {
            enc.setFragmentTexture(tex, index: 0)
        }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}
