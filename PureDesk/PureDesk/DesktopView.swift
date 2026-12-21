import SwiftUI
import UIKit

// PureDesk 纯桌面（重建版）：逐项照官方规格量测表实现（见 SPEC.md）。
// 全系统组件：系统玻璃 glassEffect / 系统材质、系统菜单弹窗、系统动画曲线。
// 自研仅桌面必需拼装层（拖动排序/边缘翻页/文件夹合并），参数照表。
struct DesktopView: View {
    @EnvironmentObject var store: DeskStore
    @Environment(\.openURL) var openURL

    @State private var page: Int = 1 // 0=今日视图，1..N 主屏，N+1=App 资源库
    @State private var pageDrag: CGFloat = 0
    @State private var lastPanEnd: Date = .distantPast
    @State private var editing = false
    @State private var draggingID: String? = nil
    @State private var dragOffset: CGSize = .zero
    @State private var mergeTargetID: String? = nil
    @State private var hoverSince: Date? = nil
    @State private var hoverID: String? = nil
    @State private var edgeSince: Date? = nil
    @State private var openFolderID: String? = nil
    @State private var demoApp: DeskApp? = nil
    @State private var showSpotlight = false
    @State private var showSettings = false
    @State private var showAddWidget = false
    @State private var showAppearance = false
    @State private var deleteTarget: DeskItem? = nil
    @State private var banner: DeskApp? = nil
    @Namespace private var ns

