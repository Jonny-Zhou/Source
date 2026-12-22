// 美人图 — 列表页（首页/精选/合集/搜索同构）：照片风日期分组网格
import SwiftUI

@MainActor
final class FeedModel: ObservableObject {
    @Published var items: [GalleryItem] = []
    @Published var loading = false
    @Published var errorText: String?
    @Published var hotWords: [String] = []
    private var nextPath: String?
    private var started = false
    let kind: Kind

    enum Kind {
        case home
        case featured
        case collections
        case search(String)
    }

    init(kind: Kind) { self.kind = kind }

    private func firstPath() async -> String {
        switch kind {
        case .home: return "/"
        case .featured:
            return await SiteClient.shared.discoverCategoryPath(
                keywords: ["精选"],
                fallbacks: ["/jingxuan/", "/meitu-jingxuan/", "/category/jingxuan/", "/jingpin/"])
        case .collections:
            return await SiteClient.shared.discoverCategoryPath(
                keywords: ["合集"],
                fallbacks: ["/heji/", "/jingpin-heji/", "/category/heji/", "/collections/"])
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
                page = try await SiteClient.shared.fetchList(path: await firstPath())
            }
            items = page.items
            nextPath = page.nextPath
            if case .home = kind {
                hotWords = await SiteClient.shared.hotKeywords(from: page.items)
            }
            if items.isEmpty { errorText = "没有解析到图集，站点结构可能变了" }
        } catch {
            errorText = "加载失败：\(error.localizedDescription)"
            AppLog.shared.log("feed load fail \(error)")
        }
        loading = false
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
            items += page.items.filter { !known.contains($0.id) }
            nextPath = page.nextPath
        } catch {
            AppLog.shared.log("feed more fail \(error)")
        }
    }

    var grouped: [(String, [GalleryItem])] {
        var order: [String] = []
        var map: [String: [GalleryItem]] = [:]
        for item in items {
            let key = item.dateGroupTitle
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(item)
        }
        return order.map { ($0, map[$0] ?? []) }
    }
}

struct FeedView: View {
    @StateObject private var model: FeedModel
    let title: String
    var showSearch: Bool = false
    @Environment(\.colorScheme) private var scheme
    @State private var searchText = ""
    @State private var searchFocused = false
    @State private var searchKeyword: String?
    @FocusState private var fieldFocused: Bool

    init(kind: FeedModel.Kind, title: String, showSearch: Bool = false) {
        _model = StateObject(wrappedValue: FeedModel(kind: kind))
        self.title = title
        self.showSearch = showSearch
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if showSearch { searchBar }
                if searchFocused && showSearch { hotWordsView }
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
            .background(ScrollOffsetReporter())
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .navigationBarHidden(true)
        .task { await model.loadFirst() }
        .refreshable { await model.loadFirst(force: true) }
        .navigationDestination(isPresented: Binding(
            get: { searchKeyword != nil },
            set: { if !$0 { searchKeyword = nil } })) {
            if let kw = searchKeyword {
                FeedView(kind: .search(kw), title: kw)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(MTheme.text(scheme))
            Spacer()
            if model.loading && !model.items.isEmpty {
                ProgressView().tint(MTheme.text(scheme))
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(MTheme.text(scheme))
            TextField("搜索模特、图集", text: $searchText)
                .foregroundColor(MTheme.text(scheme))
                .submitLabel(.search)
                .focused($fieldFocused)
                .onSubmit { submitSearch(searchText) }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(MTheme.text(scheme).opacity(0.5))
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .glass(radius: 22)
        .onChange(of: fieldFocused) { focused in
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                searchFocused = focused
            }
        }
    }

    private var hotWordsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("热门搜索")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(MTheme.text(scheme))
            if model.hotWords.isEmpty {
                Text("暂无")
                    .font(.system(size: 14))
                    .foregroundColor(MTheme.text(scheme).opacity(0.55))
            } else {
                FlowChips(words: model.hotWords) { word in
                    fieldFocused = false
                    submitSearch(word)
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func submitSearch(_ raw: String) {
        let kw = raw.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        searchKeyword = kw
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
            ForEach(model.grouped, id: \.0) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.0)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(MTheme.text(scheme))
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(group.1) { item in
                            NavigationLink {
                                DetailView(item: item)
                            } label: {
                                GalleryCell(item: item)
                            }
                            .buttonStyle(.plain)
                            .onAppear { Task { await model.loadMoreIfNeeded(current: item) } }
                        }
                    }
                }
            }
        }
    }
}

struct GalleryCell: View {
    let item: GalleryItem
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CachedImage(url: item.coverURL, maxPixel: 500)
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
                .multilineTextAlignment(.leading)
            if !item.date.isEmpty {
                Text(item.date)
                    .font(.system(size: 11))
                    .foregroundColor(MTheme.text(scheme).opacity(0.55))
            }
        }
    }
}

/// 热门词流式标签
struct FlowChips: View {
    let words: [String]
    var onTap: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // 简单三列网格代替流式布局，iOS 16 稳
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                  alignment: .leading, spacing: 8) {
            ForEach(words, id: \.self) { word in
                Button { onTap(word) } label: {
                    Text(word)
                        .font(.system(size: 14))
                        .foregroundColor(MTheme.text(scheme))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .glass(radius: 16)
                }
                .buttonStyle(.plain)
            }
        }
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
