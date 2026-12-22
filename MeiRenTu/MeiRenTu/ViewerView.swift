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
    @State private var showChrome = true
    @State private var slideshow = false
    @State private var savedTip: String?
    private let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(0..<source.count, id: \.self) { i in
                    ZoomablePage(onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
                    }) {
                        pageImage(i)
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if showChrome {
                VStack {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 40, height: 40)
                                .glassCapsule()
                        }
                        Spacer()
                        Text("\(index + 1) / \(source.count)")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .glassCapsule()
                    }
                    Spacer()
                    HStack(spacing: 14) {
                        Button {
                            slideshow.toggle()
                        } label: {
                            Image(systemName: slideshow ? "pause.fill" : "play.fill")
                                .foregroundColor(.white)
                                .frame(width: 46, height: 46)
                                .glassCapsule()
                        }
                        Button { Task { await saveCurrent() } } label: {
                            Image(systemName: "square.and.arrow.down")
                                .foregroundColor(.white)
                                .frame(width: 46, height: 46)
                                .glassCapsule()
                        }
                        ShareLink(item: shareText) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundColor(.white)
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
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassCapsule()
                    .transition(.opacity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(!showChrome)
        .onReceive(timer) { _ in
            guard slideshow, source.count > 1 else { return }
            withAnimation { index = (index + 1) % source.count }
        }
    }

    private var shareText: String { title }

    @ViewBuilder
    private func pageImage(_ i: Int) -> some View {
        switch source {
        case .remote(let urls):
            CachedImage(url: urls[i], maxPixel: 1600, contentMode: .fit)
        case .local(let urls):
            LocalImageView(url: urls[i], maxPixel: 1600, contentMode: .fit)
        }
    }

    private func saveCurrent() async {
        let image: UIImage?
        switch source {
        case .remote(let urls):
            image = await ImagePipeline.shared.image(for: urls[index], maxPixel: 3000)
        case .local(let urls):
            image = ImagePipeline.decodeFile(urls[index], maxPixel: 3000)
        }
        guard let image else { tip("图片还没加载好"); return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            tip("没有相册权限，去设置里开一下"); return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            tip("已保存到相册")
        } catch {
            tip("保存失败")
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
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    init(onSingleTap: @escaping () -> Void = {}, @ViewBuilder content: () -> Content) {
        self.onSingleTap = onSingleTap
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
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    if scale > 1 { reset() } else { scale = 2.2; lastScale = 2.2 }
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
