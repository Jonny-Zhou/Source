// 秀人岛 — 通用图集流（B+C+D 混搭 / 三档密度 / 分页跳页 / 本地索引秒开；打开回顶部，会话内原生保留位置）
import SwiftUI

enum Density: String, CaseIterable {
    case dense, card, large
    var label: String {
        switch self {
        case .dense: return "密排"
        case .card: return "卡片"
        case .large: return "大卡"
        }
    }
    var icon: String {
        switch self {
        case .dense: return "square.grid.3x3.fill"
        case .card: return "square.grid.2x2.fill"
        case .large: return "rectangle.fill"
        }
    }
}

struct FeedView: View {
    let feedKey: String
    let listPath: String
    let title: String
    var isHome: Bool = false

    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss

    @AppStorage("density") private var densityRaw: String = Density.dense.rawValue
    private var density: Density { Density(rawValue: densityRaw) ?? .dense }

    // 首页快速切换 chips：全部 / 秀人网 / 星颜社 / 尤蜜荟
    @State private var homeChipSlug: String? = nil
    private var effectiveListPath: String {
        if isHome, let slug = homeChipSlug { return "/xiu-ren/\(slug)/" }
        return listPath
    }
    private var effectiveFeedKey: String {
        if isHome, let slug = homeChipSlug { return "home-\(slug)" }
        return feedKey
    }

    @State private var items: [GalleryItem] = []
    @State private var itemPage: [String: Int] = [:]
    @State private var currentPage = 1
    @State private var totalPages = 0
    @State private var isLoading = false
    @State private var isFirstLoad = true
    @State private var loadError: String?
    @State private var lastVisibleID: String?
    @State private var visibleIDs: Set<String> = []
    @State private var pendingScrollID: String?
    @State private var scrollTopRequest = 0
    @State private var isFeedVisible = false
    @State private var showSearch = false
    @State private var showJumpPanel = false
    @State private var didInitialLoad = false
    @StateObject private var scrollKeeper = ScrollPositionKeeper()

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var denseCell: CGFloat { (screenWidth - 4) / 3 }
    private var cardCell: CGFloat { (screenWidth - 28) / 2 }
    private var currentVisiblePage: Int {
        if let id = lastVisibleID, let p = itemPage[id] { return p }
        return currentPage
    }

    private var groups: [DateGroup] {
        var out: [DateGroup] = []
        for item in items {
            if var last = out.last, last.date == item.date {
                last.items.append(item)
                out[out.count - 1] = last
            } else {
                out.append(DateGroup(date: item.date, items: [item]))
            }
        }
        return out
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            XTheme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                content
            }

