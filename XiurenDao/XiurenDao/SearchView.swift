// 秀人岛 — 搜索（本地索引即时结果 + 站点搜索 + 期号直达）
import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var keyword = ""
    @State private var localResults: [GalleryItem] = []
    @State private var siteResults: [GalleryItem] = []
    @State private var numberHits: [GalleryItem] = []
    @State private var sitePage = 1
    @State private var siteTotalPages = 0
    @State private var searching = false
    @State private var searched = false
    @State private var siteFailed = false
    @State private var searchTask: Task<Void, Never>?
    @StateObject private var scrollKeeper = ScrollPositionKeeper()

    var body: some View {
        NavigationStack {
            ZStack {
                XTheme.bg.ignoresSafeArea()
                content
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }.foregroundColor(XTheme.text)
                }
            }
            .searchable(text: $keyword, prompt: "模特名 / 标题 / 期号")
            .onSubmit(of: .search) { runSearch() }
            .onChange(of: keyword) { _ in runSearch() }
            .onAppear { scrollKeeper.restore() }
            .onDisappear { scrollKeeper.capture() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if keyword.trimmingCharacters(in: .whitespaces).isEmpty {
            hintView
        } else if localResults.isEmpty && siteResults.isEmpty && numberHits.isEmpty {
            if searching {
                VStack(spacing: 12) {
                    ProgressView().tint(XTheme.secondary)
                    Text("正在搜索…").font(.system(size: 13)).foregroundColor(XTheme.secondary)
                }
            } else if searched {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 34, weight: .light))
                        .foregroundColor(XTheme.secondary)
                    Text("没有找到「\(keyword)」")
                        .font(.system(size: 14))
                        .foregroundColor(XTheme.secondary)
                    if siteFailed {
                        Text("站点搜索暂不可用，已搜本地索引")
                            .font(.system(size: 12))
                            .foregroundColor(XTheme.secondary)
                    }
                }
            } else {
                hintView
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !numberHits.isEmpty {
                        sectionHeader("期号直达")
                        ForEach(numberHits) { item in resultRow(item) }
                    }
                    if !siteResults.isEmpty {
                        sectionHeader("站点结果")
                        ForEach(siteResults) { item in resultRow(item) }
                        if sitePage < siteTotalPages {
                            Button {
                                Task { await loadMoreSite() }
                            } label: {
                                Text(searching ? "加载中…" : "加载更多")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(XTheme.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                            }
                            .disabled(searching)
                        }
                    }
                    if !localResults.isEmpty {
                        sectionHeader("本地索引")
                        ForEach(localResults) { item in resultRow(item) }
                    }
                    if searching {
                        HStack { Spacer(); ProgressView().tint(XTheme.secondary); Spacer() }
                            .padding(.vertical, 14)
                    }
                }
                .padding(.bottom, 20)
            }
            .background(ScrollKeeperMarker(keeper: scrollKeeper))
        }
    }

    private var hintView: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36, weight: .light))
                .foregroundColor(XTheme.secondary)
            Text("搜模特名、标题关键词，或输入期号直达")
                .font(.system(size: 14))
                .foregroundColor(XTheme.secondary)
            Text("浏览过的图集会自动进入本地索引")
                .font(.system(size: 12))
                .foregroundColor(XTheme.secondary)
        }
        .padding(24)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(XTheme.secondary)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 6)
    }

    private func resultRow(_ item: GalleryItem) -> some View {
        NavigationLink {
            DetailView(item: item, localSet: store.downloadedSet(id: item.id))
        } label: {
            HStack(spacing: 12) {
                CachedImage(path: item.coverPath, targetSize: CGSize(width: 160, height: 200))
                    .frame(width: 56, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(XTheme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        ModelAvatar(model: item.model, size: 16)
                        Text(item.model)
                            .font(.system(size: 12))
                            .foregroundColor(XTheme.secondary)
                            .lineLimit(1)
                        Text("· \(item.categoryName) · No.\(item.number)")
                            .font(.system(size: 12))
                            .foregroundColor(XTheme.secondary)
                            .lineLimit(1)
                    }
                    if !item.date.isEmpty {
                        Text(item.dateGroupTitle)
                            .font(.system(size: 11))
                            .foregroundColor(XTheme.secondary)
                    }
                }
                Spacer()
                if store.isFullyDownloaded(id: item.id) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(XTheme.accent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }

    // MARK: 搜索逻辑

    private func runSearch() {
        searchTask?.cancel()
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else {
            localResults = []
            siteResults = []
            numberHits = []
            searched = false
            return
        }
        // 本地索引即时出结果
        localResults = store.searchLocal(keyword: kw)
        siteResults = []
        numberHits = []
        sitePage = 1
        siteTotalPages = 0
        siteFailed = false
        searched = false
        searching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            // 期号直达（纯数字或 No.数字）
            let digits = kw.filter { $0.isNumber }
            let isNumberQuery = !digits.isEmpty && kw.allSatisfy { $0.isNumber || $0 == "." }
                || kw.lowercased().hasPrefix("no")
            if isNumberQuery, let number = Int(digits) {
                let hits = await site.searchByNumber(number)
                if Task.isCancelled { return }
                numberHits = hits
            }
            do {
                let result = try await site.searchSite(keyword: kw, page: 1)
                if Task.isCancelled { return }
                siteResults = result.items
                siteTotalPages = result.totalPages
                store.indexItems(result.items)
            } catch {
                siteFailed = true
            }
            searching = false
            searched = true
        }
    }

    private func loadMoreSite() async {
        guard !searching, sitePage < siteTotalPages else { return }
        searching = true
        defer { searching = false }
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        if let result = try? await site.searchSite(keyword: kw, page: sitePage + 1) {
            sitePage += 1
            let existing = Set(siteResults.map(\.id))
            siteResults.append(contentsOf: result.items.filter { !existing.contains($0.id) })
            store.indexItems(result.items)
        }
    }
}
