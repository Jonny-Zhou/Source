//
//  DesktopView.swift
//  PureDesk
//
//  iOS 27 主屏幕：壁纸、分页网格、Dock、搜索胶囊、编辑模式、拖动与文件夹。
//  坐标全部来自 PDMetrics（SpringBoard 实测），玻璃与动画全走系统。
//

import SwiftUI
import UIKit

struct DesktopView: View {
    @EnvironmentObject private var store: DeskStore
    @Environment(\.colorScheme) private var colorScheme

    @StateObject private var engine = DragEngine()
    @State private var showDots = false
    @State private var dotsTask: Task<Void, Never>?
    @State private var removalTarget: DeskItem?

    var body: some View {
        GeometryReader { geo in
            let metrics = PDMetrics(size: geo.size, safeArea: geo.safeAreaInsets)
            ZStack(alignment: .topLeading) {
                wallpaper(metrics: metrics)

                pages(metrics: metrics)
                    .scaleEffect(1 - (1 - PDDesign.searchScale) * store.searchPresence)
                    .blur(radius: PDDesign.searchBlur * store.searchPresence)

                dock(metrics: metrics)
                    .opacity(1 - store.searchPresence)

                pillRow(metrics: metrics)
                    .opacity(1 - store.searchPresence)

                if store.isEditing {
                    editControls(metrics: metrics)
                        .transition(.opacity)
                }

                if let folder = store.openFolder() {
                    FolderView(folder: folder, metrics: metrics,
                               sourceCenter: folderSourceCenter(folder, metrics: metrics),
                               engine: engine)
                        .transition(.opacity)
                }

                if let session = engine.session {
                    liftedIcon(session: session, metrics: metrics)
                }

                if store.searchOpen || store.searchPresence > 0 {
                    SearchView(metrics: metrics)
                }
            }
            .frame(width: metrics.size.width, height: metrics.size.height)
            .coordinateSpace(name: "PDDesktop")
            .statusBarHidden(store.isEditing)
        }
        .ignoresSafeArea()
        .fullScreenCover(isPresented: $store.settingsOpen) {
            SettingsView()
        }
        .fullScreenCover(isPresented: $store.wallpaperPickerOpen) {
            WallpaperPickerView()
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

    // MARK: 壁纸

    private func wallpaper(metrics: PDMetrics) -> some View {
        ZStack {
            LinearGradient(colors: store.wallpaper.colors(dark: colorScheme == .dark),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(colorScheme == .dark ? 0.10 : 0.28), .clear],
                           center: UnitPoint(x: 0.72, y: 0.16),
                           startRadius: 10, endRadius: metrics.size.width * 0.9)
            if colorScheme == .dark {
                Color.black.opacity(PDDesign.wallpaperDimming * 0.4)
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .contentShape(.rect)
        .onTapGesture {
            if store.openFolderID != nil {
                withAnimation(PDDesign.folderZoom) { store.openFolderID = nil }
            } else if store.isEditing {
                store.endEditing()
            }
        }
        .onLongPressGesture {
            if store.openFolderID == nil {
                store.beginEditing()
            }
        }
    }

    // MARK: 页面

    private func pages(metrics: PDMetrics) -> some View {
        TabView(selection: $store.page) {
            ForEach(Array(store.layout.pages.enumerated()), id: \.offset) { pageIndex, items in
                pageView(items: items, pageIndex: pageIndex, metrics: metrics)
                    .tag(pageIndex)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .onChange(of: store.page) { _ in
            showDotsBriefly()
        }
        .simultaneousGesture(pullDownSearch, including: store.isEditing ? .subviews : .all)
    }

    private func pageView(items: [DeskItem], pageIndex: Int, metrics: PDMetrics) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(.rect)
                .onTapGesture {
                    if store.isEditing { store.endEditing() }
                }
                .onLongPressGesture { store.beginEditing() }

            ForEach(Packer.place(items)) { placed in
                iconCell(item: placed.item, metrics: metrics, showsLabel: true,
                         location: .page(pageIndex), seed: placed.slotIndex)
                    .position(metrics.cellCenter(col: placed.col, row: placed.row))
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
    }

    // MARK: Dock

    private func dock(metrics: PDMetrics) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: metrics.dockFrame.width, height: metrics.dockFrame.height)
                .pdGlass(cornerRadius: metrics.dockCornerRadius, style: .dock)
                .contentShape(.rect)
                .onTapGesture {
                    if store.isEditing { store.endEditing() }
                }
                .onLongPressGesture { store.beginEditing() }
                .position(x: metrics.dockFrame.midX, y: metrics.dockFrame.midY)

            ForEach(Array(store.layout.dock.enumerated()), id: \.element.id) { index, item in
                iconCell(item: item, metrics: metrics, showsLabel: false,
                         location: .dock, seed: 100 + index)
                    .position(metrics.dockIconCenter(at: index, count: store.layout.dock.count))
            }
        }
    }

    // MARK: 搜索胶囊与页点

    private func pillRow(metrics: PDMetrics) -> some View {
        let bright = store.wallpaper.bottomBrightness(dark: colorScheme == .dark) > PDDesign.brightBackdrop
        let dotsVisible = (showDots || store.isEditing) && store.layout.pages.count > 1
        return Group {
            Group {
                Button {
                    openSearch()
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
                    store.page = next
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
            Menu {
                Button {
                    store.wallpaperPickerOpen = true
                } label: {
                    Label("编辑壁纸", systemImage: "photo.on.rectangle")
                }
            } label: {
                editCapsule(title: "编辑")
            }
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
        .position(x: metrics.size.width / 2, y: metrics.editControlsCenterY)
    }

    private func editCapsule(title: String) -> some View {
        Text(title)
            .font(.system(size: PDDesign.editCapsuleFontSize, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: PDDesign.editCapsuleWidth, height: PDDesign.editCapsuleHeight)
            .pdGlass(isInteractive: true, isCapsule: true)
            .contentShape(.capsule)
    }

    // MARK: 图标格

    enum IconLocation: Equatable {
        case page(Int)
        case dock
        case folder(String)
    }

    @ViewBuilder
    private func iconCell(item: DeskItem, metrics: PDMetrics, showsLabel: Bool,
                          location: IconLocation, seed: Int) -> some View {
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
            IconContent(item: item, metrics: metrics, showsLabel: showsLabel)
                .scaleEffect(isMergeTarget
                             ? (item.kind == .folder ? PDDesign.mergeFolderScale : PDDesign.mergeIconScale)
                             : 1)
                .animation(PDDesign.mergeHighlight, value: isMergeTarget)
                .opacity(isLifted ? 0 : 1)
                .jiggle(isActive: store.isEditing && !isLifted, seed: seed)
                .modifier(IconInteraction(
                    item: item, metrics: metrics, location: location,
                    store: store, engine: engine,
                    onTap: { tap(item) },
                    onRemove: { removalTarget = item }))
            if store.isEditing, location != .dock {
                MinusBadge(title: item.title) { removalTarget = item }
                    .position(x: (metrics.cellWidth - metrics.iconSize) / 2 + PDDesign.minusBadgeInset,
                              y: PDDesign.minusBadgeInset)
                    .opacity(isLifted ? 0 : 1)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: metrics.cellWidth, height: metrics.cellHeight)
    }

    private func tap(_ item: DeskItem) {
        if store.isEditing {
            if item.kind == .folder {
                withAnimation(PDDesign.folderZoom) { store.openFolderID = item.id }
            }
            return
        }
        switch item.kind {
        case .folder:
            withAnimation(PDDesign.folderZoom) { store.openFolderID = item.id }
        case .app:
            if let app = Catalog.app(item.appID ?? "") {
                store.launch(app)
            }
        }
    }

    // MARK: 拖起的图标

    private func liftedIcon(session: DragSession, metrics: PDMetrics) -> some View {
        IconContent(item: session.item, metrics: metrics, showsLabel: false)
            .scaleEffect(session.dropping ? session.dropScale
                         : (session.pickedUp ? PDDesign.liftedScale : 1))
            .shadow(color: .black.opacity(session.pickedUp ? PDDesign.liftedShadowOpacity : 0),
                    radius: PDDesign.liftedShadowRadius, y: PDDesign.liftedShadowOffset)
            .position(session.location)
            .allowsHitTesting(false)
    }

    // MARK: 下拉搜索

    @GestureState private var pull: Double = 0

    private var pullDownSearch: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .updating($pull) { value, pull, _ in
                pull = Self.pullProgress(value.translation, isPulling: pull > 0)
            }
            .onChanged { value in
                let progress = Self.pullProgress(value.translation, isPulling: store.searchPresence > 0)
                if progress > 0 {
                    store.searchPresence = progress
                }
            }
            .onEnded { value in
                let opens = value.translation.height > PDDesign.pullToSearchDistance
                    || value.predictedEndTranslation.height > PDDesign.searchPullRange
                if opens {
                    openSearch()
                } else {
                    withAnimation(PDDesign.modeChange) { store.searchPresence = 0 }
                }
            }
    }

    private static func pullProgress(_ translation: CGSize, isPulling: Bool) -> Double {
        guard translation.height > 0,
              isPulling || abs(translation.width) < translation.height * 0.6 else { return 0 }
        return min(translation.height / PDDesign.searchPullRange, 1)
    }

    func openSearch() {
        withAnimation(PDDesign.modeChange) {
            store.searchOpen = true
            store.searchPresence = 1
        }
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
