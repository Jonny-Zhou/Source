// 秀人岛 — 全屏查看器（翻页 / 缩放平移 / 下滑关闭 / 幻灯片 / matchedGeometry 放大）
import SwiftUI
import UIKit
import Photos

struct ViewerView: View {
    let item: GalleryItem
    let imagePaths: [String]
    let localURLs: [URL]?
    @Binding var selectedIndex: Int
    let namespace: Namespace.ID
    var startSlideshow: Bool = false
    let onClose: () -> Void

    @EnvironmentObject private var site: SiteClient
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var downloads: DownloadManager
    @AppStorage("slideshowInterval") private var slideshowInterval: Int = 3
    @AppStorage("slideshowStyle") private var slideshowStyleRaw: String = SlideshowStyle.fade.rawValue
    @AppStorage("setSaveDestination") private var setDestinationRaw: String = SaveDestination.app.rawValue
    @AppStorage("askSaveDestination") private var askSaveDestination = true
    @State private var showDownloadedSaveDialog = false
    @State private var showSetDestinationDialog = false

    private var setDestination: SaveDestination {
        SaveDestination(rawValue: setDestinationRaw) ?? .app
    }

    private var slideshowStyle: SlideshowStyle {
        SlideshowStyle(rawValue: slideshowStyleRaw) ?? .fade
    }
    private var effectiveInterval: Int { min(max(slideshowInterval, 1), 5) }
    /// 查看器解码档（最长边 1600px 档）：再大解码/内存都拖帧
    private var viewerTargetSize: CGSize { CGSize(width: 1400, height: 1600) }

    @State private var showChrome = true
    @State private var isSlideshow = false
    @State private var slideshowPaused = false
    @State private var dismissOffset: CGFloat = 0
    @State private var toast: String?
    @State private var shareItems: [Any]?
    @State private var showShare = false
    @State private var saving = false
    @State private var pageDragOffset: CGFloat = 0
    @State private var dragAxis: DragAxis?
    @State private var currentZoomed = false
    @State private var kenBurnsIn = false
    @State private var outgoingIndex: Int?
    @State private var lastIndex: Int?

    private enum DragAxis { case horizontal, vertical }

    private var count: Int { localURLs?.count ?? imagePaths.count }
    private var bgOpacity: Double { 1.0 - min(abs(dismissOffset) / 260.0, 0.65) }