    private var homePages: [[Placed]] { store.visiblePages }
    private var totalPages: Int { homePages.count + 2 }

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let H = geo.size.height
            let scale = W / 430
            let safeTop = geo.safeAreaInsets.top
            ZStack {
                WallpaperView()
                    .ignoresSafeArea()

                // 分页桌面（今日视图 + 主屏页 + App 资源库）
                HStack(spacing: 0) {
                    TodayView(scale: scale, open: openApp)
                        .frame(width: W)
                    ForEach(Array(homePages.enumerated()), id: \.offset) { _, placed in
                        HomePageView(placed: placed, W: W, H: H, scale: scale, safeTop: safeTop,
                                     editing: editing,
                                     draggingID: draggingID,
                                     dragOffset: dragOffset,
                                     mergeTargetID: mergeTargetID,
                                     ns: ns,
                                     onTapItem: tapItem,
                                     onLongMenuEdit: { editing = true },
                                     onDeleteTap: { deleteTarget = $0 },
                                     onOpenFolder: { openFolderID = $0 },
                                     onDragChanged: { item, value in dragChanged(item: item, value: value, W: W, scale: scale, safeTop: safeTop) },
                                     onDragEnded: { item in dragEnded(item: item) })
                            .frame(width: W)
                    }
                    AppLibraryView(scale: scale, open: openApp, onAddHome: { store.addToHome(appID: $0) })
                        .frame(width: W)
                }
                .frame(width: W, alignment: .leading)
                .offset(x: -CGFloat(page) * W + rubberBanded(pageDrag, W: W))
                .simultaneousGesture(pagePan(W: W))

                // 底部：页点 + 搜索胶囊 + Dock（规格：Dock 底距屏底 21pt）
                VStack(spacing: 0) {
                    Spacer()
                    pageDotsAndSearch(scale: scale)
                    DockView(scale: scale, editing: editing, onTap: tapDockApp, onRemove: { store.moveFromDock(appID: $0) })
                        .padding(.top, 8 * scale)
                        .padding(.bottom, 21 * scale)
                }
                .ignoresSafeArea(.container, edges: .bottom)

                if editing {
                    editBar(scale: scale)
                        .padding(.top, safeTop + 6)
                        .frame(maxHeight: .infinity, alignment: .top)
                }

                if let folderID = openFolderID,
                   let folder = store.items.first(where: { $0.id == folderID }) {
                    FolderPanel(folder: folder, W: W, scale: scale, ns: ns,
                                onClose: { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { openFolderID = nil } },
                                onOpen: { app in openFolderID = nil; openApp(app) },
                                onRemoveMember: { store.removeFromFolder(folderID: folderID, appID: $0) },
                                onRename: { store.renameFolder(id: folderID, name: $0) })
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }

                if showSpotlight {
                    SpotlightOverlay(scale: scale, safeTop: safeTop,
                                     open: { app in showSpotlight = false; openApp(app) },
                                     onAddHome: { store.addToHome(appID: $0) },
                                     onClose: { showSpotlight = false })
                        .transition(.opacity)
                }

                if let banner {
                    BannerView(app: banner) { openApp(banner); self.banner = nil }
                        .padding(.top, safeTop + 8)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .coordinateSpace(name: "desktop")
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: page)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: editing)
            .animation(.spring(response: 0.3, dampingFraction: 0.9), value: showSpotlight)
        }
        .statusBarHidden(editing)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showAddWidget) { AddWidgetSheet(page: max(0, page - 1)) }
        .sheet(isPresented: $showAppearance) { AppearanceSheet() }
        .fullScreenCover(item: $demoApp) { app in
            DemoAppView(app: app) { demoApp = nil }
        }
        .confirmationDialog("删除「\(deleteTarget?.title ?? "")」？",
                            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
                            titleVisibility: .visible) {
            if let t = deleteTarget {
                if t.kind == .widget {
                    Button("移除小组件", role: .destructive) { store.removeItem(id: t.id); deleteTarget = nil }
                } else if t.kind == .folder {
                    Button("解散文件夹", role: .destructive) {
                        for m in t.members ?? [] { store.addToHome(appID: m) }
                        store.removeItem(id: t.id); deleteTarget = nil
                    }
                } else if let appID = t.appID {
                    Button("删除 App", role: .destructive) { store.uninstall(appID: appID); deleteTarget = nil }
                    Button("从主屏幕移除") { store.removeFromHome(appID: appID); deleteTarget = nil }
                }
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("删除 App 将同时删除其数据（演示）。")
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
            maybeShowBanner()
        }
        .onChange(of: page) { _ in pageDrag = 0 }
    }

    // MARK: - 编辑顶栏（规格：高 36，左右边距 16，顶 = 安全区顶 + 6）

    private func editBar(scale: CGFloat) -> some View {
        HStack(spacing: 10 * scale) {
            GlassCapsuleButton(title: "编辑", systemImage: "pencil") { showAppearance = true }
            Spacer()
            Button { showAddWidget = true } label: {
                Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .systemGlass(cornerRadius: 18, interactive: true)
            GlassCapsuleButton(title: "完成") { editing = false }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - 页点 + 搜索胶囊（规格：点 Ø7 间距 8；搜索胶囊高 26，页点下 6pt）

    private func pageDotsAndSearch(scale: CGFloat) -> some View {
        VStack(spacing: 6 * scale) {
            HStack(spacing: 8 * scale) {
                ForEach(0..<totalPages, id: \.self) { i in
                    Circle()
                        .fill(Color.primary.opacity(i == page ? 1 : 0.35))
                        .frame(width: 7 * scale, height: 7 * scale)
                }
            }
            Button { showSpotlight = true } label: {
                HStack(spacing: 4 * scale) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11 * scale, weight: .semibold))
                    Text("搜索").font(.system(size: 12 * scale))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10 * scale)
                .frame(height: 26 * scale)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .systemGlass(cornerRadius: 13 * scale, interactive: true)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 10).onEnded { v in
            if v.translation.height < -30 { showSpotlight = true }
        })
    }

    // MARK: - 交互

    func tapItem(_ item: DeskItem) {
        guard !editing else { return }
        guard Date().timeIntervalSince(lastPanEnd) > 0.25 else { return } // 滑动收尾防误开
        switch item.kind {
        case .app:
            if let app = Catalog.app(item.appID ?? "") { openApp(app) }
        case .folder:
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { openFolderID = item.id }
        case .widget:
            break
        }
    }

    func tapDockApp(_ app: DeskApp) {
        guard !editing else { return }
        if app.id == "settings" { showSettings = true; return }
        openApp(app)
    }

    func openApp(_ app: DeskApp) {
        store.clearBadge(app.id)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if app.id == "settings" { showSettings = true; return }
        if let s = app.scheme, let url = URL(string: s) {
            openURL(url) { ok in
                if !ok { demoApp = app }
            }
        } else {
            demoApp = app
        }
    }

    func rubberBanded(_ drag: CGFloat, W: CGFloat) -> CGFloat {
        // 边缘橡皮筋：越界位移 ×0.35
        if page == 0 && drag > 0 { return drag * 0.35 }
        if page == totalPages - 1 && drag < 0 { return drag * 0.35 }
        return drag
    }

    func pagePan(W: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard draggingID == nil else { return }
                if abs(v.translation.width) >= abs(v.translation.height) * 1.15 {
                    pageDrag = v.translation.width
                } else if v.translation.height > 70 && page >= 1 {
                    showSpotlight = true
                }
            }
            .onEnded { v in
                lastPanEnd = Date()
                guard draggingID == nil else { pageDrag = 0; return }
                var next = page
                if v.translation.width < -W * 0.2 || v.predictedEndTranslation.width < -W * 0.35 {
                    next = min(page + 1, totalPages - 1)
                } else if v.translation.width > W * 0.2 || v.predictedEndTranslation.width > W * 0.35 {
                    next = max(page - 1, 0)
                }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { page = next; pageDrag = 0 }
            }
    }

    // MARK: - 拖动排序（拼装层，参数照规格表）

    func dragChanged(item: DeskItem, value: DragGesture.Value, W: CGFloat, scale: CGFloat, safeTop: CGFloat) {
        if draggingID == nil {
            draggingID = item.id
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        dragOffset = value.translation
        let pages = homePages
        let homeIdx = page - 1
        guard homeIdx >= 0, homeIdx < pages.count else { return }
        let placed = pages[homeIdx]
        let m = Metrics(W: W, scale: scale, safeTop: safeTop, large: store.settings.largeIcons)
        let cell = m.cell(at: value.location)
        // 边缘翻页（28pt 边缘区，停留 0.55s）
        if value.location.x < 28 || value.location.x > W - 28 {
            if edgeSince == nil { edgeSince = Date() }
            if let since = edgeSince, Date().timeIntervalSince(since) > 0.55 {
                let dir = value.location.x < 28 ? -1 : 1
                let next = page + dir
                if next >= 1, next <= homePages.count {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { page = next }
                    let targetPage = pages[next - 1]
                    if dir > 0, let first = targetPage.first,
                       let fi = store.items.firstIndex(where: { $0.id == first.item.id }) {
                        store.moveItem(id: item.id, toIndex: fi)
                    } else if dir < 0, let last = targetPage.last,
                              let li = store.items.firstIndex(where: { $0.id == last.item.id }) {
                        store.moveItem(id: item.id, toIndex: li)
                    }
                }
                edgeSince = nil
                mergeTargetID = nil
            }
            return
        }
        edgeSince = nil
        guard let cell else { return }
        let hit = placed.first { p in
            let (sc, sr) = p.item.span
            return cell.col >= p.col && cell.col < p.col + sc && cell.row >= p.row && cell.row < p.row + sr
        }
        guard let hit, hit.item.id != item.id else {
            hoverID = nil; hoverSince = nil; mergeTargetID = nil
            return
        }
        // 合并候选：停在图标中心区（半径 0.3×格宽）0.55s
        let frame = m.iconFrame(col: hit.col, row: hit.row)
        let centerDist = hypot(value.location.x - frame.midX, value.location.y - frame.midY)
        if hit.item.kind != .widget, item.kind != .widget, centerDist < m.cellW * 0.3 {
            if hoverID != hit.item.id { hoverID = hit.item.id; hoverSince = Date() }
            if let since = hoverSince, Date().timeIntervalSince(since) > 0.55 {
                mergeTargetID = hit.item.id
            }
            return
        }
        mergeTargetID = nil
        hoverID = nil; hoverSince = nil
        if let targetIdx = store.items.firstIndex(where: { $0.id == hit.item.id }) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                store.moveItem(id: item.id, toIndex: targetIdx)
            }
        }
    }

    func dragEnded(item: DeskItem) {
        if let target = mergeTargetID {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                store.merge(draggedID: item.id, onto: target)
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        draggingID = nil
        dragOffset = .zero
        mergeTargetID = nil
        hoverID = nil; hoverSince = nil; edgeSince = nil
        store.save()
    }

    func maybeShowBanner() {
        guard banner == nil, demoApp == nil, !editing else { return }
        let candidates = Catalog.all.filter { store.badge(for: $0.id) > 0 }
        guard let app = candidates.randomElement() else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { banner = app }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { banner = nil }
        }
    }
}

