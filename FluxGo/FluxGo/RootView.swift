import SwiftUI
import UIKit
import Charts
import ImageIO

// MARK: - Root: single page, no Dock

/// Single-page root: the home page (downloads with the
/// browser layer hidden behind it) is the only page.
/// Settings opens from the capsule at the top-right of
/// the home page, presented as a sheet.
struct RootView: View {
    @EnvironmentObject private var manager: DownloadManager
    @StateObject private var browser = BrowserModel()
    /// Browser layer revealed (slides out from behind
    /// the downloads page) vs tucked behind it.
    @State private var browsing = false
    @State private var showSettings = false
    @AppStorage(AppSettings.accentKey) private var accentRaw = AccentPreset.teal.rawValue
    @Environment(\.scenePhase) private var scenePhase

    private var accent: Color {
        (AccentPreset(rawValue: accentRaw) ?? .teal).color
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            homePage
                // Keep list content clear of the floating
                // status pill while downloads run.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: manager.downloadingCount > 0 ? 56 : 0)
                }

            if manager.downloadingCount > 0 {
                StatusPill()
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: manager.downloadingCount)
        .tint(accent)
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
        }
        .onAppear {
            browser.onDownloadStarted = {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { browsing = false }
            }
            manager.onOpenInBrowser = { url in
                revealBrowser(url)
            }
            if let pending = manager.pendingBrowserURL {
                manager.pendingBrowserURL = nil
                revealBrowser(pending)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fluxGoBrowseURL)) { note in
            if let url = note.object as? URL {
                revealBrowser(url)
            }
        }
    }

    /// Downloads page in front; the browser sits behind
    /// it and is revealed by sliding the downloads page
    /// down. Returning tucks the browser back behind.
    private var homePage: some View {
        GeometryReader { geo in
            ZStack {
                NavigationStack {
                    BrowserView(model: browser) {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { browsing = false }
                    }
                }
                .scaleEffect(browsing ? 1 : 0.94)
                .opacity(browsing ? 1 : 0.6)
                .allowsHitTesting(browsing)
                .accessibilityHidden(!browsing)

                NavigationStack {
                    DownloadsView(onOpenSettings: { showSettings = true })
                }
                    .offset(y: browsing ? geo.size.height + 40 : 0)
                    .allowsHitTesting(!browsing)
                    .accessibilityHidden(browsing)
                    .shadow(color: .black.opacity(browsing ? 0 : 0.18), radius: 18, y: -4)
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.9), value: browsing)
        }
    }

    private func revealBrowser(_ url: URL) {
        browser.load(url)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { browsing = true }
    }
}

/// Settings presented as a sheet from the home page's
/// top-right capsule.
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsView()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
        }
        .presentationDragIndicator(.visible)
    }
}

/// Slim glass strip floating at the bottom while downloads run:
/// total speed · active count · connection ceiling.
struct StatusPill: View {
    @EnvironmentObject private var manager: DownloadManager

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down")
                .font(.caption2.weight(.bold))
            Text(Format.speed(manager.totalSpeed))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            Text("·")
                .foregroundStyle(.secondary)
            Text("\(manager.downloadingCount) 个任务")
                .font(.caption2)
            Text("·")
                .foregroundStyle(.secondary)
            Text("上限 \(AppSettings.maxConnections) 连接")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .fluxGlassCapsule()
    }
}

// MARK: - Downloads tab (merged with files)

