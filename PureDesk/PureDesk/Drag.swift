//
//  Drag.swift
//  PureDesk
//
//  编辑模式的拖动：拾起、让位、合并成文件夹、边缘翻页、进出文件夹、Dock 互拖。
//  时序与距离全部按 SpringBoard 参数（PDDesign）。
//

import SwiftUI
import UIKit

enum DragOrigin: Equatable {
    case page(Int)
    case dock
    case folder(String)
}

struct DragSession {
    var item: DeskItem
    var origin: DragOrigin
    var location: CGPoint
    var pickedUp = false
    var mergeTargetID: String?
    var mergeReady = false
    var dropping = false
    var dropScale: Double = 1
}

/// 拖动引擎：持有会话与各路悬停计时。
@MainActor
final class DragEngine: ObservableObject {
    @Published var session: DragSession?

    private var reflowTask: Task<Void, Never>?
    private var mergeTask: Task<Void, Never>?
    private var folderOpenTask: Task<Void, Never>?
    private var folderLeaveTask: Task<Void, Never>?
    private var pageTurnTask: Task<Void, Never>?
    private var hoverKey: String = ""
    private var mergeCandidate: String?
    private var inFolderZone = false

    func begin(item: DeskItem, origin: DragOrigin, location: CGPoint, store: DeskStore) {
        cancelTimers()
        hoverKey = ""
        mergeCandidate = nil
        inFolderZone = false
        var session = DragSession(item: item, origin: origin, location: location)
        session.pickedUp = true
        self.session = session
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // 从文件夹里拾起：先把成员摘下，文件夹留着。
        if case .folder(let folderID) = origin, item.kind == .app, let appID = item.appID {
            store.updateItem(folderID) { folder in
                folder.members?.removeAll { $0 == appID }
            }
        }
    }

    func update(location: CGPoint, metrics: PDMetrics, store: DeskStore) {
        guard var session, session.pickedUp, !session.dropping else { return }
        session.location = location
        self.session = session

        let folderMetrics = PDFolderMetrics(metrics)
        let folderOpen = store.openFolder() != nil
        let inFolder = folderOpen && folderMetrics.holds(location)

        if inFolder {
            folderLeaveTask?.cancel()
            folderLeaveTask = nil
            if !inFolderZone {
                inFolderZone = true
                enterFolder(session: session, folderMetrics: folderMetrics, location: location, store: store)
            } else {
                folderHover(session: session, folderMetrics: folderMetrics, location: location, store: store)
            }
            clearMerge()
            return
        }
        if inFolderZone {
            // 还在文件夹打开状态但手指出了面板：等 500ms 关文件夹。
            if folderOpen {
                scheduleFolderLeave(store: store)
            } else {
                inFolderZone = false
            }
        }

        updateMerge(session: session, metrics: metrics, store: store)
        if self.session?.mergeReady == true {
            reflowTask?.cancel()
            hoverKey = "merge"
            return
        }
        updateReflow(session: session, metrics: metrics, store: store)
        updatePageTurn(session: session, metrics: metrics, store: store)
    }

    func end(metrics: PDMetrics, store: DeskStore) {
        guard var session, session.pickedUp else { return }
        cancelTimers()
        ensurePlaced(session: session, metrics: metrics, store: store)

        // 合并落点
        if session.mergeReady, let targetID = session.mergeTargetID,
           let target = store.item(targetID) {
            withAnimation(PDDesign.reflow) {
                _ = store.removeItem(session.item.id)
                store.merge(session.item, into: target)
            }
            let center = center(of: target.id, metrics: metrics, store: store) ?? session.location
            session.dropping = true
            session.dropScale = PDDesign.intoFolderScale
            withAnimation(PDDesign.drop) {
                session.location = center
                self.session = session
            }
            finishAfterDrop(store: store)
            return
        }

        // 普通落点：条目已在拖动中实时让位到目标位置，飞回它的格子。
        let center = center(of: session.item.id, metrics: metrics, store: store) ?? session.location
        session.dropping = true
        withAnimation(PDDesign.drop) {
            session.location = center
            self.session = session
        }
        finishAfterDrop(store: store)
    }

    func cancel(store: DeskStore) {
        cancelTimers()
        if let session {
            ensurePlaced(session: session, metrics: nil, store: store)
        }
        session = nil
    }

