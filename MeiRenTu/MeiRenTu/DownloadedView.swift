// 美人图 — 下载页：列表/网格显示方式、编辑多选、保存到相册/导出（参考秀人岛已下载）
import SwiftUI
import UIKit

struct DownloadedView: View {
    var scrollTopToken: Int = 0
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = Store.shared
    @AppStorage("downloadsDisplayMode") private var displayMode = "list"   // list / grid
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var showDeleteConfirm = false
    @State private var shareItems: [Any]?
    @State private var showShare = false
    @State private var tip: String?
    @State private var saving = false
    @State private var pageTab = "downloads"   // downloads / favorites（Jonny 2026-12-25）
    @StateObject private var scrollKeeper = ScrollPositionKeeper()

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header.id("downloadsTop")
                pageSwitcher
                if pageTab == "favorites" {
                    if store.favorites.isEmpty { favoritesEmptyState }
                    else if displayMode == "grid" { favoritesGrid }
                    else { favoritesList }
                } else if store.downloads.isEmpty {
                    emptyState
                } else if displayMode == "grid" {
                    gridContent
                } else {
                    listContent
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, selecting ? 106 : 34)
            .background(ScrollOffsetReporter())
            .background(ScrollKeeperMarker(keeper: scrollKeeper))
        }
        .onChange(of: scrollTopToken) { _ in
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo("downloadsTop", anchor: .top)
            }
        }
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack()
        .onAppear { scrollKeeper.restore() }
        .onDisappear { scrollKeeper.capture() }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let tip {
                    Text(tip)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(MTheme.bg(scheme))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(MTheme.text(scheme).opacity(0.85))
                        .clipShape(Capsule())
                        .transition(.opacity)
                }
                if selecting { selectionBar }
            }
            .padding(.bottom, 22)
        }
        .alert("删除已下载图集？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { performDelete() }
        } message: {
            Text("将删除 \(selection.count) 个图集的本地文件，此操作不可恢复。")
        }
        .sheet(isPresented: $showShare) {
            if let shareItems { ShareSheet(items: shareItems) }
        }
    }

    // MARK: - 顶栏（显示方式 / 编辑）

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("下载")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(MTheme.text(scheme))
            Spacer()
            if pageTab == "favorites" ? !store.favorites.isEmpty : !store.downloads.isEmpty {
                Text(pageTab == "favorites"
                     ? "\(store.favorites.count) 套收藏"
                     : "\(store.downloads.count) 套 · \(formatBytes(store.downloadsBytes))")
                    .font(.system(size: 13))
                    .foregroundColor(MTheme.text(scheme).opacity(0.6))
                Menu {
                    Button {
                        displayMode = "list"
                    } label: {
                        Label("列表", systemImage: displayMode == "list" ? "checkmark" : "list.bullet")
                    }
                    Button {
                        displayMode = "grid"
                    } label: {
                        Label("网格", systemImage: displayMode == "grid" ? "checkmark" : "square.grid.2x2")
                    }
                } label: {
                    Image(systemName: displayMode == "grid" ? "square.grid.2x2" : "list.bullet")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(MTheme.text(scheme))
                        .frame(width: 38, height: 38)
                        .glassCapsule()
                }
                if pageTab == "downloads" {
                Button(selecting ? "完成" : "编辑") {
                    withAnimation {
                        selecting.toggle()
                        if !selecting { selection = [] }
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(MTheme.text(scheme))
                .padding(.horizontal, 14).frame(height: 38)
                .glassCapsule()
                }
            }
        }
    }

    /// 顶部切换：已下载 / 我的收藏（收藏只存链接，不下载）
    private var pageSwitcher: some View {
        HStack(spacing: 4) {
            switcherButton(title: "已下载", value: "downloads")
            switcherButton(title: "我的收藏", value: "favorites")
        }
        .padding(4)
        .glass(radius: 22)
    }

    private func switcherButton(title: String, value: String) -> some View {
        let active = pageTab == value
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                pageTab = value
                if value == "favorites" { selecting = false; selection = [] }
            }
        } label: {
            Text(title)
                .font(.system(size: 15, weight: active ? .bold : .medium))
                .foregroundColor(active ? Color.white : MTheme.text(scheme).opacity(0.65))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(active ? Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.88) : Color.clear)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var favoritesEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "heart")
                .font(.system(size: 40))
                .foregroundColor(MTheme.text(scheme).opacity(0.4))
            Text("还没有收藏的图集")
                .foregroundColor(MTheme.text(scheme).opacity(0.6))
            Text("在图集页点爱心即可收藏，不占下载空间")
                .font(.system(size: 13))
                .foregroundColor(MTheme.text(scheme).opacity(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }

    private var favoritesList: some View {
        ForEach(store.favorites) { item in
            NavigationLink(value: item) { favoriteRow(item) }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) { store.toggleFavorite(item) } label: {
                        Label("取消收藏", systemImage: "heart.slash")
                    }
                }
        }
    }

    private func favoriteRow(_ item: GalleryItem) -> some View {
        HStack(spacing: 12) {
            CachedImage(url: item.coverURL, maxPixel: 300)
                .frame(width: 56, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text([item.date, item.imageCount.map { "\($0) 张" } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundColor(MTheme.text(scheme).opacity(0.55))
            }
            Spacer()
            Image(systemName: "heart.fill")
                .font(.system(size: 15))
                .foregroundColor(Color(uiColor: .systemPink))
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(MTheme.text(scheme).opacity(0.4))
        }
        .padding(12)
        .contentShape(Rectangle())
        .glass(radius: 18)
    }

    private var favoritesGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                  spacing: 14) {
            ForEach(store.favorites) { item in
                NavigationLink(value: item) {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            CachedImage(url: item.coverURL, maxPixel: 500)
                                .aspectRatio(3.0 / 4.0, contentMode: .fill)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            Image(systemName: "heart.fill")
                                .font(.system(size: 14))
                                .foregroundColor(Color(uiColor: .systemPink))
                                .padding(8)
                        }
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(MTheme.text(scheme))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(height: 34, alignment: .topLeading)
                        Text(item.date)
                            .font(.system(size: 11))
                            .foregroundColor(MTheme.text(scheme).opacity(0.55))
                    }
                    .padding(9)
                    .contentShape(Rectangle())
                    .glass(radius: 16)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) { store.toggleFavorite(item) } label: {
                        Label("取消收藏", systemImage: "heart.slash")
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 40))
                .foregroundColor(MTheme.text(scheme).opacity(0.4))
            Text("还没有下载的图集")
                .foregroundColor(MTheme.text(scheme).opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }

    // MARK: - 列表 / 网格

    private var listContent: some View {
        ForEach(store.downloads) { set in
            cardRow(set)
        }
    }

    private var gridContent: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                  spacing: 14) {
            ForEach(store.downloads) { set in
                gridCard(set)
            }
        }
    }

    @ViewBuilder
    private func cardRow(_ set: DownloadedSet) -> some View {
        if selecting {
            Button { toggleSelection(set) } label: { rowContent(set) }
                .buttonStyle(.plain)
        } else {
            NavigationLink(value: set) { rowContent(set) }
                .buttonStyle(.plain)
                .contextMenu { setMenu(set) }
        }
    }

    private func rowContent(_ set: DownloadedSet) -> some View {
        HStack(spacing: 12) {
            if selecting { checkmark(set) }
            if let first = store.localImageURLs(for: set).first {
                LocalImageView(url: first, maxPixel: 300)
                    .frame(width: 56, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(set.item.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(set.imageFiles.count) 张 · \(formatBytes(set.totalBytes))")
                    .font(.system(size: 12))
                    .foregroundColor(MTheme.text(scheme).opacity(0.55))
            }
            Spacer()
            if !selecting {
                saveMenuButton(set)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme).opacity(0.4))
            }
        }
        .padding(12)
        .contentShape(Rectangle())
        .glass(radius: 18)
        .overlay(selectionBorder(set))
    }

    @ViewBuilder
    private func gridCard(_ set: DownloadedSet) -> some View {
        if selecting {
            Button { toggleSelection(set) } label: { gridCardContent(set) }
                .buttonStyle(.plain)
        } else {
            NavigationLink(value: set) { gridCardContent(set) }
                .buttonStyle(.plain)
                .contextMenu { setMenu(set) }
        }
    }

    private func gridCardContent(_ set: DownloadedSet) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if let first = store.localImageURLs(for: set).first {
                    LocalImageView(url: first, maxPixel: 500)
                        .aspectRatio(3.0 / 4.0, contentMode: .fill)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if selecting { checkmark(set).padding(8) }
            }
            Text(set.item.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(MTheme.text(scheme))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 34, alignment: .topLeading)
            Text("\(set.imageFiles.count) 张 · \(formatBytes(set.totalBytes))")
                .font(.system(size: 11))
                .foregroundColor(MTheme.text(scheme).opacity(0.55))
        }
        .padding(9)
        .contentShape(Rectangle())
        .glass(radius: 16)
        .overlay(selectionBorder(set))
    }

    private func checkmark(_ set: DownloadedSet) -> some View {
        Image(systemName: selection.contains(set.id) ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22))
            .foregroundColor(selection.contains(set.id)
                             ? Color(uiColor: .systemGreen)
                             : MTheme.text(scheme).opacity(0.5))
    }

    @ViewBuilder
    private func selectionBorder(_ set: DownloadedSet) -> some View {
        if selecting && selection.contains(set.id) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color(uiColor: .systemGreen), lineWidth: 2)
        }
    }

    private func toggleSelection(_ set: DownloadedSet) {
        if selection.contains(set.id) { selection.remove(set.id) }
        else { selection.insert(set.id) }
    }

    // MARK: - 保存 / 导出

    private func saveMenuButton(_ set: DownloadedSet) -> some View {
        Menu { setMenu(set) } label: {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(MTheme.text(scheme))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
                .glassCapsule()
        }
    }

    @ViewBuilder
    private func setMenu(_ set: DownloadedSet) -> some View {
        Button {
            saveToAlbum([set])
        } label: {
            Label("保存到相册「美人图」", systemImage: "photo.on.rectangle.angled")
        }
        Button {
            exportFiles([set])
        } label: {
            Label("保存 / 导出到文件", systemImage: "folder")
        }
        Button(role: .destructive) {
            selection = [set.id]
            showDeleteConfirm = true
        } label: {
            Label("删除下载", systemImage: "trash")
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 8) {
            Text("已选 \(selection.count) 个")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(MTheme.text(scheme))
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            barButton(title: saving ? "保存中…" : "存相册",
                      icon: "photo.on.rectangle.angled") {
                saveToAlbum(store.downloads.filter { selection.contains($0.id) })
            }
            barButton(title: "导出", icon: "square.and.arrow.up") {
                exportFiles(store.downloads.filter { selection.contains($0.id) })
            }
            barButton(title: "删除", icon: "trash") {
                showDeleteConfirm = true
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glass(radius: 24)
        .padding(.horizontal, 12)
    }

    private func barButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(MTheme.text(scheme))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .contentShape(Capsule())
                .glassCapsule()
        }
        .buttonStyle(.plain)
        .disabled(selection.isEmpty || saving)
        .opacity(selection.isEmpty ? 0.4 : 1)
    }

    private func saveToAlbum(_ sets: [DownloadedSet]) {
        let files = sets.flatMap { store.localImageURLs(for: $0) }
        guard !files.isEmpty else { showTip("没有可保存的图片"); return }
        saving = true
        Task {
            do {
                let count = try await PhotoAlbumSaver.saveBatch(fileURLs: files)
                saving = false
                showTip("已保存 \(count) 张到相册「美人图」")
            } catch PhotoAlbumSaver.SaveError.permissionDenied {
                saving = false
                showTip("相册权限未开启，去设置里允许")
            } catch {
                saving = false
                showTip("保存失败，请重试")
            }
        }
    }

    private func exportFiles(_ sets: [DownloadedSet]) {
        let files = sets.flatMap { store.localImageURLs(for: $0) }
        guard !files.isEmpty else { showTip("没有可导出的图片"); return }
        shareItems = files
        showShare = true
    }

    private func performDelete() {
        for set in store.downloads.filter({ selection.contains($0.id) }) {
            store.deleteDownload(set)
        }
        selection = []
        if store.downloads.isEmpty { selecting = false }
    }

    private func showTip(_ text: String) {
        withAnimation { tip = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation { if tip == text { tip = nil } }
        }
    }
}

struct LocalDetailView: View {
    let set: DownloadedSet
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = Store.shared
    @EnvironmentObject private var dockState: DockState
    @State private var viewerSession: ViewerSession?
    @StateObject private var scrollKeeper = ScrollPositionKeeper()
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        let urls = store.localImageURLs(for: set)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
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
                VStack(alignment: .leading, spacing: 6) {
                    Text(set.item.title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(MTheme.text(scheme))
                    Text("\(urls.count) 张 · \(formatBytes(set.totalBytes))")
                        .font(.system(size: 13))
                        .foregroundColor(MTheme.text(scheme).opacity(0.6))
                }
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { pair in
                        Button {
                            viewerSession = ViewerSession(source: .local(urls), title: set.item.title,
                                                          index: pair.offset)
                        } label: {
                            LocalImageView(url: pair.element, maxPixel: 500)
                                .aspectRatio(3.0 / 4.0, contentMode: .fill)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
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
        .fullScreenCover(item: $viewerSession) { session in
            ViewerView(session: session)
        }
    }
}