    var body: some View {
        ZStack {
            Color.black.opacity(bgOpacity).ignoresSafeArea()

            Group {
                if count == 0 {
                    Text("暂无图片").foregroundColor(XTheme.secondary)
                } else {
                    pagingContent
                }
            }
            .offset(y: dismissOffset)

            if showChrome {
                chrome
                    .transition(.opacity)
            }

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassCapsule(radius: 20)
                        .padding(.bottom, 110)
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .onAppear { if startSlideshow { isSlideshow = true } }
        .task(id: "\(isSlideshow)-\(selectedIndex)-\(slideshowPaused)-\(effectiveInterval)-\(slideshowStyleRaw)") {
            guard isSlideshow, !slideshowPaused, count > 0 else { return }
            startKenBurnsIfNeeded()
            try? await Task.sleep(nanoseconds: UInt64(effectiveInterval) * 1_000_000_000)
            if Task.isCancelled { return }
            let next = (selectedIndex + 1) % count
            await waitUntilReady(index: next)
            if Task.isCancelled { return }
            withAnimation(advanceAnimation) {
                selectedIndex = next
            }
        }
        .onChange(of: selectedIndex) { newIndex in
            if let lastIndex, lastIndex != newIndex {
                outgoingIndex = lastIndex
                let outgoing = lastIndex
                Task {
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    if outgoingIndex == outgoing { outgoingIndex = nil }
                }
            }
            lastIndex = newIndex
            currentZoomed = false
            pageDragOffset = 0
            dragAxis = nil
            preloadNeighbors()
        }
        .onAppear {
            lastIndex = selectedIndex
            preloadNeighbors()
        }
        .sheet(isPresented: $showShare) {
            if let shareItems { ShareSheet(items: shareItems) }
        }
        .confirmationDialog("保存", isPresented: $showDownloadedSaveDialog, titleVisibility: .visible) {
            Button("单张保存到相册（秀人岛）") {
                Task { await saveCurrentToAlbum() }
            }
            Button("批量保存到相册（秀人岛）") {
                Task { await saveBatchToAlbum() }
            }
            Button("保存到文件") {
                saveBatchToFiles()
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("整套下载到", isPresented: $showSetDestinationDialog, titleVisibility: .visible) {
            ForEach(SaveDestination.allCases) { destination in
                Button(destination == setDestination ? "\(destination.label)（默认）" : destination.label) {
                    Task { await downloads.downloadSet(item: item, site: site, store: store, destination: destination) }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: downloads.completionMessage) { message in
            if let message {
                showToast(message)
                downloads.completionMessage = nil
            }
        }
        .onChange(of: downloads.pendingShareURLs) { urls in
            if let urls, !urls.isEmpty {
                shareItems = urls
                showShare = true
                downloads.pendingShareURLs = nil
            }
        }
    }

    // MARK: - 内容

    private var advanceAnimation: Animation {
        // 手动翻页只用淡入淡出，不加其他动画
        guard isSlideshow else { return .easeInOut(duration: 0.35) }
        switch slideshowStyle {
        case .fade, .kenBurns: return .easeInOut(duration: 0.8)
        case .slide: return .easeInOut(duration: 0.45)
        case .pageFlip: return .easeInOut(duration: 0.55)
        }
    }

    private func startKenBurnsIfNeeded() {
        guard slideshowStyle == .kenBurns else { return }
        kenBurnsIn = false
        withAnimation(.linear(duration: Double(effectiveInterval))) {
            kenBurnsIn = true
        }
    }

    /// 自研分页：单页舞台 + 出场层，1x 左右滑翻页 / 上下滑关闭，放大时只平移
    private var pagingContent: some View {
        GeometryReader { geo in
            slideshowStage(width: geo.size.width, height: geo.size.height)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(pagerDrag(width: geo.size.width))
        }
    }

    /// 幻灯片舞台：淡入淡出 / Ken Burns / 翻页共用单页渲染 + 风格转场
    private func slideshowStage(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            // 出场层垫底：入场转场演在真实旧图上，不闪黑
            if let outgoingIndex, outgoingIndex != selectedIndex, outgoingIndex < count {
                pageView(index: outgoingIndex)
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
            }
            pageView(index: selectedIndex)
                .frame(width: width, height: height)
                .modifier(KenBurnsModifier(active: isSlideshow && slideshowStyle == .kenBurns,
                                           phaseIn: kenBurnsIn,
                                           index: selectedIndex))
                .id(selectedIndex)
                .transition(stageTransition)
        }
        .frame(width: width, height: height)
    }

    private var stageTransition: AnyTransition {
        // 手动翻页恒淡入淡出；四种风格只用于幻灯片自动播放
        guard isSlideshow else {
            return .asymmetric(insertion: .opacity, removal: .identity)
        }
        switch slideshowStyle {
        case .fade, .kenBurns:
            return .asymmetric(insertion: .opacity, removal: .identity)
        case .slide:
            return .asymmetric(insertion: .move(edge: .trailing), removal: .identity)
        case .pageFlip:
            return .asymmetric(
                insertion: .modifier(active: FlipModifier(angle: 88, opacity: 0.25),
                                     identity: FlipModifier(angle: 0, opacity: 1)),
                removal: .identity
            )
        }
    }

    private func pagerDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !currentZoomed else { return }
                if dragAxis == nil {
                    dragAxis = abs(value.translation.width) >= abs(value.translation.height)
                        ? .horizontal : .vertical
                }
                switch dragAxis {
                case .horizontal:
                    // 舞台模式拖动不跟随，松手淡入淡出切页（不渲染多页窗口，防掉帧）
                    break
                case .vertical:
                    dismissOffset = value.translation.height
                case .none:
                    break
                }
            }
            .onEnded { value in
                defer { dragAxis = nil }
                guard !currentZoomed else { return }
                switch dragAxis {
                case .horizontal:
                    let threshold = width * 0.22
                    let velocity = value.predictedEndTranslation.width - value.translation.width
                    var target = selectedIndex
                    if value.translation.width < -threshold || velocity < -width * 0.4 {
                        target = min(selectedIndex + 1, count - 1)
                    } else if value.translation.width > threshold || velocity > width * 0.4 {
                        target = max(selectedIndex - 1, 0)
                    }
                    withAnimation(.easeInOut(duration: 0.35)) { selectedIndex = target }
                case .vertical:
                    if value.translation.height > 120 {
                        onClose()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dismissOffset = 0 }
                    }
                case .none:
                    break
                }
            }
    }

    @ViewBuilder
    private func pageView(index: Int) -> some View {
        ZoomablePage(
            isCurrent: index == selectedIndex,
            onSingleTap: { handleSingleTap() },
            onZoomChange: { zoomed in
                if index == selectedIndex { currentZoomed = zoomed }
            }
        ) {
            Group {
                if let localURLs, index < localURLs.count {
                    LocalImageView(url: localURLs[index], contentMode: .fit, placeholderColor: .black)
                } else if index < imagePaths.count {
                    CachedImage(path: imagePaths[index],
                                targetSize: CGSize(width: 1400, height: 1600),
                                contentMode: .fit,
                                placeholderColor: .black)
                } else {
                    Color.black
                }
            }
            .modifier(MatchedModifier(active: index == selectedIndex, index: index, namespace: namespace))
        }
        .contextMenu {
            Button {
                Task { await saveCurrentToAlbum() }
            } label: { Label("保存到相册（秀人岛）", systemImage: "square.and.arrow.down") }
            Button {
                Task { await shareCurrent() }
            } label: { Label("分享", systemImage: "square.and.arrow.up") }
        }
    }

    /// 预载下一张（高优先）与再下一张/上一张（低优先），不与当前页抢解码
    private func preloadNeighbors() {
        for (offset, priority) in [(1, TaskPriority.userInitiated), (2, .utility), (-1, .utility)] {
            let i = selectedIndex + offset
            guard i >= 0, i < count else { continue }
            if let localURLs, i < localURLs.count {
                LocalImageView.preload(localURLs[i])
            } else if i < imagePaths.count {
                let path = imagePaths[i]
                let size = viewerTargetSize
                Task.detached(priority: priority) {
                    _ = await ImagePipeline.shared.image(for: path, targetSize: size)
                }
            }
        }
    }

    /// 推进前等下一张解码就绪（最多多等 3 秒）：转场演在真图上，不演黑占位
    private func waitUntilReady(index: Int) async {
        if let localURLs, index < localURLs.count {
            if LocalImageView.isCached(localURLs[index]) { return }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await LocalImageView.preloadAndWait(localURLs[index]) }
                group.addTask { try? await Task.sleep(nanoseconds: 3_000_000_000) }
                _ = await group.next()
                group.cancelAll()
            }
        } else if index < imagePaths.count {
            let path = imagePaths[index]
            if ImagePipeline.shared.memoryImage(for: path, targetSize: viewerTargetSize) != nil { return }
            let size = viewerTargetSize
            await withTaskGroup(of: Void.self) { group in
                group.addTask { _ = await ImagePipeline.shared.image(for: path, targetSize: size) }
                group.addTask { try? await Task.sleep(nanoseconds: 3_000_000_000) }
                _ = await group.next()
                group.cancelAll()
            }
        }
    }

    private func handleSingleTap() {
        if isSlideshow {
            slideshowPaused.toggle()
            withAnimation(.easeInOut(duration: 0.2)) { showChrome = true }
            showToast(slideshowPaused ? "已暂停" : "继续播放")
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
        }
    }

    /// 真实状态栏高度（容器客体内 safeArea 可能报 0，取状态栏帧高兜底）
    private var statusBarHeight: CGFloat {
        let sceneHeight = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.statusBarManager?.statusBarFrame.height ?? 0
        return max(sceneHeight, 47)
    }

    // MARK: - Chrome（玻璃控件）

    private var chrome: some View {
        // 背景全屏忽略安全区会把 ZStack 撑满，控件必须按安全区内边距排布（原生相册查看器口径）
        GeometryReader { geo in
            VStack {
                HStack(spacing: 10) {
                    Button { onClose() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                    }
                    .glassCapsule(radius: 20)

                    Spacer()

                    downloadAllButton
                }
                .padding(.horizontal, 14)
                .padding(.top, max(geo.safeAreaInsets.top, statusBarHeight) + 4)

                Spacer()

                if isSlideshow {
                    slideshowControls
                        .padding(.bottom, 10)
                }

                HStack(spacing: 6) {
                Text("\(selectedIndex + 1) / \(count)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)

                chromeButton(icon: saving ? "hourglass" : "square.and.arrow.down", label: "保存") {
                    requestSaveCurrent()
                }
                chromeButton(icon: "square.and.arrow.up", label: "分享") {
                    Task { await shareCurrent() }
                }
                chromeButton(icon: isSlideshow ? "pause.fill" : "play.fill",
                             label: isSlideshow ? (slideshowPaused ? "继续" : "暂停") : "幻灯片") {
                    if isSlideshow {
                        slideshowPaused.toggle()
                    } else {
                        isSlideshow = true
                        slideshowPaused = false
                    }
                }
                if isSlideshow {
                    chromeButton(icon: "stop.fill", label: "停止") {
                        isSlideshow = false
                        slideshowPaused = false
                    }
                }
            }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .glassBar(radius: 24)
                .padding(.horizontal, 14)
                .padding(.bottom, max(geo.safeAreaInsets.bottom, 20) + 6)
            }
            .background(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.45), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: max(geo.safeAreaInsets.top, statusBarHeight) + 110)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.45)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.safeAreaInsets.bottom + 120)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }
        }
    }

    /// 幻灯片播放控制：转场效果 + 间隔时间，播放中直接改（与设置同步）
    private var slideshowControls: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(SlideshowStyle.allCases) { style in
                    Button {
                        slideshowStyleRaw = style.rawValue
                    } label: {
                        Label(style.label, systemImage: slideshowStyle == style ? "checkmark" : style.icon)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: slideshowStyle.icon).font(.system(size: 13, weight: .medium))
                    Text(slideshowStyle.label).font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
            .glassCapsule(radius: 20)

            Menu {
                ForEach(1...5, id: \.self) { seconds in
                    Button {
                        slideshowInterval = seconds
                    } label: {
                        Label("\(seconds) 秒", systemImage: effectiveInterval == seconds ? "checkmark" : "timer")
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "timer").font(.system(size: 13, weight: .medium))
                    Text("\(effectiveInterval) 秒").font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
            .glassCapsule(radius: 20)
        }
    }

    private func chromeButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                Text(label).font(.system(size: 10))
            }
            .foregroundColor(.white)
            .frame(width: 56, height: 44)
        }
    }

    @ViewBuilder
    private var downloadAllButton: some View {
        if store.isFullyDownloaded(id: item.id) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                Text("已下载").font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassCapsule(radius: 20)
        } else if downloads.activeIDs.contains(item.id) {
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.75).tint(.white)
                Text("\(Int((downloads.progress[item.id] ?? 0) * 100))%")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassCapsule(radius: 20)
        } else {
            Button {
                requestDownloadSet()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("下载整套").font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .glassCapsule(radius: 20)
        }
    }

    // MARK: - 保存 / 分享单图

    private func currentFileURL() async throws -> URL {
        if let localURLs, selectedIndex < localURLs.count {
            return localURLs[selectedIndex]
        }
        return try await downloads.downloadSingle(item: item, index: selectedIndex, site: site, store: store)
    }

    /// 底部保存：在线查看直接存当前一张到相册「秀人岛」不弹菜单；
    /// 已下载图集里弹菜单（单张 / 批量按标题建相册 / 保存到文件）
    private func requestSaveCurrent() {
        if localURLs != nil {
            showDownloadedSaveDialog = true
        } else {
            Task { await saveCurrentToAlbum() }
        }
    }

    private func requestDownloadSet() {
        if askSaveDestination {
            showSetDestinationDialog = true
        } else {
            Task { await downloads.downloadSet(item: item, site: site, store: store, destination: setDestination) }
        }
    }

    /// 单张保存：直接进系统相册「秀人岛」相簿，不问位置
    private func saveCurrentToAlbum() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let url = try await currentFileURL()
            try await PhotoAlbumSaver.saveToXiurenAlbum(fileURL: url)
            showToast("已保存到相册「秀人岛」")
        } catch PhotoAlbumSaver.SaveError.permissionDenied {
            showToast("相册权限未开启，请在设置中允许访问照片")
        } catch {
            showToast("保存失败，请重试")
        }
    }

    /// 已下载批量保存：整套进「秀人岛」文件夹下按标题建的相册
    private func saveBatchToAlbum() async {
        guard !saving, let localURLs, !localURLs.isEmpty else { return }
        saving = true
        defer { saving = false }
        do {
            let saved = try await PhotoAlbumSaver.saveBatch(fileURLs: localURLs, albumTitle: item.title)
            showToast(saved == localURLs.count
                      ? "已保存 \(saved) 张到相册「\(item.title)」"
                      : "已保存 \(saved)/\(localURLs.count) 张到相册")
        } catch PhotoAlbumSaver.SaveError.permissionDenied {
            showToast("相册权限未开启，请在设置中允许访问照片")
        } catch {
            showToast("保存失败，请重试")
        }
    }

    /// 已下载保存到文件：整套走系统导出，可存到「文件」App
    private func saveBatchToFiles() {
        guard let localURLs, !localURLs.isEmpty else { return }
        shareItems = localURLs
        showShare = true
    }

    /// 查看器分享：当前图片本身，以 UIImage 图片形式分享（微信等按图片接收，不是文件附件）
    private func shareCurrent() async {
        do {
            let url = try await currentFileURL()
            let data = try Data(contentsOf: url)
            guard let image = UIImage(data: data) else {
                showToast("图片获取失败")
                return
            }
            shareItems = [image]
            showShare = true
        } catch {
            showToast("图片获取失败")
        }
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { toast = nil }
        }
    }
}