    /// 条目不在布局里时（刚从文件夹摘下还没落位）把它放回去，防丢。
    private func ensurePlaced(session: DragSession, metrics: PDMetrics?, store: DeskStore) {
        if store.item(session.item.id) != nil { return }
        if let appID = session.item.appID,
           let folder = store.openFolder(), (folder.members ?? []).contains(appID) {
            return
        }
        if case .folder(let folderID) = session.origin, let appID = session.item.appID,
           store.openFolderID == folderID {
            store.updateItem(folderID) { item in
                var members = item.members ?? []
                if !members.contains(appID) { members.append(appID) }
                item.members = members
            }
            return
        }
        if let metrics, metrics.dockContains(session.location), store.layout.dock.count < 4 {
            store.insertIntoDock(session.item, index: Int.max)
            return
        }
        let index = metrics.map { m -> Int in
            let slot = m.gridIndex(nearest: session.location)
            return slot.row * 4 + slot.col
        } ?? Int.max
        store.insert(session.item, page: store.page, index: index)
    }

    // MARK: 让位

    private func updateReflow(session: DragSession, metrics: PDMetrics, store: DeskStore) {
        let location = session.location
        if metrics.dockContains(location) {
            let index = dockIndex(at: location, metrics: metrics, store: store)
            let key = "dock-\(index)"
            guard key != hoverKey else { return }
            hoverKey = key
            scheduleReflow {
                self.moveToDock(session: session, index: index, store: store)
            }
            return
        }
        let slot = metrics.gridIndex(nearest: location)
        let key = "page-\(store.page)-\(slot.row * 4 + slot.col)"
        guard key != hoverKey else { return }
        hoverKey = key
        scheduleReflow {
            self.moveToPage(session: session, page: store.page,
                            index: slot.row * 4 + slot.col, store: store)
        }
    }

    private func scheduleReflow(_ action: @escaping () -> Void) {
        reflowTask?.cancel()
        reflowTask = Task {
            try? await Task.sleep(for: PDDesign.reflowDelay)
            if !Task.isCancelled { action() }
        }
    }

    private func moveToPage(session: DragSession, page: Int, index: Int, store: DeskStore) {
        guard let item = store.removeItem(session.item.id) ?? Optional(session.item) else { return }
        withAnimation(PDDesign.reflow) {
            store.insert(item, page: page, index: index)
        }
    }

    private func moveToDock(session: DragSession, index: Int, store: DeskStore) {
        let inDock = store.layout.dock.contains { $0.id == session.item.id }
        guard inDock || store.layout.dock.count < 4 else { return }
        guard let item = store.removeItem(session.item.id) ?? Optional(session.item) else { return }
        withAnimation(PDDesign.reflow) {
            store.insertIntoDock(item, index: index)
        }
    }

    private func dockIndex(at location: CGPoint, metrics: PDMetrics, store: DeskStore) -> Int {
        let count = store.layout.dock.count
        guard count > 0 else { return 0 }
        let centers = (0..<count).map { metrics.dockIconCenter(at: $0, count: count) }
        let axis = metrics.isLandscape ? location.y : location.x
        var best = count - 1
        var bestDistance = Double.greatestFiniteMagnitude
        for (i, center) in centers.enumerated() {
            let c = metrics.isLandscape ? center.y : center.x
            let d = abs(c - axis)
            if d < bestDistance {
                bestDistance = d
                best = i
            }
        }
        // 过了最后一个图标中心就插到末尾。
        let last = metrics.isLandscape ? centers[count - 1].y : centers[count - 1].x
        if axis > last + 10 { return count }
        return best
    }

    // MARK: 合并

