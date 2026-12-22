// 秀人岛 — 已下载（汇总 / 文件夹网格 / 多选删除分享）
import SwiftUI

struct DownloadedView: View {
    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var downloads: DownloadManager

    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var showDeleteConfirm = false
    @State private var pendingDeleteIDs: [String] = []
    @State private var shareItems: [Any]?
    @State private var showShare = false
    @State private var openSet: DownloadedSet?
    @State private var lastLongPress = Date.distantPast
    @State private var showSearch = false
    @State private var toast: String?
    @State private var savingToAlbum = false

    private var totalImages: Int { store.downloaded.reduce(0) { $0 + $1.downloadedCount } }
    private var totalBytes: Int64 { store.downloaded.reduce(0) { $0 + $1.totalBytes } }

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    summaryCard
                    downloadingSection
                    if store.downloaded.isEmpty {
                        emptyState
                    } else {
                        folderGrid
                    }
                }
                .padding(16)
                .padding(.bottom, selecting ? 80 : 16)
            }
        }
        .navigationTitle("已下载")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 14) {
                    Button { showSearch = true } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(XTheme.text)
                    }
                    if !store.downloaded.isEmpty {
                        Button(selecting ? "完成" : "选择") {
                            selecting.toggle()
                            if !selecting { selection = [] }
                        }
                        .foregroundColor(XTheme.text)
                    }
                }
            }
        }
        .sheet(isPresented: $showSearch) { SearchView() }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color.black.opacity(0.78))
                    .clipShape(Capsule())
                    .padding(.bottom, selecting ? 92 : 28)
                    .transition(.opacity)
            }
        }
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .toolbarColorScheme(.dark, for: .tabBar)
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar }
        }
        .alert("删除已下载图集？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { performDelete() }
        } message: {
            Text("将删除 \(pendingDeleteIDs.count) 个图集的本地文件，此操作不可恢复。")
        }
        .sheet(isPresented: $showShare) {
            if let shareItems { ShareSheet(items: shareItems) }
        }
        .navigationDestination(isPresented: Binding(
            get: { openSet != nil },
            set: { if !$0 { openSet = nil } }
        )) {
            if let openSet {
                DetailView(item: openSet.item, localSet: openSet)
            }
        }
    }

    // MARK: - 汇总卡

    private var summaryCard: some View {
        HStack(spacing: 0) {
            summaryCell(value: "\(store.downloaded.count)", label: "个图集")
            summaryCell(value: "\(totalImages)", label: "张图片")
            summaryCell(value: formatBytes(totalBytes), label: "总大小")
        }
        .padding(.vertical, 16)
        .glassCapsule(radius: 18)
    }

    private func summaryCell(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(XTheme.text)
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(XTheme.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 下载中

    @ViewBuilder
    private var downloadingSection: some View {
        let active = downloads.activeIDs.sorted()
        if !active.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("下载中")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(XTheme.text)
                ForEach(active, id: \.self) { id in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(titleForActive(id))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(XTheme.text)
                                .lineLimit(1)
                            ProgressView(value: downloads.progress[id] ?? 0)
                                .tint(XTheme.accent)
                        }
                        Text("\(Int((downloads.progress[id] ?? 0) * 100))%")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(XTheme.secondary)
                            .frame(width: 42, alignment: .trailing)
                        Button {
                            downloads.cancel(itemID: id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(XTheme.secondary)
                        }
                    }
                    .padding(12)
                    .background(XTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func titleForActive(_ id: String) -> String {
        store.downloadedSet(id: id)?.item.title ?? "图集 \(id)"
    }

    // MARK: - 文件夹网格

    private var folderGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 16) {
            ForEach(store.downloaded) { set in
                folderCard(set)
            }
        }
    }

    private func folderCard(_ set: DownloadedSet) -> some View {
        Button {
            // 长按刚触发多选时，忽略随后的点按
            guard Date().timeIntervalSince(lastLongPress) > 0.35 else { return }
            if selecting {
                if selection.contains(set.id) { selection.remove(set.id) } else { selection.insert(set.id) }
            } else {
                openSet = set
            }
        } label: {
            cardContent(set)
        }
        .buttonStyle(.plain)
        .onLongPressGesture {
            lastLongPress = Date()
            if !selecting {
                selecting = true
                selection = [set.id]
            }
        }
    }

    private func cardContent(_ set: DownloadedSet) -> some View {
        let files = DetailView.localFiles(in: store.folderURL(for: set))
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let first = files.first {
                        LocalImageView(url: first)
                    } else {
                        CachedImage(path: set.item.coverPath,
                                    targetSize: CGSize(width: 360, height: 480))
                    }
                }
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                if selecting {
                    Image(systemName: selection.contains(set.id) ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(selection.contains(set.id) ? XTheme.accent : .white)
                        .background(Circle().fill(Color.black.opacity(0.35)))
                        .padding(8)
                } else if !set.complete {
                    Text("未完整")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.orange.opacity(0.9))
                        .clipShape(Capsule())
                        .padding(8)
                }
            }
            Text(set.item.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(XTheme.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 34, alignment: .topLeading)
            HStack(spacing: 6) {
                ModelAvatar(model: set.item.model, size: 16)
                Text(set.item.model)
                    .font(.system(size: 12))
                    .foregroundColor(XTheme.secondary)
                    .lineLimit(1)
                Spacer()
                Text("\(set.downloadedCount) 张 · \(formatBytes(set.totalBytes))")
                    .font(.system(size: 11))
                    .foregroundColor(XTheme.secondary)
            }
        }
        .padding(9)
        .background(XTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(selecting && selection.contains(set.id) ? XTheme.accent : Color.clear, lineWidth: 2)
        )
    }

    // MARK: - 多选底栏 / 空状态

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text("已选 \(selection.count) 个")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(XTheme.text)
            Spacer()
            Button {
                saveSelectedToAlbum()
            } label: {
                if savingToAlbum {
                    ProgressView().tint(XTheme.text)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                } else {
                    Label("存相册", systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(XTheme.text)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
            .glassCapsule(radius: 20)
            .disabled(selection.isEmpty || savingToAlbum)
            .opacity(selection.isEmpty ? 0.4 : 1)

            Button {
                shareSets(store.downloaded.filter { selection.contains($0.id) })
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(XTheme.text)
                    .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .glassCapsule(radius: 20)
            .disabled(selection.isEmpty)
            .opacity(selection.isEmpty ? 0.4 : 1)

            Button {
                pendingDeleteIDs = Array(selection)
                showDeleteConfirm = true
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.red.opacity(0.85))
                    .clipShape(Capsule())
            }
            .disabled(selection.isEmpty)
            .opacity(selection.isEmpty ? 0.4 : 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassBar(radius: 24)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 44, weight: .light))
                .foregroundColor(XTheme.secondary)
            Text("暂无已下载图集")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(XTheme.text)
            Text("在图集详情里点「下载整套」，下载后会出现在这里，可离线浏览。")
                .font(.system(size: 13))
                .foregroundColor(XTheme.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 24)
    }

    // MARK: - 操作

    private func performDelete() {
        for id in pendingDeleteIDs {
            store.removeDownloaded(id: id)
        }
        selection.subtract(pendingDeleteIDs)
        pendingDeleteIDs = []
        if store.downloaded.isEmpty {
            selecting = false
            selection = []
        }
    }

    /// 已下载图集事后补存进系统相册「秀人岛」相簿（与下载时选相册同一路径）
    private func saveSelectedToAlbum() {
        let sets = store.downloaded.filter { selection.contains($0.id) }
        var files: [URL] = []
        for set in sets {
            files += DetailView.localFiles(in: store.folderURL(for: set))
        }
        guard !files.isEmpty else { showToast("没有可保存的图片"); return }
        savingToAlbum = true
        Task {
            do {
                let count = try await PhotoAlbumSaver.saveBatchToXiurenAlbum(fileURLs: files)
                savingToAlbum = false
                showToast("已保存 \(count) 张到相册「秀人岛」")
            } catch PhotoAlbumSaver.SaveError.permissionDenied {
                savingToAlbum = false
                showToast("相册权限未开启，请在系统设置中允许")
            } catch {
                savingToAlbum = false
                showToast("保存失败，请重试")
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation { if toast == text { toast = nil } }
        }
    }

    /// 分享图集链接：每套标题 + 详情页链接（当前线路域名拼接）
    private func shareSets(_ sets: [DownloadedSet]) {
        let text = sets.map {
            "\($0.item.title)\n\(site.url(for: $0.item.detailPath).absoluteString)"
        }.joined(separator: "\n\n")
        var items: [Any] = [text]
        if sets.count == 1, let set = sets.first {
            items.append(site.url(for: set.item.detailPath))
        }
        shareItems = items
        showShare = true
    }
}
