// 美人图 — 全屏查看器：翻页、缩放、幻灯片、保存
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
    /// 页 identity 用 URL 本身，拼页追加时已有页不重排
    func pageID(_ i: Int) -> String {
        switch self {
        case .remote(let a): return a[i]
        case .local(let a): return a[i].path
        }
    }
}

/// 查看器独立会话：打开瞬间冻结快照，拼页增量只经此对象无动画追加，
/// 不再由详情页 body 重算 cover 内容（旧版拼页中打开会计数跳变/顶底栏重影闪屏）。
final class ViewerSession: ObservableObject, Identifiable {
    let id = UUID()
    let title: String
    let startIndex: Int
    @Published private(set) var source: ViewerSource
    /// 预期总数（标题 P 数）：计数从打开起就稳定，拼完校正为实际张数
    @Published private(set) var expectedTotal: Int?

    init(source: ViewerSource, title: String, index: Int, expectedTotal: Int? = nil) {
        self.source = source
        self.title = title
        self.startIndex = index
        self.expectedTotal = expectedTotal
    }

    var displayTotal: Int { max(expectedTotal ?? source.count, source.count) }

    /// 拼页增量：只追加、不改已有页，无动画事务，避免呈现/翻页中重排闪动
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

struct ViewerView: View {
    @ObservedObject var session: ViewerSession
    @State var index: Int

    init(session: ViewerSession) {
        self.session = session
        _index = State(initialValue: session.startIndex)
    }

    private var source: ViewerSource { session.source }
    private var title: String { session.title }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var showChrome = true
    @State private var slideshow = false
    @State private var savedTip: String?
    @State private var shareItems: [Any]?
    @State private var showShare = false
    @State private var dragOffsetY: CGFloat = 0
    @State private var edgeDragX: CGFloat = 0
    @State private var pageOpacity: Double = 1
    @State private var pageZoomed = false
    @AppStorage("slideshowInterval") private var slideshowInterval: Int = 3
    @AppStorage("slideshowStyle") private var slideshowStyleRaw: String = SlideshowStyle.slide.rawValue

    private var slideshowStyle: SlideshowStyle {
        SlideshowStyle(rawValue: slideshowStyleRaw) ?? .slide
    }
    private var effectiveInterval: Int { min(max(slideshowInterval, 1), 5) }

    var body: some View {
        ZStack {
            MTheme.bg(scheme).ignoresSafeArea()  // 浅色白、深色黑
            TabView(selection: $index) {
                ForEach(0..<source.count, id: \.self) { i in
                    // identity 绑 URL：追加新页时当前页不重建
                    ZoomablePage(onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
                    }, onZoomChange: { pageZoomed = $0 }) {
                        pageImage(i)
                    }
                    .id(source.pageID(i))
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .offset(x: edgeDragX, y: dragOffsetY)
            .opacity(pageOpacity)
            .simultaneousGesture(verticalDismissGesture)
            // 边缘左滑返回（Jonny 2026-12-24 模板）：左缘 24pt 条带内右滑=返回，
            // 条带外左右滑=翻图，两者不打架。条带在顶/底栏之下，按钮照常可点；
            // 放大时边缘返回同样生效（条带盖在平移手势之上）。
            Color.clear
                .frame(width: 24)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(edgeBackGesture)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if showChrome {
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
                        Button {
                            slideshow.toggle()
                        } label: {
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
                        Button { Task { await shareCurrent() } } label: {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundColor(MTheme.text(scheme))
                                .frame(width: 46, height: 46)
                                .glassCapsule()
                        }
                        .accessibilityLabel("分享当前图片")
                    }
                    .padding(.bottom, 18)
                }
                .padding(.horizontal, 16)
                .transition(.opacity)
                .animation(nil, value: source.count)
                .animation(nil, value: session.displayTotal)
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
        .sheet(isPresented: $showShare) {
            if let shareItems { ShareSheet(items: shareItems) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(!showChrome)
        .onAppear {
            AppLog.shared.log("viewer open index=\(index) count=\(source.count) expected=\(session.expectedTotal ?? -1)")
        }
        .task(id: index) { await prefetchNeighbors() }
        .onChange(of: slideshow) { on in
            if !on { pageOpacity = 1 }
        }
        .task(id: "\(slideshow)-\(effectiveInterval)-\(slideshowStyleRaw)-\(index)") {
            guard slideshow, source.count > 1 else { return }
            try? await Task.sleep(nanoseconds: UInt64(effectiveInterval) * 1_000_000_000)
            guard !Task.isCancelled, slideshow else { return }
            let next = (index + 1) % source.count
            switch slideshowStyle {
            case .slide, .kenBurns:
                withAnimation(.easeInOut(duration: 0.45)) { index = next }
            case .fade:
                withAnimation(.easeInOut(duration: 0.3)) { pageOpacity = 0 }
                try? await Task.sleep(nanoseconds: 320_000_000)
                index = next
                withAnimation(.easeInOut(duration: 0.3)) { pageOpacity = 1 }
            }
        }
    }

    /// 分享当下这张图片文件（Jonny 2026-12-25），不再只分享标题文字
    private func shareCurrent() async {
        switch source {
        case .local(let urls):
            guard urls.indices.contains(index) else { return }
            shareItems = [urls[index]]
            showShare = true
        case .remote(let urls):
            guard urls.indices.contains(index) else { return }
            let urlString = urls[index]
            guard let data = await ImagePipeline.shared.originalData(for: urlString) else {
                tip("图片还没加载好"); return
            }
            // 后缀以文件头真实格式为准，不信 URL 后缀
            let format = ImagePipeline.sniffFormat(data)
            let ext = format == "jpeg" ? "jpg" : format
            let name = "meirentu-\(index + 1).\(ext)"
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            do {
                try data.write(to: file, options: .atomic)
                shareItems = [file]
                showShare = true
                AppLog.shared.log("viewer share image index=\(index) bytes=\(data.count)")
            } catch {
                tip("分享失败")
            }
        }
    }

    /// 预取相邻页大图，翻页时已缓存零等待，避免空白帧与滑动叠加成闪
    private func prefetchNeighbors() async {
        guard case .remote(let urls) = source else { return }
        for i in [index - 1, index + 1] where urls.indices.contains(i) {
            if Task.isCancelled { return }
            _ = await ImagePipeline.shared.image(for: urls[i], maxPixel: 1600, priority: .low)
        }
    }

    @ViewBuilder
    private func pageImage(_ i: Int) -> some View {
        switch source {
        case .remote(let urls):
            CachedImage(url: urls[i], maxPixel: 1600, contentMode: .fit, showsPlaceholder: false,
                            shouldLoad: abs(i - index) <= 1,
                            priority: i == index ? .high : .low)
                .modifier(KenBurnsModifier(active: slideshow && slideshowStyle == .kenBurns && i == index,
                                           interval: effectiveInterval))
        case .local(let urls):
            LocalImageView(url: urls[i], maxPixel: 1600, contentMode: .fit, showsPlaceholder: false)
                .modifier(KenBurnsModifier(active: slideshow && slideshowStyle == .kenBurns && i == index,
                                           interval: effectiveInterval))
        }
    }

    /// 下载保存到相册「美人图」相簿（Jonny 2026-12-23）
    private func saveCurrent() async {
        tip("正在保存…")
        AppLog.shared.log("viewer save tap index=\(index)")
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
            AppLog.shared.log("viewer save ok index=\(index)")
        } catch PhotoAlbumSaver.SaveError.permissionDenied {
            tip("没有相册权限，去设置里开一下")
            AppLog.shared.log("viewer save denied index=\(index)")
        } catch {
            tip("保存失败")
            AppLog.shared.log("viewer save fail index=\(index) error=\(error)")
        }
    }

    /// 上下滑动退出看图，回到上一页（跟手，超阈值松手关闭）
    private var verticalDismissGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { v in
                // 只认竖直方向，横向交给翻页；放大时竖直拖动是平移，不退出
                guard !pageZoomed,
                      abs(v.translation.height) > abs(v.translation.width) * 1.4 else { return }
                dragOffsetY = v.translation.height
            }
            .onEnded { v in
                if !pageZoomed, abs(v.translation.height) > 110,
                   abs(v.translation.height) > abs(v.translation.width) * 1.4 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        dragOffsetY = 0
                    }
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
                    AppLog.shared.log("viewer edge back")
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        edgeDragX = 0
                    }
                }
            }
    }

