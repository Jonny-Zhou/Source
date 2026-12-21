// 秀人岛 — 图集详情（大图头 / 模特行 / 网格 / 同模特同系列 / 底部下载条 / 查看器放大）
import SwiftUI
import UIKit

struct DetailView: View {
    let item: GalleryItem
    var localSet: DownloadedSet? = nil

    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var downloads: DownloadManager

    @State private var detailItem: GalleryItem
    @State private var headerIndex = 0
    @State private var loadingDetail = false
    @State private var detailFailed = false
    @State private var sameSeries: [GalleryItem] = []
    @State private var sameModel: [GalleryItem] = []
    @State private var showViewer = false
    @State private var viewerIndex = 0
    @State private var viewerSlideshow = false
    @State private var shareItems: [Any]?
    @State private var showShare = false
    @State private var toast: String?
    @State private var showSetDestinationDialog = false
    @AppStorage("setSaveDestination") private var setDestinationRaw: String = SaveDestination.app.rawValue
    @AppStorage("askSaveDestination") private var askSaveDestination = true

    private var setDestination: SaveDestination {
        SaveDestination(rawValue: setDestinationRaw) ?? .app
    }

    @Namespace private var viewerNS

    init(item: GalleryItem, localSet: DownloadedSet? = nil) {
        self.item = item
        self.localSet = localSet
        _detailItem = State(initialValue: localSet?.item ?? item)
    }

    private var isLocal: Bool { localSet != nil }
    private var localURLs: [URL]? {
        guard let localSet else { return nil }
        return Self.localFiles(in: store.folderURL(for: localSet))
    }
    private var imagePaths: [String] { detailItem.imagePaths ?? [] }
    private var totalCount: Int {
        if let urls = localURLs { return urls.count }
        return detailItem.imageCount ?? imagePaths.count
    }
    private var headerPaths: [String] {
        if let urls = localURLs { return urls.prefix(3).map(\.path) }
        let paths = imagePaths.isEmpty ? [detailItem.coverPath] : Array(imagePaths.prefix(3))
        return paths
    }
    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var gridCell: CGFloat { (screenWidth - 4) / 3 }