/// One page for everything: active downloads on top,
/// completed files below (storage bar, date grouping,
/// file actions). The kind chips filter both sections.
struct DownloadsView: View {
    /// Opens Settings (top-right capsule on the home page).
    var onOpenSettings: () -> Void = {}
    @EnvironmentObject private var manager: DownloadManager
    @State private var linkText = ""
    @State private var clipboardCandidates: [URL] = []
    @State private var kindFilter: FileKind?
    @State private var probing = false
    @State private var dismissedClipboard: String?
    /// Completed-files layout (list/grid), persisted so
    /// the page reopens the way it was left.
    @AppStorage("fluxgo.fileDisplayMode") private var fileDisplayModeRaw = FileDisplayMode.list.rawValue
    /// Edit mode for completed files: selection circles
    /// plus a bottom share/delete bar.
    @State private var fileEditing = false
    @State private var fileSelection: Set<UUID> = []
    @State private var multiShareItem: MultiShareItem?
    @Environment(\.scenePhase) private var scenePhase

    private var fileDisplayMode: FileDisplayMode {
        FileDisplayMode(rawValue: fileDisplayModeRaw) ?? .list
    }

    var body: some View {
        ScrollView {
            // Lazy: rows build as they scroll into
            // view instead of all upfront (long
            // completed lists hitched the scroll).
            LazyVStack(spacing: 12) {
                heroCard
                if !clipboardCandidates.isEmpty {
                    clipboardBanner(clipboardCandidates)
                }
                if !manager.tasks.isEmpty {
                    kindChips
                }
                if manager.tasks.isEmpty {
                    emptyState
                } else if filteredActive.isEmpty && filteredCompleted.isEmpty {
                    emptyState
                } else {
                    ForEach(activeGroups, id: \.title) { group in
                        groupSection(group)
                    }
                    CompletedFilesSection(
                        kindFilter: kindFilter,
                        displayMode: fileDisplayMode,
                        isEditing: fileEditing,
                        selection: $fileSelection
                    )
                    // Extra air above the section header:
                    // its 一键清理 capsule must not sit
                    // within mis-tap range of the 编辑
                    // button in the filter row above.
                    .padding(.top, 14)
                    SpeedCard()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom) {
            if fileEditing {
                editActionBar
            }
        }
        .sheet(item: $manager.pendingResolution) { pending in
            ResolutionPicker(pending: pending)
        }
        .sheet(item: $multiShareItem) { item in
            MultiActivityView(urls: item.urls)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("FluxGo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // iOS 26 wraps toolbar items in its own shared
            // glass capsule; the settings button already
            // carries glassEffect, so the shared background
            // must hide or the button shows two capsules
            // (Jonny 2026-12-21, 1.4.27). One layer only:
            // the button's own liquid glass.
            if #available(iOS 26, *) {
                ToolbarItem(placement: .topBarTrailing) {
                    settingsCapsule
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    settingsCapsule
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshClipboard() }
        }
        .onAppear { refreshClipboard() }
    }

    /// Settings entry: capsule at the top-right of the
    /// home page (replaces the old bottom Dock).
    private var settingsCapsule: some View {
        Button {
            onOpenSettings()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text("设置")
                    .font(.footnote.weight(.semibold))
            }
            // System liquid glass only: no tint fill,
            // no drawn outer ring (Jonny 2026-12-21).
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .fluxPlainGlassCapsule()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("设置")
    }

    // MARK: Pieces

    /// Hero input card: brand row, supported-platform
    /// icons, link field and the paste-and-go button.
    /// Same smart routing underneath — presentation only.
    /// No format chips: listing a few formats read as
    /// "only these download" (Jonny 2026-12-21).
    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.accentColor)
                    .frame(width: 52, height: 52)
                    .overlay {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text("下载·解析")
                        .font(.title3.weight(.bold))
                    Text("粘贴直链、网页或平台链接可自动识别并下载。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            platformSupport
            HStack(spacing: 6) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
                TextField("输入网址或粘贴链接，自动识别", text: $linkText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { submitLink() }
                if !linkText.isEmpty {
                    Button {
                        linkText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 10) {
                Button {
                    pasteAndGo()
                } label: {
                    if probing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("粘贴并前往")
                    }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 12))
                Text("直链下载 · 网页开浏览器 · 平台解析去水印")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    /// Platforms with local link parsing, shown on the
    /// home card so users know what can be pasted.
    /// Icons only — the big platforms read fine without
    /// names (Jonny 2026-12-21); YouTube's experimental
    /// note sits at the header's trailing edge. Keep in
    /// sync with MediaResolver / DouyinResolver.
    private var platformSupport: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("支持解析")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("YouTube 为实验性")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            // Two even rows of six, spread across the
            // card width; 32pt icons (preview was 40pt,
            // Jonny asked one size down).
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6),
                spacing: 10
            ) {
                ForEach(Self.supportedPlatforms, id: \.name) { platform in
                    Image(platform.asset)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel(platform.name)
                }
            }
        }
    }

    private struct SupportedPlatform {
        let name: String
        let asset: String
    }

    private static let supportedPlatforms: [SupportedPlatform] = [
        .init(name: "抖音", asset: "PlatformDouyin"),
        .init(name: "TikTok", asset: "PlatformTikTok"),
        .init(name: "快手", asset: "PlatformKuaishou"),
        .init(name: "小红书", asset: "PlatformXiaohongshu"),
        .init(name: "B站", asset: "PlatformBilibili"),
        .init(name: "微博", asset: "PlatformWeibo"),
        .init(name: "X", asset: "PlatformX"),
        .init(name: "Instagram", asset: "PlatformInstagram"),
        .init(name: "西瓜", asset: "PlatformXigua"),
        .init(name: "微视", asset: "PlatformWeishi"),
        .init(name: "视频号", asset: "PlatformWechatChannels"),
        .init(name: "YouTube", asset: "PlatformYouTube"),
    ]

    private func pasteAndGo() {
        if linkText.trimmingCharacters(in: .whitespaces).isEmpty,
           let pasted = UIPasteboard.general.string {
            linkText = pasted
        }
        submitLink()
    }

    private func clipboardBanner(_ candidates: [URL]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: FluxSymbol.name("doc.on.clipboard.fill", fallback: "doc.on.doc"))
                .foregroundStyle(Color.accentColor)
            Text(candidates.count > 1
                 ? "剪贴板有 \(candidates.count) 条链接"
                 : "剪贴板有链接：\(candidates[0].host ?? candidates[0].absoluteString)")
                .font(.footnote)
                .lineLimit(1)
            Spacer()
            Button(candidates.count > 1 ? "全部处理" : clipboardActionTitle(candidates[0])) {
                manager.routeURLs(candidates)
                clipboardCandidates = []
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            Button {
                dismissedClipboard = candidates.map(\.absoluteString).joined(separator: "\n")
                clipboardCandidates = []
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
    }

    /// Filter row: kind chips on the left, then the
    /// list/grid display toggle and the edit-mode
    /// button for completed files (Jonny 2026-12-21).
    private var kindChips: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(title: "全部", kind: nil)
                    ForEach(FileKind.allCases) { kind in
                        if manager.tasks.contains(where: { FileKind.of(fileName: $0.fileName) == kind }) {
                            chip(title: kind.label, kind: kind)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            displayModeToggle
            if !manager.completedTasks.isEmpty {
                editFilesButton
            }
        }
    }

    private var displayModeToggle: some View {
        HStack(spacing: 2) {
            modeSegment(.list, icon: "list.bullet", label: "列表显示")
            modeSegment(.grid, icon: "square.grid.2x2.fill", label: "网格显示")
        }
        .padding(3)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
    }

    private func modeSegment(_ mode: FileDisplayMode, icon: String, label: String) -> some View {
        let selected = fileDisplayMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { fileDisplayModeRaw = mode.rawValue }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .frame(width: 34, height: 26)
                .background(selected ? Color.accentColor : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var editFilesButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                fileEditing.toggle()
                if !fileEditing { fileSelection = [] }
            }
        } label: {
            Text(fileEditing ? "完成" : "编辑")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(fileEditing ? Color.accentColor : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fileEditing ? "完成编辑" : "编辑已完成文件")
    }

    // MARK: Edit-mode action bar

    private var selectedCompletedTasks: [DownloadTask] {
        manager.completedTasks.filter { fileSelection.contains($0.id) }
    }

    /// Floating bar while editing completed files:
    /// selection count/size plus batch share/delete.
    /// Delete acts directly (selecting files first is
    /// the deliberate step, same rule as swipe delete).
    private var editActionBar: some View {
        let selected = selectedCompletedTasks
        let total = selected.reduce(Int64(0)) { $0 + max(0, $1.totalBytes) }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("已选 \(selected.count) 个")
                    .font(.footnote.weight(.semibold))
                Text(Format.bytes(total))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                multiShareItem = MultiShareItem(urls: selected.map { manager.fileURL(for: $0) })
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                    Text("分享")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)
            .opacity(selected.isEmpty ? 0.4 : 1)
            Button {
                for task in selected {
                    manager.deleteCompleted(task.id)
                }
                fileSelection = []
                if manager.completedTasks.isEmpty {
                    fileEditing = false
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                    Text("删除")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color.red, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)
            .opacity(selected.isEmpty ? 0.4 : 1)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    private func chip(title: String, kind: FileKind?) -> some View {
        let selected = kindFilter == kind
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { kindFilter = kind }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: kind?.iconName ?? "square.grid.2x2")
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.footnote.weight(selected ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: Capsule())
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.accentColor)
                .padding(.bottom, 2)
            Text(manager.tasks.isEmpty ? "这里还没有任务" : "这个类别下暂无任务")
                .font(.headline)
            Text("复制任意链接，点上方「粘贴并前往」\n直链直接下载，网页打开浏览器，平台链接自动解析")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    // MARK: Grouping

    private struct TaskGroup {
        let title: String
        let dotColor: Color
        let tasks: [DownloadTask]
    }

    private var filteredTasks: [DownloadTask] {
        guard let kindFilter else { return manager.tasks }
        return manager.tasks.filter { FileKind.of(fileName: $0.fileName) == kindFilter }
    }

    /// Non-completed tasks (rendered as task cards above
    /// the completed-files section).
    private var filteredActive: [DownloadTask] {
        filteredTasks.filter { $0.state != .completed }
    }

    private var filteredCompleted: [DownloadTask] {
        filteredTasks.filter { $0.state == .completed }
    }

    private var activeGroups: [TaskGroup] {
        let downloading = filteredActive.filter { $0.state == .downloading || $0.state == .waiting || $0.state == .resolving }
        let paused = filteredActive.filter { $0.state == .paused }
        let failed = filteredActive.filter { $0.state == .failed }
        var result: [TaskGroup] = []
        if !downloading.isEmpty { result.append(TaskGroup(title: "下载中", dotColor: .accentColor, tasks: downloading)) }
        if !paused.isEmpty { result.append(TaskGroup(title: "已暂停", dotColor: .orange, tasks: paused)) }
        if !failed.isEmpty { result.append(TaskGroup(title: "失败", dotColor: .red, tasks: failed)) }
        return result
    }

    private func groupSection(_ group: TaskGroup) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(group.dotColor).frame(width: 7, height: 7)
                Text(group.title)
                    .font(.subheadline.weight(.semibold))
                Text("\(group.tasks.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                Spacer()
            }
            ForEach(group.tasks) { task in
                TaskCard(task: task)
            }
        }
    }

