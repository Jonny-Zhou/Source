// WallGo（壁纸走起）— 首页（热门/最新/随机）与探索（开关+标签搜索）共用网格。
// 分页 24 条/页，random 带 seed 防重复，滚到底加载下一页；内容底部留白避开 Dock。
import SwiftUI
import UIKit

/// 列表状态缓存（1.0.3 位置记忆）：详情返回时视图可能被重建，
/// items/页码/锚点按 queryKey 存活，回来不重拉、不跳顶部。
@MainActor
final class FeedStateCache {
    static let shared = FeedStateCache()
    struct State {
        var items: [Wallpaper] = []
        var page = 0
        var lastPage = 1
        var seed: String?
        var anchorID: String?
    }
    private var states: [String: State] = [:]
    func state(for key: String) -> State? { states[key] }
    func save(_ state: State, for key: String) { states[key] = state }
}

struct WallpaperGrid: View {
    let query: FeedQuery
    var scrollTopToken: Int = 0
    @EnvironmentObject private var settings: SettingsStore
    @State private var items: [Wallpaper] = []
    @State private var page = 0
    @State private var lastPage = 1
    @State private var seed: String?
    @State private var loading = false
    @State private var errorText: String?
    @State private var generation = 0
    @State private var loadedKey = ""
    @State private var anchorID: String?
    @State private var restoredAnchor = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear.frame(height: 0).id("top")
                if settings.purity == "000" {
                    // 三档全关（Jonny 2026-12-24 定版逻辑）：不发请求，空状态明示
                    VStack(spacing: 12) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 40))
                            .foregroundColor(.secondary)
                        Text("三档都关了，没图可看。去设置里打开至少一档。")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .padding(.top, 80)
                } else if items.isEmpty && !loading {
                    emptyState
                        .padding(.top, 80)
                } else {
                    MasonryGrid(items: items) { item in
                        WallpaperGridCell(item: item, routeItems: items)
                        .id(item.id)
                        .onAppear {
                            // 提前一屏触发下一页（1.0.3 加载优化），不等滚到底
                            if let idx = items.firstIndex(where: { $0.id == item.id }),
                               idx >= items.count - 8 {
                                Task { await loadMore() }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                }
                if loading {
                    ProgressView()
                        .padding(.vertical, 18)
                }
                if let errorText, !items.isEmpty {
                    VStack(spacing: 8) {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重试") { Task { await loadMore() } }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                }
                Color.clear.frame(height: 34)  // Dock 底部留白（顶边 92 同步）
            }
            .refreshable { await reload() }
            .onAppear {
                // 详情返回恢复进来前位置（Jonny 2026-12-24）：滚回锚点图
                if !restoredAnchor, let anchorID,
                   items.contains(where: { $0.id == anchorID }) {
                    restoredAnchor = true
                    DispatchQueue.main.async {
                        proxy.scrollTo(anchorID, anchor: .center)
                    }
                }
            }
            .onChange(of: scrollTopToken) { _ in
                withAnimation { proxy.scrollTo("top", anchor: .top) }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: .wallGoDetailOpened)) { note in
                if let id = note.object as? String,
                   items.contains(where: { $0.id == id }) {
                    anchorID = id
                    saveState()
                }
            }
        }
        .task(id: queryKey) { await restoreOrReload() }
    }

    /// 同 query 回来（详情返回/切页签）：恢复缓存状态与滚动锚点，不重拉；
    /// query 变了才重新加载。手动下拉刷新走 reload()。
    private func restoreOrReload() async {
        guard loadedKey != queryKey else { return }
        if let cached = FeedStateCache.shared.state(for: queryKey),
           !cached.items.isEmpty {
            items = cached.items
            page = cached.page
            lastPage = cached.lastPage
            seed = cached.seed
            anchorID = cached.anchorID
            loadedKey = queryKey
            errorText = nil
            restoredAnchor = false
            return
        }
        loadedKey = queryKey
        await reload()
    }

    private func saveState() {
        FeedStateCache.shared.save(
            .init(items: items, page: page, lastPage: lastPage,
                  seed: seed, anchorID: anchorID),
            for: queryKey)
    }

    private var queryKey: String {
        "\(query.sorting)|\(query.categories)|\(query.keyword)|\(query.orientation.rawValue)|\(query.resolution.rawValue)|\(settings.purity)|\(settings.hasKey)"
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: errorText == nil ? "photo.on.rectangle.angled" : "wifi.exclamationmark")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text(errorText ?? "没有找到壁纸，换个标签试试。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("重新加载") { Task { await reload() } }
                .buttonStyle(.bordered)
        }
    }

    private func reload() async {
        guard settings.purity != "000" else { items = []; return }
        generation += 1
        let gen = generation
        items = []
        page = 0
        lastPage = 1
        seed = nil
        errorText = nil
        anchorID = nil
        await loadMore(generation: gen)
    }

    private func loadMore() async {
        await loadMore(generation: generation)
    }

    private func loadMore(generation gen: Int) async {
        guard !loading, page < lastPage else { return }
        loading = true
        defer { loading = false }
        do {
            let next = page + 1
            let resp = try await APIClient.shared.search(
                query: query, purity: settings.purity,
                apiKey: settings.apiKey, page: next, seed: seed)
            guard gen == generation else { return }
            page = resp.meta.currentPage
            lastPage = resp.meta.lastPage
            if let newSeed = resp.meta.seed { seed = newSeed }
            let known = Set(items.map(\.id))
            let fresh = resp.data.filter { !known.contains($0.id) }
            items.append(contentsOf: fresh)
            errorText = nil
            saveState()
            prefetch(fresh)
        } catch {
            guard gen == generation else { return }
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 下一屏预加载（1.0.3）：新一页缩略图后台先拉，滑到即显；
    /// 原图/渐进档同时预拉原图降采样版（缓存有界）。
    private func prefetch(_ fresh: [Wallpaper]) {
        ImagePipeline.shared.prefetch(urls: fresh.map(\.thumbs.original), maxPixel: 720)
        if settings.gridPreviewMode != .standard {
            ImagePipeline.shared.prefetch(urls: fresh.map(\.path), maxPixel: 720)
        }
    }
}

/// 一行两列瀑布流（Jonny 2026-12-24 定版）：按图片实际比例显示、不裁切，
/// 两列按序号奇偶分（分页追加不跳位），列高自然错落。
struct MasonryGrid<Cell: View>: View {
    let items: [Wallpaper]
    @ViewBuilder var cell: (Wallpaper) -> Cell

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            column(items.enumerated().filter { $0.offset % 2 == 0 }.map(\.element))
            column(items.enumerated().filter { $0.offset % 2 == 1 }.map(\.element))
        }
    }

    private func column(_ columnItems: [Wallpaper]) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(columnItems) { item in
                cell(item)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct WallpaperCell: View {
    let item: Wallpaper

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // 预览图三档（设置）：标清缩略图/原图降采样/渐进随刷随清
            GridPreviewImage(item: item)
                .frame(maxWidth: .infinity)
                .aspectRatio(CGFloat(item.aspectRatio), contentMode: .fill)
                .clipped()
            Text(item.resolution)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                           startPoint: .top, endPoint: .bottom))
        }
        // 档位标识右上角（Jonny 2026-12-24）：擦边橙、18+ 红，SFW 不标
        .overlay(alignment: .topTrailing) {
            if item.purity != "sfw" {
                Text(item.purityTitle)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((item.purity == "nsfw" ? Color.red : Color.orange)
                        .opacity(0.88), in: Capsule())
                    .padding(6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// 网格单元格：点图进详情，左上角心形直接收藏/取消（Jonny 2026-12-24），
/// 心形在链接上层，点按不进详情；首页/探索/收藏三处一致、状态实时同步。
/// 长按图片在图上浮出分享/保存两个胶囊（Jonny 2026-12-24）：
/// 分享走系统分享原图，保存存 WallGo 专属相册，都复用原图缓存；
/// 点别处/滑动收起。
struct WallpaperGridCell: View {
    let item: Wallpaper
    var routeItems: [Wallpaper] = []
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var dockState: DockState
    @Environment(\.wallGoPageActive) private var pageActive
    @State private var showActions = false
    @State private var busy: String?
    @State private var progress: Double = 0
    @State private var toast: String?
    @State private var shareFile: ShareFile?
    @State private var showPermissionAlert = false

    var body: some View {
        NavigationLink(value: DetailRoute(
            items: routeItems.isEmpty ? [item] : routeItems,
            index: routeItems.firstIndex(where: { $0.id == item.id }) ?? 0)) {
            WallpaperCell(item: item)
        }
        .buttonStyle(.plain)
        // 1.0.15 根源修复：SwiftUI Tap/LongPress/Drag simultaneousGesture
        // 挂在 ScrollView 内容上会跟滚动 pan 抢手势，首页滑不动
        // （探索标签/收藏/设置无网格手势所以能滑）。长按改窗口级
        // UIKit recognizer（cancelsTouchesInView=false、与滚动同时
        // 识别），滑动收起走窗口 pan 通知，点按锚点走详情出现回调。
        // 1.0.16 常驻页：非当前页（opacity 0、frame 与当前页重叠）
        // 和详情页打开时，长按 recognizer 不接收触摸，防误触发/
        // 取消当前页触摸；当前页行为与 1.0.15 一致。
        .background(WindowLongPress(
            enabled: pageActive && dockState.detailCount == 0) {
            withAnimation(.easeInOut(duration: 0.18)) { showActions = true }
        })
        .onReceive(NotificationCenter.default.publisher(
            for: .wallGoScrollDrag)) { _ in
            if showActions { showActions = false }
        }
        .overlay {
            if showActions {
                // 点胶囊外任意处收起（盖住图片，点按不进详情）
                Color.black.opacity(0.25)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) { showActions = false }
                    }
                    .overlay {
                        HStack(spacing: 10) {
                            actionCapsule("分享", systemImage: "square.and.arrow.up",
                                          busy: busy == "share") {
                                Task { await shareOriginal() }
                            }
                            actionCapsule("保存", systemImage: "arrow.down.circle",
                                          busy: busy == "save") {
                                Task { await saveOriginal() }
                            }
                        }
                    }
                    .transition(.opacity)
            }
            if let toast {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.65), in: Capsule())
                    .transition(.opacity)
            }
        }
        .sheet(item: $shareFile) { file in
            ActivityShareView(items: [file.url])
        }
        .alert("没有相册权限", isPresented: $showPermissionAlert) {
            Button("取消", role: .cancel) {}
        } message: {
            Text("WallGo 需要相册权限把壁纸存进「WallGo」专属相册。请在系统设置里允许访问照片。")
        }
        .overlay(alignment: .topLeading) {
            Button {
                favorites.toggle(item)
            } label: {
                Image(systemName: favorites.isFavorite(item) ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(favorites.isFavorite(item) ? .red : .white)
                    .frame(width: 32, height: 32)
                    .background(Color.black.opacity(0.35), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(6)
            .accessibilityLabel(favorites.isFavorite(item) ? "取消收藏" : "收藏")
        }
    }

    private func actionCapsule(_ title: String, systemImage: String,
                               busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if busy {
                    ProgressView().tint(.white).scaleEffect(0.8)
                    Text("\(Int(progress * 100))%")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 14, weight: .semibold))
                    Text(title).font(.subheadline.weight(.semibold))
                }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(self.busy != nil)
    }

    /// 原图文件：有缓存复用，没有带进度下载并收进缓存（同详情下载逻辑）。
    private func originalFile() async throws -> URL {
        if let cached = ImagePipeline.shared.cachedOriginalFile(for: item.path) {
            progress = 1
            return cached
        }
        let ext = (item.path as NSString).pathExtension.isEmpty
            ? "jpg" : (item.path as NSString).pathExtension
        let downloaded = try await Downloader().download(
            from: item.path, fileExtension: ext) { fraction in
            progress = fraction
        }
        ImagePipeline.shared.storeOriginal(file: downloaded, for: item.path)
        let file = ImagePipeline.shared.cachedOriginalFile(for: item.path) ?? downloaded
        if file != downloaded { try? FileManager.default.removeItem(at: downloaded) }
        return file
    }

    private func shareOriginal() async {
        busy = "share"; progress = 0
        do {
            let file = try await originalFile()
            showActions = false
            shareFile = ShareFile(url: file)
            AppLog.shared.log("grid share id=\(item.id)")
        } catch {
            AppLog.shared.log("grid share failed id=\(item.id): \(error)")
            showToast("原图下载失败，检查网络或代理后重试")
        }
        busy = nil
    }

    private func saveOriginal() async {
        busy = "save"; progress = 0
        do {
            let file = try await originalFile()
            let result = try await PhotoAlbumSaver.save(fileURL: file)
            showActions = false
            showToast(result == .album ? "已存进「WallGo」相册"
                                       : "专属相册没建上，已存进系统相册")
            AppLog.shared.log("grid save id=\(item.id)")
        } catch PhotoAlbumSaver.SaveError.permissionDenied {
            showActions = false
            showPermissionAlert = true
        } catch {
            AppLog.shared.log("grid save failed id=\(item.id): \(error)")
            showToast("下载失败，检查网络或代理后重试")
        }
        busy = nil
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation { toast = nil }
        }
    }
}

