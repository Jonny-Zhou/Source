// WallGo（壁纸走起）— 详情页：看图手势模板（Jonny 2026-12-24，三家同步，
// 参数对齐美人图/秀人岛）：双指缩放 1–4、双击放大 2.2/还原、左右滑翻图、
// 上下滑关闭（minDistance 18、阈值 110、纵向占优 1.4）、单击显隐界面、
// 边缘左滑返回（系统导航手势，与翻图不打架）。详情页无 Dock。
// 原图自动加载（设置可关）：缩略图占位、原图后台加载带进度换上，
// 下载复用原图缓存不下第二遍；关后出「显示原图」按钮手动点。
import SwiftUI
import UIKit

struct DetailView: View {
    let route: DetailRoute
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var dockState: DockState
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var chromeVisible = true
    @State private var pageZoomed = false
    @State private var dragOffsetY: CGFloat = 0
    @State private var downloading = false
    @State private var progress: Double = 0
    @State private var toast: String?
    @State private var showPermissionAlert = false
    @State private var downloader: Downloader?
    /// 已加载原图的壁纸 id（下载复用缓存判断 + 显示原图按钮状态）
    @State private var originalLoadedIDs: Set<String> = []
    @State private var originalProgress: [String: Double] = [:]
    @State private var manualOriginalIDs: Set<String> = []

    init(route: DetailRoute) {
        self.route = route
        _index = State(initialValue: route.index)
    }

