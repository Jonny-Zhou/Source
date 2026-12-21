//
//  FolderView.swift
//  PureDesk
//
//  打开的文件夹：背景模糊压暗、34pt 标题、玻璃面板 3×3 分页、
//  编辑模式改名与拖动。坐标按 iOS 27 实测（PDFolderMetrics）。
//

import SwiftUI

struct FolderView: View {
    let folder: DeskItem
    let metrics: PDMetrics
    /// 文件夹图标中心（面板从这里放大打开）。
    let sourceCenter: CGPoint
    @ObservedObject var engine: DragEngine

    @EnvironmentObject private var store: DeskStore
    @StateObject private var pager = PagerState()
    @State private var appeared = false
    @State private var folderPage = 0
    @State private var renaming = false
    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool

    private var folderMetrics: PDFolderMetrics { PDFolderMetrics(metrics) }
    private var members: [String] { folder.members ?? [] }
    private var pageCount: Int { max(1, (members.count + 8) / 9) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            backdrop
            title.opacity(appeared ? 1 : 0)
            panel
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .onAppear {
            folderPage = 0
            nameDraft = folder.title
            withAnimation(PDDesign.folderZoom) { appeared = true }
        }
    }

    private var backdrop: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(PDDesign.folderDim)
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .contentShape(.rect)
        .onTapGesture {
            if renaming {
                commitRename()
            } else {
                withAnimation(PDDesign.folderZoom) { store.openFolderID = nil }
            }
        }
    }

    @ViewBuilder
    private var title: some View {
        if renaming {
            HStack(spacing: 8) {
                TextField("文件夹", text: $nameDraft)
                    .font(.system(size: PDDesign.folderTitleSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit { commitRename() }
                if !nameDraft.isEmpty {
                    Button {
                        nameDraft = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PDDesign.folderNameFieldPadding)
            .padding(.vertical, PDDesign.folderNameFieldVerticalPadding)
            .pdGlass(cornerRadius: PDDesign.folderNameFieldCornerRadius)
            .frame(maxWidth: folderMetrics.panel.width)
            .position(x: folderMetrics.panel.minX + folderMetrics.panel.width / 2,
                      y: folderMetrics.titleBaseline - PDDesign.folderTitleSize / 2)
            .onAppear { nameFocused = true }
        } else {
            Text(folder.title)
                .font(.system(size: PDDesign.folderTitleSize, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(PDDesign.labelShadowOpacity),
                        radius: PDDesign.labelShadowRadius)
                .position(x: folderMetrics.titleLeading + titleWidth / 2,
                          y: folderMetrics.titleBaseline - PDDesign.folderTitleSize / 2)
                .onTapGesture {
                    if store.isEditing {
                        nameDraft = folder.title
                        renaming = true
                    }
                }
        }
    }

    private var titleWidth: Double {
        let font = UIFont.systemFont(ofSize: PDDesign.folderTitleSize, weight: .semibold)
        return (folder.title as NSString).size(withAttributes: [.font: font]).width
    }

    private func commitRename() {
        let name = nameDraft.trimmingCharacters(in: .whitespaces)
        store.updateItem(folder.id) { item in
            item.folderName = name.isEmpty ? "文件夹" : name
        }
        renaming = false
        nameFocused = false
    }

    private var panel: some View {
        let scale = appeared ? 1 : metrics.iconSize / folderMetrics.panel.width
        let center = appeared
            ? CGPoint(x: folderMetrics.panel.midX, y: folderMetrics.panel.midY)
            : sourceCenter
        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: folderMetrics.panel.width, height: folderMetrics.panel.height)
                .pdFolderGlass(cornerRadius: folderMetrics.cornerRadius)

            // 自有分页（不用 TabView：分页手势会抢文件夹内图标拖动）。
            // 面板缩放动画中内容尺寸冻结、只做 transform 拉伸（窗口服务器缩放冻结法）。
            HStack(spacing: 0) {
                ForEach(0..<pageCount, id: \.self) { page in
                    folderPageView(page: page)
                        .frame(width: folderMetrics.panel.width,
                               height: folderMetrics.panel.height)
                }
            }
            .offset(x: -Double(folderPage) * folderMetrics.panel.width + pager.dragOffset)
            .frame(width: folderMetrics.panel.width, height: folderMetrics.panel.height,
                   alignment: .leading)
            .clipped()
            .simultaneousGesture(folderPageGesture)

            if pageCount > 1 {
                PageDots(count: pageCount, current: folderPage,
                         dotSize: PDDesign.folderPageDotSize,
                         spacing: PDDesign.folderPageDotSpacing,
                         otherOpacity: PDDesign.folderPageDotDimming,
                         color: .white)
                    .position(x: folderMetrics.panel.width / 2,
                              y: folderMetrics.panel.height - PDDesign.folderPageDotsInset)
            }
        }
        .frame(width: folderMetrics.panel.width, height: folderMetrics.panel.height)
        .scaleEffect(scale)
        .opacity(appeared ? 1 : 0.6)
        .position(center)
    }

    private var folderPageGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named("PDDesktop"))
            .onChanged { value in
                let lifted = engine.session?.pickedUp == true
                _ = pager.handleChanged(
                    translation: value.translation, pageWidth: folderMetrics.panel.width,
                    page: folderPage, pageCount: pageCount, iconLifted: lifted)
                if abs(value.translation.width) > 12 {
                    store.suppressTapsUntil = Date().addingTimeInterval(0.35)
                }
            }
            .onEnded { value in
                if let target = pager.handleEnded(
                    translation: value.translation,
                    predicted: value.predictedEndTranslation,
                    pageWidth: folderMetrics.panel.width,
                    pageCount: pageCount), target != folderPage {
                    withAnimation(PDDesign.pageSnap) { folderPage = target }
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                pager.reset()
            }
    }

    private func folderPageView(page: Int) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(0..<9, id: \.self) { slot in
                let index = page * 9 + slot
                if index < members.count, let app = Catalog.app(members[index]) {
                    let item = DeskItem.app(app.id)
                    folderIcon(item: item, app: app)
                        .position(localCellCenter(slot: slot))
                }
            }
        }
        .frame(width: folderMetrics.panel.width, height: folderMetrics.panel.height)
    }

    private func localCellCenter(slot: Int) -> CGPoint {
        let icon = CGPoint(
            x: folderMetrics.inset + folderMetrics.iconSize / 2 + Double(slot % 3) * folderMetrics.pitch.width,
            y: folderMetrics.verticalInset + folderMetrics.iconSize / 2 + Double(slot / 3) * folderMetrics.pitch.height)
        return CGPoint(x: icon.x, y: icon.y - folderMetrics.iconSize / 2 + folderMetrics.cellHeight / 2)
    }

    @ViewBuilder
    private func folderIcon(item: DeskItem, app: DeskApp) -> some View {
        let lifted = engine.session?.item.appID == app.id && engine.session?.pickedUp == true
        ZStack(alignment: .topLeading) {
            // 图标与删除钮同属一个抖动体。
            ZStack(alignment: .topLeading) {
                IconContent(item: item, metrics: metrics, showsLabel: true)
                if store.isEditing {
                    MinusBadge(title: app.name) {
                        withAnimation(PDDesign.reflow) {
                            store.minusRemoveFromFolder(folderID: folder.id, appID: app.id)
                        }
                    }
                    .position(x: (metrics.cellWidth - metrics.iconSize) / 2 + PDDesign.minusBadgeInset,
                              y: PDDesign.minusBadgeInset)
                }
            }
            .opacity(lifted ? 0 : 1)
            .jiggle(isActive: store.isEditing && !lifted,
                    seed: JiggleMotion.stableSeed(app.id),
                    anchorY: (metrics.iconSize / 2) / metrics.cellHeight)
            .modifier(IconInteraction(
                item: item, metrics: metrics, location: .folder(folder.id),
                store: store, engine: engine,
                onTap: {
                    guard Date() >= store.suppressTapsUntil, !store.isEditing else { return }
                    store.launch(app)
                },
                onRemove: {
                    withAnimation(PDDesign.reflow) {
                        store.minusRemoveFromFolder(folderID: folder.id, appID: app.id)
                    }
                }))
        }
        .frame(width: metrics.cellWidth, height: metrics.cellHeight)
    }
}
