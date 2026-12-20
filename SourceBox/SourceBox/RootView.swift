import SwiftUI

enum SourceBoxTab: Int, CaseIterable {
    case sources
    case apps
    case updates
    case downloads

    var title: String {
        switch self {
        case .sources: return "源管理"
        case .apps: return "软件"
        case .updates: return "更新"
        case .downloads: return "下载"
        }
    }

    var symbol: String {
        switch self {
        case .sources: return "books.vertical"
        case .apps: return "square.grid.3x3"
        case .updates: return "arrow.up.circle"
        case .downloads: return "icloud.and.arrow.down"
        }
    }

    var filledSymbol: String {
        switch self {
        case .sources: return "books.vertical.fill"
        case .apps: return "square.grid.3x3.fill"
        case .updates: return "arrow.up.circle.fill"
        case .downloads: return "icloud.and.arrow.down.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: SourceStore
    @EnvironmentObject private var downloads: DownloadEngine
    @EnvironmentObject private var wallpaper: WallpaperStore
    @Environment(\.scenePhase) private var scenePhase
    @Binding var pendingTab: SourceBoxTab?
    @State private var tab: SourceBoxTab = .sources
    /// Per-tab re-tap counters. Tapping the already-selected Dock
    /// item bumps its counter: the page scrolls to top first, and
    /// a further re-tap at the top pops back to the tab root.
    @State private var retapCounts: [SourceBoxTab: Int] = [:]
    /// Resume recovery: returning from background could leave the page
    /// crossfade stuck invisible (black screen). On becoming active we
    /// force a visibility reset and rebuild the glass dock.
    @State private var pagesVisible = true
    @State private var resumeEpoch = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            // All four pages stay alive; switching is a pure
            // crossfade instead of rebuilding the incoming page
            // (the old switch rebuilt the whole list on every tap
            // and stuttered).
            ZStack {
                page(.sources) { SourcesView(retapCount: retapCounts[.sources] ?? 0) }
                page(.apps) { AppsView(retapCount: retapCounts[.apps] ?? 0) }
                page(.updates) { UpdatesView(retapCount: retapCounts[.updates] ?? 0) }
                page(.downloads) { DownloadsView(retapCount: retapCounts[.downloads] ?? 0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            GlassDock(tab: $tab, updateCount: store.badgeUpdateCount) { item in
                retapCounts[item, default: 0] += 1
            }
                .id(resumeEpoch)
                .padding(.horizontal, 16)
                // 1.0.42: lower the dock 7pt (about 2mm) from
                // the 1.0.41 position, so it sits 24pt above the
                // physical bottom edge.
                .padding(.bottom, 24)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        // Custom wallpaper (1.0.44): each page carries its own
        // backdrop inside its NavigationStack (1.0.45 — the
        // composited page layer covers anything behind the
        // stack); this root backdrop remains for the dock's
        // glass sampling and the safe-area edges. With a
        // wallpaper the photo is the background as-is, no tint
        // layer over it (1.0.46); without one both are the
        // system grouped background, following light/dark as
        // before.
        .background { WallpaperBackdrop() }
        .environment(\.wallpaperActive, wallpaper.image != nil)
        .task {
            // Proactive check at launch: cache paints first, stale
            // sources refetch in the background (5-minute freshness
            // throttle inside).
            store.autoRefreshIfNeeded()
        }
        .onChange(of: tab) { _, newTab in
            // Page-switch bookkeeping runs after the 0.25s
            // crossfade so the fade itself never contends with
            // scan/refresh work on the main thread (60fps feel).
            // A rapid re-switch supersedes the pending pass.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.27) {
                guard tab == newTab else { return }
                // Reconcile installed state + pending install results on page
                // switches so 已安装 never waits for the next full refresh.
                store.refreshInstalled()
                DispatchCoordinator.shared.checkPendingResults(store: store, downloads: downloads)
                // Entering 软件/更新 checks for updates proactively;
                // the freshness throttle makes rapid tab flips cheap.
                if newTab == .apps || newTab == .updates {
                    store.autoRefreshIfNeeded()
                }
            }
        }
        .onChange(of: pendingTab) { _, pending in
            if let pending {
                tab = pending
                pendingTab = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            // Force the active page visible again on the next runloop and
            // rebuild the glass dock: covers a crossfade left at opacity 0
            // and a glass container that didn't re-render after resume.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { pagesVisible = false }
            DispatchQueue.main.async {
                var restore = Transaction()
                restore.disablesAnimations = true
                withTransaction(restore) { pagesVisible = true }
                resumeEpoch += 1
            }
        }
    }

    /// Page switch is a pure crossfade （渐隐渐显）: the outgoing
    /// page fades out while the incoming fades in, ~0.25s, with
    /// no slide or scale so nothing jumps. All four pages stay
    /// alive and laid out in the stack from launch, so a switch
    /// never pays first-render cost. Each page is composited
    /// into a single layer before the opacity animation, so the
    /// fade runs on the GPU as one quad per page — no per-frame
    /// re-render of lists or glass, no double-blend flash.
    private func page<Content: View>(_ item: SourceBoxTab, @ViewBuilder content: () -> Content) -> some View {
        let active = tab == item
        return content()
            .compositingGroup()
            .opacity(active && pagesVisible ? 1 : 0)
            .allowsHitTesting(active)
            .zIndex(active ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: tab)
    }
}

/// AltStore-style tab bar: one continuous liquid-glass bar with a tinted
/// glass selection pill that morphs/slides between items. Items themselves
/// carry no individual glass shapes, so the bar reads as a single piece.
struct GlassDock: View {
    @Binding var tab: SourceBoxTab
    var updateCount: Int
    /// Fired when the already-selected tab is tapped again.
    var onRetap: (SourceBoxTab) -> Void = { _ in }
    @Namespace private var dockNamespace

    /// Selected state (synthesized from AltStore/WeChat-style tab bars):
    /// a deep dark pill, noticeably darker than the glass bar, with a
    /// bright white filled icon + bold label. Unselected items stay plain
    /// neutral on the glass. Morphing glass transition is unchanged.
    private var selectedPill: Color { Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.88) }

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(SourceBoxTab.allCases, id: \.rawValue) { item in
                    dockItem(item)
                }
            }
            .padding(5)
            .glassEffect(.regular, in: Capsule())
        }
        .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
    }

