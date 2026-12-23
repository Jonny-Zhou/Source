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
    @State private var savingSetID: String?
    @StateObject private var scrollKeeper = ScrollPositionKeeper()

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
                .padding(.bottom, selecting ? 178 : 26)
            }
            .background(ScrollKeeperMarker(keeper: scrollKeeper))
        }
        .onAppear { scrollKeeper.restore() }
        .onDisappear { scrollKeeper.capture() }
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
                    .padding(.bottom, selecting ? 190 : 106)
                    .transition(.opacity)
            }
        }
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
        ZStack(alignment: .topTrailing) {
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

            if !selecting {
                saveMenu(set)
                    .padding(8)
            }
        }
    }

    /// 卡片右侧「保存」按钮：相册（按标题建相册）/ 文件 / 文件（ZIP）
    private func saveMenu(_ set: DownloadedSet) -> some View {
        Menu {
            Button {
                saveSetToAlbum(set)
            } label: {
                Label("保存到相册（秀人岛）", systemImage: "photo.on.rectangle.angled")
            }
            Button {
                saveSetToFiles(set)
            } label: {
                Label("保存到文件", systemImage: "folder")
            }
            Button {
                saveSetToZip(set)
            } label: {
                Label("保存到文件（ZIP）", systemImage: "archivebox")
            }
        } label: {
            if savingSetID == set.id {
                ProgressView().tint(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Capsule())
            } else {
                Label("保存", systemImage: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Capsule())
            }
        }
        .disabled(savingSetID != nil)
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
                    // 左上显示，给右侧「保存」按钮让位
                    Text("未完整")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.orange.opacity(0.9))
                        .clipShape(Capsule())
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
        HStack(spacing: 8) {
            Text("已选 \(selection.count) 个")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(XTheme.text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            Button {
                saveSelectedToAlbum()
            } label: {
                Group {
                    if savingToAlbum {
                        ProgressView().tint(XTheme.text)
                    } else {
                        Label("存相册", systemImage: "photo.on.rectangle.angled")
                    }
                }
                .selectionBarButtonStyle(color: XTheme.text)
            }
            .glassCapsule(radius: 20)
            .disabled(selection.isEmpty || savingToAlbum)
            .opacity(selection.isEmpty ? 0.4 : 1)

            Button {
                shareSets(store.downloaded.filter { selection.contains($0.id) })
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
                    .selectionBarButtonStyle(color: XTheme.text)
            }
            .glassCapsule(radius: 20)
            .disabled(selection.isEmpty)
            .opacity(selection.isEmpty ? 0.4 : 1)

            Button {
                pendingDeleteIDs = Array(selection)
                showDeleteConfirm = true
            } label: {
                Label("删除", systemImage: "trash")
                    .selectionBarButtonStyle(color: .white)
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
        // 抬到 Dock（底 24 + 高 68）上方，不被 Dock 遮挡
        .padding(.bottom, 98)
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

    /// 单套保存到相册：按标题建相册（秀人岛文件夹下），与查看器批量保存一致
    private func saveSetToAlbum(_ set: DownloadedSet) {
        let files = DetailView.localFiles(in: store.folderURL(for: set))
        guard !files.isEmpty else { showToast("没有可保存的图片"); return }
        savingSetID = set.id
        Task {
            do {
                let count = try await PhotoAlbumSaver.saveBatch(fileURLs: files, albumTitle: set.item.title)
                savingSetID = nil
                showToast(count == files.count
                          ? "已保存 \(count) 张到相册「\(set.item.title)」"
                          : "已保存 \(count)/\(files.count) 张到相册")
            } catch PhotoAlbumSaver.SaveError.permissionDenied {
                savingSetID = nil
                showToast("相册权限未开启，请在系统设置中允许")
            } catch {
                savingSetID = nil
                showToast("保存失败，请重试")
            }
        }
    }

    /// 单套保存到文件：整套走系统导出，可存到「文件」App
    private func saveSetToFiles(_ set: DownloadedSet) {
        let files = DetailView.localFiles(in: store.folderURL(for: set))
        guard !files.isEmpty else { showToast("没有可保存的图片"); return }
        shareItems = files
        showShare = true
    }

    /// 单套打包 ZIP 后保存到文件：标题命名，系统导出
    private func saveSetToZip(_ set: DownloadedSet) {
        let files = DetailView.localFiles(in: store.folderURL(for: set))
        guard !files.isEmpty else { showToast("没有可保存的图片"); return }
        savingSetID = set.id
        let title = set.item.title
        Task {
            let zipURL = await Task.detached(priority: .userInitiated) {
                ZipExporter.makeZip(fileURLs: files, title: title)
            }.value
            savingSetID = nil
            if let zipURL {
                shareItems = [zipURL]
                showShare = true
            } else {
                showToast("打包失败，请重试")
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

/// 整套打包 ZIP（stored 无压缩：webp 本就已压缩），标题命名，写临时目录供系统导出
enum ZipExporter {
    static func makeZip(fileURLs: [URL], title: String) -> URL? {
        let safeTitle = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let zipName = (safeTitle.isEmpty ? "秀人岛图集" : safeTitle) + ".zip"
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent(zipName)
        try? FileManager.default.removeItem(at: zipURL)

        var body = Data()
        var central = Data()
        var count = 0
        for fileURL in fileURLs {
            guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { continue }
            let name = fileURL.lastPathComponent
            let nameBytes = Array(name.utf8)
            let crc = crc32(data)
            let offset = UInt32(body.count)
            let size = UInt32(data.count)

            body.appendLE(UInt32(0x04034b50))          // local file header
            body.appendLE(UInt16(20))                  // version needed
            body.appendLE(UInt16(0x0800))              // UTF-8 filename flag
            body.appendLE(UInt16(0))                   // stored
            body.appendLE(UInt16(0))                   // mod time
            body.appendLE(UInt16(0x21))                // mod date 1980-01-01
            body.appendLE(crc)
            body.appendLE(size)                        // compressed
            body.appendLE(size)                        // uncompressed
            body.appendLE(UInt16(nameBytes.count))
            body.appendLE(UInt16(0))                   // extra length
            body.append(contentsOf: nameBytes)
            body.append(data)

            central.appendLE(UInt32(0x02014b50))       // central directory
            central.appendLE(UInt16(20))               // version made by
            central.appendLE(UInt16(20))               // version needed
            central.appendLE(UInt16(0x0800))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0x21))
            central.appendLE(crc)
            central.appendLE(size)
            central.appendLE(size)
            central.appendLE(UInt16(nameBytes.count))
            central.appendLE(UInt16(0))                // extra
            central.appendLE(UInt16(0))                // comment
            central.appendLE(UInt16(0))                // disk number
            central.appendLE(UInt16(0))                // internal attrs
            central.appendLE(UInt32(0))                // external attrs
            central.appendLE(offset)
            central.append(contentsOf: nameBytes)
            count += 1
        }
        guard count > 0 else { return nil }

        var out = body
        let centralOffset = UInt32(out.count)
        out.append(central)
        out.appendLE(UInt32(0x06054b50))               // end of central directory
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(count))
        out.appendLE(UInt16(count))
        out.appendLE(UInt32(central.count))
        out.appendLE(centralOffset)
        out.appendLE(UInt16(0))                        // comment length

        do {
            try out.write(to: zipURL, options: .atomic)
            return zipURL
        } catch {
            return nil
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

private extension View {
    /// 多选底栏按钮统一尺寸：等高 40、单行不换行（防「存相册」竖排/按钮高低不一）
    func selectionBarButtonStyle(color: Color) -> some View {
        font(.system(size: 14, weight: .semibold))
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 14)
            .frame(height: 40)
    }
}