/// 单张保存：Photos 框架写入系统相册「秀人岛」相簿（无则新建）
enum PhotoAlbumSaver {
    enum SaveError: Error {
        case permissionDenied
        case albumUnavailable
        case assetCreationFailed
    }

    static func saveToXiurenAlbum(fileURL: URL) async throws {
        let status = await requestReadWriteAuthorization()
        guard status == .authorized || status == .limited else {
            throw SaveError.permissionDenied
        }
        let album = try await fetchOrCreateAlbum(named: "秀人岛")
        try await addAsset(fileURL: fileURL, to: album)
    }

    /// 整套保存进「秀人岛」相簿，返回成功张数（分批写入，单批失败逐张回退）
    static func saveBatchToXiurenAlbum(fileURLs: [URL]) async throws -> Int {
        let status = await requestReadWriteAuthorization()
        guard status == .authorized || status == .limited else {
            throw SaveError.permissionDenied
        }
        let album = try await fetchOrCreateAlbum(named: "秀人岛")
        return try await saveBatch(fileURLs: fileURLs, to: album)
    }

    /// 已下载整套保存：「秀人岛」文件夹下按图集标题建相册，整套存入
    static func saveBatch(fileURLs: [URL], albumTitle: String) async throws -> Int {
        let status = await requestReadWriteAuthorization()
        guard status == .authorized || status == .limited else {
            throw SaveError.permissionDenied
        }
        let title = albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = try await fetchOrCreateAlbum(named: title.isEmpty ? "秀人岛" : title,
                                                 inFolderNamed: "秀人岛")
        return try await saveBatch(fileURLs: fileURLs, to: album)
    }

