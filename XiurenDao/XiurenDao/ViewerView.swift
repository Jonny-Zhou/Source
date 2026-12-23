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
    private var viewerTargetSize: CGSize { CGSize(width: 1100, height: 1200) }

    @State private var showChrome = true
    @State private var isSlideshow = false
    @State private var slideshowPaused = false
    @State private var dismissOffset: CGFloat = 0
    @State private var edgeDragX: CGFloat = 0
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
    // 显式转场状态（不用 SwiftUI transition：matchedGeometry 会冲掉它）
    @State private var incomingOpacity: Double = 1
    @State private var incomingOffsetX: CGFloat = 0
    @State private var outgoingOffsetX: CGFloat = 0
    @State private var incomingAngle: Double = 0
    @State private var isTransitioning = false
    @State private var matchedEnabled = true

    private enum DragAxis { case horizontal, vertical }

    private var count: Int { localURLs?.count ?? imagePaths.count }
    /// 背景保持不透明黑：上下滑时不透出图集页，避免残影/重影
    private var bgOpacity: Double { 1.0 }
    private var dismissScale: CGFloat { 1.0 - min(abs(dismissOffset) / 1400.0, 0.10) }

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
            .scaleEffect(dismissScale)
            .offset(x: edgeDragX, y: dismissOffset)

            // 边缘左滑返回（Jonny 2026-12-24 模板，与美人图 1.0.14 同款）：
            // 左缘 24pt 条带内右滑=返回，条带外左右滑=翻图，两者不打架。
            // 条带在顶/底栏之下，按钮照常可点；放大时边缘返回同样生效。
            Color.clear
                .frame(width: 24)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(edgeBackGesture)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if showChrome {
                chrome
                    .opacity(1.0 - min(abs(dismissOffset) / 110.0, 1.0))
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
            advance(to: next, style: slideshowStyle, duration: advanceDuration)
        }
        .onChange(of: selectedIndex) { newIndex in
            if let lastIndex, lastIndex != newIndex {
                matchedEnabled = false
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

    private var advanceDuration: Double {
        switch slideshowStyle {
        case .fade, .kenBurns: return 0.8
        case .slide: return 0.45
        case .pageFlip: return 0.55
        }
    }

    /// 显式双层转场：旧图垫底，新图按风格从初始态动画到正常态。
    /// 不用 SwiftUI transition——当前页的 matchedGeometry 会把转场动画冲掉，
    /// 表现为效果不生效；显式状态动画不受影响。
    private func advance(to next: Int, style: SlideshowStyle, duration: Double,
                         fromOffsetX: CGFloat? = nil) {
        guard next != selectedIndex, next >= 0, next < count else {
            withAnimation(.easeOut(duration: 0.25)) { incomingOffsetX = 0 }
            return
        }
        let previous = selectedIndex
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            outgoingIndex = previous
            outgoingOffsetX = 0
            switch style {
            case .fade, .kenBurns:
                incomingOpacity = 0
                incomingOffsetX = 0
                incomingAngle = 0
            case .slide:
                incomingOpacity = 1
                incomingOffsetX = fromOffsetX ?? UIScreen.main.bounds.width
                incomingAngle = 0
            case .pageFlip:
                incomingOpacity = 0.25
                incomingOffsetX = 0
                incomingAngle = 88
            }
            isTransitioning = true
            selectedIndex = next
        }
        Task { @MainActor in
            // 等一帧让初始态落屏，再动画到正常态
            try? await Task.sleep(nanoseconds: 40_000_000)
            withAnimation(.easeInOut(duration: duration)) {
                incomingOpacity = 1
                incomingOffsetX = 0
                incomingAngle = 0
                // 滑动转场旧图同步滑出，不整屏垫底被新图盖（残影来源）
                if style == .slide {
                    outgoingOffsetX = (fromOffsetX ?? 1) >= 0
                        ? -UIScreen.main.bounds.width
                        : UIScreen.main.bounds.width
                }
            }
            if style == .kenBurns { startKenBurnsIfNeeded() }
            try? await Task.sleep(nanoseconds: UInt64((duration + 0.15) * 1_000_000_000))
            if outgoingIndex == previous {
                outgoingIndex = nil
                isTransitioning = false
            }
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

    /// 舞台：手动拖动时邻页跟手并排（真分页），幻灯片时出场层 + 入场层显式变换。
    /// 旧实现拖动只移当前页、邻页不渲染，松手后旧页整屏弹回垫底新图滑入盖上 = 残影。
    private func slideshowStage(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            if pageDragOffset != 0 {
                // 手动翻页：邻页紧贴当前页跟手移动
                let neighbor = pageDragOffset < 0 ? selectedIndex + 1 : selectedIndex - 1
                if neighbor >= 0, neighbor < count {
                    pageView(index: neighbor)
                        .frame(width: width, height: height)
                        .offset(x: pageDragOffset + (pageDragOffset < 0 ? width : -width))
                        .allowsHitTesting(false)
                        .id("neighbor-\(neighbor)")
                }
            } else if let outgoingIndex, outgoingIndex != selectedIndex, outgoingIndex < count {
                pageView(index: outgoingIndex)
                    .frame(width: width, height: height)
                    .offset(x: outgoingOffsetX)
                    .allowsHitTesting(false)
            }
            pageView(index: selectedIndex)
                .frame(width: width, height: height)
                .modifier(KenBurnsModifier(active: isSlideshow && slideshowStyle == .kenBurns && !isTransitioning,
                                           phaseIn: kenBurnsIn,
                                           index: selectedIndex))
                .rotation3DEffect(.degrees(incomingAngle), axis: (x: 0, y: 1, z: 0),
                                  anchor: .leading, perspective: 0.55)
                .offset(x: pageDragOffset != 0 ? pageDragOffset : incomingOffsetX)
                .opacity(incomingOpacity)
                .id(selectedIndex)
        }
        .frame(width: width, height: height)
    }

    private func pagerDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !currentZoomed, !isTransitioning else { return }
                if dragAxis == nil {
                    dragAxis = abs(value.translation.width) >= abs(value.translation.height)
                        ? .horizontal : .vertical
                    // 一拖就关 matchedGeometry，避免与图集缩略图之间拉出残影
                    matchedEnabled = false
                }
                switch dragAxis {
                case .horizontal:
                    // 跟手滑动：当前页 + 邻页并排随手指移动
                    var x = value.translation.width
                    if (selectedIndex == 0 && x > 0) || (selectedIndex == count - 1 && x < 0) {
                        x *= 0.35
                    }
                    pageDragOffset = x
                case .vertical:
                    dismissOffset = value.translation.height
                case .none:
                    break
                }
            }
            .onEnded { value in
                defer { dragAxis = nil }
                guard !currentZoomed, !isTransitioning else { return }
                switch dragAxis {
                case .horizontal:
                    let threshold = width * 0.18
                    let velocity = value.predictedEndTranslation.width - value.translation.width
                    var target = selectedIndex
                    if value.translation.width < -threshold || velocity < -width * 0.35 {
                        target = min(selectedIndex + 1, count - 1)
                    } else if value.translation.width > threshold || velocity > width * 0.35 {
                        target = max(selectedIndex - 1, 0)
                    }
                    if target != selectedIndex {
                        commitPageDrag(to: target, width: width)
                    } else {
                        withAnimation(.easeOut(duration: 0.22)) { pageDragOffset = 0 }
                    }
                case .vertical:
                    // 上滑和下滑都关闭回图集
                    let dy = value.translation.height
                    let velocity = value.predictedEndTranslation.height - dy
                    if abs(dy) > 90 || abs(velocity) > 220 {
                        let direction: CGFloat = (dy != 0 ? dy : velocity) > 0 ? 1 : -1
                        withAnimation(.easeOut(duration: 0.18)) {
                            dismissOffset = direction * UIScreen.main.bounds.height * 0.55
                        }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 180_000_000)
                            onClose()
                        }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dismissOffset = 0 }
                    }
                case .none:
                    break
                }
            }
    }

    /// 左缘右滑返回：跟手右移，横向占优且超 80pt 松手关闭，否则弹回。
    /// 只挂在左缘 24pt 条带上，翻图（条带外左右滑）不受影响。
    private var edgeBackGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard v.translation.width > 0,
                      v.translation.width > abs(v.translation.height) * 1.2 else { return }
                edgeDragX = v.translation.width
            }
            .onEnded { v in
                if v.translation.width > 80,
                   v.translation.width > abs(v.translation.height) * 1.2 {
                    XRDLog.write("viewer edge back")
                    onClose()
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        edgeDragX = 0
                    }
                }
            }
    }

    /// 手动翻页提交：当前页与邻页从手指位置连续滑到目标位，再无动画换页，不重演不跳变
    private func commitPageDrag(to target: Int, width: CGFloat) {
        isTransitioning = true
        let endOffset: CGFloat = target > selectedIndex ? -width : width
        withAnimation(.easeOut(duration: 0.26)) {
            pageDragOffset = endOffset
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 270_000_000)
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                selectedIndex = target
                pageDragOffset = 0
                incomingOffsetX = 0
                incomingOpacity = 1
                outgoingIndex = nil
                isTransitioning = false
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
                                targetSize: CGSize(width: 1100, height: 1200),
                                contentMode: .fit,
                                placeholderColor: .black)
                } else {
                    Color.black
                }
            }
            .modifier(MatchedModifier(active: matchedEnabled && !isSlideshow && index == selectedIndex, index: index, namespace: namespace))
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
            var i = selectedIndex + offset
            if isSlideshow, count > 0 { i = ((i % count) + count) % count }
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
                    slideshowSettingsButton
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

    /// 幻灯片设置（底栏）：转场效果 + 间隔时间，播放中直接改（与设置同步）
    private var slideshowSettingsButton: some View {
        Menu {
            Menu {
                ForEach(SlideshowStyle.allCases) { style in
                    Button {
                        slideshowStyleRaw = style.rawValue
                    } label: {
                        Label(style.label, systemImage: slideshowStyle == style ? "checkmark" : style.icon)
                    }
                }
            } label: {
                Label("翻页效果：\(slideshowStyle.label)", systemImage: slideshowStyle.icon)
            }
            Menu {
                ForEach(1...5, id: \.self) { seconds in
                    Button {
                        slideshowInterval = seconds
                    } label: {
                        Label("\(seconds) 秒", systemImage: effectiveInterval == seconds ? "checkmark" : "timer")
                    }
                }
            } label: {
                Label("翻页时间：\(effectiveInterval) 秒", systemImage: "timer")
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "gearshape.fill").font(.system(size: 16, weight: .medium))
                Text("设置").font(.system(size: 10))
            }
            .foregroundColor(.white)
            .frame(width: 56, height: 44)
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
            shareItems = [ImageShareItemSource(image: image, title: item.title)]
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