    private var item: Wallpaper {
        route.items[min(max(index, 0), route.items.count - 1)]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(route.items.enumerated()), id: \.element.id) { i, wp in
                    ZoomableDetailPage(
                        item: wp,
                        loadOriginal: settings.detailAutoOriginal
                            || manualOriginalIDs.contains(wp.id),
                        onZoomChange: { if i == index { pageZoomed = $0 } },
                        onSingleTap: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                chromeVisible.toggle()
                            }
                        },
                        onOriginalProgress: { originalProgress[wp.id] = $0 },
                        onOriginalLoaded: {
                            originalLoadedIDs.insert(wp.id)
                            originalProgress[wp.id] = nil
                        })
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .offset(y: dragOffsetY)
            .simultaneousGesture(verticalDismissGesture)
        }
        .navigationTitle("\(index + 1) / \(route.items.count)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .overlay(alignment: .bottom) {
            if chromeVisible { bottomChrome }
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .alert("没有相册权限", isPresented: $showPermissionAlert) {
            Button("去设置开启") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("WallGo 需要相册权限把壁纸存进「WallGo」专属相册。请在系统设置里允许访问照片。")
        }
        .onAppear {
            dockState.detailCount += 1
            NotificationCenter.default.post(
                name: .wallGoDetailOpened, object: item.id)
        }
        .onChange(of: index) { _ in
            NotificationCenter.default.post(
                name: .wallGoDetailOpened, object: item.id)
        }
        .onDisappear { dockState.detailCount = max(0, dockState.detailCount - 1) }
        .onChange(of: index) { _ in pageZoomed = false }
    }

    /// 上下滑关闭（美人图参数）：minDistance 18、纵向占优 1.4、阈值 110。
    private var verticalDismissGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { v in
                guard !pageZoomed,
                      abs(v.translation.height) > abs(v.translation.width) * 1.4
                else { return }
                dragOffsetY = v.translation.height
            }
            .onEnded { v in
                if !pageZoomed, abs(v.translation.height) > 110,
                   abs(v.translation.height) > abs(v.translation.width) * 1.4 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        dragOffsetY = 0
                    }
                }
            }
    }

    private var bottomChrome: some View {
        VStack(spacing: 10) {
            infoBar
            actionBar
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 18)
        .transition(.opacity)
    }

    private var infoBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.resolution).font(.headline)
                Text(item.fileSizeText).foregroundColor(.secondary)
                Text(item.categoryTitle).foregroundColor(.secondary)
                if item.purity != "sfw" {
                    Text(item.purityTitle)
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((item.purity == "nsfw" ? Color.red : Color.orange)
                            .opacity(0.88), in: Capsule())
                }
                Spacer()
                if let p = originalProgress[item.id] {
                    HStack(spacing: 6) {
                        ProgressView(value: p).frame(width: 56)
                        Text("原图 \(Int(p * 100))%")
                            .font(.caption.monospacedDigit())
                    }
                } else if originalLoadedIDs.contains(item.id) {
                    Text("原图").font(.caption).foregroundColor(.secondary)
                }
            }
            HStack(spacing: 16) {
                Label("\(item.views)", systemImage: "eye")
                Label("\(item.favorites)", systemImage: "heart")
                Text(String(item.createdAt.prefix(10)))
                if let sourceURL = URL(string: item.source), !item.source.isEmpty {
                    Link(destination: sourceURL) {
                        Label("原出处", systemImage: "link")
                    }
                }
                if let pageURL = URL(string: item.url) {
                    Link(destination: pageURL) {
                        Label("Wallhaven", systemImage: "safari")
                    }
                }
            }
            .font(.footnote)
            .foregroundColor(.secondary)
            Text("图片来自 Wallhaven，版权归原作者。下载后在相册里设为壁纸。")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button {
                favorites.toggle(item)
                showToast(favorites.isFavorite(item) ? "已收藏" : "已取消收藏")
            } label: {
                Image(systemName: favorites.isFavorite(item) ? "heart.fill" : "heart")
                    .font(.system(size: 20))
                    .foregroundColor(favorites.isFavorite(item) ? .red : .primary)
                    .frame(width: 52, height: 52)
                    .background(.ultraThinMaterial, in: Circle())
            }
            if !settings.detailAutoOriginal
                && !originalLoadedIDs.contains(item.id)
                && originalProgress[item.id] == nil {
                Button {
                    manualOriginalIDs.insert(item.id)
                } label: {
                    Label("显示原图", systemImage: "photo")
                        .font(.subheadline.weight(.medium))
                        .frame(height: 52)
                        .padding(.horizontal, 16)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
            if downloading {
                HStack(spacing: 10) {
                    ProgressView(value: progress)
                    Text("\(Int(progress * 100))%")
                        .font(.subheadline.monospacedDigit())
                    Button("取消") { downloader?.cancel() }
                        .font(.subheadline)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(.ultraThinMaterial, in: Capsule())
            } else {
                Button {
                    Task { await downloadAndSave() }
                } label: {
                    Label("下载到相册", systemImage: "arrow.down.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundColor(.white)
                }
            }
        }
    }

    private func downloadAndSave() async {
        let target = item
        downloading = true
        progress = 0
        let ext = (target.path as NSString).pathExtension.isEmpty
            ? "jpg" : (target.path as NSString).pathExtension
        AppLog.shared.log("download start id=\(target.id) size=\(target.fileSize)")
        do {
            let file: URL
            if let cached = ImagePipeline.shared.cachedOriginalFile(for: target.path) {
                // 详情已加载原图：复用缓存，不下第二遍
                file = cached
                progress = 1
                AppLog.shared.log("download reuse original cache id=\(target.id)")
            } else {
                let dl = Downloader()
                downloader = dl
                let downloaded = try await dl.download(
                    from: target.path, fileExtension: ext) { fraction in
                    progress = fraction
                }
                ImagePipeline.shared.storeOriginal(file: downloaded, for: target.path)
                file = ImagePipeline.shared.cachedOriginalFile(for: target.path) ?? downloaded
                if file != downloaded {
                    try? FileManager.default.removeItem(at: downloaded)
                }
            }
            AppLog.shared.log("download done id=\(target.id)")
            let result = try await PhotoAlbumSaver.save(fileURL: file)
            switch result {
            case .album:
                showToast("已存进「WallGo」相册")
            case .libraryOnly:
                showToast("专属相册没建上，已存进系统相册")
            }
        } catch PhotoAlbumSaver.SaveError.permissionDenied {
            showPermissionAlert = true
        } catch is CancellationError {
            showToast("已取消下载")
        } catch let error as URLError where error.code == .cancelled {
            showToast("已取消下载")
            AppLog.shared.log("download cancelled id=\(target.id)")
        } catch {
            AppLog.shared.log("download/save failed id=\(target.id): \(error)")
            showToast("下载失败，检查网络或代理后重试")
        }
        downloading = false
        downloader = nil
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation { toast = nil }
        }
    }
}