    /// 幻灯片设置（底栏）：转场动画 + 间隔时间，参考秀人岛
    private var slideshowSettingsButton: some View {
        Menu {
            Menu {
                ForEach(SlideshowStyle.allCases) { style in
                    Button {
                        slideshowStyleRaw = style.rawValue
                    } label: {
                        Label(style.label,
                              systemImage: slideshowStyle == style ? "checkmark" : style.icon)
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

/// 双指缩放 + 双击缩放
struct ZoomablePage<Content: View>: View {
    @ViewBuilder var content: Content
    var onSingleTap: () -> Void = {}
    var onZoomChange: (Bool) -> Void = { _ in }
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    init(onSingleTap: @escaping () -> Void = {},
         onZoomChange: @escaping (Bool) -> Void = { _ in },
         @ViewBuilder content: () -> Content) {
        self.onSingleTap = onSingleTap
        self.onZoomChange = onZoomChange
        self.content = content()
    }

    var body: some View {
        // 未放大时不挂拖动手势，左右滑动交给 TabView 翻页；
        // 放大后才挂平移拖动（之前常挂 DragGesture 把翻页全吞了）
        Group {
            if scale > 1.01 {
                page.simultaneousGesture(panGesture)
            } else {
                page
            }
        }
    }

    private var page: some View {
        content
            .scaleEffect(scale)
            .offset(offset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                MagnificationGesture()
                    .onChanged { v in scale = min(4, max(1, lastScale * v)) }
                    .onEnded { _ in
                        lastScale = scale
                        if scale <= 1.01 { reset() }
                        onZoomChange(scale > 1.01)
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    if scale > 1 { reset() } else { scale = 2.2; lastScale = 2.2 }
                onZoomChange(scale > 1.01)
                }
            }
            .onTapGesture { onSingleTap() }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                offset = CGSize(width: lastOffset.width + v.translation.width,
                                height: lastOffset.height + v.translation.height)
            }
            .onEnded { _ in lastOffset = offset }
    }

    private func reset() {
        scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
    }
}

/// Ken Burns：幻灯片时缓慢放大
struct KenBurnsModifier: ViewModifier {
    var active: Bool
    var interval: Int
    @State private var zoomed = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(active && zoomed ? 1.12 : 1)
            .onChange(of: active) { on in
                if on {
                    zoomed = false
                    withAnimation(.linear(duration: Double(interval))) { zoomed = true }
                } else {
                    zoomed = false
                }
            }
    }
}
