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
    /// 先用已缓存的小图（网格 500）同框占位，大图到达同宽高比直接替换不闪
    @State private var isPreview = false
    /// 精确尺寸已上屏：同一 URL 只上屏一次，不反复重绘（频闪）
    @State private var exactLoaded = false

    init(url: String, maxPixel: Int = 600, contentMode: ContentMode = .fill,
         showsPlaceholder: Bool = true) {
        self.url = url
        self.maxPixel = maxPixel
        self.contentMode = contentMode
        self.showsPlaceholder = showsPlaceholder
        let exact = ImagePipeline.shared.memoryImage(for: url, maxPixel: maxPixel)
        let preview = exact ?? [500, 600, 1600, 3000]
            .filter { $0 != maxPixel }
            .compactMap { ImagePipeline.shared.memoryImage(for: url, maxPixel: $0) }.first
        _image = State(initialValue: preview)
        _loadedURL = State(initialValue: preview == nil ? nil : url)
        _isPreview = State(initialValue: exact == nil && preview != nil)
        _exactLoaded = State(initialValue: exact != nil)
    }

    var body: some View {
        (showsPlaceholder ? MTheme.placeholder(scheme) : Color.clear)
            .overlay {
                if let image, loadedURL == url {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                }
            }
            .clipped()
            .task(id: url) { @MainActor in
                if loadedURL != url { image = nil; isPreview = false; exactLoaded = false }
                // 已精确上屏（内存命中/已加载）不再重下重绘
                if exactLoaded, image != nil { return }
                let target = url
                if let loaded = await ImagePipeline.shared.image(for: target, maxPixel: maxPixel) {
                    guard !Task.isCancelled, target == url, !exactLoaded else { return }
                    // 只上屏一次、无动画：淡入/反复替换会在翻页中频闪
                    var t = Transaction(); t.animation = nil
                    withTransaction(t) {
                        image = loaded; loadedURL = target
                        isPreview = false; exactLoaded = true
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
    @State private var exactLoaded = false

    var body: some View {
        (showsPlaceholder ? MTheme.placeholder(scheme) : Color.clear)
            .overlay {
                if let image, loadedPath == url.path {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                }
            }
            .clipped()
            .task(id: url.path) { @MainActor in
                if loadedPath != url.path { image = nil; exactLoaded = false }
                if exactLoaded, image != nil { return }
                let u = url, mp = maxPixel
                let loaded = await Task.detached(priority: .userInitiated) {
                    ImagePipeline.decodeFile(u, maxPixel: mp)
                }.value
                guard !Task.isCancelled, u.path == url.path else { return }
                if let loaded, !exactLoaded {
                    var t = Transaction(); t.animation = nil
                    withTransaction(t) { image = loaded; loadedPath = u.path; exactLoaded = true }
                }
            }
    }
}