/// 单页看图：缩略图占位、原图后台加载换上；双指缩放/双击/放大平移/单击显隐。
/// 参数对齐美人图 ViewerView：缩放 1–4、双击 2.2、spring(0.3/0.85)、平移 minDistance 4。
struct ZoomableDetailPage: View {
    let item: Wallpaper
    let loadOriginal: Bool
    var onZoomChange: (Bool) -> Void = { _ in }
    var onSingleTap: () -> Void = {}
    var onOriginalProgress: (Double) -> Void = { _ in }
    var onOriginalLoaded: () -> Void = {}

    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    ZStack {
                        Color.black
                        ProgressView().tint(.white)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(scale)
            .offset(offset)
            .gesture(magnification)
            .simultaneousGesture(doubleTap)
            .simultaneousGesture(singleTap)
            .simultaneousGesture(scale > 1.01 ? panGesture : nil)
        }
        .clipped()
        .task(id: "\(item.id)|\(loadOriginal)") { await load() }
    }

    private func load() async {
        // 缩略图占位秒开
        if image == nil {
            image = await ImagePipeline.shared.image(
                for: item.thumbs.original, maxPixel: 720)
        }
        guard loadOriginal else { return }
        // 原图：有缓存直接解码显示；没有则带进度下载并收进缓存
        if let cached = ImagePipeline.shared.cachedOriginalFile(for: item.path),
           let data = try? Data(contentsOf: cached),
           let full = await Task.detached(priority: .userInitiated, operation: {
               ImagePipeline.decode(data, maxPixel: 2400)
           }).value {
            withAnimation(.easeInOut(duration: 0.25)) { image = full }
            onOriginalLoaded()
            return
        }
        let ext = (item.path as NSString).pathExtension.isEmpty
            ? "jpg" : (item.path as NSString).pathExtension
        let dl = Downloader()
        onOriginalProgress(0)
        do {
            let file = try await dl.download(from: item.path, fileExtension: ext) { f in
                onOriginalProgress(f)
            }
            ImagePipeline.shared.storeOriginal(file: file, for: item.path)
            try? FileManager.default.removeItem(at: file)
            if let cached = ImagePipeline.shared.cachedOriginalFile(for: item.path),
               let data = try? Data(contentsOf: cached),
               let full = await Task.detached(priority: .userInitiated, operation: {
                   ImagePipeline.decode(data, maxPixel: 2400)
               }).value {
                withAnimation(.easeInOut(duration: 0.25)) { image = full }
            }
            onOriginalLoaded()
            AppLog.shared.log("detail original loaded id=\(item.id)")
        } catch {
            onOriginalProgress(0)
            AppLog.shared.log("detail original failed id=\(item.id): \(error)")
        }
    }

    private var magnification: some Gesture {
        MagnificationGesture()
            .onChanged { v in scale = min(4, max(1, lastScale * v)) }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1.01 { reset() }
                onZoomChange(scale > 1.01)
            }
    }

    private var doubleTap: some Gesture {
        TapGesture(count: 2).onEnded {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                if scale > 1 { reset() } else { scale = 2.2; lastScale = 2.2 }
            }
            onZoomChange(scale > 1.01)
        }
    }

    private var singleTap: some Gesture {
        TapGesture(count: 1).onEnded { onSingleTap() }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                offset = CGSize(width: lastOffset.width + v.translation.width,
                                height: lastOffset.height + v.translation.height)
            }
            .onEnded { _ in lastOffset = offset }
    }

    private func reset() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }
}
