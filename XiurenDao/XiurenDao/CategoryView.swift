// 秀人岛 — 分类页（三组标签行，点进分类流）
import SwiftUI

struct CategoryView: View {
    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store

    @State private var latestInfo: [String: (cover: String, number: Int)] = [:]
    @State private var loadingNames: Set<String> = []
    @State private var retryTick = 0

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(CategoryCatalog.groups, id: \.self) { group in
                        groupHeader(group)
                        ForEach(site.categories.filter { $0.group == group }) { cat in
                            categoryRow(cat)
                            Divider().background(XTheme.hairline).padding(.leading, 82)
                        }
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
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(XTheme.accent)
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .padding(.bottom, 8)
    }

    @ViewBuilder
    private func categoryRow(_ cat: CategoryDef) -> some View {
        if let path = cat.listPath {
            NavigationLink {
                FeedView(feedKey: "cat-\(cat.name)", listPath: path, title: cat.name)
            } label: {
                rowContent(cat, resolved: true)
            }
            .buttonStyle(.plain)
            .onAppear { loadLatest(cat) }
        } else {
            rowContent(cat, resolved: false)
        }
    }

    private func rowContent(_ cat: CategoryDef, resolved: Bool) -> some View {
        HStack(spacing: 12) {
            coverThumb(cat)
            VStack(alignment: .leading, spacing: 4) {
                Text(cat.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(XTheme.text)
                Text(subtitle(cat, resolved: resolved))
                    .font(.system(size: 12))
                    .foregroundColor(XTheme.secondary)
            }
            Spacer()
            if resolved {
                if loadingNames.contains(cat.name) {
                    ProgressView().scaleEffect(0.75).tint(XTheme.secondary)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(XTheme.secondary)
                }
            } else {
                Button("重试") {
                    retryTick += 1
                    Task { await site.bootstrap(store: store) }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(XTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(XTheme.elevated)
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func coverThumb(_ cat: CategoryDef) -> some View {
        if let info = latestInfo[cat.name] {
            CachedImage(path: info.cover, targetSize: CGSize(width: 120, height: 160))
                .frame(width: 54, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else if let cover = cat.latestCoverPath {
            CachedImage(path: cover, targetSize: CGSize(width: 120, height: 160))
                .frame(width: 54, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(XTheme.card)
                Text(String(cat.name.prefix(1)))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(XTheme.secondary)
            }
            .frame(width: 54, height: 72)
        }
    }

    private func subtitle(_ cat: CategoryDef, resolved: Bool) -> String {
        if !resolved { return "解析中…" }
        var parts: [String] = []
        if let total = cat.totalSets { parts.append("\(total) 套") }
        if let info = latestInfo[cat.name] {
            parts.append("最新 No.\(info.number)")
        } else if let n = cat.latestNumber {
            parts.append("最新 No.\(n)")
        }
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