            if totalPages > 0 {
                // 页码胶囊抬到 Dock（底 24 + 高 68）上方 14pt，不被 Dock 遮挡
                pageCapsule
                    .padding(.trailing, 14)
                    .padding(.bottom, 106)
                    .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .onAppear { isFeedVisible = true; scrollKeeper.restore() }
        .onDisappear { isFeedVisible = false; scrollKeeper.capture() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 14) {
                    Button { showSearch = true } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(XTheme.text)
                    }
                    densityMenu
                }
            }
        }
        .sheet(isPresented: $showSearch) { SearchView() }
        .toolbar(.hidden, for: .tabBar)
        .onReceive(NotificationCenter.default.publisher(for: .xiurenCategoryRetap)) { _ in
            // 分类子流时重点击分类页签：逐级返回一层（详情打开时 isFeedVisible 为假，不抢）
            if !isHome && isFeedVisible { dismiss() }
        }
        .task(id: effectiveFeedKey) {
            await loadInitial()
        }
        .sheet(isPresented: $showJumpPanel) {
            JumpPanel(totalPages: totalPages, currentPage: currentVisiblePage) { target in
                Task { await jumpToPage(target) }
            } probe: { page in
                await probeFirstDate(page: page)
            }
            .presentationDetents([.medium, .large])
        }
    }

    // MARK: - 头部：线路胶囊 + 首页 chips

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                lineCapsule
                Spacer()
                if isLoading && !items.isEmpty {
                    ProgressView().scaleEffect(0.8).tint(XTheme.secondary)
                }
            }
            if isHome { homeChips }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var lineCapsule: some View {
        Button {
            Task { await site.retestMirrors() }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(currentLatency != nil ? Color.green : Color.red)
                    .frame(width: 7, height: 7)
                Text(lineText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(XTheme.text)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .glassCapsule(radius: 24)
    }

    private var currentLatency: Int? {
        site.probes.first(where: { $0.isCurrent })?.latencyMs
    }

    private var lineText: String {
        let host = site.currentHost.isEmpty ? "测速中" : site.currentHost
        if let ms = currentLatency { return "\(host) · \(ms)ms" }
        return host
    }

    private var homeChips: some View {
        let chips: [(name: String, slug: String?)] = [
            ("全部", nil), ("秀人网", "XiuRen"), ("星颜社", "XingYan"), ("尤蜜荟", "YouMi")
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips.indices, id: \.self) { chipIndex in
                    let chip = chips[chipIndex]
                    let selected = homeChipSlug == chip.slug
                    Button {
                        if homeChipSlug != chip.slug {
                            homeChipSlug = chip.slug
                            didInitialLoad = false
                            pendingScrollID = "feed-top"
                        }
                    } label: {
                        Text(chip.name)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundColor(selected ? .white : XTheme.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(selected ? XTheme.accent : XTheme.elevated)
                            .clipShape(Capsule())
                    }
                }
            }
        }
    }

    private var densityMenu: some View {
        Menu {
            ForEach(Density.allCases, id: \.rawValue) { d in
                Button {
                    densityRaw = d.rawValue
                } label: {
                    Label(d.label, systemImage: d.icon)
                    if density == d { Image(systemName: "checkmark") }
                }
            }
        } label: {
            Image(systemName: density.icon)
                .foregroundColor(XTheme.text)
        }
    }

    private var pageCapsule: some View {
        Button { showJumpPanel = true } label: {
            Text("第 \(currentVisiblePage) / \(totalPages) 页")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(XTheme.text)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
        }
        .glassCapsule(radius: 24)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if items.isEmpty {
            if let loadError {
                errorView(loadError)
            } else {
                skeletonView
            }
        } else {
            // 容器宽驱动排版：窗口宽与屏幕宽不一致时（容器小窗/iPad 分屏）不溢出
            GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 1).id("feed-top")
                        ForEach(groups) { group in
                            groupSection(group, width: geo.size.width)
                        }
                        if isLoading {
                            HStack { Spacer(); ProgressView().tint(XTheme.secondary); Spacer() }
                                .padding(.vertical, 16)
                        } else if currentPage >= totalPages && totalPages > 0 {
                            Text("已经到底了")
                                .font(.system(size: 12))
                                .foregroundColor(XTheme.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 18)
                        }
                        // Dock 底部留白（盒子基准高 68+底 24），末行不被遮挡
                        Color.clear.frame(height: 34)
                    }
                }
                .background(ScrollKeeperMarker(keeper: scrollKeeper))
                .refreshable { await refresh() }
                .onReceive(NotificationCenter.default.publisher(for: .xiurenHomeRetap)) { _ in
                    // 已在热点页时再次点击热点页签：回顶部（详情页打开时不抢，先回列表）
                    if isHome && isFeedVisible { scrollTopRequest += 1 }
                }
                .onChange(of: scrollTopRequest) { _ in
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo("feed-top", anchor: .top)
                    }
                }
                .onChange(of: pendingScrollID) { id in
                    guard let id else { return }
                    // 跳页/回顶部：等一帧布局后对齐，远端懒加载再补一次，不反复拽用户滚动
                    for delay in [0.05, 0.35] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            guard pendingScrollID == id else { return }
                            proxy.scrollTo(id, anchor: .top)
                            if delay >= 0.35 { pendingScrollID = nil }
                        }
                    }
                }
            }
            }
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 36, weight: .light))
                .foregroundColor(XTheme.secondary)
            Text(message)
                .font(.system(size: 14))
                .foregroundColor(XTheme.secondary)
                .multilineTextAlignment(.center)
            Button("重试") { Task { await loadInitial(force: true) } }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(XTheme.accent)
                .clipShape(Capsule())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    /// 骨架占位：主色块（首次无缓存时叠一个小菊花）
    private var skeletonView: some View {
        ZStack {
            ScrollView {
                LazyVStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 0).fill(XTheme.card)
                        .frame(height: screenWidth * 0.75)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(0..<12, id: \.self) { _ in
                            Rectangle().fill(XTheme.card).aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
            if isFirstLoad {
                ProgressView().tint(XTheme.text)
            }
        }
    }

    // MARK: - 分组渲染（B+C+D）

    @ViewBuilder
    private func groupSection(_ group: DateGroup, width: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(group.items.first?.dateGroupTitle ?? group.date)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(XTheme.text)
            Text("\(group.items.count) 套")
                .font(.system(size: 12))
                .foregroundColor(XTheme.secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 8)

        switch density {
        case .dense:
            denseGroup(group.items, width: width)
        case .card:
            cardGroup(group.items)
        case .large:
            largeGroup(group.items)
        }
    }

    /// 密排：组首全宽大卡（C）+ 其余 3 列方格带模特行（B+D）
    @ViewBuilder
    private func denseGroup(_ groupItems: [GalleryItem], width: CGFloat) -> some View {
        if let first = groupItems.first {
            bigCard(first, isGlobalFirst: items.first?.id == first.id && (itemPage[first.id] ?? 1) == 1, width: width)
        }
        if groupItems.count > 1 {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(Array(groupItems.dropFirst())) { item in
                    denseCell(item)
                }
            }
        }
    }

    private func bigCard(_ item: GalleryItem, isGlobalFirst: Bool, width: CGFloat) -> some View {
        NavigationLink {
            DetailView(item: item)
        } label: {
            ZStack(alignment: .bottomLeading) {
                CachedImage(path: item.coverPath,
                            targetSize: CGSize(width: width * 2, height: width * 1.5))
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .frame(width: width)

                LinearGradient(colors: [.clear, .black.opacity(0.75)],
                               startPoint: .center, endPoint: .bottom)
                    .frame(height: width * 0.32)

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        ModelAvatar(model: item.model, size: 20)
                        Text(item.model)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.92))
                        Text("· \(item.categoryName)")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.65))
                    }
                }
                .padding(12)

                VStack {
                    HStack {
                        if isGlobalFirst {
                            Text("最新")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(XTheme.accent)
                                .clipShape(Capsule())
                        }
                        Spacer()
                        NoBadge(number: item.number)
                    }
                    Spacer()
                }
                .padding(10)

                downloadBadge(item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(10)
            }
            .frame(width: width, height: width * 0.75)
            .clipped()
        }
        .buttonStyle(.plain)
        .id(item.id)
        .onAppear { cellAppeared(item) }
        .onDisappear { cellDisappeared(item) }
    }

    private func denseCell(_ item: GalleryItem) -> some View {
        NavigationLink {
            DetailView(item: item)
        } label: {
            ZStack(alignment: .bottom) {
                CachedImage(path: item.coverPath,
                            targetSize: CGSize(width: denseCell * 2, height: denseCell * 2))
                    .aspectRatio(1, contentMode: .fit)

                // D 模特行渐变带
                VStack(spacing: 0) {
                    Spacer()
                    HStack(spacing: 4) {
                        ModelAvatar(model: item.model, size: 15)
                        Text(item.model)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Spacer()
                        Text("No.\(item.number)")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 5)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.72)],
                                       startPoint: .top, endPoint: .bottom)
                    )
                }

                downloadBadge(item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(5)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipped()
        }
        .buttonStyle(.plain)
        .id(item.id)
        .onAppear { cellAppeared(item) }
        .onDisappear { cellDisappeared(item) }
    }

    /// 卡片：2 列封面 + 标题两行 + 模特行
    private func cardGroup(_ groupItems: [GalleryItem]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 14) {
            ForEach(groupItems) { item in
                NavigationLink {
                    DetailView(item: item)
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        ZStack(alignment: .topTrailing) {
                            CachedImage(path: item.coverPath,
                                        targetSize: CGSize(width: cardCell * 2, height: cardCell * 2.5))
                                .aspectRatio(4.0 / 5.0, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            downloadBadge(item).padding(6)
                        }
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(XTheme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(height: 34, alignment: .topLeading)
                        HStack(spacing: 5) {
                            ModelAvatar(model: item.model, size: 17)
                            Text(item.model)
                                .font(.system(size: 12))
                                .foregroundColor(XTheme.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text("No.\(item.number)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(XTheme.secondary)
                        }
                    }
                    .padding(8)
                    .background(XTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .id(item.id)
                .onAppear { cellAppeared(item) }
                .onDisappear { cellDisappeared(item) }
            }
        }
        .padding(.horizontal, 14)
    }

    /// 大卡：1 列大卡
    private func largeGroup(_ groupItems: [GalleryItem]) -> some View {
        LazyVStack(spacing: 16) {
            ForEach(groupItems) { item in
                NavigationLink {
                    DetailView(item: item)
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack(alignment: .topTrailing) {
                            CachedImage(path: item.coverPath,
                                        targetSize: CGSize(width: screenWidth * 2, height: screenWidth * 1.5))
                                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                            downloadBadge(item).padding(8)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(XTheme.text)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            HStack(spacing: 6) {
                                ModelAvatar(model: item.model, size: 20)
                                Text(item.model)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(XTheme.text)
                                Text("· \(item.categoryName) · No.\(item.number)")
                                    .font(.system(size: 12))
                                    .foregroundColor(XTheme.secondary)
                            }
                        }
                        .padding(12)
                    }
                    .background(XTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .id(item.id)
                .onAppear { cellAppeared(item) }
                .onDisappear { cellDisappeared(item) }
            }
        }
        .padding(.horizontal, 14)
    }

    // MARK: - 角标

    @ViewBuilder
    private func downloadBadge(_ item: GalleryItem) -> some View {
        if let progress = downloads.progress[item.id], downloads.activeIDs.contains(item.id) {
            ZStack {
                Circle().fill(Color.black.opacity(0.55))
                Circle()
                    .trim(from: 0, to: max(0.02, progress))
                    .stroke(XTheme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(2)
                Text("\(Int(progress * 100))")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
            }
            .frame(width: 26, height: 26)
        } else if store.isFullyDownloaded(id: item.id) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundColor(XTheme.accent)
                .background(Circle().fill(Color.black.opacity(0.45)))
        }
    }

    // MARK: - 数据

    private func cellAppeared(_ item: GalleryItem) {
        visibleIDs.insert(item.id)
        lastVisibleID = topmostVisibleID() ?? item.id
        if let idx = items.firstIndex(where: { $0.id == item.id }), idx >= items.count - 6 {
            Task { await loadNext() }
        }
    }

    private func cellDisappeared(_ item: GalleryItem) {
        visibleIDs.remove(item.id)
        if let top = topmostVisibleID() { lastVisibleID = top }
    }

    /// 当前最靠上的可见图集（滚动位置锚点）
    private func topmostVisibleID() -> String? {
        items.first(where: { visibleIDs.contains($0.id) })?.id
    }

    private func loadInitial(force: Bool = false) async {
        let key = effectiveFeedKey
        // 会话内返回（详情/页签）：数据与滚动位置都由原生保留，不强制对齐、不跳格
        if !force && didInitialLoad && !items.isEmpty { return }
        if !force {
            let cached = store.cachedFeed(key: key)
            if !cached.isEmpty {
                items = cached
                isFirstLoad = false
            } else {
                items = []
                isFirstLoad = true
            }
        }
        loadError = nil
        currentPage = 1
        itemPage = [:]
        // 打开就是顶部：不恢复跨会话记忆位置
        await refreshFirstPage()
        didInitialLoad = true
    }

    private func refresh() async {
        await refreshFirstPage()
        pendingScrollID = "feed-top"
    }

    private func refreshFirstPage() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false; isFirstLoad = false }
        do {
            let result = try await site.fetchList(path: effectiveListPath, page: 1)
            totalPages = result.totalPages
            currentPage = 1
            itemPage = Dictionary(result.items.map { ($0.id, 1) }, uniquingKeysWith: { first, _ in first })
            items = result.items
            lastVisibleID = result.items.first?.id
            prefetchCovers(result.items)
            store.cacheFeed(key: effectiveFeedKey, items: items)
            loadError = nil
        } catch {
            if items.isEmpty { loadError = "加载失败，请检查线路后重试" }
        }
    }

    private func loadNext() async {
        guard !isLoading, totalPages == 0 || currentPage < totalPages else { return }
        isLoading = true
        defer { isLoading = false }
        var attempts = 0
        while attempts < 5 {
            let next = currentPage + 1
            if totalPages > 0 && next > totalPages { break }
            do {
                let result = try await site.fetchList(path: effectiveListPath, page: next)
                totalPages = result.totalPages
                currentPage = next
                let existing = Set(items.map(\.id))
                let fresh = result.items.filter { !existing.contains($0.id) }
                for it in result.items { itemPage[it.id] = next }
                if !fresh.isEmpty {
                    items.append(contentsOf: fresh)
                    prefetchCovers(fresh)
                    store.cacheFeed(key: effectiveFeedKey, items: items)
                    break
                }
                attempts += 1
            } catch {
                break
            }
        }
    }

    private func jumpToPage(_ target: Int) async {
        let page = max(1, totalPages > 0 ? min(target, totalPages) : target)
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await site.fetchList(path: effectiveListPath, page: page)
            totalPages = result.totalPages
            currentPage = page
            items = result.items
            itemPage = Dictionary(result.items.map { ($0.id, page) }, uniquingKeysWith: { first, _ in first })
            lastVisibleID = result.items.first?.id
            prefetchCovers(result.items)
            if let first = result.items.first {
                pendingScrollID = first.id
            }
            store.cacheFeed(key: effectiveFeedKey, items: items)
            loadError = nil
        } catch {
            if items.isEmpty { loadError = "跳转失败，请重试" }
        }
    }

    /// 二分探测用：某页首套日期（yyyy-MM-dd，可字典序比较）
    private func probeFirstDate(page: Int) async -> String? {
        let result = try? await site.fetchList(path: effectiveListPath, page: page)
        return result?.items.first?.date
    }

    private func prefetchCovers(_ list: [GalleryItem]) {
        // 只预热首屏附近封面：整表预取是发热大头
        let size = CGSize(width: denseCell * 2, height: denseCell * 2)
        ImagePipeline.shared.prefetch(paths: list.prefix(24).map(\.coverPath), targetSize: size)
    }
}

/// 日期分组（连续同日期合并）
struct DateGroup: Identifiable {
    let date: String
    var items: [GalleryItem]
    var id: String { date + "-" + (items.first?.id ?? "") }
}

/// 期号徽标
struct NoBadge: View {
    let number: Int
    var body: some View {
        Text("No.\(number)")
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.5))
            .clipShape(Capsule())
    }
}

