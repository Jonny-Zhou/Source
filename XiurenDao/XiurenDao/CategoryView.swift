// 秀人岛 — 分类页（三组大图卡片，点进分类流）
import SwiftUI

struct CategoryView: View {
    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store

    @State private var latestInfo: [String: (cover: String, number: Int)] = [:]
    @State private var loadingNames: Set<String> = []
    @State private var retryTick = 0

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(CategoryCatalog.groups, id: \.self) { group in
                        groupHeader(group)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(site.categories.filter { $0.group == group }) { cat in
                                categoryCard(cat)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("分类")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .toolbarColorScheme(.dark, for: .tabBar)
    }

    private func groupHeader(_ group: String) -> some View {
        Text(group)
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(XTheme.text)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 10)
    }

    @ViewBuilder
    private func categoryCard(_ cat: CategoryDef) -> some View {
        if let path = cat.listPath {
            NavigationLink {
                FeedView(feedKey: "cat-\(cat.name)", listPath: path, title: cat.name)
            } label: {
                cardContent(cat, resolved: true)
            }
            .buttonStyle(.plain)
            .onAppear { loadLatest(cat) }
        } else {
            cardContent(cat, resolved: false)
        }
    }

    private func cardContent(_ cat: CategoryDef, resolved: Bool) -> some View {
        coverImage(cat)
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.55), .black.opacity(0.82)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 110)
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 3) {
                Text(cat.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(subtitle(cat, resolved: resolved))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
                    .lineLimit(1)
            }
            .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(XTheme.hairline, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if resolved && loadingNames.contains(cat.name) {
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
                    retryTick += 1
                    Task { await site.bootstrap(store: store) }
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
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func coverImage(_ cat: CategoryDef) -> some View {
        if let info = latestInfo[cat.name] {
            CachedImage(path: info.cover, targetSize: CGSize(width: 600, height: 800))
        } else if let cover = cat.latestCoverPath {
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

    private func subtitle(_ cat: CategoryDef, resolved: Bool) -> String {
        if !resolved { return "解析中…" }
        var parts: [String] = []
        if let info = latestInfo[cat.name] {
            parts.append("最新 No.\(info.number)")
        } else if let n = cat.latestNumber {
            parts.append("最新 No.\(n)")
        }
        if let total = cat.totalSets { parts.append("\(total) 套") }
        return parts.isEmpty ? "点开查看" : parts.joined(separator: " · ")
    }

    private func loadLatest(_ cat: CategoryDef) {
        guard latestInfo[cat.name] == nil, !loadingNames.contains(cat.name),
              let path = cat.listPath else { return }
        loadingNames.insert(cat.name)
        Task {
            defer { loadingNames.remove(cat.name) }
            if let result = try? await site.fetchList(path: path, page: 1),
               let first = result.items.first {
                latestInfo[cat.name] = (cover: first.coverPath, number: first.number)
            }
        }
    }
}
