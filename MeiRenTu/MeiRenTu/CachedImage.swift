// 美人图 — 图片组件
import SwiftUI
import UIKit

struct CachedImage: View {
    let url: String
    var maxPixel: Int = 600
    var contentMode: ContentMode = .fill
    /// 看图界面关掉占位底色，背景纯白/纯黑（Jonny 2026-12-23）
    var showsPlaceholder: Bool = true
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?
    @State private var loadedURL: String?

    init(url: String, maxPixel: Int = 600, contentMode: ContentMode = .fill,
         showsPlaceholder: Bool = true) {
        self.url = url
        self.maxPixel = maxPixel
        self.contentMode = contentMode
        self.showsPlaceholder = showsPlaceholder
        // 查看器（大尺寸）先拿已加载预览上屏，原图到位再换；
        // 原图失败保留预览，不黑（1.0.24）。
        let hit = ImagePipeline.shared.memoryImage(for: url, maxPixel: maxPixel)
            ?? (maxPixel > 600 ? ImagePipeline.shared.previewImage(for: url) : nil)
        _image = State(initialValue: hit)
        _loadedURL = State(initialValue: hit == nil ? nil : url)
    }

    var body: some View {
        (showsPlaceholder ? MTheme.placeholder(scheme) : Color.clear)
            .overlay {
                if let image, loadedURL == url {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                if loadedURL != url { image = nil }
                let target = url
                for attempt in 0..<3 {
                    if attempt > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 << (attempt - 1)))
                    }
                    guard !Task.isCancelled, target == url else { return }
                    if let loaded = await ImagePipeline.shared.image(for: target, maxPixel: maxPixel) {
                        guard !Task.isCancelled, target == url else { return }
                        loadedURL = target
                        withAnimation(.easeIn(duration: 0.22)) { image = loaded }
                        return
                    }
                }
            }
    }
}

struct LocalImageView: View {
    let url: URL
    var maxPixel: Int = 600
    var contentMode: ContentMode = .fill
    var showsPlaceholder: Bool = true
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?
    @State private var loadedPath: String?

    var body: some View {
        (showsPlaceholder ? MTheme.placeholder(scheme) : Color.clear)
            .overlay {
                if let image, loadedPath == url.path {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url.path) {
                if loadedPath != url.path { image = nil }
                let u = url, mp = maxPixel
                let loaded = await Task.detached(priority: .userInitiated) {
                    ImagePipeline.decodeFile(u, maxPixel: mp)
                }.value
                guard !Task.isCancelled, u.path == url.path else { return }
                if let loaded {
                    loadedPath = u.path
                    withAnimation(.easeIn(duration: 0.2)) { image = loaded }
                }
            }
    }
}