    private func clipboardActionTitle(_ url: URL) -> String {
        switch SmartRouter.classify(url) {
        case .douyin, .media: return "解析下载"
        case .download: return "下载"
        case .browse, .probe: return "打开"
        }
    }

    private func submitLink() {
        // One smart entry, never an error: links route
        // by kind (every link in the text, queued in
        // order — batch paste downloads them all, not
        // just the first), a bare domain opens as a
        // webpage, anything else becomes a web search.
        // Only empty input does nothing.
        let text = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let urls = LinkParser.extractURLs(from: text)
        if !urls.isEmpty {
            manager.routeURLs(urls)
            linkText = ""
            clipboardCandidates = []
            return
        }
        let target: URL?
        if !text.contains(" "), text.contains(".") {
            target = URL(string: "https://" + text)
        } else {
            let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
            target = URL(string: "https://www.baidu.com/s?wd=" + query)
        }
        if let target {
            manager.openInBrowser(target)
            linkText = ""
            clipboardCandidates = []
        }
    }

    private func refreshClipboard() {
        let urls = manager.clipboardURLs().filter { url in
            !manager.tasks.contains { $0.urlString == url.absoluteString && $0.state != .failed }
        }
        // A dismissed candidate set stays dismissed
        // until the clipboard content changes.
        let key = urls.map(\.absoluteString).joined(separator: "\n")
        clipboardCandidates = (urls.isEmpty || key == dismissedClipboard) ? [] : urls
    }
}

