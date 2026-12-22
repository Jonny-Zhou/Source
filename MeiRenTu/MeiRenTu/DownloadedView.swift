// 美人图 — 下载页：简洁相册列表
import SwiftUI

struct DownloadedView: View {
    var scrollTopToken: Int = 0
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = Store.shared

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("下载").id("downloadsTop")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundColor(MTheme.text(scheme))
                    Spacer()
                    if !store.downloads.isEmpty {
                        Text("\(store.downloads.count) 套 · \(formatBytes(store.downloadsBytes))")
                            .font(.system(size: 13))
                            .foregroundColor(MTheme.text(scheme).opacity(0.6))
                    }
                }
                if store.downloads.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 40))
                            .foregroundColor(MTheme.text(scheme).opacity(0.4))
                        Text("还没有下载的图集")
                            .foregroundColor(MTheme.text(scheme).opacity(0.6))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 90)
                } else {
                    ForEach(store.downloads) { set in
                        NavigationLink(value: set) {
                            HStack(spacing: 12) {
                                if let first = store.localImageURLs(for: set).first {
                                    LocalImageView(url: first, maxPixel: 300)
                                        .frame(width: 56, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(set.item.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(MTheme.text(scheme))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text("\(set.imageFiles.count) 张 · \(formatBytes(set.totalBytes))")
                                        .font(.system(size: 12))
                                        .foregroundColor(MTheme.text(scheme).opacity(0.55))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(MTheme.text(scheme).opacity(0.4))
                            }
                            .padding(12)
                            .glass(radius: 18)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                store.deleteDownload(set)
                            } label: {
                                Label("删除下载", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 120)
            .background(ScrollOffsetReporter())
        }
        .onChange(of: scrollTopToken) { _ in
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo("downloadsTop", anchor: .top)
            }
        }
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack()
    }
}

struct LocalDetailView: View {
    let set: DownloadedSet
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = Store.shared
    @State private var viewerIndex: Int?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        let urls = store.localImageURLs(for: set)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(MTheme.text(scheme))
                            .frame(width: 40, height: 40)
                            .glassCapsule()
                    }
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(set.item.title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(MTheme.text(scheme))
                    Text("\(urls.count) 张 · \(formatBytes(set.totalBytes))")
                        .font(.system(size: 13))
                        .foregroundColor(MTheme.text(scheme).opacity(0.6))
                }
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { pair in
                        Button { viewerIndex = pair.offset } label: {
                            LocalImageView(url: pair.element, maxPixel: 500)
                                .aspectRatio(3.0 / 4.0, contentMode: .fill)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 120)
            .background(ScrollOffsetReporter())
        }
        .coordinateSpace(name: "feedScroll")
        .background(MTheme.bg(scheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .edgeSwipeBack()
        .fullScreenCover(item: Binding(
            get: { viewerIndex.map { ViewerIndex(value: $0) } },
            set: { viewerIndex = $0?.value })) { wrapped in
            ViewerView(source: .local(urls), title: set.item.title, index: wrapped.value)
        }
    }
}
