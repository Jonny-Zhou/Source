// 秀人岛 — 分类页（顶部三组切换 + 大图卡片，点进分类流）
import SwiftUI

struct CategoryView: View {
    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store

    @State private var selectedGroup = CategoryCatalog.groups[0]
    @State private var refreshingNames: Set<String> = []
    @State private var showSearch = false
    @StateObject private var scrollKeeper = ScrollPositionKeeper()

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    /// 摘要超过 6 小时视为过期，进入分类页时后台刷新
    private static let summaryStaleInterval: TimeInterval = 6 * 3600

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                groupTabs
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(site.categories.filter { $0.group == selectedGroup }) { cat in
                            categoryCard(cat)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 34)
                }
                .background(ScrollKeeperMarker(keeper: scrollKeeper))
            }
        }
        .onAppear { scrollKeeper.restore() }
        .onDisappear { scrollKeeper.capture() }
        .navigationTitle("分类")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showSearch = true } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(XTheme.text)
                }
            }
        }
        .sheet(isPresented: $showSearch) { SearchView() }
        .task(id: selectedGroup) {
            await prefetchGroup(selectedGroup)
        }
    }

    // MARK: 顶部三组切换

    private var groupTabs: some View {
        HStack(spacing: 8) {
            ForEach(CategoryCatalog.groups, id: \.self) { group in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { selectedGroup = group }
                } label: {
                    Text(group)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(selectedGroup == group ? .white : XTheme.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if selectedGroup == group {
                                Capsule().fill(XTheme.accent)
                            } else {
                                Color.clear.glassCapsule(radius: 20)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    // MARK: 卡片

    @ViewBuilder
    private func categoryCard(_ cat: CategoryDef) -> some View {
        if let path = cat.listPath {
            NavigationLink {
                FeedView(feedKey: "cat-\(cat.name)", listPath: path, title: cat.name)
            } label: {
                cardContent(cat, resolved: true)
            }
            .buttonStyle(.plain)
        } else {
            cardContent(cat, resolved: false)
        }
    }

    private func cardContent(_ cat: CategoryDef, resolved: Bool) -> some View {
        // 固定 3:4 框：封面 aspectFill 裁切进卡，卡宽随列宽，不溢出屏幕边
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { coverImage(cat) }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.55), .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 120)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(cat.name)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(subtitle(cat, resolved: resolved))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                }
                .padding(12)
            }
            .overlay(alignment: .topTrailing) {
                if resolved && refreshingNames.contains(cat.name) && summary(for: cat) == nil {
                    ProgressView().scaleEffect(0.8).tint(.white)
                        .padding(8)
                        .background(.black.opacity(0.35))
                        .clipShape(Circle())
                        .padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if !resolved {
                    Button("重试") {
                        Task {
                            await site.bootstrap(store: store)
                            await prefetchGroup(selectedGroup, force: true)
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(XTheme.accent)
                    .clipShape(Capsule())
                    .padding(8)
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(XTheme.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func coverImage(_ cat: CategoryDef) -> some View {
        if let cover = summary(for: cat)?.coverPath ?? cat.latestCoverPath {
            CachedImage(path: cover, targetSize: CGSize(width: 600, height: 800))
        } else {
            ZStack {
                LinearGradient(colors: [XTheme.elevated, XTheme.card],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(String(cat.name.prefix(1)))
                    .font(.system(size: 56, weight: .bold))
                    .foregroundColor(XTheme.secondary)
            }
        }
    }

    // MARK: 摘要与文案

    private func summary(for cat: CategoryDef) -> CategorySummary? {
        store.categorySummaries[cat.name]
    }

    private func subtitle(_ cat: CategoryDef, resolved: Bool) -> String {
        if !resolved { return "解析中…" }
        var parts: [String] = []
        if let number = summary(for: cat)?.number ?? cat.latestNumber {
            parts.append("最新 No.\(number)")
        }
        if let total = summary(for: cat)?.totalSets ?? cat.totalSets {
            parts.append("共 \(total) 套")
        }
        return parts.isEmpty ? "加载中…" : parts.joined(separator: " · ")
    }

    /// 预取当前组分类摘要：缺失或过期的后台刷新（封面随摘要预热进图片缓存）
    private func prefetchGroup(_ group: String, force: Bool = false) async {
        let now = Date()
        let stale = site.categories
            .filter { $0.group == group && $0.listPath != nil }
            .filter { cat in
                if force { return true }
                guard let summary = summary(for: cat) else { return true }
                return now.timeIntervalSince(summary.updatedAt) > CategoryView.summaryStaleInterval
            }
            .map { $0.name }
        guard !stale.isEmpty else { return }
        refreshingNames.formUnion(stale)
        await site.refreshCategorySummaries(names: stale)
        refreshingNames.subtract(stale)
    }
}
