// 美人图 — 全屏查看器：翻页、缩放、幻灯片、保存
// 1.0.21 照秀人岛查看器重修：单页舞台 + 邻页跟手 + 提交后无动画换页。
// 旧 TabView 分页 + 当前±2 条件渲染，滑动中页面挂载/卸载 = 鬼畜残影/跳号/频闪。
import SwiftUI
import UIKit
import Photos

enum ViewerSource {
    case remote([String])
    case local([URL])
    var count: Int {
        switch self {
        case .remote(let a): return a.count
        case .local(let a): return a.count
        }
    }
    func pageID(_ i: Int) -> String {
        switch self {
        case .remote(let a): return a[i]
        case .local(let a): return a[i].path
        }
    }
}

/// 查看器独立会话：打开瞬间冻结快照，拼页增量只经此对象无动画追加。
@MainActor
final class ViewerSession: ObservableObject, Identifiable {
    let id = UUID()
    let title: String
    let startIndex: Int
    @Published private(set) var source: ViewerSource
    @Published private(set) var expectedTotal: Int?

    init(source: ViewerSource, title: String, index: Int, expectedTotal: Int? = nil) {
        self.source = source
        self.title = title
        self.startIndex = index
        self.expectedTotal = expectedTotal
    }

    var displayTotal: Int { max(expectedTotal ?? source.count, source.count) }

    func appendRemote(_ urls: [String]) {
        guard case .remote(let current) = source,
              urls.count > current.count,
              Array(urls.prefix(current.count)) == current else { return }
        var t = Transaction(); t.animation = nil
        withTransaction(t) { source = .remote(urls) }
        AppLog.shared.log("viewer append count=\(urls.count) expected=\(expectedTotal ?? -1)")
    }

    func finishAssemble(actualTotal: Int) {
        guard expectedTotal != actualTotal else { return }
        var t = Transaction(); t.animation = nil
        withTransaction(t) { expectedTotal = actualTotal }
        AppLog.shared.log("viewer finish total=\(actualTotal)")
    }
}

@MainActor
struct ViewerView: View {
    @ObservedObject var session: ViewerSession
    @State var index: Int

    init(session: ViewerSession) {
        self.session = session
        _index = State(initialValue: session.startIndex)
    }

    private var source: ViewerSource { session.source }
    private var title: String { session.title }
    private var count: Int { source.count }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var showChrome = true
    @State private var slideshow = false
    @State private var savedTip: String?
    @State private var dismissOffset: CGFloat = 0
    @State private var edgeDragX: CGFloat = 0
    @State private var pageDragOffset: CGFloat = 0
    @State private var dragAxis: DragAxis?
    @State private var currentZoomed = false
    @State private var outgoingIndex: Int?
    @State private var incomingOpacity: Double = 1
    @State private var incomingOffsetX: CGFloat = 0
    @State private var outgoingOffsetX: CGFloat = 0
    @State private var isTransitioning = false
    @State private var kenBurnsIn = false
    @AppStorage("slideshowInterval") private var slideshowInterval: Int = 3
    @AppStorage("slideshowStyle") private var slideshowStyleRaw: String = SlideshowStyle.slide.rawValue

    private enum DragAxis { case horizontal, vertical }

    private var slideshowStyle: SlideshowStyle {
        SlideshowStyle(rawValue: slideshowStyleRaw) ?? .slide
    }
    private var effectiveInterval: Int { min(max(slideshowInterval, 1), 5) }
    private var dismissScale: CGFloat { 1.0 - min(abs(dismissOffset) / 1400.0, 0.10) }

