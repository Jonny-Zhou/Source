//
//  Touch.swift
//  PureDesk
//
//  中央触摸分发（窗口服务器式输入）：全桌面只有一个触摸入口，
//  命中判定全部数学计算（图标格、删除钮、Dock、文件夹面板），
//  点按/长按/拖动/翻页/下拉搜索由一个状态机统一裁决。
//
//  27.0.0.3 真机（ZC 客体）触摸层整体失效：翻页、长按进编辑、
//  拖动、Dock 点按全死。.3 的入口是 SwiftUI DragGesture
//  (minimumDistance: 0) 挂在 Color.clear 上——SwiftUI 手势在客体
//  托管环境里被仲裁吞掉，且手势被取消时没有回调，tracking 状态
//  卡死后后续触摸全被旧状态吞掉（图标按压变暗不释放即「卡死」）。
//  27.0.0.4 改 UIKit 原始 touches + UILongPressGestureRecognizer
//  双路入口（与原生控件同路，不走 SwiftUI 手势仲裁）：
//  - touchesBegan/Moved/Ended 驱动状态机，touchesCancelled 必复位；
//  - 长按识别器（0.45s，cancelsTouchesInView=false、同时识别）
//    独立触发进编辑，计时器为第二路，两路互斥守卫；
//  - 每次 began 先硬复位上一轮残留状态，场景失活也复位，
//    卡死状态自愈，永不连锁。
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
    /// 图标点按启动：带图标帧（启动缩放动画的起点）。
    var onLaunch: ((DeskApp, CGRect) -> Void)?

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
    private var startLocation: CGPoint = .zero
    private var lastLocation: CGPoint = .zero
    private var lastSampleDate = Date()
    private var velocity: CGPoint = .zero
    private var startDate = Date()
    private var moved = false
    private var longPressFired = false
    private var startedInFolder = false
    private var longPressTask: Task<Void, Never>?

    // MARK: 触摸入口（UIKit 原始 touches）

    func began(_ location: CGPoint, metrics: PDMetrics,
               store: DeskStore, engine: DragEngine, pager: PagerState) {
        // 上一轮若被取消而残留，先硬复位再开新一轮，防连锁卡死。
        if tracking { resetAll(store: store, engine: engine, pager: pager) }
        guard !store.searchOpen else { return }
        tracking = true
        moved = false
        longPressFired = false
        startDate = Date()
        startLocation = location
        lastLocation = location
        lastSampleDate = Date()
        velocity = .zero
        target = hitTest(location, metrics: metrics, store: store)
        startedInFolder = store.openFolder() != nil
            && PDFolderMetrics(metrics).holds(location)
        if !store.isEditing {
            switch target {
            case .icon(let item, _): pressedID = item.id
            case .folderIcon(_, let appID): pressedID = appID
            default: break
            }
        }
        scheduleLongPressTimer(store: store, engine: engine)
    }

    func moved(_ location: CGPoint, metrics: PDMetrics,
               store: DeskStore, engine: DragEngine, pager: PagerState) {
        guard tracking, !store.searchOpen else { return }
        let now = Date()
        let dt = now.timeIntervalSince(lastSampleDate)
        if dt > 0.001 {
            velocity = CGPoint(x: (location.x - lastLocation.x) / dt,
                               y: (location.y - lastLocation.y) / dt)
        }
        lastLocation = location
        lastSampleDate = now

        let translation = CGSize(width: location.x - startLocation.x,
                                 height: location.y - startLocation.y)
        let dist = hypot(translation.width, translation.height)
        if dist > PDDesign.tapSlop, !moved {
            moved = true
            pressedID = nil
            longPressTask?.cancel()
        }

        if engine.session?.pickedUp == true {
            engine.update(location: location, metrics: metrics, store: store)
            return
        }
        guard moved else { return }

        // 编辑模式：图标起手移动即拾起拖动。
        if store.isEditing, let drag = dragItem() {
            engine.begin(item: drag.item, origin: drag.origin,
                         location: location, store: store)
            engine.update(location: location, metrics: metrics, store: store)
            return
        }

        // 文件夹打开时：面板内横滑翻文件夹页（桌面不翻页，面板外滑动忽略）。
        if store.openFolder() != nil {
            guard startedInFolder else { return }
            _ = folderPager.handleChanged(
                translation: translation,
                pageWidth: PDFolderMetrics(metrics).panel.width,
                page: folderPage, pageCount: folderPageCount(store: store),
                iconLifted: false)
            folderDragOffset = folderPager.dragOffset
            return
        }

        // 桌面：横滑翻页、竖滑下拉搜索（轴向锁定）。
        let axis = pager.handleChanged(
            translation: translation, pageWidth: metrics.size.width,
            page: store.page, pageCount: store.layout.pages.count,
            iconLifted: false)
        if axis == .vertical, !store.isEditing {
            let progress = Self.pullProgress(translation,
                                             isPulling: store.searchPresence > 0)
            if progress > 0 { store.searchPresence = progress }
        }
    }

    func ended(_ location: CGPoint, metrics: PDMetrics,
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

        let translation = CGSize(width: location.x - startLocation.x,
                                 height: location.y - startLocation.y)
        let predicted = CGSize(width: translation.width + velocity.x * 0.28,
                               height: translation.height + velocity.y * 0.28)

        if engine.session?.pickedUp == true {
            engine.end(metrics: metrics, store: store)
            return
        }

        if folderPager.axis != nil {
            if let t = folderPager.handleEnded(
                translation: translation,
                predicted: predicted,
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
                translation: translation,
                predicted: predicted,
                pageWidth: metrics.size.width,
                pageCount: store.layout.pages.count) {
                if targetPage != store.page {
                    withAnimation(PDDesign.pageSnap) { store.page = targetPage }
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                onShowDots?()
            } else if store.searchPresence > 0, !store.searchOpen {
                let opens = translation.height > PDDesign.pullToSearchDistance
                    || predicted.height > PDDesign.searchPullRange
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
        let dist = hypot(translation.width, translation.height)
        guard dist <= PDDesign.tapSlop,
              Date().timeIntervalSince(startDate) < 0.4,
              !longPressFired else { return }
        handleTap(metrics: metrics, store: store)
    }

    /// 触摸被系统/宿主取消：全部状态复位，绝不残留。
    func cancelled(store: DeskStore, engine: DragEngine, pager: PagerState) {
        resetAll(store: store, engine: engine, pager: pager)
    }

    func resetAll(store: DeskStore, engine: DragEngine, pager: PagerState) {
        longPressTask?.cancel()
        longPressTask = nil
        pressedID = nil
        tracking = false
        target = .blank
        moved = false
        longPressFired = false
        velocity = .zero
        if engine.session?.pickedUp == true {
            engine.cancel(store: store)
        }
        pager.reset()
        folderPager.reset()
        folderDragOffset = 0
        if store.searchPresence > 0, !store.searchOpen {
            withAnimation(PDDesign.modeChange) { store.searchPresence = 0 }
        }
    }

    // MARK: 长按（进编辑 / 拾起）

    /// UIKit 长按识别器入口（与计时器双路，守卫互斥）。
    func longPressRecognized(store: DeskStore, engine: DragEngine) {
        fireLongPress(store: store, engine: engine)
    }

    private func scheduleLongPressTimer(store: DeskStore, engine: DragEngine) {
        longPressTask?.cancel()
        let delay = store.isEditing ? PDDesign.pickUpDelay : PDDesign.longPressEditDelay
        longPressTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            fireLongPress(store: store, engine: engine)
        }
    }

    private func fireLongPress(store: DeskStore, engine: DragEngine) {
        guard tracking, !moved, !longPressFired else { return }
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

    // MARK: 点按裁决

    private func handleTap(metrics: PDMetrics, store: DeskStore) {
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
                launch(app, metrics: metrics, store: store)
            }
        case .folderIcon(_, let appID):
            if !store.isEditing, let app = Catalog.app(appID) {
                launch(app, metrics: metrics, store: store)
            }
        case .blank:
            if store.openFolderID != nil {
                withAnimation(PDDesign.folderZoom) { store.openFolderID = nil }
            } else if store.isEditing {
                store.endEditing()
            }
        }
    }

    private func launch(_ app: DeskApp, metrics: PDMetrics, store: DeskStore) {
        if let onLaunch {
            onLaunch(app, iconRect(metrics: metrics, store: store))
        } else {
            store.launch(app)
        }
    }

    /// 当前命中图标的帧（启动缩放动画起点）。
    private func iconRect(metrics: PDMetrics, store: DeskStore) -> CGRect {
        let size = metrics.iconSize
        func rect(center: CGPoint) -> CGRect {
            CGRect(x: center.x - size / 2, y: center.y - size / 2,
                   width: size, height: size)
        }
        switch target {
        case .icon(let item, .dock), .badge(let item, .dock):
            if let i = store.layout.dock.firstIndex(where: { $0.id == item.id }) {
                return rect(center: metrics.dockIconCenter(
                    at: i, count: store.layout.dock.count))
            }
        case .icon(let item, .page(let page)), .badge(let item, .page(let page)):
            if page < store.layout.pages.count {
                for placed in Packer.place(store.layout.pages[page])
                where placed.item.id == item.id {
                    return rect(center: metrics.iconCenter(col: placed.col, row: placed.row))
                }
            }
        case .folderIcon(_, let appID), .folderBadge(_, let appID):
            if let folder = store.openFolder(),
               let index = (folder.members ?? []).firstIndex(of: appID) {
                let slot = index % 9
                return rect(center: PDFolderMetrics(metrics).cellCenter(at: slot))
            }
        default:
            break
        }
        return rect(center: lastLocation)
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

// MARK: - UIKit 触摸面

/// 全屏触摸面：原始 touches 驱动状态机，长按识别器独立触发进编辑。
/// 不走 SwiftUI 手势仲裁，宿主/系统取消触摸时 touchesCancelled 必复位。
struct TouchSurface: UIViewRepresentable {
    var controller: TouchController
    var metrics: PDMetrics
    var store: DeskStore
    var engine: DragEngine
    var pager: PagerState

    func makeUIView(context: Context) -> TouchSurfaceView {
        let view = TouchSurfaceView()
        view.configure(controller: controller, metrics: metrics,
                       store: store, engine: engine, pager: pager)
        return view
    }

    func updateUIView(_ view: TouchSurfaceView, context: Context) {
        view.configure(controller: controller, metrics: metrics,
                       store: store, engine: engine, pager: pager)
    }
}

final class TouchSurfaceView: UIView, UIGestureRecognizerDelegate {
    private weak var controller: TouchController?
    private weak var store: DeskStore?
    private weak var engine: DragEngine?
    private weak var pager: PagerState?
    private var metrics: PDMetrics?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = false
        let longPress = UILongPressGestureRecognizer(
            target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = PDDesign.longPressEditDelay
        longPress.allowableMovement = PDDesign.tapSlop
        longPress.cancelsTouchesInView = false
        longPress.delegate = self
        addGestureRecognizer(longPress)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(controller: TouchController, metrics: PDMetrics,
                   store: DeskStore, engine: DragEngine, pager: PagerState) {
        self.controller = controller
        self.metrics = metrics
        self.store = store
        self.engine = engine
        self.pager = pager
    }

    private var ready: (TouchController, PDMetrics, DeskStore, DragEngine, PagerState)? {
        guard let controller, let metrics, let store, let engine, let pager else { return nil }
        return (controller, metrics, store, engine, pager)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let r = ready else { return }
        r.0.began(touch.location(in: self), metrics: r.1, store: r.2, engine: r.3, pager: r.4)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let r = ready else { return }
        r.0.moved(touch.location(in: self), metrics: r.1, store: r.2, engine: r.3, pager: r.4)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let r = ready else { return }
        r.0.ended(touch.location(in: self), metrics: r.1, store: r.2, engine: r.3, pager: r.4)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let r = ready else { return }
        r.0.cancelled(store: r.2, engine: r.3, pager: r.4)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let r = ready else { return }
        r.0.longPressRecognized(store: r.2, engine: r.3)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
