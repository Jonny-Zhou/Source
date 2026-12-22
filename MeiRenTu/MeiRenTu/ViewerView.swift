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
}

struct ViewerView: View {
    let source: ViewerSource
    let title: String
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var showChrome = true
    @State private var slideshow = false
    @State private var savedTip: String?
    @State private var dragOffsetY: CGFloat = 0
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
                    ZoomablePage(onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
                    }, onZoomChange: { pageZoomed = $0 }) {
                        pageImage(i)
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .offset(y: dragOffsetY)
            .opacity(pageOpacity)
            .simultaneousGesture(verticalDismissGesture)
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
                        Text("\(index + 1) / \(source.count)")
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
                        ShareLink(item: shareText) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundColor(MTheme.text(scheme))
                                .frame(width: 46, height: 46)
                                .glassCapsule()
                        }
                    }
                    .padding(.bottom, 18)
                }
                .padding(.horizontal, 16)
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

    private var shareText: String { title }

    @ViewBuilder
    private func pageImage(_ i: Int) -> some View {
        switch source {
        case .remote(let urls):
            CachedImage(url: urls[i], maxPixel: 1600, contentMode: .fit, showsPlaceholder: false)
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
