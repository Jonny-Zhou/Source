// 美人图 — 根视图：五页 + 悬浮 Dock（上滑缩成标签，下滑/点击恢复）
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
        // 顶部附近永远展开
        if offset > -60 {
            accumulated = 0
            if collapsed {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { collapsed = false }
            }
            return
        }
        // 迟滞：累计同向位移过阈值才切换，防抖
        if (delta < 0 && accumulated > 0) || (delta > 0 && accumulated < 0) {
            accumulated = 0
        }
        accumulated += delta
        if accumulated < -70, !collapsed {
            accumulated = 0
            withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { collapsed = true }
        } else if accumulated > 50, collapsed {
            accumulated = 0
            withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { collapsed = false }
        }
    }

    func expand() {
        accumulated = 0
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { collapsed = false }
    }
}

struct ContentView: View {
    @State private var tab: AppTab = .home
    @StateObject private var dock = DockState()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case .home:
                    NavigationStack { FeedView(kind: .home, title: "美人图", showSearch: true) }
                case .featured:
                    NavigationStack { FeedView(kind: .featured, title: "精选") }
                case .collections:
                    NavigationStack { FeedView(kind: .collections, title: "合集") }
                case .downloads:
                    NavigationStack { DownloadedView() }
                case .settings:
                    NavigationStack { SettingsView() }
                }
            }
            .onPreferenceChange(ScrollOffsetKey.self) { offset in
                dock.report(offset: offset)
            }

            dockView
                .padding(.bottom, 14)
        }
        .background(MTheme.bg(scheme).ignoresSafeArea())
    }

    @ViewBuilder
    private var dockView: some View {
        if dock.collapsed {
            Button { dock.expand() } label: {
                HStack(spacing: 6) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 14, weight: .semibold))
                    Text(tab.title)
                        .font(.system(size: 14, weight: .semibold))
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundColor(MTheme.text(scheme))
                .padding(.horizontal, 16)
                .frame(height: 40)
                .glassCapsule()
            }
            .buttonStyle(.plain)
            .transition(.scale(scale: 0.7).combined(with: .opacity))
        } else {
            HStack(spacing: 2) {
                ForEach(AppTab.allCases) { t in
                    Button {
                        if tab != t {
                            tab = t
                            dock.expand()
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: t.icon)
                                .font(.system(size: 20, weight: tab == t ? .semibold : .regular))
                            Text(t.title)
                                .font(.system(size: 10, weight: tab == t ? .semibold : .regular))
                        }
                        .foregroundColor(MTheme.text(scheme).opacity(tab == t ? 1 : 0.5))
                        .frame(width: 62, height: 54)
                        .background {
                            if tab == t {
                                RoundedRectangle(cornerRadius: 27, style: .continuous)
                                    .fill(MTheme.text(scheme).opacity(scheme == .dark ? 0.16 : 0.08))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .glass(radius: 32)
            .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }
}
