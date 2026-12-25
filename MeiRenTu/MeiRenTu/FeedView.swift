// 美人图 — 列表页（首页/精选/合集分组/搜索同构）：照片风平铺网格，不按日期分组
// 合集页：精品全集的机构分组列表，点进去是该机构的图集列表。
import SwiftUI

@MainActor
final class FeedModel: ObservableObject {
    @Published var items: [GalleryItem] = []
    @Published var loading = false
    @Published var errorText: String?
    @Published var hotTags: [HotTag] = []
    @Published var tagsLoading = false
    private var nextPath: String?
    private var started = false
    let kind: Kind

    enum Kind {
        case home
        case featured
        case group(GroupRoute)
        case search(String)
    }

    init(kind: Kind) { self.kind = kind }

    private var firstPath: String {
        switch kind {
        case .home: return "/"
        case .featured: return "/hots.html"          // 美图精选（实测）
        case .group(let g): return g.path
        case .search: return ""
        }
    }

    func loadFirst(force: Bool = false) async {
        if started && !force { return }
        started = true
        loading = true
        errorText = nil
        do {
            let page: ListPage
            if case .search(let kw) = kind {
                page = try await SiteClient.shared.search(keyword: kw)
            } else {
                page = try await SiteClient.shared.fetchList(path: firstPath)
            }
            items = page.items
            nextPath = page.nextPath
            if items.isEmpty { errorText = "没有解析到图集，站点结构可能变了" }
        } catch {
            errorText = "加载失败：\(error.localizedDescription)"
            AppLog.shared.log("feed load fail \(error)")
        }
        loading = false
    }

    func loadTags() async {
        guard hotTags.isEmpty, !tagsLoading else { return }
        tagsLoading = true
        hotTags = await SiteClient.shared.hotTags()
        tagsLoading = false
    }

    func loadMoreIfNeeded(current item: GalleryItem) async {
        guard let next = nextPath, !loading,
              let idx = items.firstIndex(where: { $0.id == item.id }),
              idx >= items.count - 6 else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await SiteClient.shared.fetchList(path: next)
            let known = Set(items.map(\.id))
            var incoming = page.items.filter { !known.contains($0.id) }
            // 搜索翻页同样只留相关结果（1.0.24）
            if case .search(let kw) = kind {
                incoming = SiteClient.relevantItems(incoming, keyword: kw)
            }
            items += incoming
            nextPath = page.nextPath
        } catch {
            AppLog.shared.log("feed more fail \(error)")
        }
    }
}

struct FeedView: View {
    @StateObject private var model: FeedModel
    let title: String
    var showSearch: Bool = false
    var scrollTopToken: Int = 0
    @Binding var path: NavigationPath
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var searchExpanded = false
    @FocusState private var fieldFocused: Bool
    @StateObject private var scrollKeeper = ScrollPositionKeeper()

    init(kind: FeedModel.Kind, title: String, showSearch: Bool = false,
         scrollTopToken: Int = 0, path: Binding<NavigationPath>) {
        _model = StateObject(wrappedValue: FeedModel(kind: kind))
        self.title = title
        self.showSearch = showSearch
        self.scrollTopToken = scrollTopToken
        _path = path
    }