// MARK: - 网格参数（照规格表：430pt 基准）

struct Metrics {
    var W: CGFloat
    var scale: CGFloat
    var safeTop: CGFloat
    var large: Bool
    var marginX: CGFloat { 27 * scale }
    var cellW: CGFloat { 94 * scale }
    var colGap: CGFloat { 26 * scale }
    var icon: CGFloat { (large ? 76 : 68) * scale }
    var rowPitch: CGFloat { 108 * scale }
    var topY: CGFloat { safeTop + 41 * scale } // 首行图标顶
    var labelH: CGFloat { 15 * scale }
    var labelGap: CGFloat { 5 * scale }

    func iconFrame(col: Int, row: Int) -> CGRect {
        let x = marginX + CGFloat(col) * cellW + (cellW - icon) / 2
        let y = topY + CGFloat(row) * rowPitch
        return CGRect(x: x, y: y, width: icon, height: icon)
    }
    func widgetFrame(col: Int, row: Int, span: (cols: Int, rows: Int)) -> CGRect {
        let f = iconFrame(col: col, row: row)
        let w = CGFloat(span.cols) * icon + CGFloat(span.cols - 1) * colGap
        return CGRect(x: f.minX, y: f.minY, width: w, height: 170 * scale)
    }
    func cell(at p: CGPoint) -> (col: Int, row: Int)? {
        let c = Int((p.x - marginX) / cellW)
        let r = Int((p.y - topY) / rowPitch)
        guard c >= 0, c < 4, r >= 0, r < 6 else { return nil }
        return (c, r)
    }
}