// MARK: - 跳页面板

struct JumpPanel: View {
    let totalPages: Int
    let currentPage: Int
    let onJump: (Int) -> Void
    let probe: (Int) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var sliderValue: Double = 1
    @State private var textValue: String = "1"
    @State private var jumpYear: Int = Calendar.current.component(.year, from: Date())
    @State private var jumpMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var probing = false
    @State private var probeMessage: String?

    private var years: [Int] {
        let now = Calendar.current.component(.year, from: Date())
        return Array((now - 12)...now)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("跳到第 \(Int(sliderValue)) / \(max(totalPages, 1)) 页")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(XTheme.text)
                        Slider(value: $sliderValue, in: 1...Double(max(totalPages, 1)), step: 1)
                            .tint(XTheme.accent)
                            .onChange(of: sliderValue) { textValue = "\(Int($0))" }
                        HStack(spacing: 10) {
                            TextField("页码", text: $textValue)
                                .keyboardType(.numberPad)
                                .font(.system(size: 15))
                                .foregroundColor(XTheme.text)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(XTheme.elevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .onChange(of: textValue) { v in
                                    if let n = Int(v) {
                                        sliderValue = Double(min(max(n, 1), max(totalPages, 1)))
                                    }
                                }
                            Button("最新") { setPage(1) }
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(XTheme.text)
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(XTheme.elevated).clipShape(Capsule())
                            Button("最早") { setPage(max(totalPages, 1)) }
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(XTheme.text)
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(XTheme.elevated).clipShape(Capsule())
                        }
                        Button {
                            onJump(Int(sliderValue))
                            dismiss()
                        } label: {
                            Text("跳到第 \(Int(sliderValue)) 页")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(XTheme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    Divider().background(XTheme.hairline)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("按年月跳")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(XTheme.text)
                        HStack(spacing: 12) {
                            Picker("年", selection: $jumpYear) {
                                ForEach(years, id: \.self) { Text("\($0)年").tag($0) }
                            }
                            .pickerStyle(.menu)
                            .tint(XTheme.text)
                            Picker("月", selection: $jumpMonth) {
                                ForEach(1...12, id: \.self) { Text("\($0)月").tag($0) }
                            }
                            .pickerStyle(.menu)
                            .tint(XTheme.text)
                            Spacer()
                            if probing { ProgressView().tint(XTheme.secondary) }
                        }
                        if let probeMessage {
                            Text(probeMessage)
                                .font(.system(size: 12))
                                .foregroundColor(XTheme.secondary)
                        }
                        Button {
                            Task { await jumpByMonth() }
                        } label: {
                            Text("定位到 \(jumpYear)年\(jumpMonth)月")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(XTheme.text)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .glassCapsule(radius: 14)
                        .disabled(probing || totalPages == 0)
                    }
                }
                .padding(20)
            }
            .background(XTheme.bg)
            .navigationTitle("跳页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }.foregroundColor(XTheme.text)
                }
            }
        }
        .onAppear { setPage(currentPage) }
    }

    private func setPage(_ p: Int) {
        sliderValue = Double(p)
        textValue = "\(p)"
    }

    /// 二分探测：找首套日期 <= 目标月末的第一页（日期新→旧，探测有界）
    private func jumpByMonth() async {
        guard totalPages > 0 else { return }
        probing = true
        probeMessage = "正在定位…"
        defer { probing = false }
        let targetEnd = String(format: "%04d-%02d-31", jumpYear, jumpMonth)
        var lo = 1
        var hi = totalPages
        var answer = totalPages
        var probes = 0
        let maxProbes = 16
        while lo <= hi && probes < maxProbes {
            let mid = (lo + hi) / 2
            probes += 1
            guard let date = await probe(mid) else { break }
            if date <= targetEnd {
                answer = mid
                hi = mid - 1
            } else {
                lo = mid + 1
            }
        }
        probeMessage = "已定位到第 \(answer) 页"
        onJump(answer)
        dismiss()
    }
}