// MARK: - Speed card

struct SpeedCard: View {
    @EnvironmentObject private var manager: DownloadManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Format.speed(manager.totalSpeed))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(manager.totalSpeed > 0 ? Color.accentColor : Color.secondary)
                Text(manager.downloadingCount > 0 ? "\(manager.downloadingCount) 个任务下载中" : "当前无下载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if manager.peakSpeed > 0 {
                    Text("峰值 \(Format.speed(manager.peakSpeed))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Chart {
                ForEach(Array(manager.speedHistory.enumerated()), id: \.offset) { index, value in
                    AreaMark(
                        x: .value("t", index),
                        y: .value("speed", value)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.22))
                    .interpolationMethod(.catmullRom)
                    LineMark(
                        x: .value("t", index),
                        y: .value("speed", value)
                    )
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.catmullRom)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: manager.downloadingCount > 0 ? 44 : 24)
            .animation(.easeInOut(duration: 0.25), value: manager.downloadingCount)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Task card

struct TaskCard: View {
    @EnvironmentObject private var manager: DownloadManager
    let task: DownloadTask

    private var speed: Double { manager.speeds[task.id] ?? 0 }
    private var kind: FileKind { FileKind.of(fileName: task.fileName) }
    private var formatTag: String {
        let ext = (task.fileName as NSString).pathExtension.uppercased()
        return ext.isEmpty ? kind.label : ext
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            FileFormatBadge(fileName: task.fileName)
            VStack(alignment: .leading, spacing: 5) {
                Text(task.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .truncationMode(.tail)
                HStack(spacing: 6) {
                    Text(formatTag)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(kind.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(kind.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                    Text("\(Format.bytes(task.bytesWritten)) / \(Format.bytes(task.totalBytes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                statusLine
                SegmentMapView(
                    segments: manager.segments[task.id] ?? [],
                    fraction: task.fraction,
                    state: task.state
                )
                metaLine
            }
            ProgressRingButton(task: task)
        }
        .padding(11)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            switch task.state {
            case .resolving:
                EmptyView()
            case .downloading, .waiting:
                Button { manager.pause(task.id) } label: { MenuRowLabel(title: "暂停", systemImage: "pause") }
            case .paused:
                Button { manager.resume(task.id) } label: { MenuRowLabel(title: "继续", systemImage: "play") }
            case .failed:
                Button { manager.retry(task.id) } label: { MenuRowLabel(title: "重试", systemImage: "arrow.clockwise") }
            case .completed:
                EmptyView()
            }
            Button(role: .destructive) {
                if task.state == .completed {
                    manager.deleteCompleted(task.id)
                } else {
                    manager.cancelAndDelete(task.id)
                }
            } label: {
                MenuRowLabel(title: "删除", systemImage: "trash", destructive: true)
            }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: 6) {
            switch task.state {
            case .resolving:
                ProgressView().controlSize(.mini)
                Text("解析中…")
                    .foregroundStyle(Color.accentColor)
            case .downloading, .waiting:
                Text("\(Format.speed(speed)) · \(Format.eta(remaining: max(0, task.totalBytes - task.bytesWritten), speed: speed))")
                    .foregroundStyle(Color.accentColor)
            case .paused:
                Text("已暂停")
                    .foregroundStyle(.orange)
            case .failed:
                Text(task.errorMessage ?? "下载失败")
                    .foregroundStyle(.red)
                    .lineLimit(2)
            case .completed:
                Text("已完成")
                    .foregroundStyle(.green)
            }
            Spacer()
            Text("\(Int(task.fraction * 100))%")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.medium))
    }

    /// Explicit task controls on the card: pause /
    /// resume / retry / delete as labeled capsules
    /// (the ring's small center icon alone read as
    /// decoration). Delete acts directly — the
    /// deliberate tap on a labeled button is the
    /// guard, no confirmation dialog (1.4.10 rule).
    @ViewBuilder
    private var taskControls: some View {
        HStack(spacing: 6) {
            switch task.state {
            case .downloading, .waiting:
                controlCapsule("暂停", icon: "pause.fill", color: .accentColor) {
                    manager.pause(task.id)
                }
                controlCapsule("删除", icon: "trash", color: .red) {
                    manager.cancelAndDelete(task.id)
                }
            case .resolving:
                controlCapsule("删除", icon: "trash", color: .red) {
                    manager.cancelAndDelete(task.id)
                }
            case .paused:
                controlCapsule("继续", icon: "play.fill", color: .accentColor) {
                    manager.resume(task.id)
                }
                controlCapsule("删除", icon: "trash", color: .red) {
                    manager.cancelAndDelete(task.id)
                }
            case .failed:
                controlCapsule("重试", icon: "arrow.clockwise", color: .red) {
                    manager.retry(task.id)
                }
                controlCapsule("删除", icon: "trash", color: .red) {
                    manager.cancelAndDelete(task.id)
                }
            case .completed:
                EmptyView()
            }
        }
    }

    private func controlCapsule(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(color, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(task.fileName)")
    }

    private var metaLine: some View {
        HStack(spacing: 4) {
            if let host = task.url?.host {
                Text(host)
                    .lineLimit(1)
            }
            Spacer()
            taskControls
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// File thumbnail: the format extension on its own
/// color (IPA teal, APK green, MP4 purple, …). Names
/// without a usable extension keep the kind glyph.
struct FileFormatBadge: View {
    let fileName: String
    var size: CGFloat = 38
    /// Content-read format (APK/IPA/XAPK) overriding
    /// the name's suffix when the two disagree.
    var overrideText: String?
    var overrideColor: Color?

    var body: some View {
        let color = overrideColor ?? FileFormatStyle.color(fileName: fileName)
        RoundedRectangle(cornerRadius: size * 0.26)
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                if let text = overrideText ?? FileFormatStyle.badgeText(fileName: fileName) {
                    Text(text)
                        .font(.system(size: size * (text.count <= 3 ? 0.30 : 0.24), weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 2)
                } else {
                    Image(systemName: FileKind.of(fileName: fileName).iconName)
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }
}

/// FluxDown-style segment map: one bar per engine chunk,
/// 1pt gaps, active segments breathe, unfinished tail
/// translucent. Single-stream tasks fall back to a
/// plain capsule bar.
struct SegmentMapView: View {
    let segments: [DownloadSegment]
    let fraction: Double
    let state: DownloadState

    var body: some View {
        Group {
            if segments.count > 1 {
                TimelineView(.animation(minimumInterval: 0.12)) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate
                    HStack(spacing: 1) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                            segmentBar(segment, phase: phase)
                        }
                    }
                }
            } else {
                capsuleBar
            }
        }
        .frame(height: 4)
    }

    private func segmentBar(_ segment: DownloadSegment, phase: TimeInterval) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(barColor)
                    .frame(width: max(0, geo.size.width * segment.fraction))
                    .opacity(segment.isActive ? breathingOpacity(phase) : 1)
            }
        }
    }

    private var capsuleBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(barColor)
                    .frame(width: max(0, geo.size.width * fraction))
            }
        }
    }

    private func breathingOpacity(_ phase: TimeInterval) -> Double {
        // 2.4s breathing cycle, 0.55...1.0 (FluxDown params).
        0.775 + 0.225 * sin(phase * 2 * .pi / 2.4)
    }

    private var barColor: Color {
        switch state {
        case .resolving, .downloading, .waiting: return .accentColor
        case .paused: return .orange
        case .failed: return .red
        case .completed: return .green
        }
    }
}