// MARK: - 主屏页

struct HomePageView: View {
    var placed: [Placed]
    var W: CGFloat
    var H: CGFloat
    var scale: CGFloat
    var safeTop: CGFloat
    var editing: Bool
    var draggingID: String?
    var dragOffset: CGSize
    var mergeTargetID: String?
    var ns: Namespace.ID
    var onTapItem: (DeskItem) -> Void
    var onLongMenuEdit: () -> Void
    var onDeleteTap: (DeskItem) -> Void
    var onOpenFolder: (String) -> Void
    var onDragChanged: (DeskItem, DragGesture.Value) -> Void
    var onDragEnded: (DeskItem) -> Void
    @EnvironmentObject var store: DeskStore

    var body: some View {
        let m = Metrics(W: W, scale: scale, safeTop: safeTop, large: store.settings.largeIcons)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(placed) { p in
                itemView(p.item, m: m)
                    .offset(x: itemOrigin(p, m: m).x, y: itemOrigin(p, m: m).y)
                    .zIndex(draggingID == p.item.id ? 10 : 1)
            }
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }

    func itemOrigin(_ p: Placed, m: Metrics) -> CGPoint {
        if p.item.kind == .widget {
            let f = m.widgetFrame(col: p.col, row: p.row, span: p.item.span)
            return CGPoint(x: f.minX, y: f.minY)
        }
        let f = m.iconFrame(col: p.col, row: p.row)
        return CGPoint(x: f.minX - (m.cellW - m.icon) / 2, y: f.minY)
    }