    static func localFiles(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { ["jpg", "jpeg", "png", "webp", "heic"].contains($0.pathExtension.lowercased()) }
            .sorted { lhs, rhs in
                // 封面排第一，其余按文件名升序
                let lCover = lhs.lastPathComponent.lowercased().hasPrefix("cover")
                let rCover = rhs.lastPathComponent.lowercased().hasPrefix("cover")
                if lCover != rCover { return lCover }
                return lhs.lastPathComponent < rhs.lastPathComponent
            }
    }

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    headerView
                    modelRow
                    actionButtons
                    chipsRow
                    gridSection
                    sameModelSection
                    sameSeriesSection
                    Spacer(minLength: 90)
                }
            }

            if showViewer {
                ViewerView(item: detailItem,
                           imagePaths: imagePaths,
                           localURLs: localURLs,
                           selectedIndex: $viewerIndex,
                           namespace: viewerNS,
                           startSlideshow: viewerSlideshow) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
                        showViewer = false
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .glassCapsule(radius: 20)
                        .padding(.bottom, 100)
                }
            }
        }
        .navigationTitle(displayModel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(showViewer ? .hidden : .visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom) {
            if !showViewer { bottomBar }
        }
        .task { await loadDetail() }
        .refreshable { await loadDetail() }
        .sheet(isPresented: $showShare) {
            if let shareItems { ShareSheet(items: shareItems) }
        }
        .confirmationDialog("整套下载到", isPresented: $showSetDestinationDialog, titleVisibility: .visible) {
            ForEach(SaveDestination.allCases) { destination in
                Button(destination == setDestination ? "\(destination.label)（默认）" : destination.label) {
                    Task { await downloads.downloadSet(item: detailItem, site: site, store: store, destination: destination) }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: downloads.completionMessage) { message in
            if let message {
                showToast(message)
                downloads.completionMessage = nil
            }
        }
        .onChange(of: downloads.pendingShareURLs) { urls in
            if let urls, !urls.isEmpty {
                shareItems = urls
                showShare = true
                downloads.pendingShareURLs = nil
            }
        }
    }

    // MARK: - 头部大图

    private var headerView: some View {
        // 容器宽驱动：窗口宽与屏幕宽不一致时（容器小窗/iPad 分屏）不溢出
        GeometryReader { geo in
        ZStack(alignment: .bottom) {
            TabView(selection: $headerIndex) {
                ForEach(headerPaths.indices, id: \.self) { index in
                    Group {
                        if isLocal {
                            LocalImageView(url: URL(fileURLWithPath: headerPaths[index]))
                        } else {
                            CachedImage(path: headerPaths[index],
                                        targetSize: CGSize(width: geo.size.width * 2, height: geo.size.width * 1.5))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.width * 0.75)
                    .clipped()
                    .tag(index)
                    .onTapGesture { openViewer(at: index, slideshow: false) }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: geo.size.width * 0.75)

            LinearGradient(colors: [.clear, .black.opacity(0.8)],
                           startPoint: .center, endPoint: .bottom)
                .frame(height: geo.size.width * 0.34)
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 8) {
                Text(detailItem.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 10) {
                    if headerPaths.count > 1 {
                        HStack(spacing: 5) {
                            ForEach(0..<headerPaths.count, id: \.self) { i in
                                Circle()
                                    .fill(i == headerIndex ? Color.white : Color.white.opacity(0.35))
                                    .frame(width: 6, height: 6)
                            }
                        }
                    }
                    Spacer()
                    Text("\(headerIndex + 1) / \(max(totalCount, 1))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.black.opacity(0.5))
                        .clipShape(Capsule())
                }
            }
            .padding(14)
            .allowsHitTesting(false)
        }
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
    }

    // MARK: - D 模特行

    private var modelRow: some View {
        HStack(spacing: 10) {
            ModelAvatar(model: displayModel, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(displayModel)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(XTheme.text)
                Text("\(detailItem.categoryName) · \(detailItem.dateGroupTitle) · 共 \(totalCount) 张")
                    .font(.system(size: 12))
                    .foregroundColor(XTheme.secondary)
            }
            Spacer()
            NoBadge(number: detailItem.number)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    // MARK: - 三钮 + 标签

    private var actionButtons: some View {
        HStack(spacing: 10) {
            downloadButton
            Button {
                openViewer(at: 0, slideshow: true)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.rectangle.fill")
                    Text("幻灯片").font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(XTheme.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .glassCapsule(radius: 14)

            Button {
                Task { await shareSet() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                    Text("分享").font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(XTheme.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .glassCapsule(radius: 14)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    @ViewBuilder
    private var downloadButton: some View {
        if store.isDownloaded(id: detailItem.id), let set = store.downloadedSet(id: detailItem.id), set.complete {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                Text("已下载").font(.system(size: 14, weight: .semibold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(XTheme.elevated)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else if downloads.activeIDs.contains(detailItem.id) {
            Button {
                downloads.cancel(itemID: detailItem.id)
            } label: {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.8).tint(.white)
                    Text("下载中 \(Int((downloads.progress[detailItem.id] ?? 0) * 100))% · 取消")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(XTheme.accent.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        } else {
            Button {
                requestDownloadSet()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(store.isDownloaded(id: detailItem.id) ? "继续下载" : "下载整套")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(XTheme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(detailItem.categoryName, icon: "tag.fill")
                chip(displayModel, icon: "person.fill")
                chip("No.\(detailItem.number)", icon: "number")
                chip(detailItem.dateGroupTitle, icon: "calendar")
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 12)
    }

    private func chip(_ text: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11))
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .foregroundColor(XTheme.secondary)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(XTheme.card)
        .clipShape(Capsule())
    }

    // MARK: - 网格

    @ViewBuilder
    private var gridSection: some View {
        Text("全部图片")
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(XTheme.text)
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 8)

        if let urls = localURLs {
            grid(count: urls.count) { index in
                LocalImageView(url: urls[index])
            }
        } else if imagePaths.isEmpty {
            if detailFailed && !loadingDetail {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 34, weight: .light))
                        .foregroundColor(XTheme.secondary)
                    Text("详情加载失败")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(XTheme.text)
                    Text("网络或线路不稳定，已自动重试多次")
                        .font(.system(size: 12))
                        .foregroundColor(XTheme.secondary)
                    Button {
                        Task { await loadDetail() }
                    } label: {
                        Text("重新加载")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(XTheme.accent)
                            .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(0..<(detailItem.imageCount ?? 12), id: \.self) { _ in
                        Rectangle().fill(XTheme.card).aspectRatio(1, contentMode: .fit)
                    }
                }
                if loadingDetail {
                    HStack { Spacer(); ProgressView().tint(XTheme.secondary); Spacer() }
                        .padding(.top, 10)
                }
            }
        } else {
            grid(count: imagePaths.count) { index in
                CachedImage(path: imagePaths[index],
                            targetSize: CGSize(width: gridCell * 2, height: gridCell * 2))
            }
        }
    }

    private func grid<Cell: View>(count: Int, @ViewBuilder cell: @escaping (Int) -> Cell) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(0..<count, id: \.self) { index in
                Button {
                    openViewer(at: index, slideshow: false)
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        // 固定正方形格：图 aspectFill 裁切进格，横竖图都不溢出
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay { cell(index) }
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .matchedGeometryEffect(id: "viewer-\(index)", in: viewerNS)
                        Text("\(index + 1)")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(Color.black.opacity(0.45))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .padding(4)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 同模特 / 同系列

    /// 展示用模特名：标题解析不到模特（如 ROSI 无模特名）时用分类名兜底，不留空
    private var displayModel: String {
        detailItem.model.isEmpty ? detailItem.categoryName : detailItem.model
    }

    /// 同模特：本地索引按模特名筛（站点搜索结果在 loadSameModel 里合并）
    private func computeSameModel() -> [GalleryItem] {
        // 模特名为空时不分组：空名互等会把无关套图塞进「同模特更多」
        guard !detailItem.model.isEmpty else { return [] }
        var pool: [GalleryItem] = store.downloaded.map(\.item)
        pool += store.cachedFeed(key: "home")
        for cat in CategoryCatalog.all {
            pool += store.cachedFeed(key: "cat-\(cat.name)")
            if let slug = cat.seedSlug { pool += store.cachedFeed(key: "home-\(slug)") }
        }
        pool += store.searchLocal(keyword: detailItem.model)
        var seen = Set<String>()
        return pool.filter { candidate in
            guard candidate.model == detailItem.model, candidate.id != detailItem.id,
                  !seen.contains(candidate.id) else { return false }
            seen.insert(candidate.id)
            return true
        }
    }

    /// 同模特更多：站点按模特名搜索补全（严格同模特），与本地索引合并去重
    private func loadSameModel() async {
        guard !detailItem.model.isEmpty else { sameModel = []; return }
        var merged = computeSameModel()
        if let result = try? await site.searchSite(keyword: detailItem.model, page: 1) {
            let seen = Set(merged.map(\.id))
            let fresh = result.items.filter {
                $0.model == detailItem.model && $0.id != detailItem.id && !seen.contains($0.id)
            }
            merged.append(contentsOf: fresh)
            store.indexItems(result.items)
        }
        sameModel = Array(merged.prefix(12))
    }

    @ViewBuilder
    private var sameModelSection: some View {
        if !sameModel.isEmpty {
            sectionHeader("同模特更多")
            horizontalCards(sameModel)
        }
    }

    @ViewBuilder
    private var sameSeriesSection: some View {
        let list = sameSeries.filter { $0.id != detailItem.id }
        if !list.isEmpty {
            sectionHeader("同系列更多")
            horizontalCards(list)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(XTheme.text)
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .padding(.bottom, 10)
    }

    private func horizontalCards(_ list: [GalleryItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(list) { other in
                    NavigationLink {
                        DetailView(item: other, localSet: store.downloadedSet(id: other.id))
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CachedImage(path: other.coverPath,
                                        targetSize: CGSize(width: 220, height: 300))
                                .frame(width: 110, height: 146)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            Text(other.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(XTheme.text)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .frame(width: 110, height: 32, alignment: .topLeading)
                            Text("No.\(other.number)")
                                .font(.system(size: 11))
                                .foregroundColor(XTheme.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - 底部常驻下载条

    private var bottomBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(displayModel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(XTheme.text)
                    .lineLimit(1)
                Text("共 \(totalCount) 张 · No.\(detailItem.number)")
                    .font(.system(size: 11))
                    .foregroundColor(XTheme.secondary)
            }
            Spacer()
            downloadButton.frame(maxWidth: 170)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassBar(radius: 24)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: - 行为

    private var displayCount: Int { localURLs?.count ?? imagePaths.count }

    private func openViewer(at index: Int, slideshow: Bool) {
        guard displayCount > 0 else { return }
        viewerIndex = min(index, max(displayCount - 1, 0))
        viewerSlideshow = slideshow
        withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
            showViewer = true
        }
    }

    /// 详情加载：自动重试 3 次（每次间隔递增，网络层已含切线重试）；全失败给失败态可手动重试
    private func requestDownloadSet() {
        if askSaveDestination {
            showSetDestinationDialog = true
        } else {
            Task { await downloads.downloadSet(item: detailItem, site: site, store: store, destination: setDestination) }
        }
    }

    private func loadDetail() async {
        sameModel = computeSameModel()
        if !isLocal {
            loadingDetail = true
            detailFailed = false
            var loaded = false
            for attempt in 0..<3 {
                do {
                    let fetched = try await site.fetchDetail(item: item)
                    detailItem = fetched
                    loaded = !(fetched.imagePaths ?? []).isEmpty
                    if let paths = fetched.imagePaths, !paths.isEmpty {
                        ImagePipeline.shared.prefetch(
                            paths: Array(paths.prefix(12)),
                            targetSize: CGSize(width: gridCell * 2, height: gridCell * 2))
                    }
                    if loaded { break }
                } catch {
                    XRDLog.write("详情加载失败 attempt=\(attempt) \(item.detailPath): \(error.localizedDescription)")
                }
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: UInt64(800_000_000 * (attempt + 1)))
                }
            }
            detailFailed = !loaded
            loadingDetail = false
        }
        await loadSameModel()
        await loadSameSeries()
    }

    /// 同系列更多：同分类最新两页，排除当前套与已在同模特区出现的（两区不重复）
    private func loadSameSeries() async {
        guard let path = CategoryCatalog.category(forSlug: detailItem.categorySlug)?.listPath else { return }
        var collected: [GalleryItem] = []
        var seen = Set<String>()
        for page in 1...2 {
            guard let result = try? await site.fetchList(path: path, page: page) else { break }
            for item in result.items where seen.insert(item.id).inserted {
                collected.append(item)
            }
            if page >= result.totalPages { break }
        }
        let modelIDs = Set(sameModel.map(\.id))
        sameSeries = Array(collected.filter {
            $0.id != detailItem.id && !modelIDs.contains($0.id)
        }.prefix(12))
    }

    private func shareSet() async {
        let text = "\(detailItem.title)\n\(detailItem.categoryName) · \(detailItem.model) · No.\(detailItem.number)"
        var items: [Any] = [text]
        if let urls = localURLs, let first = urls.first {
            items.append(first)
        } else if let image = await ImagePipeline.shared.image(
            for: detailItem.coverPath, targetSize: CGSize(width: 900, height: 1200)),
                  let data = image.jpegData(compressionQuality: 0.9) {
            let safeID = detailItem.id.replacingOccurrences(of: "/", with: "_")
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(safeID)-cover.jpg")
            try? data.write(to: file)
            items.append(file)
        }
        shareItems = items
        showShare = true
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { toast = nil }
        }
    }
}