    private var isRoot: Bool { showSearch || title == "精选" }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header.id("feedTop")
                    if showSearch { searchBar }
                    if showSearch && searchExpanded { hotTagsView }
                    content
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 34)
                .background(ScrollOffsetReporter())
                .background(ScrollKeeperMarker(keeper: scrollKeeper))
            }
            .onChange(of: scrollTopToken) { _ in
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo("feedTop", anchor: .top)
                }
            }
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack()
        .task { await model.loadFirst() }
        .refreshable { await model.loadFirst(force: true) }
        .onAppear { scrollKeeper.restore() }
        .onDisappear { scrollKeeper.capture() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            if !isRoot {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(MTheme.text(scheme))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                        .glassCapsule()
                }
                .buttonStyle(.plain)
            }
            Text(title)
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(MTheme.text(scheme))
                .lineLimit(1)
            Spacer()
            if model.loading && !model.items.isEmpty {
                ProgressView().tint(MTheme.text(scheme))
            }
        }
    }

    /// 搜索框默认不弹键盘：点一下只展开热门搜索；要打字再点展开区里的输入框
    private var searchBar: some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                searchExpanded.toggle()
            }
            if searchExpanded { Task { await model.loadTags() } }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                Text(searchText.isEmpty ? "搜索模特、图集" : searchText)
                    .lineLimit(1)
                Spacer()
                Image(systemName: searchExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundColor(MTheme.text(scheme).opacity(0.75))
            .padding(.horizontal, 14)
            .frame(height: 46)
            .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
            .glass(radius: 23)
        }
        .buttonStyle(.plain)
    }

    private var hotTagsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(MTheme.text(scheme))
                TextField("输入关键词搜索", text: $searchText)
                    .foregroundColor(MTheme.text(scheme))
                    .submitLabel(.search)
                    .focused($fieldFocused)
                    .onSubmit { submitSearch(searchText) }
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(MTheme.text(scheme).opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .glass(radius: 22)

            Text("热门搜索")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(MTheme.text(scheme))
            if model.tagsLoading && model.hotTags.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().tint(MTheme.text(scheme))
                    Text("加载热门搜索…")
                        .font(.system(size: 14))
                        .foregroundColor(MTheme.text(scheme).opacity(0.6))
                }
            } else if model.hotTags.isEmpty {
                Text("暂无")
                    .font(.system(size: 14))
                    .foregroundColor(MTheme.text(scheme).opacity(0.55))
            } else {
                // 站点 tags.html 的全部热门标签，点一个跳该标签的图集列表
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                          alignment: .leading, spacing: 8) {
                    ForEach(model.hotTags) { tag in
                        NavigationLink(value: tag.word) {
                            Text(tag.word)
                                .font(.system(size: 13))
                                // 字体颜色跟站点 tags 页一致
                                .foregroundColor(Color(hex: tag.colorHex) ?? MTheme.text(scheme))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .glass(radius: 14)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func submitSearch(_ raw: String) {
        let kw = raw.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        fieldFocused = false
        path.append(kw)
    }

    @ViewBuilder
    private var content: some View {
        if model.items.isEmpty && model.loading {
            VStack(spacing: 12) {
                ProgressView().tint(MTheme.text(scheme))
                Text("加载中…").foregroundColor(MTheme.text(scheme).opacity(0.6))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        } else if model.items.isEmpty {
            VStack(spacing: 12) {
                Text(model.errorText ?? "暂无内容")
                    .foregroundColor(MTheme.text(scheme).opacity(0.65))
                    .multilineTextAlignment(.center)
                Button("重试") { Task { await model.loadFirst(force: true) } }
                    .foregroundColor(MTheme.text(scheme))
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .glassCapsule()
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        } else {
            // 平铺一整片，不按日期分组
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(model.items) { item in
                    NavigationLink(value: item) {
                        GalleryCell(item: item)
                    }
                    .buttonStyle(.plain)
                    .onAppear { Task { await model.loadMoreIfNeeded(current: item) } }
                }
            }
        }
    }
}

/// 合集页：精品全集的机构分组
struct CollectionsView: View {
    var scrollTopToken: Int = 0
    @Environment(\.colorScheme) private var scheme
    @State private var groups: [GroupRoute] = []
    @StateObject private var scrollKeeper = ScrollPositionKeeper()
    @State private var loading = true
    @State private var errorText: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("合集")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundColor(MTheme.text(scheme))
                        .id("collectionsTop")
                    if loading && groups.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(MTheme.text(scheme))
                            Text("加载中…").foregroundColor(MTheme.text(scheme).opacity(0.6))
                        }
                        .frame(maxWidth: .infinity).padding(.top, 80)
                    } else if groups.isEmpty {
                        VStack(spacing: 12) {
                            Text(errorText ?? "暂无内容")
                                .foregroundColor(MTheme.text(scheme).opacity(0.65))
                                .multilineTextAlignment(.center)
                            Button("重试") { Task { await load(force: true) } }
                                .foregroundColor(MTheme.text(scheme))
                                .padding(.horizontal, 20).padding(.vertical, 10)
                                .glassCapsule()
                        }
                        .frame(maxWidth: .infinity).padding(.top, 80)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                                  spacing: 10) {
                            ForEach(groups) { group in
                                NavigationLink(value: group) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "square.stack")
                                            .font(.system(size: 17))
                                        Text(group.name)
                                            .font(.system(size: 15, weight: .semibold))
                                            .lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .opacity(0.45)
                                    }
                                    .foregroundColor(MTheme.text(scheme))
                                    .padding(.horizontal, 14)
                                    .frame(height: 58)
                                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .glass(radius: 18)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 34)
                .background(ScrollOffsetReporter())
                .background(ScrollKeeperMarker(keeper: scrollKeeper))
            }
            .onChange(of: scrollTopToken) { _ in
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo("collectionsTop", anchor: .top)
                }
            }
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack()
        .task { await load() }
        .refreshable { await load(force: true) }
        .onAppear { scrollKeeper.restore() }
        .onDisappear { scrollKeeper.capture() }
    }

    private func load(force: Bool = false) async {
        if !groups.isEmpty && !force { return }
        loading = true
        errorText = nil
        groups = await SiteClient.shared.fetchGroups()
        if groups.isEmpty { errorText = "合集加载失败，检查网络后重试" }
        loading = false
    }
}

struct GalleryCell: View {
    let item: GalleryItem
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CachedImage(url: item.coverURL, maxPixel: 500)
                .id(item.coverURL)
                .aspectRatio(3.0 / 4.0, contentMode: .fill)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if let count = item.imageCount {
                        Text("\(count)P")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .glass(radius: 10)
                            .padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if store.isDownloaded(item.id) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.white)
                            .padding(6)
                    }
                }
            Text(item.title)
                .font(.system(size: 12))
                .foregroundColor(MTheme.text(scheme))
                .lineLimit(2)
                .frame(height: 30, alignment: .topLeading)
                .multilineTextAlignment(.leading)
            if !item.date.isEmpty {
                Text(item.date)
                    .font(.system(size: 11))
                    .foregroundColor(MTheme.text(scheme).opacity(0.55))
            }
        }
        .contentShape(Rectangle())
    }
}

/// 滚动偏移上报给 Dock（上滑收起、下滑展开）
struct ScrollOffsetReporter: View {
    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: ScrollOffsetKey.self,
                value: geo.frame(in: .named("feedScroll")).minY)
        }
    }
}

struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
