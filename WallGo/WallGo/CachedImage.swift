// WallGo（壁纸走起）— 缓存图片视图（列表缩略图/详情大图共用）。
import SwiftUI

struct CachedImage: View {
    let url: String
    var maxPixel: Int = 720
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                ZStack {
                    Color.gray.opacity(0.15)
                    ProgressView()
                }
            }
        }
        .task(id: url) {
            if let hit = ImagePipeline.shared.memoryImage(for: url, maxPixel: maxPixel) {
                image = hit
                return
            }
            image = await ImagePipeline.shared.image(for: url, maxPixel: maxPixel)
        }
    }
}

/// 网格预览图（Jonny 2026-12-24 三档）：标清=官网缩略图，
/// 原图=原图降采样，渐进=缩略图占位、原图后台换上随刷随清。
struct GridPreviewImage: View {
    let item: Wallpaper
    @EnvironmentObject private var settings: SettingsStore
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.gray.opacity(0.15)
                    ProgressView()
                }
            }
        }
        .task(id: "\(item.id)|\(settings.gridPreviewMode.rawValue)") { await load() }
    }

    private func load() async {
        let thumb = item.thumbs.original
        switch settings.gridPreviewMode {
        case .standard:
            image = await ImagePipeline.shared.image(for: thumb, maxPixel: 720)
        case .original:
            if let hit = ImagePipeline.shared.memoryImage(for: thumb, maxPixel: 720) {
                image = hit
            }
            if let full = await ImagePipeline.shared.image(for: item.path, maxPixel: 720) {
                image = full
            }
        case .progressive:
            // 先缩略图占位，原图好了无缝换上（缓存有界，同管线 200MB 上限）
            image = await ImagePipeline.shared.image(for: thumb, maxPixel: 720)
            if let full = await ImagePipeline.shared.image(for: item.path, maxPixel: 720) {
                withAnimation(.easeInOut(duration: 0.25)) { image = full }
            }
        }
    }
}
