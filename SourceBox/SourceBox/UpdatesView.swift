import SwiftUI

/// GitHub update-channel switch on the 更新 page header's left,
/// aligned with the layout button on the right. Green capsule when
/// enabled, gray when disabled, with a small annotation under it.
struct GitHubUpdateToggle: View {
    @EnvironmentObject private var store: SourceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                    store.githubUpdatesEnabled.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.githubUpdatesEnabled ? Color.white : Color.secondary.opacity(0.6))
                        .frame(width: 7, height: 7)
                    Text("GitHub更新")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(store.githubUpdatesEnabled ? Color.white : Color.secondary)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(
                    store.githubUpdatesEnabled ? Color.green : Color.primary.opacity(0.08),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            Text("自动在 GitHub 检查已安装应用的更新")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

struct UpdatesView: View {
    @EnvironmentObject private var store: SourceStore
    @EnvironmentObject private var downloads: DownloadEngine
    /// Dock re-tap counter: scrolls this page to top (no nav stack
    /// to pop on this tab).
    var retapCount: Int = 0
    @AppStorage("sourcebox.layoutMode") private var layoutRaw: String = CatalogLayout.banner.rawValue
    @State private var showUpToDate = false

    private var layout: CatalogLayout { CatalogLayout(rawValue: layoutRaw) ?? .banner }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TabTopAnchor()
                    PageHeader(title: "更新", leading: {
                        GitHubUpdateToggle()
                    }) {
                        LayoutToggleButton()
                    }
                    if store.githubChecking {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在检查 GitHub…")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else if store.githubUpdatesEnabled, !store.githubStatusText.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(.green)
                            Text(store.githubStatusText)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                    }
                    if !store.refreshing.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在检查更新…")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if store.visibleUpdates.isEmpty {
                        EmptyStateView(symbol: "checkmark.circle", title: "已是最新", message: "容器里已安装的软件没有可用更新")
                    } else {
                        BigActionButton(title: "全部更新（\(store.visibleUpdates.count)）") {
                            for entry in store.visibleUpdates {
                                let target = entry.bestEntry
                                if let latest = target.latest {
                                    downloads.enqueue(app: target, version: latest)
                                }
                            }
                        }
                        if layout == .banner {
                            LazyVStack(spacing: 12) {
                                ForEach(store.visibleUpdates) { entry in
                                    updateRow(entry)
                                }
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                ForEach(store.visibleUpdates) { entry in
                                    updateCell(entry)
                                }
                            }
                        }
                    }
                    if !store.upToDate.isEmpty {
                        DisclosureGroup(isExpanded: $showUpToDate) {
                            if layout == .banner {
                                LazyVStack(spacing: 10) {
                                    ForEach(store.upToDate) { entry in
                                        CatalogRow(entry: entry)
                                    }
                                }
                                .padding(.top, 8)
                            } else {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                    ForEach(store.upToDate) { entry in
                                        CatalogGridCell(entry: entry)
                                    }
                                }
                                .padding(.top, 8)
                            }
                        } label: {
                            Text("已是最新（\(store.upToDate.count)）")
                                .font(.headline)
                        }
                        .padding(.top, 6)
                    }
                    if !store.ignoredUpdates.isEmpty {
                        DisclosureGroup {
                            if layout == .banner {
                                LazyVStack(spacing: 10) {
                                    ForEach(store.ignoredUpdates) { entry in
                                        ignoredRow(entry)
                                    }
                                }
                                .padding(.top, 8)
                            } else {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                    ForEach(store.ignoredUpdates) { entry in
                                        ignoredCell(entry)
                                    }
                                }
                                .padding(.top, 8)
                            }
                        } label: {
                            Text("已忽略（\(store.ignoredUpdates.count)）")
                                .font(.headline)
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 78)
            }
            .navigationBarHidden(true)
            .refreshable {
                await store.refreshAll(force: true)
                store.startGitHubCheck(force: true)
            }
            .task {
                store.githubAutoCheckIfNeeded()
            }
            .tabRetapScroll(retapCount: retapCount)
        }
    }

    private func ignoredRow(_ entry: CatalogApp) -> some View {
        let best = entry.bestEntry
        let reason = store.isIgnored(entry)
            ? "已忽略此应用"
            : "已跳过 \(store.skippedVersion(entry) ?? best.latest?.version ?? "")"
        return HStack(spacing: 12) {
            AppIconView(iconURL: best.app.iconURL, name: best.app.name, tint: best.app.tintColor ?? best.sourceTint, size: 44, cornerRadius: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.app.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(reason)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("恢复") {
                store.unignoreApp(entry)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color(red: 0.0, green: 0.45, blue: 0.95))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(red: 0.88, green: 0.93, blue: 1.0), in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(10)
        .appCardStyle(cornerRadius: 18)
    }

    /// Grid-mode twin of ignoredRow: same content and 恢复 action,
    /// laid out for the two-column grid so 已忽略 follows the
    /// display-mode setting like every other section.
    private func ignoredCell(_ entry: CatalogApp) -> some View {
        let best = entry.bestEntry
        let reason = store.isIgnored(entry)
            ? "已忽略此应用"
            : "已跳过 \(store.skippedVersion(entry) ?? best.latest?.version ?? "")"
        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 5) {
                AppIconView(iconURL: best.app.iconURL, name: best.app.name, tint: best.app.tintColor ?? best.sourceTint, size: 56, cornerRadius: 13)
                StatusRingView(state: store.installState(for: entry, downloads: downloads))
                    .frame(width: 56)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.app.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 19, alignment: .leading)
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 14, alignment: .leading)
                    .padding(.top, 2)
                Spacer(minLength: 6)
                Button("恢复") {
                    store.unignoreApp(entry)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.0, green: 0.45, blue: 0.95))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color(red: 0.88, green: 0.93, blue: 1.0), in: Capsule())
                .buttonStyle(.plain)
                .frame(height: 30, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
        .appCardStyle(cornerRadius: 18)
    }

    private func ignoreMenu(_ entry: CatalogApp) -> some View {
        Menu {
            Button {
                store.skipVersion(entry)
            } label: {
                Label("跳过此版本", systemImage: "forward.end")
            }
            Button(role: .destructive) {
                store.ignoreApp(entry)
            } label: {
                Label("忽略此应用", systemImage: "bell.slash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }

    private func updateRow(_ entry: CatalogApp) -> some View {
        let installed = store.installedApp(for: entry)
        let best = entry.bestEntry
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                AppIconView(iconURL: best.app.iconURL, name: best.app.name, tint: best.app.tintColor ?? best.sourceTint, size: 54, cornerRadius: 13)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.app.name)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    Text("\(installed?.version ?? "?") → \(best.latest?.version ?? "?") · \(Format.bytes(best.latest?.size))")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        SourceChip(text: best.sourceName, tint: best.sourceTint)
                        if store.isGitHubEntry(entry) {
                            Text("GitHub")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color(red: 0.14, green: 0.16, blue: 0.18), in: Capsule())
                        }
                    }
                }
                Spacer()
                EntryActionButton(entry: entry)
                ignoreMenu(entry)
            }
            if let message = store.installState(for: entry, downloads: downloads).failureMessage {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            if let notes = best.latest?.localizedDescription, !notes.isEmpty {
                Text(notes)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .appCardStyle()
    }

    private func updateCell(_ entry: CatalogApp) -> some View {
        let installed = store.installedApp(for: entry)
        let best = entry.bestEntry
        // Same compact aligned layout as CatalogGridCell: ring
        // centered under the icon, right column on one left edge,
        // button pinned to a shared baseline. The ignore menu
        // rides the name row's trailing edge.
        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 5) {
                AppIconView(iconURL: best.app.iconURL, name: best.app.name, tint: best.app.tintColor ?? best.sourceTint, size: 56, cornerRadius: 13)
                StatusRingView(state: store.installState(for: entry, downloads: downloads))
                    .frame(width: 56)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(entry.app.name)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    ignoreMenu(entry)
                }
                .frame(maxWidth: .infinity, minHeight: 19, alignment: .leading)
                Text("\(installed?.version ?? "?") → \(best.latest?.version ?? "?") · \(Format.bytes(best.latest?.size))\(store.isGitHubEntry(entry) ? " · GitHub" : "")")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 14, alignment: .leading)
                    .padding(.top, 2)
                if let message = store.installState(for: entry, downloads: downloads).failureMessage {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 2)
                }
                Spacer(minLength: 6)
                EntryActionButton(entry: entry, compact: true)
                    .frame(height: 30, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
        .appCardStyle()
    }
}