/// 系统分享（原图文件）。
struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// 页面标题行（Jonny 2026-12-24）：四页统一，标题与右上角按钮同行，
/// 压缩顶部留白（不再用大标题导航栏把按钮顶成单独一行）。
struct PageHeader<Accessory: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var trailing: () -> Trailing

    init(title: String,
         @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() },
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.accessory = accessory
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .lineLimit(1)
                .fixedSize()
            accessory()
            Spacer()
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

/// 「选项」胶囊（Jonny 2026-12-24 定版）：分类、方向两个胶囊合并成
/// 一个，放标题行右边（原方向胶囊位置），深色底。点开展开两行：
/// 左边一组靠左、右边一组靠右，中间间隔自然拉开。选中粉色。
/// 首页/探索共用此按钮，分类状态各自独立。
struct OptionsCapsuleButton: View {
    @Binding var expanded: Bool
    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: 4) {
                Text("选项")
                    .font(.subheadline.weight(.medium))
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.gray.opacity(0.18), in: Capsule())
            .foregroundColor(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "收起选项" : "展开选项")
    }
}

/// 筛选展开区：方向靠左、分辨率靠右，中间间隔自然拉开，
/// 字号缩小不换行；方向、分辨率都单选，选中粉色。
struct FilterOptions: View {
    @EnvironmentObject private var settings: SettingsStore
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Orientation.allCases, id: \.self) { o in
                chip(o.title, selected: settings.orientation == o) {
                    settings.orientation = o
                }
            }
            // 左边方向靠左、右边分辨率靠右，中间间隔自然拉开
            Spacer(minLength: 14)
            ForEach(ResolutionTier.allCases, id: \.self) { tier in
                chip(tier.title, selected: settings.resolutionTier == tier) {
                    settings.resolutionTier = tier
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(selected ? Color.accentColor : Color.gray.opacity(0.18),
                            in: Capsule())
                .foregroundColor(selected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

/// 分类展开行（Jonny 2026-12-24）：通用/动漫/人物 + SFW/Sketchy/
/// NSFW 同一行。分类名称与开关逻辑照 Wallhaven 原样（通用=general），
/// 首页与探索两套独立状态，不共用（「首页是首页，探索是探索」）。
/// 三档与设置页同一状态（SettingsStore），输了 API key 才显示
/// Sketchy/NSFW，无 key 只显示 SFW 且不可调；选中粉色点选切换，
/// 三档全关兜底/提示与设置页一致。
struct CategoryChips: View {
    @EnvironmentObject private var settings: SettingsStore
    @Binding var general: Bool
    @Binding var anime: Bool
    @Binding var people: Bool
    @State private var showAllOffAlert = false

    var body: some View {
        HStack(spacing: 6) {
            chip("通用", isOn: general) { general.toggle() }
            chip("动漫", isOn: anime) { anime.toggle() }
            chip("人物", isOn: people) { people.toggle() }
            // 左边分类靠左、右边档位靠右，中间间隔自然拉开
            Spacer(minLength: 14)
            chip("SFW", isOn: settings.hasKey ? settings.sfwEnabled : true) {
                togglePurity(\.sfwEnabled)
            }
            if settings.hasKey {
                chip("Sketchy", isOn: settings.sketchyEnabled) {
                    togglePurity(\.sketchyEnabled)
                }
                chip("NSFW", isOn: settings.nsfwEnabled) {
                    togglePurity(\.nsfwEnabled)
                }
            }
        }
        .alert("至少保留一档", isPresented: $showAllOffAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("三档都关了就没图可看了，已自动跳回安全内容。再点一次关闭「SFW」，就真的全关。")
        }
    }

    private func togglePurity(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Bool>) {
        if settings.togglePurity(keyPath) {
            showAllOffAlert = true
        }
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isOn ? Color.accentColor : Color.gray.opacity(0.18),
                            in: Capsule())
                .foregroundColor(isOn ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// 胶囊展开时滑动屏幕自动收起（Jonny 2026-12-24）：1.0.15 起
    /// 走窗口 pan 通知，不再挂 SwiftUI DragGesture 抢 ScrollView 滚动。
    func collapseCapsulesOnScroll(_ collapse: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(
            for: .wallGoScrollDrag)) { _ in collapse() }
    }
}

/// 窗口级长按（1.0.15）：recognizer 挂 window，cancelsTouchesInView
/// =false 且与滚动 pan 同时识别，触摸点落在单元格 frame 内才触发；
/// 不挡滚动、不挡 NavigationLink 点按。单元格销毁时摘掉 recognizer。
struct WindowLongPress: UIViewRepresentable {
    var enabled: Bool = true
    var action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(enabled: enabled, action: action)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        context.coordinator.hostView = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.action = action
        context.coordinator.hostView = uiView
        DispatchQueue.main.async { context.coordinator.install() }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled: Bool
        var action: () -> Void
        weak var hostView: UIView?
        private var recognizer: UILongPressGestureRecognizer?

        init(enabled: Bool, action: @escaping () -> Void) {
            self.enabled = enabled
            self.action = action
        }

        func install() {
            guard recognizer == nil, let window = hostView?.window else { return }
            let press = UILongPressGestureRecognizer(
                target: self, action: #selector(handle(_:)))
            press.minimumPressDuration = 0.45
            press.allowableMovement = 12
            // 识别成功才取消触摸（防长按松手误进详情）；拖动超
            // allowableMovement 识别失败，滚动不受影响。
            press.cancelsTouchesInView = true
            press.delegate = self
            window.addGestureRecognizer(press)
            recognizer = press
        }

        func uninstall() {
            if let recognizer {
                recognizer.view?.removeGestureRecognizer(recognizer)
            }
            recognizer = nil
        }

        @objc func handle(_ gesture: UILongPressGestureRecognizer) {
            guard enabled, gesture.state == .began,
                  let hostView, let window = hostView.window else { return }
            let frame = hostView.convert(hostView.bounds, to: window)
            guard frame.contains(gesture.location(in: window)) else { return }
            action()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        /// 只接收落在单元格内的触摸，其他单元格的 recognizer 不参与，
        /// 避免识别成功取消无关触摸。
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            guard enabled, let hostView, let window = hostView.window else { return false }
            let frame = hostView.convert(hostView.bounds, to: window)
            return frame.contains(touch.location(in: window))
        }
    }
}

// MARK: - 首页

struct HomeView: View {
    var scrollTopToken: Int = 0
    @EnvironmentObject private var settings: SettingsStore
    @State private var mode = 0
    /// 选项胶囊展开状态（Jonny 2026-12-24 定版）：标题行右边一个
    /// 「选项」胶囊，点开展开方向+分辨率、分类+档位两行，再点收起。
    @State private var showOptions = false
    private let modes: [(title: String, sorting: String)] = [
        ("热门", "toplist"), ("最新", "date_added"), ("随机", "random"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "WallGo") {
                OptionsCapsuleButton(expanded: $showOptions)
            }
            if showOptions {
                FilterOptions()
                // 首页分类独立状态（与探索页不共用），切换后 queryKey
                // 变化自动按新分类刷新。
                CategoryChips(general: $settings.homeCategoryGeneral,
                              anime: $settings.homeCategoryAnime,
                              people: $settings.homeCategoryPeople)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Picker("排序", selection: $mode) {
                ForEach(modes.indices, id: \.self) { i in
                    Text(modes[i].title).tag(i)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            if settings.homeCategories == "000" {
                Spacer()
                Text("至少打开一个分类。")
                    .foregroundColor(.secondary)
                Spacer()
            } else {
                WallpaperGrid(query: FeedQuery(sorting: modes[mode].sorting,
                                               categories: settings.homeCategories,
                                               orientation: settings.orientation,
                                               resolution: settings.resolutionTier),
                              scrollTopToken: scrollTopToken)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showOptions)
        .collapseCapsulesOnScroll {
            if showOptions { showOptions = false }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: - 探索

/// 探索页（Jonny 2026-12-24 改名，原分类页）：核心是找图不是分类。
/// 默认不显示图片——只有三类开关+搜索框+热门标签整页铺满；
/// 搜索/点标签后才出结果网格（结果按设置档位/三类/筛选走）。
struct ExploreView: View {
    var scrollTopToken: Int = 0
    @EnvironmentObject private var settings: SettingsStore
    @State private var keywordInput = ""
    @State private var appliedKeyword = ""
    @State private var conversionHint: String?
    @State private var unknownHint: String?
    @State private var suggestions: [TagEntry] = []
    @FocusState private var searchFocused: Bool
    /// 标签模式与键盘焦点解耦（Jonny 2026-12-24）：点搜索框进入，
    /// 收起输入法标签仍在；点标签/执行搜索/点取消才退出。
    @State private var tagMode = false
    /// 是否已搜索/点过标签：之前不显示图片（Jonny 2026-12-24）。
    @State private var hasSearched = false
    /// 选项胶囊展开状态（1.0.13）：与首页同款，探索分类状态独立。
    @State private var showOptions = false

    private var categories: String { settings.categories }

    /// 标签区是否占满内容区：未搜索时默认整页标签，搜索后点搜索框再进标签模式。
    private var showTagsFullPage: Bool { tagMode || !hasSearched }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "探索") {
                OptionsCapsuleButton(expanded: $showOptions)
            }
            if showOptions {
                FilterOptions()
                CategoryChips(general: $settings.categoryGeneral,
                              anime: $settings.categoryAnime,
                              people: $settings.categoryPeople)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    TextField("标签搜索，中英文都行，如 风景 / nature", text: $keywordInput)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .onSubmit { submitSearch() }
                    Button("搜索") { submitSearch() }
                        .buttonStyle(.borderedProminent)
                    if tagMode && hasSearched {
                        Button("取消") {
                            tagMode = false
                            searchFocused = false
                        }
                    }
                }
                if let conversionHint, !showTagsFullPage {
                    Text(conversionHint)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let unknownHint {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(unknownHint)
                            .font(.caption)
                            .foregroundColor(.orange)
                        if !suggestions.isEmpty {
                            tagChips(suggestions)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 8)
            if showTagsFullPage {
                // 标签整页滚动（Jonny 2026-12-24：不再限高内滚、图片不露头）
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("热门标签")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        tagChips(TagCatalog.hotTags)
                        Text("语法：+标签 表示必须包含，-标签 表示排除，@用户名 看某人上传。中文会自动转成英文标签搜索。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.top, 4)
                        Color.clear.frame(height: 34)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                }
            } else if categories == "000" {
                Spacer()
                Text("至少打开一个分类。")
                    .foregroundColor(.secondary)
                Spacer()
            } else {
                WallpaperGrid(
                    query: FeedQuery(sorting: appliedKeyword.isEmpty ? "toplist" : "relevance",
                                     categories: categories,
                                     keyword: appliedKeyword,
                                     orientation: settings.orientation,
                                     resolution: settings.resolutionTier),
                    scrollTopToken: scrollTopToken)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showOptions)
        .collapseCapsulesOnScroll {
            if showOptions { showOptions = false }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: searchFocused) { focused in
            if focused { tagMode = true }
        }
    }

    private func tagChips(_ tags: [TagEntry]) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(tags) { tag in
                Button {
                    keywordInput = tag.en
                    conversionHint = "「\(tag.zh)」按英文标签 \(tag.en) 搜索"
                    unknownHint = nil
                    suggestions = []
                    appliedKeyword = tag.en
                    hasSearched = true
                    tagMode = false
                    searchFocused = false
                } label: {
                    HStack(spacing: 4) {
                        Text(tag.zh)
                            .font(.subheadline.weight(.medium))
                        Text(tag.en)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.gray.opacity(0.18), in: Capsule())
                    .foregroundColor(.primary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 搜索提交：英文按英文走；中文自动转英文标签（转换结果填回搜索框
    /// 并提示，不黑盒）；表里没有的中文不硬发 API，给相近建议。
    /// 空搜索回到默认探索页（整页标签、不显示图片）。
    private func submitSearch() {
        let input = keywordInput.trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty else {
            appliedKeyword = ""
            conversionHint = nil
            unknownHint = nil
            suggestions = []
            hasSearched = false
            tagMode = false
            searchFocused = false
            return
        }
        let conversion = TagCatalog.convert(input)
        if !conversion.unknown.isEmpty {
            unknownHint = "「\(conversion.unknown.joined(separator: "、"))」没有对应的英文标签，换个词试试，或点下面的相近标签。"
            suggestions = conversion.suggestions
            conversionHint = nil
            return
        }
        unknownHint = nil
        suggestions = []
        if !conversion.converted.isEmpty {
            conversionHint = "已转换为英文标签："
                + conversion.converted.map { "\($0.zh) → \($0.en)" }.joined(separator: "，")
            keywordInput = conversion.query
        } else {
            conversionHint = nil
        }
        appliedKeyword = conversion.query
        hasSearched = true
        tagMode = false
        searchFocused = false
        AppLog.shared.log("search submit query=\(conversion.query)")
    }
}

// MARK: - 收藏

struct FavoritesView: View {
    @EnvironmentObject private var favorites: FavoritesStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "收藏") { EmptyView() }
            ScrollView {
            if favorites.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "heart")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary)
                    Text("还没有收藏。看图时点爱心，就会收在这里（只存本机）。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                .padding(.top, 70)
            } else {
                MasonryGrid(items: favorites.items) { item in
                    // 长按出分享/保存胶囊（1.0.12），取消收藏点左上角心形
                    WallpaperGridCell(item: item, routeItems: favorites.items)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
            Color.clear.frame(height: 34)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// 标签胶囊流式排版（自动换行），iOS 16 Layout 协议。
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews,
                      cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth,
                      height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
