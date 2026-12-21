//
//  DesktopView.swift
//  PureDesk
//
//  iOS 27 主屏幕：按场景层组织（壁纸→分页→Dock→胶囊→文件夹→拖起→搜索）。
//  触摸走中央分发（TouchController）：图标/Dock/页面全是纯视觉层
//  （allowsHitTesting 关），唯一手势入口是壁纸上的触摸层，命中判定
//  数学计算——27.0.0.2 三路手势互相抢仲裁、长按进不了编辑的根源
//  在此根除。搜索胶囊、编辑胶囊、文件夹改名、搜索层保持可交互，
//  位于触摸层之上，点按先被它们接走。
//  安全区从窗口读（全屏 GeometryReader 的 insets 会被清零）。
//

import SwiftUI
import UIKit

struct DesktopView: View {
    @EnvironmentObject private var store: DeskStore
    @Environment(\.colorScheme) private var colorScheme

    @StateObject private var engine = DragEngine()
    @StateObject private var pager = PagerState()
    @StateObject private var touch = TouchController()
    @State private var showDots = false
    @State private var dotsTask: Task<Void, Never>?
    @State private var removalTarget: DeskItem?
    @State private var statusBarHiddenActual = false

    var body: some View {
        GeometryReader { geo in
            let metrics = PDMetrics(size: geo.size, safeArea: PDMetrics.windowInsets)
            ZStack(alignment: .topLeading) {
                wallpaper(metrics: metrics)
                    .allowsHitTesting(false)

                touchLayer(metrics: metrics)

                pages(metrics: metrics)
                    .scaleEffect(1 - (1 - PDDesign.searchScale) * store.searchPresence)
                    .blur(radius: PDDesign.searchBlur * store.searchPresence)
                    .allowsHitTesting(false)

                dock(metrics: metrics)
                    .opacity(1 - store.searchPresence)
                    .allowsHitTesting(false)

                pillRow(metrics: metrics)
                    .opacity(1 - store.searchPresence)

                if let folder = store.openFolder() {
                    FolderView(folder: folder, metrics: metrics,
                               sourceCenter: folderSourceCenter(folder, metrics: metrics),
                               engine: engine,
                               folderPage: touch.folderPage,
                               folderDragOffset: touch.folderDragOffset,
                               pressedID: touch.pressedID)
                        .transition(.opacity)
                }

                if store.isEditing {
                    editControls(metrics: metrics)
                        .transition(.opacity)
                }

                if let session = engine.session {
                    liftedIcon(session: session, metrics: metrics)
                }

                if store.searchOpen || store.searchPresence > 0 {
                    SearchView(metrics: metrics)
                }

                StatusBarBridge(hidden: store.isEditing)
                    .frame(width: 0, height: 0)
            }
            .frame(width: metrics.size.width, height: metrics.size.height)
            .coordinateSpace(name: "PDDesktop")
            .statusBarHidden(store.isEditing)
            .onChange(of: store.isEditing) { editing in
                if !editing { engine.cancel(store: store) }
                refreshStatusBarState()
            }
            .onChange(of: store.page) { _ in
                showDotsBriefly()
            }
            .onChange(of: store.openFolderID) { _ in
                touch.folderPage = 0
                touch.folderDragOffset = 0
            }
            .onAppear {
                refreshStatusBarState()
                touch.onRemove = { removalTarget = $0 }
                touch.onOpenSearch = { openSearch() }
                touch.onShowDots = { showDotsBriefly() }
            }
        }
        // 只忽略容器安全区，保留键盘安全区（搜索框靠它停在键盘上方）。
        .ignoresSafeArea(.container, edges: .all)
        .fullScreenCover(isPresented: $store.settingsOpen) {
            SettingsView()
        }
        .confirmationDialog(
            removalTarget?.kind == .folder ? "解散文件夹？" : "移除App？",
            isPresented: Binding(get: { removalTarget != nil },
                                 set: { if !$0 { removalTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button(removalTarget?.kind == .folder ? "解散文件夹" : "移除App", role: .destructive) {
                if let target = removalTarget {
                    withAnimation(PDDesign.reflow) {
                        store.removeFromDesktop(target, currentPage: store.page)
                    }
                }
                removalTarget = nil
            }
            Button("取消", role: .cancel) { removalTarget = nil }
        } message: {
            Text(removalTarget?.kind == .folder
                 ? "文件夹里的App会回到桌面。"
                 : "App会从桌面移除，可在搜索中加回。")
        }
        .alert("提示", isPresented: Binding(get: { store.alertMessage != nil },
                                           set: { if !$0 { store.alertMessage = nil } })) {
            Button("好", role: .cancel) { store.alertMessage = nil }
        } message: {
            Text(store.alertMessage ?? "")
        }
    }

    private func refreshStatusBarState() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            withAnimation(PDDesign.modeChange) {
                statusBarHiddenActual = PDMetrics.statusBarHiddenActual
            }
        }
    }

    private func folderSourceCenter(_ folder: DeskItem, metrics: PDMetrics) -> CGPoint {
        if let i = store.layout.dock.firstIndex(where: { $0.id == folder.id }) {
            return metrics.dockIconCenter(at: i, count: store.layout.dock.count)
        }
        if store.page < store.layout.pages.count {
            for placed in Packer.place(store.layout.pages[store.page]) where placed.item.id == folder.id {
                return metrics.iconCenter(col: placed.col, row: placed.row)
            }
        }
        return CGPoint(x: metrics.size.width / 2, y: metrics.size.height / 2)
    }

    // MARK: 触摸层（唯一手势入口）

    private func touchLayer(metrics: PDMetrics) -> some View {
        Color.clear
            .contentShape(.rect)
            .frame(width: metrics.size.width, height: metrics.size.height)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("PDDesktop"))
                    .onChanged { value in
                        touch.changed(value, metrics: metrics,
                                      store: store, engine: engine, pager: pager)
                    }
                    .onEnded { value in
                        touch.ended(value, metrics: metrics,
                                    store: store, engine: engine, pager: pager)
                    }
            )
    }

    // MARK: 壁纸（iOS 27 内置 Celosia 原图，深浅自动）

    private func wallpaper(metrics: PDMetrics) -> some View {
        Image("Wallpaper")
            .resizable()
            .scaledToFill()
            .frame(width: metrics.size.width, height: metrics.size.height)
            .clipped()
    }

    // MARK: 分页场景（纯视觉）

    private func pages(metrics: PDMetrics) -> some View {
        let width = metrics.size.width
        return HStack(spacing: 0) {
            ForEach(Array(store.layout.pages.enumerated()), id: \.offset) { pageIndex, items in
                pageView(items: items, pageIndex: pageIndex, metrics: metrics)
                    .frame(width: width, height: metrics.size.height)
            }
        }
        .offset(x: -Double(store.page) * width + pager.dragOffset)
        .frame(width: width, height: metrics.size.height, alignment: .leading)
        .clipped()
    }

    private func pageView(items: [DeskItem], pageIndex: Int, metrics: PDMetrics) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Packer.place(items)) { placed in
                iconCell(item: placed.item, metrics: metrics, showsLabel: true,
                         location: .page(pageIndex))
                    .position(metrics.cellCenter(col: placed.col, row: placed.row))
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
    }

    func openSearch() {
        withAnimation(PDDesign.modeChange) {
            store.searchOpen = true
            store.searchPresence = 1
        }
    }

    // MARK: Dock 场景（纯视觉）

    private func dock(metrics: PDMetrics) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: metrics.dockFrame.width, height: metrics.dockFrame.height)
                .pdGlass(cornerRadius: metrics.dockCornerRadius, style: .dock)
                .position(x: metrics.dockFrame.midX, y: metrics.dockFrame.midY)

            ForEach(Array(store.layout.dock.enumerated()), id: \.element.id) { index, item in
                iconCell(item: item, metrics: metrics, showsLabel: false,
                         location: .dock)
                    .position(metrics.dockIconCenter(at: index, count: store.layout.dock.count))
            }
        }
    }

    // MARK: 搜索胶囊与页点

    private func pillRow(metrics: PDMetrics) -> some View {
        // Celosia 深色版下半部偏暗、浅色版偏亮：按外观定胶囊文字深浅。
        let bright = colorScheme == .light
        let dotsVisible = showDots || store.isEditing
        return Group {
            Button {
                if !store.isEditing { openSearch() }
            } label: {
                Group {
                    if dotsVisible {
                        PageDots(count: store.layout.pages.count, current: store.page,
                                 dotSize: PDDesign.pageDotSize, spacing: PDDesign.pageDotSpacing,
                                 otherOpacity: PDDesign.pageDotOtherOpacity,
                                 color: bright ? PDDesign.pillDarkTextColor : .white)
                    } else {
                        searchLabel(bright: bright)
                    }
                }
                .frame(height: PDDesign.pillHeight)
                .padding(.horizontal, dotsVisible ? PDDesign.pageDotsPadding : PDDesign.pillPadding)
                .pdGlass(isInteractive: true, style: .dock, isCapsule: true)
                .padding(.vertical, (PDDesign.minimumTouchSize - PDDesign.pillHeight) / 2)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .animation(PDDesign.modeChange, value: dotsVisible)
            .gesture(scrubGesture)
        }
        .position(metrics.pillCenter)
    }

    private func searchLabel(bright: Bool) -> some View {
        HStack(spacing: PDDesign.pillSpacing) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: PDDesign.pillGlyphSize, weight: .semibold))
                .offset(y: -PDDesign.pillContentRaise)
            Text("搜索")
                .font(.system(size: PDDesign.pillFontSize, weight: .medium))
        }
        .foregroundStyle(bright ? PDDesign.pillDarkTextColor : PDDesign.pillTextColor)
        .offset(y: -PDDesign.pillContentRaise)
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("PDDesktop"))
            .onChanged { value in
                guard store.layout.pages.count > 1 else { return }
                showDotsBriefly()
                let step = PDDesign.pageScrubStep
                let target = Int((value.translation.width / step).rounded())
                let base = scrubBasePage ?? store.page
                if scrubBasePage == nil { scrubBasePage = store.page }
                let next = min(max(base + target, 0), store.layout.pages.count - 1)
                if next != store.page {
                    withAnimation(PDDesign.pageSnap) { store.page = next }
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onEnded { _ in
                scrubBasePage = nil
                showDotsBriefly()
            }
    }

    @State private var scrubBasePage: Int?

    private func showDotsBriefly() {
        showDots = true
        dotsTask?.cancel()
        dotsTask = Task {
            try? await Task.sleep(for: PDDesign.pageDotsLinger)
            if !Task.isCancelled { showDots = false }
        }
    }

    // MARK: 编辑胶囊

    private func editControls(metrics: PDMetrics) -> some View {
        HStack {
            Button(action: {}) {
                editCapsule(title: "编辑")
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                store.endEditing()
            } label: {
                editCapsule(title: "完成")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, metrics.editControlsInset)
        .frame(width: metrics.size.width)
        .position(x: metrics.size.width / 2,
                  y: metrics.editControlsY(statusBarHidden: statusBarHiddenActual))
    }

    private func editCapsule(title: String) -> some View {
        Text(title)
            .font(.system(size: PDDesign.editCapsuleFontSize, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: PDDesign.editCapsuleWidth, height: PDDesign.editCapsuleHeight)
            .pdGlass(isInteractive: true, isCapsule: true)
            .contentShape(.capsule)
    }

    // MARK: 图标格（纯视觉，触摸由中央分发）

    enum IconLocation: Equatable {
        case page(Int)
        case dock
        case folder(String)
    }

    @ViewBuilder
    private func iconCell(item: DeskItem, metrics: PDMetrics, showsLabel: Bool,
                          location: IconLocation) -> some View {
        let isLifted = engine.session?.item.id == item.id && engine.session?.pickedUp == true
        let isMergeTarget = engine.session?.mergeTargetID == item.id && engine.session?.mergeReady == true
        ZStack(alignment: .topLeading) {
            if isMergeTarget {
                RoundedRectangle(cornerRadius: metrics.iconCornerRadius, style: .continuous)
                    .fill(.clear)
                    .frame(width: metrics.iconSize, height: metrics.iconSize)
                    .pdFolderGlass(cornerRadius: metrics.iconCornerRadius)
                    .scaleEffect(PDDesign.mergeTileScale)
                    .position(x: metrics.cellWidth / 2, y: metrics.iconSize / 2)
            }
            // 图标与删除钮同属一个抖动体（iOS 删除钮随图标一起抖）。
            ZStack(alignment: .topLeading) {
                IconContent(item: item, metrics: metrics, showsLabel: showsLabel)
                    .scaleEffect(isMergeTarget
                                 ? (item.kind == .folder ? PDDesign.mergeFolderScale : PDDesign.mergeIconScale)
                                 : 1)
                    .animation(PDDesign.mergeHighlight, value: isMergeTarget)
                    .brightness(touch.pressedID == item.id ? PDDesign.pressBrightness : 0)
                if store.isEditing, location != .dock {
                    MinusBadge(title: item.title)
                        .position(x: (metrics.cellWidth - metrics.iconSize) / 2 + PDDesign.minusBadgeInset,
                                  y: PDDesign.minusBadgeInset)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .opacity(isLifted ? 0 : 1)
            .jiggle(isActive: store.isEditing && !isLifted,
                    seed: JiggleMotion.stableSeed(item.id),
                    anchorY: (metrics.iconSize / 2) / metrics.cellHeight)
        }
        .frame(width: metrics.cellWidth, height: metrics.cellHeight)
    }

    // MARK: 拖起的图标（拖动场景，置顶）

    private func liftedIcon(session: DragSession, metrics: PDMetrics) -> some View {
        IconContent(item: session.item, metrics: metrics, showsLabel: false)
            .scaleEffect(session.dropping ? session.dropScale
                         : (session.pickedUp ? PDDesign.liftedScale : 1))
            .shadow(color: .black.opacity(session.pickedUp ? PDDesign.liftedShadowOpacity : 0),
                    radius: PDDesign.liftedShadowRadius, y: PDDesign.liftedShadowOffset)
            .position(session.location)
            .allowsHitTesting(false)
    }
}

// MARK: - 页点

struct PageDots: View {
    let count: Int
    let current: Int
    let dotSize: Double
    let spacing: Double
    let otherOpacity: Double
    let color: Color

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(color.opacity(index == current ? 1 : otherOpacity))
                    .frame(width: dotSize, height: dotSize)
            }
        }
    }
}