    private func dockItem(_ item: SourceBoxTab) -> some View {
        let selected = tab == item
        return Button {
            if selected {
                onRetap(item)
            } else {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    tab = item
                }
            }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: selected ? item.filledSymbol : item.symbol)
                        .font(.system(size: 22, weight: selected ? .semibold : .regular))
                        .frame(width: 30, height: 26)
                    if item == .updates, updateCount > 0 {
                        Text("\(min(updateCount, 99))")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                            .offset(x: 10, y: -6)
                    }
                }
                Text(item.title)
                    .font(.system(size: 11, weight: selected ? .bold : .regular))
            }
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.62))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if selected {
                    Capsule()
                        .fill(selectedPill)
                        .glassEffect(.regular.tint(Color.black.opacity(0.30)).interactive(), in: Capsule())
                        .glassEffectID("dockSelection", in: dockNamespace)
                        .glassEffectTransition(.matchedGeometry)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Shared scroll-to-top anchor placed as the first row of every
/// tab page (and of the source detail page).
enum TabScrollAnchor {
    static let top = "sourcebox.tabTop"
}

struct TabTopAnchor: View {
    var body: some View {
        Color.clear
            .frame(height: 1)
            .id(TabScrollAnchor.top)
    }
}

/// Dock re-tap handling for one scrollable tab page: the first
/// re-tap scrolls the page to its top anchor; a re-tap while
/// already at the top pops navigation back to the tab root.
/// `enabled` lets the sources root stand down while a source
/// detail page is pushed (the detail page handles the re-tap).
struct TabRetapScrollModifier: ViewModifier {
    var retapCount: Int
    var enabled: Bool = true
    var onPopToRoot: () -> Void = {}
    @State private var isAtTop = true

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.visibleRect.minY <= 1
                } action: { _, atTop in
                    isAtTop = atTop
                }
                .onChange(of: retapCount) { _, _ in
                    guard enabled else { return }
                    if isAtTop {
                        onPopToRoot()
                    } else {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(TabScrollAnchor.top, anchor: .top)
                        }
                        isAtTop = true
                    }
                }
        }
    }
}

extension View {
    func tabRetapScroll(retapCount: Int, enabled: Bool = true, onPopToRoot: @escaping () -> Void = {}) -> some View {
        modifier(TabRetapScrollModifier(retapCount: retapCount, enabled: enabled, onPopToRoot: onPopToRoot))
    }
}
