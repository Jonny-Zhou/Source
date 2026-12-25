// 美人图 — 图集详情：标题/日期/张数/简介 + 照片网格 + 整套下载
import SwiftUI

struct DetailView: View {
    @State var item: GalleryItem
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = Store.shared
    @EnvironmentObject private var dockState: DockState
    @State private var imageURLs: [String] = []
    @State private var loading = true
    @State private var errorText: String?
    @State private var viewerSession: ViewerSession?
    @State private var showShare = false
    @StateObject private var scrollKeeper = ScrollPositionKeeper()

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                topBar
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(MTheme.text(scheme))
                    HStack(spacing: 10) {
                        if !item.date.isEmpty { Text(item.date) }
                        if let count = item.imageCount { Text("\(count) 张") }
                        if !imageURLs.isEmpty && imageURLs.count != item.imageCount {
                            Text("已加载 \(imageURLs.count)")
                        }
                        if !item.views.isEmpty { Text("\(item.views) 浏览") }
                    }
                    .font(.system(size: 13))
                    .foregroundColor(MTheme.text(scheme).opacity(0.6))
                    if let intro = item.intro, !intro.isEmpty {
                        Text(intro)
                            .font(.system(size: 14))
                            .foregroundColor(MTheme.text(scheme).opacity(0.8))
                    }
                }
                HStack(spacing: 10) {
                    downloadButton
                    shareButton
                    favoriteButton
                }
                grid
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .background(ScrollOffsetReporter())
            .background(ScrollKeeperMarker(keeper: scrollKeeper))
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .edgeSwipeBack()
        .onAppear { dockState.detailCount += 1; scrollKeeper.restore() }
        .onDisappear { dockState.detailCount = max(0, dockState.detailCount - 1); scrollKeeper.capture() }
        .task { await load() }
        .task(id: imageURLs.count) {
            // 图集拼出后低并发预加载前 24 张缩略图（照秀人岛，不与可见格抢连接），不再一格一格蹦
            guard !imageURLs.isEmpty else { return }
            await ImagePipeline.shared.prefetch(Array(imageURLs.prefix(24)), maxPixel: 500)
        }
        .fullScreenCover(item: $viewerSession) { session in
            ViewerView(session: session)
        }
        .sheet(isPresented: $showShare) {
            if let url = URL(string: "https://meirentu.club" + item.detailPath) {
                ShareSheet(items: [url])
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme))
                    .frame(width: 40, height: 40)
                    .glassCapsule()
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var downloadButton: some View {
        if store.isDownloaded(item.id) {
            Label("已下载", systemImage: "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(MTheme.text(scheme))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .glass(radius: 18)
        } else if let progress = store.downloading[item.id] {
            HStack(spacing: 10) {
                ProgressView(value: progress)
                    .tint(MTheme.text(scheme))
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme))
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .glass(radius: 18)
        } else {
            Button {
                Task { await store.download(item: item, imageURLs: imageURLs) }
            } label: {
                Label("下载整套", systemImage: "arrow.down.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .glass(radius: 18)
            }
            .buttonStyle(.plain)
            .disabled(imageURLs.isEmpty)
            .opacity(imageURLs.isEmpty ? 0.45 : 1)
        }
    }

    private var shareButton: some View {
        Button { showShare = true } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(MTheme.text(scheme))
                .frame(width: 52)
                .padding(.vertical, 13)
                .glass(radius: 18)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("分享图集链接")
    }

    private var favoriteButton: some View {
        let fav = store.isFavorite(item.id)
        return Button {
            var favItem = item
            if favItem.coverURL.isEmpty, let first = imageURLs.first { favItem.coverURL = first }
            withAnimation(.easeInOut(duration: 0.2)) { store.toggleFavorite(favItem) }
        } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(fav ? Color(uiColor: .systemPink) : MTheme.text(scheme))
                .frame(width: 52)
                .padding(.vertical, 13)
                .glass(radius: 18)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏图集")
    }

    @ViewBuilder
    private var grid: some View {
        if imageURLs.isEmpty && loading {
            VStack(spacing: 12) {
                ProgressView().tint(MTheme.text(scheme))
                Text("拼图集中…").foregroundColor(MTheme.text(scheme).opacity(0.6))
            }
            .frame(maxWidth: .infinity).padding(.top, 60)
        } else if imageURLs.isEmpty {
            VStack(spacing: 12) {
                Text(errorText ?? "没有解析到图片")
                    .foregroundColor(MTheme.text(scheme).opacity(0.65))
                Button("重试") { Task { await load() } }
                    .foregroundColor(MTheme.text(scheme))
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .glassCapsule()
            }
            .frame(maxWidth: .infinity).padding(.top, 60)
        } else {
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(Array(imageURLs.enumerated()), id: \.element) { pair in
                    Button {
                        viewerSession = ViewerSession(source: .remote(imageURLs), title: item.title,
                                                      index: pair.offset, expectedTotal: item.imageCount)
                    } label: {
                        CachedImage(url: pair.element, maxPixel: 500)
                                .id(pair.element)
                            .aspectRatio(3.0 / 4.0, contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func load() async {
        loading = true
        errorText = nil
        do {
            try await SiteClient.shared.assembleGallery(path: item.detailPath) { urls, first in
                imageURLs = urls
                viewerSession?.appendRemote(urls)
                if !first.title.isEmpty { item.title = first.title }
                if let total = first.totalCount { item.imageCount = total }
                if !first.intro.isEmpty { item.intro = first.intro }
                if item.date.isEmpty, !first.date.isEmpty { item.date = first.date }
                loading = false
            }
            viewerSession?.finishAssemble(actualTotal: imageURLs.count)
        } catch {
            errorText = "加载失败：\(error.localizedDescription)"
            AppLog.shared.log("detail fail \(item.detailPath) \(error)")
        }
        loading = false
    }
}

