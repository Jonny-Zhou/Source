//
//  Touch.swift
//  PureDesk
//
//  中央触摸分发（窗口服务器式输入）：全桌面只有一个手势入口，
//  命中判定全部数学计算（图标格、删除钮、Dock、文件夹面板），
//  点按/长按/拖动/翻页/下拉搜索由一个状态机统一裁决。
//
//  27.0.0.2 真机「长按进不了编辑、什么都操作不了」的根源：图标
//  Button+contextMenu、空白 onLongPressGesture、分页 simultaneous
//  DragGesture 三路手势互相抢仲裁，长按识别器被饿死，编辑永远进不去。
//  中央分发后没有任何手势竞争：长按 0.45s 必进编辑，编辑中按住
//  0.15s 或移动即拾起，松手必收尾。
//

import SwiftUI
import UIKit

@MainActor
final class TouchController: ObservableObject {
    /// 按压变暗的图标（非编辑模式点按反馈）。
    @Published var pressedID: String?
    /// 打开文件夹的当前页（桌面状态机统一驱动，FolderView 只渲染）。
    @Published var folderPage = 0
    @Published var folderDragOffset: Double = 0

    var onRemove: ((DeskItem) -> Void)?
    var onOpenSearch: (() -> Void)?
    var onShowDots: (() -> Void)?

    private let folderPager = PagerState()

    enum Target {
        case icon(DeskItem, DesktopView.IconLocation)
        case badge(DeskItem, DesktopView.IconLocation)
        case folderIcon(folderID: String, appID: String)
        case folderBadge(folderID: String, appID: String)
        case blank
    }

    private var tracking = false
    private var target: Target = .blank
    private var lastLocation: CGPoint = .zero
    private var startDate = Date()
    private var moved = false
    private var longPressFired = false
    private var startedInFolder = false
    private var longPressTask: Task<Void, Never>?

    // MARK: 手势入口

    func changed(_ value: DragGesture.Value, metrics: PDMetrics,
                 store: DeskStore, engine: DragEngine, pager: PagerState) {
        guard !store.searchOpen else { return }
        lastLocation = value.location

        if !tracking {
            tracking = true
            moved = false
            longPressFired = false
            startDate = Date()
            target = hitTest(value.startLocation, metrics: metrics, store: store)
            startedInFolder = store.openFolder() != nil
                && PDFolderMetrics(metrics).holds(value.startLocation)
            if !store.isEditing {
                switch target {
                case .icon(let item, _): pressedID = item.id
                case .folderIcon(_, let appID): pressedID = appID
                default: break
                }
            }
            scheduleLongPress(store: store, engine: engine)
        }

        let dist = hypot(value.translation.width, value.translation.height)
        if dist > PDDesign.tapSlop, !moved {
            moved = true
            pressedID = nil
            longPressTask?.cancel()
        }

        if engine.session?.pickedUp == true {
            engine.update(location: value.location, metrics: metrics, store: store)
            return
        }
        guard moved else { return }

        // 编辑模式：图标起手移动即拾起拖动。
        if store.isEditing, let drag = dragItem() {
            engine.begin(item: drag.item, origin: drag.origin,
                         location: value.location, store: store)
            engine.update(location: value.location, metrics: metrics, store: store)
            return
        }

        // 文件夹打开时：面板内横滑翻文件夹页（桌面不翻页，面板外滑动忽略）。
        if store.openFolder() != nil {
            guard startedInFolder else { return }
            _ = folderPager.handleChanged(
                translation: value.translation,
                pageWidth: PDFolderMetrics(metrics).panel.width,
                page: folderPage, pageCount: folderPageCount(store: store),
                iconLifted: false)
            folderDragOffset = folderPager.dragOffset
            return
        }

        // 桌面：横滑翻页、竖滑下拉搜索（轴向锁定）。
        let axis = pager.handleChanged(
            translation: value.translation, pageWidth: metrics.size.width,
            page: store.page, pageCount: store.layout.pages.count,
            iconLifted: false)
        if axis == .vertical, !store.isEditing {
            let progress = Self.pullProgress(value.translation,
                                             isPulling: store.searchPresence > 0)
            if progress > 0 { store.searchPresence = progress }
        }
    }