    private static func saveBatch(fileURLs: [URL], to album: PHAssetCollection) async throws -> Int {
        var saved = 0
        for chunk in fileURLs.xrdChunked(into: 40) {
            do {
                try await performChanges {
                    var placeholders: [PHObjectPlaceholder] = []
                    for url in chunk {
                        let creation = PHAssetCreationRequest.forAsset()
                        creation.addResource(with: .photo, fileURL: url, options: nil)
                        if let placeholder = creation.placeholderForCreatedAsset {
                            placeholders.append(placeholder)
                        }
                    }
                    if let albumRequest = PHAssetCollectionChangeRequest(for: album), !placeholders.isEmpty {
                        albumRequest.addAssets(placeholders as NSArray)
                    }
                }
                saved += chunk.count
            } catch {
                for url in chunk {
                    if (try? await addAsset(fileURL: url, to: album)) != nil {
                        saved += 1
                    }
                }
            }
        }
        return saved
    }

    private static func requestReadWriteAuthorization() async -> PHAuthorizationStatus {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    private static func fetchOrCreateAlbum(named title: String) async throws -> PHAssetCollection {
        if let existing = fetchAlbum(named: title) { return existing }
        var placeholder: PHObjectPlaceholder?
        try await performChanges {
            placeholder = PHAssetCollectionChangeRequest
                .creationRequestForAssetCollection(withTitle: title)
                .placeholderForCreatedAssetCollection
        }
        if let identifier = placeholder?.localIdentifier,
           let created = PHAssetCollection.fetchAssetCollections(
               withLocalIdentifiers: [identifier], options: nil).firstObject {
            return created
        }
        if let existing = fetchAlbum(named: title) { return existing }
        throw SaveError.albumUnavailable
    }

    /// 在「秀人岛」文件夹下找/建标题相册；文件夹建不了时回退顶层同名相册
    private static func fetchOrCreateAlbum(named title: String,
                                           inFolderNamed folderTitle: String) async throws -> PHAssetCollection {
        if title == folderTitle {
            return try await fetchOrCreateAlbum(named: title)
        }
        guard let folder = try? await fetchOrCreateFolder(named: folderTitle) else {
            return try await fetchOrCreateAlbum(named: title)
        }
        if let existing = fetchAlbum(named: title, in: folder) { return existing }
        var placeholder: PHObjectPlaceholder?
        try await performChanges {
            let creation = PHAssetCollectionChangeRequest
                .creationRequestForAssetCollection(withTitle: title)
            placeholder = creation.placeholderForCreatedAssetCollection
            if let placeholder,
               let folderRequest = PHCollectionListChangeRequest(for: folder) {
                folderRequest.addChildCollections([placeholder] as NSArray)
            }
        }
        if let identifier = placeholder?.localIdentifier,
           let created = PHAssetCollection.fetchAssetCollections(
               withLocalIdentifiers: [identifier], options: nil).firstObject {
            return created
        }
        if let existing = fetchAlbum(named: title, in: folder) { return existing }
        throw SaveError.albumUnavailable
    }

    private static func fetchAlbum(named title: String, in folder: PHCollectionList) -> PHAssetCollection? {
        let children = PHCollection.fetchCollections(in: folder, options: nil)
        var found: PHAssetCollection?
        children.enumerateObjects { collection, _, stop in
            if let album = collection as? PHAssetCollection, album.localizedTitle == title {
                found = album
                stop.pointee = true
            }
        }
        return found
    }

    private static func fetchOrCreateFolder(named title: String) async throws -> PHCollectionList {
        if let existing = fetchFolder(named: title) { return existing }
        var placeholder: PHObjectPlaceholder?
        try await performChanges {
            placeholder = PHCollectionListChangeRequest
                .creationRequestForCollectionList(withTitle: title)
                .placeholderForCreatedCollectionList
        }
        if let identifier = placeholder?.localIdentifier,
           let created = PHCollectionList.fetchCollectionLists(
               withLocalIdentifiers: [identifier], options: nil).firstObject {
            return created
        }
        if let existing = fetchFolder(named: title) { return existing }
        throw SaveError.albumUnavailable
    }

    private static func fetchFolder(named title: String) -> PHCollectionList? {
        let topLevel = PHCollectionList.fetchTopLevelUserCollections(with: nil)
        var found: PHCollectionList?
        topLevel.enumerateObjects { collection, _, stop in
            if let folder = collection as? PHCollectionList, folder.localizedTitle == title {
                found = folder
                stop.pointee = true
            }
        }
        return found
    }

    private static func fetchAlbum(named title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        return PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .albumRegular, options: options).firstObject
    }

