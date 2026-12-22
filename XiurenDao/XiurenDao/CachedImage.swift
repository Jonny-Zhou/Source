// 秀人岛 — 图片组件（走 ImagePipeline，本地文件走 LocalImageView）
import SwiftUI
import ImageIO
import UIKit

/// 远程图：相对路径 + 目标尺寸，占位为色块（无菊花），加载后淡入
struct CachedImage: View {
    let path: String
    var targetSize: CGSize
    var contentMode: ContentMode = .fill
    var placeholderColor: Color = XTheme.card

    @State private var image: UIImage?
    @State private var loadedPath: String?

    init(path: String, targetSize: CGSize, contentMode: ContentMode = .fill,
         placeholderColor: Color = XTheme.card) {
        self.path = path
        self.targetSize = targetSize
        self.contentMode = contentMode
        self.placeholderColor = placeholderColor
        // 内存命中同步上图：转场/复用时不先黑一下
        let hit = ImagePipeline.shared.memoryImage(for: path, targetSize: targetSize)
        _image = State(initialValue: hit)
        _loadedPath = State(initialValue: hit == nil ? nil : path)
    }

    var body: some View {
        // Color.clear 定框：fill 图只在框内裁切，横竖图都不撑爆格子
        placeholderColor
            .overlay {
                if let image, loadedPath == path {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipped()
        .task(id: path) {
            // 路径变了先清旧图，格子复用时不许拿上一张的封面冒充（串卡）
            if loadedPath != path {
                image = nil
            }
            let targetPath = path
            // 失败自动重试（退避 1/2/4 秒）：格子可见期间不许永久黑格，
            // 滑走取消、路径变化即停
            for attempt in 0..<4 {
                if attempt > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 << (attempt - 1)))
                }
                guard !Task.isCancelled, targetPath == path else { return }
                if let loaded = await ImagePipeline.shared.image(for: targetPath, targetSize: targetSize) {
                    guard !Task.isCancelled, targetPath == path else { return }
                    loadedPath = targetPath
                    withAnimation(.easeIn(duration: 0.25)) { image = loaded }
                    return
                }
            }
        }
    }
}

/// 本地图：磁盘文件，后台读图
struct LocalImageView: View {
    let url: URL
    var contentMode: ContentMode = .fill
    var placeholderColor: Color = XTheme.card

    private static let cache = NSCache<NSString, UIImage>()
    @State private var image: UIImage?

    init(url: URL, contentMode: ContentMode = .fill, placeholderColor: Color = XTheme.card) {
        self.url = url
        self.contentMode = contentMode
        self.placeholderColor = placeholderColor
        _image = State(initialValue: Self.cache.object(forKey: url.path as NSString))
    }

    static func preload(_ url: URL) {
        guard cache.object(forKey: url.path as NSString) == nil else { return }
        Task.detached(priority: .userInitiated) {
            await preloadAndWait(url)
        }
    }

    static func isCached(_ url: URL) -> Bool {
        cache.object(forKey: url.path as NSString) != nil
    }

    /// 后台降采样解码（最长边 1600px）：原图全解码是幻灯片/翻页卡顿大头
    static func preloadAndWait(_ url: URL) async {
        if cache.object(forKey: url.path as NSString) != nil { return }
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cg).preparingForDisplay()
        }.value
        if let img { cache.setObject(img, forKey: url.path as NSString) }
    }

    var body: some View {
        placeholderColor
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipped()
        .task(id: url.path) {
            await Self.preloadAndWait(url)
            let loaded = Self.cache.object(forKey: url.path as NSString)
            if let loaded {
                withAnimation(.easeIn(duration: 0.2)) { image = loaded }
            }
        }
    }
}