/// Circular progress ring whose center is the task
/// control (pause / resume / retry / done).
struct ProgressRingButton: View {
    @EnvironmentObject private var manager: DownloadManager
    let task: DownloadTask

    var body: some View {
        Button {
            switch task.state {
            case .resolving: break
            case .downloading, .waiting: manager.pause(task.id)
            case .paused: manager.resume(task.id)
            case .failed: manager.retry(task.id)
            case .completed: break
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.10), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.001, task.fraction))
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: centerIcon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ringColor)
            }
            .frame(width: 36, height: 36)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
    }

    private var centerIcon: String {
        switch task.state {
        case .resolving: return "hourglass"
        case .downloading, .waiting: return "pause.fill"
        case .paused: return "play.fill"
        case .failed: return "arrow.clockwise"
        case .completed: return "checkmark"
        }
    }

    private var ringColor: Color {
        switch task.state {
        case .resolving, .downloading, .waiting: return .accentColor
        case .paused: return .orange
        case .failed: return .red
        case .completed: return .green
        }
    }

    private var accessibilityText: String {
        switch task.state {
        case .resolving: return "解析中 \(task.fileName)"
        case .downloading, .waiting: return "暂停 \(task.fileName)"
        case .paused: return "继续 \(task.fileName)"
        case .failed: return "重试 \(task.fileName)"
        case .completed: return "已完成 \(task.fileName)"
        }
    }
}