    private static func addAsset(fileURL: URL, to album: PHAssetCollection) async throws {
        // 优先原文件写入（保留 WebP 原图）；Photos 不接受时回退 JPEG 数据
        do {
            try await performChanges {
                let creation = PHAssetCreationRequest.forAsset()
                creation.addResource(with: .photo, fileURL: fileURL, options: nil)
                guard let placeholder = creation.placeholderForCreatedAsset,
                      let albumRequest = PHAssetCollectionChangeRequest(for: album) else { return }
                albumRequest.addAssets([placeholder] as NSArray)
            }
            return
        } catch {
            // 落到 JPEG 回退
        }
        guard let image = UIImage(contentsOfFile: fileURL.path),
              let data = image.jpegData(compressionQuality: 0.95) else {
            throw SaveError.assetCreationFailed
        }
        try await performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            creation.addResource(with: .photo, data: data, options: nil)
            guard let placeholder = creation.placeholderForCreatedAsset,
                  let albumRequest = PHAssetCollectionChangeRequest(for: album) else { return }
            albumRequest.addAssets([placeholder] as NSArray)
        }
    }

    private static func performChanges(_ changeBlock: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(changeBlock) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? SaveError.assetCreationFailed)
                }
            }
        }
    }
}

/// Ken Burns：缓慢缩放 + 平移（方向按页号交替）
struct KenBurnsModifier: ViewModifier {
    let active: Bool
    let phaseIn: Bool
    let index: Int