    @ViewBuilder
    func itemView(_ item: DeskItem, m: Metrics) -> some View {
        let isDragging = draggingID == item.id
        Group {
            if item.kind == .widget {
                let f = m.widgetFrame(col: 0, row: 0, span: item.span)
                WidgetView(item: item, width: f.width, height: f.height)
            } else {
                VStack(spacing: m.labelGap) {
                    ZStack {
                        if item.kind == .folder {
                            FolderIconView(members: item.members ?? [], size: m.icon)
                                .matchedGeometryEffect(id: "folder-\(item.id)", in: ns)
                        } else if let app = Catalog.app(item.appID ?? "") {
                            AppIconView(app: app, size: m.icon)
                        }
                        BadgeView(count: store.badge(for: item), iconSize: m.icon)
                        if editing {
                            Button { onDeleteTap(item) } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 24 * scale))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.black, .white)
                                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                            }
                            .buttonStyle(.plain)
                            .offset(x: -m.icon * 0.44, y: -m.icon * 0.44)
                        }
                    }
                    .scaleEffect(mergeTargetID == item.id ? 1.18 : 1)
                    if !store.settings.largeIcons {
                        Text(item.title)
                            .font(.system(size: 12 * scale))
                            .foregroundStyle(.primary)
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            .lineLimit(1)
                            .frame(width: m.cellW, height: m.labelH)
                    }
                }
                .frame(width: m.cellW)
            }
        }
        .modifier(PressDim(active: !editing))
        .scaleEffect(isDragging ? 1.12 : 1)
        .offset(isDragging ? dragOffset : .zero)
        .modifier(Jiggle(active: editing && !isDragging, seed: item.id.hashValue))
        .contentShape(Rectangle())
        .onTapGesture { if !editing { onTapItem(item) } }
        .contextMenu { menuItems(item) }
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("desktop"))
                .onChanged { v in if editing { onDragChanged(item, v) } }
                .onEnded { _ in if editing { onDragEnded(item) } }
        )
    }

    @ViewBuilder
    func menuItems(_ item: DeskItem) -> some View {
        if item.kind == .app, let app = Catalog.app(item.appID ?? "") {
            Button { onTapItem(item) } label: { Label("打开", systemImage: "arrow.up.forward.app") }
            Button { store.clearBadge(app.id) } label: { Label("清除角标", systemImage: "bell.slash") }
            if store.dock.contains(app.id) {
                Button { store.moveFromDock(appID: app.id) } label: { Label("移出 Dock", systemImage: "dock.arrow.down.rectangle") }
            } else if store.dock.count < 4 {
                Button { store.moveToDock(appID: app.id) } label: { Label("移到 Dock", systemImage: "dock.arrow.up.rectangle") }
            }
            Divider()
            Button(role: .destructive) { store.removeFromHome(appID: app.id) } label: { Label("从主屏幕移除", systemImage: "minus.circle") }
            Button(role: .destructive) { store.uninstall(appID: app.id) } label: { Label("删除 App", systemImage: "trash") }
            Divider()
            Button { onLongMenuEdit() } label: { Label("编辑主屏幕", systemImage: "pencil") }
        } else if item.kind == .folder {
            Button { onOpenFolder(item.id) } label: { Label("打开文件夹", systemImage: "folder") }
            Button { onLongMenuEdit() } label: { Label("编辑主屏幕", systemImage: "pencil") }
        } else {
            Button(role: .destructive) { store.removeItem(id: item.id) } label: { Label("移除小组件", systemImage: "minus.circle") }
            Button { onLongMenuEdit() } label: { Label("编辑主屏幕", systemImage: "pencil") }
        }
    }
}

// 按压变暗（规格：点按变暗约 12%）
struct PressDim: ViewModifier {
    var active: Bool
    @State private var pressed = false
    func body(content: Content) -> some View {
        content
            .brightness(active && pressed ? -0.12 : 0)
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 30) {
            } onPressingChanged: { p in
                pressed = p
            }
    }
}