// MARK: - Resolution quality picker

/// Shown after a platform link resolves to several
/// downloadable streams: pick a quality/format, the
/// first (highest) option is preselected. Multi-item
/// resolves (X post + reply media, albums) show the
/// checkbox selection page instead.
struct ResolutionPicker: View {
    @EnvironmentObject private var manager: DownloadManager
    @Environment(\.dismiss) private var dismiss
    let pending: DownloadManager.PendingResolution

    var body: some View {
        if pending.media.multiItem || pending.media.isAlbum {
            MediaSelectionView(pending: pending)
        } else {
            qualityPicker
        }
    }

    private var qualityPicker: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pending.media.title)
                            .font(.headline)
                            .lineLimit(2)
                        if !pending.media.author.isEmpty {
                            Text("\(pending.media.platform.label) · \(pending.media.author)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(pending.media.platform.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section("选择画质 / 格式") {
                    ForEach(Array(pending.media.options.enumerated()), id: \.element.id) { index, option in
                        Button {
                            manager.applyMedia(pending.media, option: option, to: pending.id)
                            manager.pendingResolution = nil
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: option.kind == .image ? "photo" : option.kind == .gif ? "livephoto" : "film")
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 24)
                                Text(option.label)
                                    .foregroundStyle(Color.primary)
                                if index == 0 {
                                    Text("推荐")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                                if let size = option.sizeHint, size > 0 {
                                    Text(Format.bytes(size))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Image(systemName: "arrow.down.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
            .navigationTitle("解析完成")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        manager.cancelPendingResolution()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Multi-item selection page

/// Shown when a resolve returns several distinct
/// media items (X post + reply GIFs/videos/photos,
/// albums): every item is listed with a preview and
/// a checkbox, and only the checked ones download.
/// The focal post's media (and album images) start
/// checked; reply/quoted media start unchecked so
/// nothing unwanted is fetched by default.
struct MediaSelectionView: View {
    @EnvironmentObject private var manager: DownloadManager
    @Environment(\.dismiss) private var dismiss
    let pending: DownloadManager.PendingResolution
    @State private var selected: Set<UUID> = []

    private var chosen: [MediaOption] {
        pending.media.options.filter { selected.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pending.media.title)
                            .font(.headline)
                            .lineLimit(2)
                        Text(pending.media.author.isEmpty
                             ? pending.media.platform.label
                             : "\(pending.media.platform.label) · \(pending.media.author)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(pending.media.options) { option in
                        Button {
                            if selected.contains(option.id) {
                                selected.remove(option.id)
                            } else {
                                selected.insert(option.id)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                thumbnail(option)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option.label)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Color.primary)
                                    HStack(spacing: 6) {
                                        Text(kindLabel(option.kind))
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        if let size = option.sizeHint, size > 0 {
                                            Text(Format.bytes(size))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Spacer()
                                Image(systemName: selected.contains(option.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(selected.contains(option.id) ? Color.accentColor : Color.secondary.opacity(0.5))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text("选择要下载的媒体")
                        Spacer()
                        Button(selected.count == pending.media.options.count ? "全不选" : "全选") {
                            if selected.count == pending.media.options.count {
                                selected = []
                            } else {
                                selected = Set(pending.media.options.map(\.id))
                            }
                        }
                        .font(.caption)
                        .textCase(nil)
                    }
                }
            }
            .navigationTitle("解析完成")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        manager.cancelPendingResolution()
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    manager.applySelection(pending.media, chosen: chosen, to: pending.id)
                    manager.pendingResolution = nil
                    dismiss()
                } label: {
                    Text(chosen.isEmpty ? "下载所选" : "下载所选（\(chosen.count)）")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(chosen.isEmpty)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            // Author batches default to everything
            // selected (batch download is the point);
            // single-post picks keep main-post defaults.
            if pending.media.authorBatch {
                selected = Set(pending.media.options.map(\.id))
            } else {
                selected = Set(pending.media.options
                    .filter { $0.source.isEmpty || $0.source == "主帖" }
                    .map(\.id))
            }
        }
    }

    private func kindLabel(_ kind: MediaOption.Kind) -> String {
        switch kind {
        case .gif: return "动图 GIF"
        case .video: return "视频"
        case .image: return "图片"
        case .audio: return "音频"
        }
    }

    @ViewBuilder
    private func thumbnail(_ option: MediaOption) -> some View {
        let url = option.previewURL ?? (option.kind == .image ? option.url : nil)
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.secondary.opacity(0.12))
            if let url {
                CachedThumbnail(url: url, placeholderSymbol: option.kind == .gif ? "livephoto" : option.kind == .image ? "photo" : "film")
            } else {
                Image(systemName: option.kind == .gif ? "livephoto" : option.kind == .image ? "photo" : "film")
                    .foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// Picker thumbnails: downsampled off the main
/// thread and cached, instead of AsyncImage
/// decoding full-size originals during scroll.
struct CachedThumbnail: View {
    let url: URL
    let placeholderSymbol: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: placeholderSymbol)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .task(id: url) {
            image = await ThumbnailStore.shared.thumbnail(for: url, maxPixel: 168)
        }
    }
}

actor ThumbnailStore {
    static let shared = ThumbnailStore()
    private let cache = NSCache<NSString, UIImage>()

    func thumbnail(for url: URL, maxPixel: Int) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let (data, _) = try? await MediaHTTP.session.data(from: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: key)
        return image
    }
}
