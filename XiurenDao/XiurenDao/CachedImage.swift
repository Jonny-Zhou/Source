// 秀人岛 — 图片组件（走 ImagePipeline，本地文件走 LocalImageView）
import SwiftUI
import UIKit

/// 远程图：相对路径 + 目标尺寸，占位为色块（无菊花），加载后淡入
struct CachedImage: View {
    let path: String
    var targetSize: CGSize
    var contentMode: ContentMode = .fill
    var placeholderColor: Color = XTheme.card

    @State private var image: UIImage?
    @State private var loadedPath: String?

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

    @State private var image: UIImage?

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
            let loaded = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: url.path)
            }.value
            if let loaded {
                withAnimation(.easeIn(duration: 0.2)) { image = loaded }
            }
        }
    }
}