// 抖动（规格：±1.3°，周期 0.28s，相位错开）
struct Jiggle: ViewModifier {
    var active: Bool
    var seed: Int
    @State private var on = false
    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(active ? (on ? 1.3 : -1.3) : 0))
            .animation(active ? .easeInOut(duration: 0.14).repeatForever(autoreverses: true).delay(Double(abs(seed % 7)) * 0.02) : .default, value: on)
            .onAppear { on = true }
            .onChange(of: active) { v in if v { on = true } }
    }
}

// MARK: - Dock（规格：402×106，圆角 41，图标等距）

struct DockView: View {
    var scale: CGFloat
    var editing: Bool
    var onTap: (DeskApp) -> Void
    var onRemove: (String) -> Void
    @EnvironmentObject var store: DeskStore
    var body: some View {
        let icon = 68 * scale
        let dockW = 402 * scale
        let n = max(store.dock.count, 1)
        let spacing = (dockW - CGFloat(n) * icon) / CGFloat(n + 1)
        HStack(spacing: spacing) {
            ForEach(store.dock, id: \.self) { id in
                if let app = Catalog.app(id) {
                    ZStack {
                        AppIconView(app: app, size: icon)
                        BadgeView(count: store.badge(for: id), iconSize: icon)
                    }
                    .modifier(PressDim(active: !editing))
                    .modifier(Jiggle(active: editing, seed: id.hashValue))
                    .onTapGesture { onTap(app) }
                    .contextMenu {
                        Button { onTap(app) } label: { Label("打开", systemImage: "arrow.up.forward.app") }
                        Button { onRemove(id) } label: { Label("移出 Dock", systemImage: "dock.arrow.down.rectangle") }
                    }
                }
            }
        }
        .padding(.horizontal, spacing)
        .frame(width: dockW, height: 106 * scale)
        .systemGlass(cornerRadius: 41 * scale)
    }
}

// MARK: - 壁纸 / 横幅 / 演示打开

struct WallpaperView: View {
    @EnvironmentObject var store: DeskStore
    @Environment(\.colorScheme) var scheme
    var body: some View {
        if let data = store.wallpaperImageData, let img = UIImage(data: data) {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            LinearGradient(colors: WallpaperPresets.colors(store.settings.wallpaperPreset, dark: scheme == .dark),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

enum WallpaperPresets {
    static let names = ["系统蓝", "晚霞", "深海", "石墨", "薄荷"]
    static func colors(_ i: Int, dark: Bool) -> [Color] {
        switch i {
        case 1: return dark ? [Color(hex: 0x3B1D5E), Color(hex: 0x7A1F3D)] : [Color(hex: 0xFF9A8B), Color(hex: 0xFF6A88)]
        case 2: return dark ? [Color(hex: 0x062A4A), Color(hex: 0x0A3D62)] : [Color(hex: 0x56CCF2), Color(hex: 0x2F80ED)]
        case 3: return dark ? [Color(hex: 0x1C1C1E), Color(hex: 0x2C2C2E)] : [Color(hex: 0xE5E5EA), Color(hex: 0xAEAEB2)]
        case 4: return dark ? [Color(hex: 0x0B3D2E), Color(hex: 0x14532D)] : [Color(hex: 0xA8E063), Color(hex: 0x56AB2F)]
        default: return dark ? [Color(hex: 0x0A1F44), Color(hex: 0x123B7A)] : [Color(hex: 0x4A90D9), Color(hex: 0x7D5CFF)]
        }
    }
}

struct BannerView: View {
    var app: DeskApp
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                AppIconView(app: app, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(app.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("现在").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("你有新的通知（演示）").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .buttonStyle(.plain)
        .systemGlass(cornerRadius: 24, interactive: true)
        .padding(.horizontal, 10)
    }
}

struct DemoAppView: View {
    var app: DeskApp
    var onClose: () -> Void
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                AppIconView(app: app, size: 96)
                Text(app.name).font(.title2.weight(.semibold))
                Text("演示打开 · PureDesk 纯桌面").font(.subheadline).foregroundStyle(.secondary)
                Button("回桌面") { onClose() }.buttonStyle(.borderedProminent)
            }
        }
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if v.translation.height > 40 { onClose() }
        })
    }
}