    private func updateMerge(session: DragSession, metrics: PDMetrics, store: DeskStore) {
        guard session.item.kind == .app else { return }
        let location = session.location
        let zone = PDDesign.mergeZone * metrics.iconSize
        var candidate: String?
        var bestDistance = zone

        func consider(id: String, center: CGPoint) {
            guard id != session.item.id else { return }
            let d = hypot(center.x - location.x, center.y - location.y)
            if d < bestDistance {
                bestDistance = d
                candidate = id
            }
        }

        if store.page < store.layout.pages.count {
            for placed in Packer.place(store.layout.pages[store.page]) {
                consider(id: placed.item.id,
                         center: metrics.iconCenter(col: placed.col, row: placed.row))
            }
        }
        for (i, item) in store.layout.dock.enumerated() {
            consider(id: item.id,
                     center: metrics.dockIconCenter(at: i, count: store.layout.dock.count))
        }

        if candidate != mergeCandidate {
            mergeCandidate = candidate
            mergeTask?.cancel()
            folderOpenTask?.cancel()
            if var s = self.session {
                s.mergeTargetID = candidate
                s.mergeReady = false
                self.session = s
            }
            if let candidate {
                mergeTask = Task {
                    try? await Task.sleep(for: PDDesign.mergeDelay)
                    if !Task.isCancelled, var s = self.session, s.mergeTargetID == candidate {
                        s.mergeReady = true
                        self.session = s
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
                if store.item(candidate)?.kind == .folder {
                    folderOpenTask = Task {
                        try? await Task.sleep(for: PDDesign.folderHoverOpenDelay)
                        if !Task.isCancelled {
                            withAnimation(PDDesign.folderZoom) {
                                store.openFolderID = candidate
                            }
                        }
                    }
                }
            }
        }
    }

    private func clearMerge() {
        mergeCandidate = nil
        mergeTask?.cancel()
        folderOpenTask?.cancel()
        if var s = session, s.mergeTargetID != nil {
            s.mergeTargetID = nil
            s.mergeReady = false
            session = s
        }
    }

    // MARK: 文件夹内

    private func enterFolder(session: DragSession, folderMetrics: PDFolderMetrics,
                             location: CGPoint, store: DeskStore) {
        guard let folder = store.openFolder(), session.item.kind == .app,
              let appID = session.item.appID else { return }
        let index = folderMetrics.index(nearest: location)
        hoverKey = "folder-\(index)"
        withAnimation(PDDesign.reflow) {
            _ = store.removeItem(session.item.id)
            store.updateItem(folder.id) { item in
                var members = item.members ?? []
                members.removeAll { $0 == appID }
                members.insert(appID, at: min(index, members.count))
                item.members = members
            }
        }
    }

    private func folderHover(session: DragSession, folderMetrics: PDFolderMetrics,
                             location: CGPoint, store: DeskStore) {
        guard let folder = store.openFolder(), let appID = session.item.appID else { return }
        let index = folderMetrics.index(nearest: location)
        let key = "folder-\(index)"
        guard key != hoverKey else { return }
        hoverKey = key
        scheduleReflow {
            withAnimation(PDDesign.reflow) {
                store.updateItem(folder.id) { item in
                    var members = item.members ?? []
                    members.removeAll { $0 == appID }
                    members.insert(appID, at: min(index, members.count))
                    item.members = members
                }
            }
        }
    }

    private func scheduleFolderLeave(store: DeskStore) {
        guard folderLeaveTask == nil else { return }
        let folderID = store.openFolderID
        let appID = session?.item.appID
        folderLeaveTask = Task {
            try? await Task.sleep(for: PDDesign.folderLeaveDelay)
            if !Task.isCancelled {
                inFolderZone = false
                folderLeaveTask = nil
                // 成员已在文件夹里的话先摘出来，落点由桌面让位决定。
                if let folderID, let appID {
                    store.updateItem(folderID) { item in
                        item.members?.removeAll { $0 == appID }
                    }
                }
                withAnimation(PDDesign.folderZoom) {
                    store.openFolderID = nil
                }
                hoverKey = ""
            }
        }
    }

    // MARK: 翻页

    private func updatePageTurn(session: DragSession, metrics: PDMetrics, store: DeskStore) {
        let x = session.location.x
        let atLeft = x < PDDesign.pageTurnEdge
        let atRight = x > metrics.size.width - PDDesign.pageTurnEdge
        guard atLeft || atRight else {
            pageTurnTask?.cancel()
            pageTurnTask = nil
            return
        }
        guard pageTurnTask == nil else { return }
        pageTurnTask = Task {
            try? await Task.sleep(for: PDDesign.pageTurnDelay)
            if !Task.isCancelled {
                turnPage(left: atLeft, session: session, store: store)
                pageTurnTask = nil
                if let s = self.session {
                    updatePageTurn(session: s, metrics: metrics, store: store)
                }
            }
        }
    }

    private func turnPage(left: Bool, session: DragSession, store: DeskStore) {
        if left {
            guard store.page > 0 else { return }
            withAnimation(PDDesign.pageSnap) { store.page -= 1 }
        } else {
            if store.page >= store.layout.pages.count - 1 {
                store.layout.pages.append([])
            }
            withAnimation(PDDesign.pageSnap) { store.page += 1 }
        }
        UISelectionFeedbackGenerator().selectionChanged()
        hoverKey = ""
        moveToPage(session: session, page: store.page,
                   index: left ? Int.max : 0, store: store)
    }

    // MARK: 落点

    private func center(of itemID: String, metrics: PDMetrics, store: DeskStore) -> CGPoint? {
        if let i = store.layout.dock.firstIndex(where: { $0.id == itemID }) {
            return metrics.dockIconCenter(at: i, count: store.layout.dock.count)
        }
        for (p, items) in store.layout.pages.enumerated() {
            for placed in Packer.place(items) where placed.item.id == itemID {
                if p == store.page {
                    return metrics.iconCenter(col: placed.col, row: placed.row)
                }
                return metrics.iconCenter(col: placed.col, row: placed.row)
            }
        }
        if let folder = store.openFolder(), let appID = session?.item.appID,
           let i = (folder.members ?? []).firstIndex(of: appID) {
            return PDFolderMetrics(metrics).iconCenter(at: i % 9)
        }
        return nil
    }

    private func finishAfterDrop(store: DeskStore) {
        Task {
            try? await Task.sleep(for: .milliseconds(420))
            session = nil
            store.prunePages()
        }
    }

    private func cancelTimers() {
        reflowTask?.cancel()
        mergeTask?.cancel()
        folderOpenTask?.cancel()
        folderLeaveTask?.cancel()
        pageTurnTask?.cancel()
        reflowTask = nil
        mergeTask = nil
        folderOpenTask = nil
        folderLeaveTask = nil
        pageTurnTask = nil
    }
}

// MARK: - 图标交互

struct IconInteraction: ViewModifier {
    let item: DeskItem
    let metrics: PDMetrics
    let location: DesktopView.IconLocation
    @ObservedObject var store: DeskStore
    @ObservedObject var engine: DragEngine
    let onTap: () -> Void
    let onRemove: () -> Void

    @State private var pickupTask: Task<Void, Never>?
    @State private var touchMoved = false
    @State private var touchStart: Date?

    func body(content: Content) -> some View {
        if store.isEditing {
            content
                .simultaneousGesture(editDrag)
                .onTapGesture { onTap() }
        } else {
            Button(action: onTap) {
                content
            }
            .buttonStyle(IconPressStyle())
            .contextMenu {
                Button {
                    Task {
                        try? await Task.sleep(for: PDDesign.menuCloseDuration)
                        store.beginEditing()
                    }
                } label: {
                    Label("编辑主屏幕", systemImage: "pencil")
                }
                if location != .dock {
                    Button(role: .destructive, action: onRemove) {
                        Label(item.kind == .folder ? "解散文件夹" : "移除App",
                              systemImage: "minus.circle")
                    }
                }
            } preview: {
                IconContent(item: item, metrics: metrics, showsLabel: false)
                    .padding(12)
            }
        }
    }

    /// 编辑拖动：按下后按住 0.15s 且位移小才拾起（拾起计时器保证静止按住
    /// 也能拾起）；快速滑动不拾起，交给分页器翻页。松手必收尾，
    /// 不留卡住的会话（27.0.0.1 长按序列被 TabView 抢走后会话悬空）。
    private var editDrag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("PDDesktop"))
            .onChanged { value in
                if engine.session?.item.id == item.id, engine.session?.pickedUp == true {
                    engine.update(location: value.location, metrics: metrics, store: store)
                    return
                }
                if touchStart == nil {
                    touchStart = Date()
                    touchMoved = false
                    let startLocation = value.location
                    pickupTask?.cancel()
                    pickupTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(PDDesign.pickUpDelay))
                        guard !Task.isCancelled, !touchMoved, touchStart != nil else { return }
                        engine.begin(item: item, origin: origin,
                                     location: startLocation, store: store)
                    }
                }
                if hypot(value.translation.width, value.translation.height)
                    > PDDesign.pickupMoveThreshold {
                    touchMoved = true
                    pickupTask?.cancel()
                }
            }
            .onEnded { _ in
                pickupTask?.cancel()
                pickupTask = nil
                touchStart = nil
                if engine.session?.item.id == item.id, engine.session?.pickedUp == true {
                    engine.end(metrics: metrics, store: store)
                }
            }
    }

    private var origin: DragOrigin {
        switch location {
        case .page(let page): return .page(page)
        case .dock: return .dock
        case .folder(let id): return .folder(id)
        }
    }
}