    var body: some View {
        ZStack {
            MTheme.bg(scheme).ignoresSafeArea()
            if count == 0 {
                Text("暂无图片").foregroundColor(MTheme.text(scheme).opacity(0.6))
            } else {
                pagingContent
                    .scaleEffect(dismissScale)
                    .offset(x: edgeDragX, y: dismissOffset)
            }
            // 边缘左滑返回（模板）：左缘 24pt 条带内右滑=返回，条带外左右滑=翻图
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
            if let savedTip {
                Text(savedTip)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassCapsule()
                    .transition(.opacity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(!showChrome)
        .onAppear {
            AppLog.shared.log("viewer open index=\(index) count=\(count) expected=\(session.expectedTotal ?? -1)")
            preloadNeighbors()
        }
        .onChange(of: index) { _ in
            currentZoomed = false
            preloadNeighbors()
        }
        .task(id: "\(slideshow)-\(effectiveInterval)-\(slideshowStyleRaw)-\(index)") {
            guard slideshow, count > 1 else { return }
            startKenBurnsIfNeeded()
            try? await Task.sleep(nanoseconds: UInt64(effectiveInterval) * 1_000_000_000)
            guard !Task.isCancelled, slideshow else { return }
            let next = (index + 1) % count
            await waitUntilReady(index: next)
            guard !Task.isCancelled, slideshow else { return }
            advance(to: next, style: slideshowStyle)
        }
    }

    private var chrome: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(MTheme.text(scheme))
                        .frame(width: 40, height: 40)
                        .glassCapsule()
                }
                Spacer()
                Text("\(index + 1) / \(session.displayTotal)")
                    .monospacedDigit()
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(MTheme.text(scheme))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .glassCapsule()
            }
            Spacer()
            HStack(spacing: 14) {
                Button { slideshow.toggle() } label: {
                    Image(systemName: slideshow ? "pause.fill" : "play.fill")
                        .foregroundColor(MTheme.text(scheme))
                        .frame(width: 46, height: 46)
                        .glassCapsule()
                }
                Button { Task { await saveCurrent() } } label: {
                    Image(systemName: "square.and.arrow.down")
                        .foregroundColor(MTheme.text(scheme))
                        .frame(width: 46, height: 46)
                        .glassCapsule()
                }
                slideshowSettingsButton
                ShareLink(item: title) {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundColor(MTheme.text(scheme))
                        .frame(width: 46, height: 46)
                        .glassCapsule()
                }
            }
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 16)
        .animation(nil, value: count)
        .animation(nil, value: session.displayTotal)
    }

    // MARK: - 单页舞台（照秀人岛）

    private var pagingContent: some View {
        GeometryReader { geo in
            stage(width: geo.size.width, height: geo.size.height)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(pagerDrag(width: geo.size.width))
        }
    }

    /// 手动拖动邻页跟手并排；幻灯片出场层 + 入场层显式变换；平时只当前页。
    private func stage(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            if pageDragOffset != 0 {
                let neighbor = pageDragOffset < 0 ? index + 1 : index - 1
                if neighbor >= 0, neighbor < count {
                    pageView(neighbor)
                        .frame(width: width, height: height)
                        .offset(x: pageDragOffset + (pageDragOffset < 0 ? width : -width))
                        .allowsHitTesting(false)
                        .id("neighbor-\(neighbor)")
                }
            } else if let outgoingIndex, outgoingIndex != index, outgoingIndex < count {
                pageView(outgoingIndex)
                    .frame(width: width, height: height)
                    .offset(x: outgoingOffsetX)
                    .allowsHitTesting(false)
                    .id("outgoing-\(outgoingIndex)")
            }
            pageView(index)
                .frame(width: width, height: height)
                .modifier(KenBurnsModifier(active: slideshow && slideshowStyle == .kenBurns && !isTransitioning,
                                           phaseIn: kenBurnsIn, index: index))
                .offset(x: pageDragOffset != 0 ? pageDragOffset : incomingOffsetX)
                .opacity(incomingOpacity)
                .id(index)
        }
        .frame(width: width, height: height)
    }

    @ViewBuilder
    private func pageView(_ i: Int) -> some View {
        ZoomablePage(isCurrent: i == index,
                     onSingleTap: {
                         withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
                     },
                     onZoomChange: { zoomed in
                         if i == index { currentZoomed = zoomed }
                     }) {
            switch source {
            case .remote(let urls):
                if i < urls.count {
                    CachedImage(url: urls[i], maxPixel: 1600, contentMode: .fit, showsPlaceholder: false)
                } else { Color.clear }
            case .local(let urls):
                if i < urls.count {
                    LocalImageView(url: urls[i], maxPixel: 1600, contentMode: .fit, showsPlaceholder: false)
                } else { Color.clear }
            }
        }
    }

    private func pagerDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !currentZoomed, !isTransitioning else { return }
                if dragAxis == nil {
                    dragAxis = abs(value.translation.width) >= abs(value.translation.height)
                        ? .horizontal : .vertical
                }
                switch dragAxis {
                case .horizontal:
                    var x = value.translation.width
                    if (index == 0 && x > 0) || (index == count - 1 && x < 0) { x *= 0.35 }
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
                    var target = index
                    if value.translation.width < -threshold || velocity < -width * 0.35 {
                        target = min(index + 1, count - 1)
                    } else if value.translation.width > threshold || velocity > width * 0.35 {
                        target = max(index - 1, 0)
                    }
                    if target != index {
                        commitPageDrag(to: target, width: width)
                    } else {
                        withAnimation(.easeOut(duration: 0.22)) { pageDragOffset = 0 }
                    }
                case .vertical:
                    let dy = value.translation.height
                    let velocity = value.predictedEndTranslation.height - dy
                    if abs(dy) > 90 || abs(velocity) > 220 {
                        let direction: CGFloat = (dy != 0 ? dy : velocity) > 0 ? 1 : -1
                        withAnimation(.easeOut(duration: 0.18)) {
                            dismissOffset = direction * UIScreen.main.bounds.height * 0.55
                        }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 180_000_000)
                            dismiss()
                        }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dismissOffset = 0 }
                    }
                case .none:
                    break
                }
            }
    }

    /// 手动翻页提交：从手指位置连续滑到目标位，再无动画换页，不重演不跳变
    private func commitPageDrag(to target: Int, width: CGFloat) {
        isTransitioning = true
        let endOffset: CGFloat = target > index ? -width : width
        withAnimation(.easeOut(duration: 0.26)) { pageDragOffset = endOffset }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 270_000_000)
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                index = target
                pageDragOffset = 0
                incomingOffsetX = 0
                incomingOpacity = 1
                outgoingIndex = nil
                isTransitioning = false
            }
        }
    }

    /// 幻灯片显式双层转场：旧图垫底/滑出，新图从初始态动画到正常态
    private func advance(to next: Int, style: SlideshowStyle) {
        guard next != index, next >= 0, next < count, !isTransitioning else { return }
        let previous = index
        let duration: Double = style == .slide ? 0.45 : 0.8
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            outgoingIndex = previous
            outgoingOffsetX = 0
            switch style {
            case .fade, .kenBurns:
                incomingOpacity = 0; incomingOffsetX = 0
            case .slide:
                incomingOpacity = 1; incomingOffsetX = UIScreen.main.bounds.width
            }
            isTransitioning = true
            index = next
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 40_000_000)
            withAnimation(.easeInOut(duration: duration)) {
                incomingOpacity = 1
                incomingOffsetX = 0
                if style == .slide { outgoingOffsetX = -UIScreen.main.bounds.width }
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
        withAnimation(.linear(duration: Double(effectiveInterval))) { kenBurnsIn = true }
    }

    /// 预载邻页（照秀人岛：下一张高优先，再下一/上一低优先，不抢当前页）
    private func preloadNeighbors() {
        guard case .remote(let urls) = source else { return }
        for (offset, priority) in [(1, TaskPriority.userInitiated), (2, .utility), (-1, .utility)] {
            var i = index + offset
            if slideshow, count > 0 { i = ((i % count) + count) % count }
            guard i >= 0, i < urls.count else { continue }
            let url = urls[i]
            Task.detached(priority: priority) {
                _ = await ImagePipeline.shared.image(for: url, maxPixel: 1600)
            }
        }
    }

    /// 幻灯片推进前等下一张就绪（最多 3 秒），转场演在真图上不演黑占位
    private func waitUntilReady(index i: Int) async {
        guard case .remote(let urls) = source, i < urls.count else { return }
        if ImagePipeline.shared.memoryImage(for: urls[i], maxPixel: 1600) != nil { return }
        let url = urls[i]
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await ImagePipeline.shared.image(for: url, maxPixel: 1600) }
            group.addTask { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            _ = await group.next()
            group.cancelAll()
        }
    }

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
                    AppLog.shared.log("viewer edge back")
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { edgeDragX = 0 }
                }
            }
    }

    private func saveCurrent() async {
        do {
            switch source {
            case .remote(let urls):
                guard let image = await ImagePipeline.shared.image(for: urls[index], maxPixel: 3000) else {
                    tip("图片还没加载好"); return
                }
                try await PhotoAlbumSaver.save(image: image)
            case .local(let urls):
                try await PhotoAlbumSaver.save(fileURL: urls[index])
            }
            tip("已保存到相册「美人图」")
        } catch PhotoAlbumSaver.SaveError.permissionDenied {
            tip("没有相册权限，去设置里开一下")
        } catch {
            tip("保存失败")
        }
    }

    private var slideshowSettingsButton: some View {
        Menu {
            Menu {
                ForEach(SlideshowStyle.allCases) { style in
                    Button { slideshowStyleRaw = style.rawValue } label: {
                        Label(style.label,
                              systemImage: slideshowStyle == style ? "checkmark" : style.icon)
                    }
                }
            } label: {
                Label("翻页效果：\(slideshowStyle.label)", systemImage: slideshowStyle.icon)
            }
            Menu {
                ForEach(1...5, id: \.self) { seconds in
                    Button { slideshowInterval = seconds } label: {
                        Label("\(seconds) 秒",
                              systemImage: effectiveInterval == seconds ? "checkmark" : "timer")
                    }
                }
            } label: {
                Label("翻页时间：\(effectiveInterval) 秒", systemImage: "timer")
            }
        } label: {
            Image(systemName: "gearshape")
                .foregroundColor(MTheme.text(scheme))
                .frame(width: 46, height: 46)
                .glassCapsule()
        }
    }

    private func tip(_ text: String) {
        withAnimation { savedTip = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation { savedTip = nil }
        }
    }
}

/// Ken Burns（照秀人岛）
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

/// 可缩放页（照秀人岛）：双击 2.5× 锚点缩放、捏合、放大平移；翻页/关闭由容器手势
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
        scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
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
                case .first(let v): toggleZoom(at: v.location, size: size)
                case .second: onSingleTap()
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
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard scale > 1.01 else { return }
                let moved = CGSize(width: lastOffset.width + value.translation.width,
                                   height: lastOffset.height + value.translation.height)
                offset = clampedOffset(moved, scale: scale, size: size)
            }
            .onEnded { _ in
                if scale > 1.01 { lastOffset = offset }
            }
    }
}
