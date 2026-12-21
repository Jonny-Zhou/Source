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

            TabView(selection: $folderPage) {
                ForEach(0..<pageCount, id: \.self) { page in
                    folderPageView(page: page)
                        .tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: folderMetrics.panel.width, height: folderMetrics.panel.height)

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
            IconContent(item: item, metrics: metrics, showsLabel: true)
                .opacity(lifted ? 0 : 1)
                .jiggle(isActive: store.isEditing && !lifted, seed: 300 + (members.firstIndex(of: app.id) ?? 0))
                .modifier(IconInteraction(
                    item: item, metrics: metrics, location: .folder(folder.id),
                    store: store, engine: engine,
                    onTap: { store.launch(app) },
                    onRemove: {
                        withAnimation(PDDesign.reflow) {
                            store.minusRemoveFromFolder(folderID: folder.id, appID: app.id)
                        }
                    }))
            if store.isEditing {
                MinusBadge(title: app.name) {
                    withAnimation(PDDesign.reflow) {
                        store.minusRemoveFromFolder(folderID: folder.id, appID: app.id)
                    }
                }
                .position(x: (metrics.cellWidth - metrics.iconSize) / 2 + PDDesign.minusBadgeInset,
                          y: PDDesign.minusBadgeInset)
                .opacity(lifted ? 0 : 1)
            }
        }
        .frame(width: metrics.cellWidth, height: metrics.cellHeight)
    }
}