    func body(content: Content) -> some View {
        if active {
            let even = index % 2 == 0
            content
                .scaleEffect(phaseIn ? 1.08 : 1.0)
                .offset(x: phaseIn ? (even ? -14 : 14) : (even ? 14 : -14),
                        y: phaseIn ? (even ? -8 : 8) : (even ? 8 : -8))
        } else {
            content
        }
    }
}

/// 翻页转场修饰：绕左边缘 3D 翻转
struct FlipModifier: ViewModifier {
    let angle: Double
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0),
                              anchor: .leading, perspective: 0.55)
            .opacity(opacity)
    }
}

/// matchedGeometry 条件修饰（仅当前页参与放大动画）
struct MatchedModifier: ViewModifier {
    let active: Bool
    let index: Int
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if active {
            content.matchedGeometryEffect(id: "viewer-\(index)", in: namespace)
        } else {
            content
        }
    }
}

/// 可缩放页：双击 2.5× 锚点缩放、捏合缩放、放大平移；翻页/关闭由容器手势处理
struct ZoomablePage<Content: View>: View {
    let isCurrent: Bool
    let onSingleTap: () -> Void
    let onZoomChange: (Bool) -> Void
    @ViewBuilder let content: () -> Content

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            content()
                .frame(width: size.width, height: size.height)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(tapGestures(size: size))
                .simultaneousGesture(magnification(size: size))
                .simultaneousGesture(drag(size: size))
        }
        .onChange(of: isCurrent) { current in
            if !current { resetZoom() }
        }
        .onChange(of: scale) { newScale in
            onZoomChange(newScale > 1.01)
        }
    }

    private func resetZoom() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
        onZoomChange(false)
    }

    private func clampedOffset(_ o: CGSize, scale s: CGFloat, size: CGSize) -> CGSize {
        let maxX = max(0, (s - 1) * size.width / 2)
        let maxY = max(0, (s - 1) * size.height / 2)
        return CGSize(width: min(max(o.width, -maxX), maxX),
                      height: min(max(o.height, -maxY), maxY))
    }

    private func tapGestures(size: CGSize) -> some Gesture {
        let doubleTap = SpatialTapGesture(count: 2)
        let singleTap = SpatialTapGesture(count: 1)
        return doubleTap.exclusively(before: singleTap)
            .onEnded { value in
                switch value {
                case .first(let v):
                    toggleZoom(at: v.location, size: size)
                case .second:
                    onSingleTap()
                }
            }
    }

    private func toggleZoom(at location: CGPoint, size: CGSize) {
        withAnimation(.easeInOut(duration: 0.25)) {
            if scale > 1.01 {
                resetZoom()
            } else {
                let target: CGFloat = 2.5
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let anchored = CGSize(width: (location.x - center.x) * (1 - target),
                                      height: (location.y - center.y) * (1 - target))
                scale = target
                lastScale = target
                offset = clampedOffset(anchored, scale: target, size: size)
                lastOffset = offset
            }
        }
    }

    private func magnification(size: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = min(max(lastScale * value, 1), 4.5)
                offset = clampedOffset(lastOffset, scale: scale, size: size)
            }
            .onEnded { _ in
                lastScale = scale
                lastOffset = offset
                if scale < 1.05 {
                    withAnimation(.easeInOut(duration: 0.2)) { resetZoom() }
                }
            }
    }

    private func drag(size: CGSize) -> some Gesture {
        // 只在放大时平移；1x 时不动作，翻页/关闭交给容器手势
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard scale > 1.01 else { return }
                let moved = CGSize(width: lastOffset.width + value.translation.width,
                                   height: lastOffset.height + value.translation.height)
                offset = clampedOffset(moved, scale: scale, size: size)
            }
            .onEnded { _ in
                if scale > 1.01 {
                    lastOffset = offset
                }
            }
    }
}

