// 美人图 — 根视图：五页 + 悬浮 Dock（上滑缩成标签，下滑/点击恢复）
// Dock 参考 LinkPass888 LC 的可收起悬浮形态：滚动上滑收成当前页标签，
// 下滑或点标签展开；也可以直接在 Dock 上下滑收起、上滑展开。
// 点当前页图标 = 返回该页根目录并回到顶部。
import SwiftUI

@MainActor
final class DockState: ObservableObject {
    @Published var collapsed = false
    private var lastOffset: CGFloat = 0
    private var accumulated: CGFloat = 0

    /// offset = 内容顶部相对滚动视口的 minY：上滑变小（负方向），下滑变大
    func report(offset: CGFloat) {
        let delta = offset - lastOffset
        lastOffset = offset
        if offset > -60 {
            accumulated = 0
            if collapsed { setCollapsed(false) }
            return
        }
        if (delta < 0 && accumulated > 0) || (delta > 0 && accumulated < 0) {
            accumulated = 0
        }
        accumulated += delta
        if accumulated < -45, !collapsed {
            accumulated = 0
            setCollapsed(true)
        } else if accumulated > 35, collapsed {
            accumulated = 0
            setCollapsed(false)
        }
    }

    func setCollapsed(_ value: Bool) {
        accumulated = 0
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { collapsed = value }
    }

    func expand() { setCollapsed(false) }
}

struct ContentView: View {
    @State private var tab: AppTab = .home
    @StateObject private var dock = DockState()
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var scrollTokens: [AppTab: Int] = [:]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .bottom) {
            stack(for: tab)
                .onPreferenceChange(ScrollOffsetKey.self) { offset in
                    dock.report(offset: offset)
                }
            dockView
                .padding(.bottom, 8)
        }
        .background(MTheme.bg(scheme).ignoresSafeArea())
    }

    private func pathBinding(for t: AppTab) -> Binding<NavigationPath> {
        Binding(get: { paths[t] ?? NavigationPath() },
                set: { paths[t] = $0 })
    }

    @ViewBuilder
    private func stack(for t: AppTab) -> some View {
        NavigationStack(path: pathBinding(for: t)) {
            Group {
                switch t {
                case .home:
                    FeedView(kind: .home, title: "美人图", showSearch: true,
                             scrollTopToken: scrollTokens[t] ?? 0,
                             path: pathBinding(for: t))
                case .featured:
                    FeedView(kind: .featured, title: "精选",
                             scrollTopToken: scrollTokens[t] ?? 0,
                             path: pathBinding(for: t))
                case .collections:
                    CollectionsView(scrollTopToken: scrollTokens[t] ?? 0)
                case .downloads:
                    DownloadedView(scrollTopToken: scrollTokens[t] ?? 0)
                case .settings:
                    SettingsView(scrollTopToken: scrollTokens[t] ?? 0)
                }
            }
            .navigationDestination(for: GalleryItem.self) { item in
                DetailView(item: item)
            }
            .navigationDestination(for: String.self) { keyword in
                FeedView(kind: .search(keyword), title: keyword,
                         path: pathBinding(for: t))
            }
            .navigationDestination(for: GroupRoute.self) { group in
                FeedView(kind: .group(group), title: group.name,
                         path: pathBinding(for: t))
            }
            .navigationDestination(for: DownloadedSet.self) { set in
                LocalDetailView(set: set)
            }
        }
    }

    private func tapTab(_ t: AppTab) {
        if tab == t {
            // 点当前页：返回根目录 + 回到顶部
            paths[t] = NavigationPath()
            scrollTokens[t, default: 0] += 1
        } else {
            tab = t
        }
        dock.expand()
    }

    @ViewBuilder
    private var dockView: some View {
        if dock.collapsed {
            Button { dock.expand() } label: {
                HStack(spacing: 7) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 16, weight: .semibold))
                    Text(tab.title)
                        .font(.system(size: 15, weight: .semibold))
                    Image(systemName: "chevron.up")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundColor(MTheme.text(scheme))
                .padding(.horizontal, 20)
                .frame(height: 48)
                .contentShape(Capsule())
                .glassCapsule()
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                DragGesture(minimumDistance: 14).onEnded { v in
                    if v.translation.height < -18 { dock.expand() }
                })
            .transition(.scale(scale: 0.7).combined(with: .opacity))
        } else {
            HStack(spacing: 2) {
                ForEach(AppTab.allCases) { t in
                    Button { tapTab(t) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: t.icon)
                                .font(.system(size: 22, weight: tab == t ? .semibold : .regular))
                            Text(t.title)
                                .font(.system(size: 11, weight: tab == t ? .semibold : .regular))
                        }
                        .foregroundColor(MTheme.text(scheme).opacity(tab == t ? 1 : 0.5))
                        .frame(width: 66, height: 60)
                        .contentShape(Rectangle())
                        .background {
                            if tab == t {
                                RoundedRectangle(cornerRadius: 30, style: .continuous)
                                    .fill(MTheme.text(scheme).opacity(scheme == .dark ? 0.16 : 0.08))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            .glass(radius: 36)
            .simultaneousGesture(
                DragGesture(minimumDistance: 16).onEnded { v in
                    // 在 Dock 上往下滑 = 收起成标签
                    if v.translation.height > 22 { dock.setCollapsed(true) }
                })
            .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }
}