    func ended(_ value: DragGesture.Value, metrics: PDMetrics,
               store: DeskStore, engine: DragEngine, pager: PagerState) {
        longPressTask?.cancel()
        pressedID = nil
        defer {
            tracking = false
            target = .blank
            moved = false
            longPressFired = false
        }
        guard tracking else { return }

        if engine.session?.pickedUp == true {
            engine.end(metrics: metrics, store: store)
            return
        }

        if folderPager.axis != nil {
            if let t = folderPager.handleEnded(
                translation: value.translation,
                predicted: value.predictedEndTranslation,
                pageWidth: PDFolderMetrics(metrics).panel.width,
                pageCount: folderPageCount(store: store)), t != folderPage {
                withAnimation(PDDesign.pageSnap) { folderPage = t }
                UISelectionFeedbackGenerator().selectionChanged()
            }
            folderPager.reset()
            folderDragOffset = 0
            return
        }

        if pager.axis != nil {
            if let targetPage = pager.handleEnded(
                translation: value.translation,
                predicted: value.predictedEndTranslation,
                pageWidth: metrics.size.width,
                pageCount: store.layout.pages.count) {
                if targetPage != store.page {
                    withAnimation(PDDesign.pageSnap) { store.page = targetPage }
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                onShowDots?()
            } else if store.searchPresence > 0, !store.searchOpen {
                let opens = value.translation.height > PDDesign.pullToSearchDistance
                    || value.predictedEndTranslation.height > PDDesign.searchPullRange
                if opens {
                    onOpenSearch?()
                } else {
                    withAnimation(PDDesign.modeChange) { store.searchPresence = 0 }
                }
            }
            pager.reset()
            return
        }

        // 点按：位移小、时长短、长按未触发。
        let dist = hypot(value.translation.width, value.translation.height)
        guard dist <= PDDesign.tapSlop,
              Date().timeIntervalSince(startDate) < 0.4,
              !longPressFired else { return }
        handleTap(store: store)
    }

    // MARK: 长按（进编辑 / 拾起）

    private func scheduleLongPress(store: DeskStore, engine: DragEngine) {
        longPressTask?.cancel()
        let delay = store.isEditing ? PDDesign.pickUpDelay : PDDesign.longPressEditDelay
        longPressTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, tracking, !moved else { return }
            longPressFired = true
            pressedID = nil
            if !store.isEditing {
                store.beginEditing()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            if let drag = dragItem() {
                engine.begin(item: drag.item, origin: drag.origin,
                             location: lastLocation, store: store)
            }
        }
    }

    // MARK: 点按裁决

    private func handleTap(store: DeskStore) {
        switch target {
        case .badge(let item, _):
            onRemove?(item)
        case .folderBadge(let folderID, let appID):
            withAnimation(PDDesign.reflow) {
                store.minusRemoveFromFolder(folderID: folderID, appID: appID)
            }
        case .icon(let item, _):
            if item.kind == .folder {
                withAnimation(PDDesign.folderZoom) { store.openFolderID = item.id }
            } else if !store.isEditing, let app = Catalog.app(item.appID ?? "") {
                store.launch(app)
            }
        case .folderIcon(_, let appID):
            if !store.isEditing, let app = Catalog.app(appID) {
                store.launch(app)
            }
        case .blank:
            if store.openFolderID != nil {
                withAnimation(PDDesign.folderZoom) { store.openFolderID = nil }
            } else if store.isEditing {
                store.endEditing()
            }
        }
    }

    // MARK: 命中判定（数学计算，不靠视图手势）

    private func hitTest(_ point: CGPoint, metrics: PDMetrics, store: DeskStore) -> Target {
        if let folder = store.openFolder() {
            let fm = PDFolderMetrics(metrics)
            guard fm.holds(point) else { return .blank }
            let members = folder.members ?? []
            let page = min(folderPage, max(folderPageCount(store: store) - 1, 0))
            for slot in 0..<9 {
                let index = page * 9 + slot
                guard index < members.count else { break }
                let center = fm.cellCenter(at: slot)
                if store.isEditing {
                    let badge = badgeCenter(cellCenter: center, metrics: metrics)
                    if hypot(point.x - badge.x, point.y - badge.y) < 24 {
                        return .folderBadge(folderID: folder.id, appID: members[index])
                    }
                }
                if abs(point.x - center.x) < metrics.cellWidth / 2,
                   abs(point.y - center.y) < metrics.cellHeight / 2 {
                    return .folderIcon(folderID: folder.id, appID: members[index])
                }
            }
            return .blank
        }

        for (i, item) in store.layout.dock.enumerated() {
            let c = metrics.dockIconCenter(at: i, count: store.layout.dock.count)
            if abs(point.x - c.x) < metrics.cellWidth / 2,
               abs(point.y - c.y) < metrics.dockFrame.height / 2 {
                return .icon(item, .dock)
            }
        }

        if store.page < store.layout.pages.count {
            for placed in Packer.place(store.layout.pages[store.page]) {
                let center = metrics.cellCenter(col: placed.col, row: placed.row)
                if store.isEditing {
                    let badge = badgeCenter(cellCenter: center, metrics: metrics)
                    if hypot(point.x - badge.x, point.y - badge.y) < 24 {
                        return .badge(placed.item, .page(store.page))
                    }
                }
                if abs(point.x - center.x) < metrics.cellWidth / 2,
                   abs(point.y - center.y) < metrics.cellHeight / 2 {
                    return .icon(placed.item, .page(store.page))
                }
            }
        }
        return .blank
    }

    /// 删除钮圆心（与 MinusBadge 的 .position 同一公式）。
    private func badgeCenter(cellCenter: CGPoint, metrics: PDMetrics) -> CGPoint {
        CGPoint(x: cellCenter.x - metrics.cellWidth / 2
                    + (metrics.cellWidth - metrics.iconSize) / 2 + PDDesign.minusBadgeInset,
                y: cellCenter.y - metrics.cellHeight / 2 + PDDesign.minusBadgeInset)
    }

    private func folderPageCount(store: DeskStore) -> Int {
        max(1, ((store.openFolder()?.members ?? []).count + 8) / 9)
    }

    private func dragItem() -> (item: DeskItem, origin: DragOrigin)? {
        switch target {
        case .icon(let item, let location):
            return (item, origin(location))
        case .badge(let item, let location):
            return (item, origin(location))
        case .folderIcon(let folderID, let appID):
            return (.app(appID), .folder(folderID))
        case .folderBadge(let folderID, let appID):
            return (.app(appID), .folder(folderID))
        case .blank:
            return nil
        }
    }

    private func origin(_ location: DesktopView.IconLocation) -> DragOrigin {
        switch location {
        case .page(let page): return .page(page)
        case .dock: return .dock
        case .folder(let id): return .folder(id)
        }
    }

    private static func pullProgress(_ translation: CGSize, isPulling: Bool) -> Double {
        guard translation.height > 0,
              isPulling || abs(translation.width) < translation.height * 0.6 else { return 0 }
        return min(translation.height / PDDesign.searchPullRange, 1)
    }
}
