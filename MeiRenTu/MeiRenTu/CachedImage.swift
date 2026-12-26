// 美人图 — 图片组件
import SwiftUI
import UIKit

struct CachedImage: View {
    let url: String
    var maxPixel: Int = 600
    var contentMode: ContentMode = .fill
    /// 看图界面关掉占位底色，背景纯白/纯黑（Jonny 2026-12-23）
    var showsPlaceholder: Bool = true
    /// 查看器远页不加载（1.0.25）：81 页全挂任务堵死队列是黑图主因，
    /// 只当前页±1 加载，其余占位，翻到再加载。
    var shouldLoad: Bool = true
    var priority: ImagePriority = .high
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?
    @State private var loadedURL: String?
    /// 已显示目标尺寸图（1.0.26 频闪修）：拼页追加会重建查看器页、任务重跑，
    /// 同图带动画重赋值 = 交叉淡入把图洗白，反复 8-10 下。已到位就不再换。
    @State private var finalLoaded: Bool

    init(url: String, maxPixel: Int = 600, contentMode: ContentMode = .fill,
         showsPlaceholder: Bool = true, shouldLoad: Bool = true,
         priority: ImagePriority = .high) {
        self.url = url
        self.maxPixel = maxPixel
        self.contentMode = contentMode
        self.showsPlaceholder = showsPlaceholder
        self.shouldLoad = shouldLoad
        self.priority = priority
        // 查看器（大尺寸）先拿已加载预览上屏，原图到位再换；
        // 原图失败保留预览，不黑（1.0.24）。
        let exact = ImagePipeline.shared.memoryImage(for: url, maxPixel: maxPixel)
        let hit = exact
            ?? (maxPixel > 600 ? ImagePipeline.shared.previewImage(for: url) : nil)
        _image = State(initialValue: hit)
        _loadedURL = State(initialValue: hit == nil ? nil : url)
        _finalLoaded = State(initialValue: exact != nil)
    }

    var body: some View {
        (showsPlaceholder ? MTheme.placeholder(scheme) : Color.clear)
            .overlay {
                if let image, loadedURL == url {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        // 查看器不要插入淡入：页重建时淡入=闪（1.0.26）
                        .transition(showsPlaceholder ? .opacity : .identity)
                }
            }
            .clipped()
            .task(id: "\(url)|\(shouldLoad)|\(priority.rawValue)") {
                guard shouldLoad else { return }
                if finalLoaded, loadedURL == url { return }
                if loadedURL != url { image = nil; finalLoaded = false }
                let target = url
                // 先上缓存（预览/磁盘），查看器渐进：预览先显示，原图后换
                if image == nil,
                   let cached = await ImagePipeline.shared.cachedImage(for: target, maxPixel: maxPixel) {
                    guard !Task.isCancelled, target == url else { return }
                    loadedURL = target
                    image = cached
                    if maxPixel <= 600 { finalLoaded = true; return }
                }
                for attempt in 0..<2 {
                    if attempt > 0 {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                    guard !Task.isCancelled, target == url else { return }
                    if let loaded = await ImagePipeline.shared.image(for: target, maxPixel: maxPixel,
                                                                      priority: priority) {
                        guard !Task.isCancelled, target == url else { return }
                        loadedURL = target
                        finalLoaded = true
                        // 同图不重赋值；已有预览换原图瞬间换，不交叉淡入洗白（1.0.26）
                        if loaded !== image {
                            if image == nil {
                                withAnimation(.easeIn(duration: 0.22)) { image = loaded }
                            } else {
                                var t = Transaction(); t.animation = nil
                                withTransaction(t) { image = loaded }
                            }
                        }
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
    /// 查看器远页不加载（1.0.25）：81 页全挂任务堵死队列是黑图主因，
    /// 只当前页±1 加载，其余占位，翻到再加载。
    var shouldLoad: Bool = true
    var priority: ImagePriority = .high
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
                        .transition(showsPlaceholder ? .opacity : .identity)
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
                if let loaded, loaded !== image {
                    loadedPath = u.path
                    if image == nil {
                        withAnimation(.easeIn(duration: 0.2)) { image = loaded }
                    } else {
                        var t = Transaction(); t.animation = nil
                        withTransaction(t) { image = loaded }
                    }
                }
            }
    }
}
