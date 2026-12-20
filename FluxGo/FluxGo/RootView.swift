import SwiftUI
import UIKit
import Charts

// MARK: - Root with floating liquid-glass Dock

struct RootView: View {
    @EnvironmentObject private var manager: DownloadManager
    @StateObject private var browser = BrowserModel()
    @State private var selectedTab = 0
    /// Browser layer revealed (slides out from behind
    /// the downloads page) vs tucked behind it.
    @State private var browsing = false
    @AppStorage(AppSettings.accentKey) private var accentRaw = AccentPreset.teal.rawValue
    @Environment(\.scenePhase) private var scenePhase

    private var accent: Color {
        (AccentPreset(rawValue: accentRaw) ?? .teal).color
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Manual page switch instead of TabView: a TabView
            // keeps its own (iOS 26 floating) tab-bar container
            // alive even with the tab bar hidden, which showed
            // as a second bar under the Dock. All three pages
            // stay in the hierarchy so their state survives
            // switching, exactly like TabView did.
            ZStack {
                page(0) { homePage }
                page(1) { NavigationStack { SettingsView() } }
            }
            // Keep list content clear of the floating Dock.
            .safeAreaPadding(.bottom, 84)

            VStack(spacing: 8) {
                if manager.downloadingCount > 0 {
                    StatusPill()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                FloatingDock(selectedTab: $selectedTab) {
                    withAnimation(.spring(duration: 0.4)) { browsing = false }
                }
            }
            .padding(.bottom, 6)
            .animation(.spring(duration: 0.35), value: manager.downloadingCount)
        }
        .tint(accent)
        .onAppear {
            browser.onDownloadStarted = {
                withAnimation(.spring(duration: 0.4)) { browsing = false }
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
                        withAnimation(.spring(duration: 0.4)) { browsing = false }
                    }
                }
                .scaleEffect(browsing ? 1 : 0.94)
                .opacity(browsing ? 1 : 0.6)
                .allowsHitTesting(browsing)
                .accessibilityHidden(!browsing)

                NavigationStack { DownloadsView() }
                    .offset(y: browsing ? geo.size.height + 40 : 0)
                    .allowsHitTesting(!browsing)
                    .accessibilityHidden(browsing)
                    .shadow(color: .black.opacity(browsing ? 0 : 0.18), radius: 18, y: -4)
            }
            .animation(.spring(duration: 0.42), value: browsing)
        }
    }

    private func revealBrowser(_ url: URL) {
        selectedTab = 0
        browser.load(url)
        withAnimation(.spring(duration: 0.42)) { browsing = true }
    }

    /// One tab page: always in the hierarchy (state kept),
    /// only the selected one visible and interactive.
    @ViewBuilder
    private func page<Content: View>(_ tag: Int, @ViewBuilder content: () -> Content) -> some View {
        let active = selectedTab == tag
        content()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
    }
}

/// Floating pill Dock in system liquid glass, iOS 26
/// floating-tab-bar style: selected tab gets a tinted
/// capsule behind icon + label.
struct FloatingDock: View {
    @Binding var selectedTab: Int
    /// Tapping 下载 also tucks the browser layer away.
    var onSelectDownloads: () -> Void = {}
    @EnvironmentObject private var manager: DownloadManager

    private struct Item {
        let tag: Int
        let title: String
        let icon: String
    }

    private let items = [
        Item(tag: 0, title: "下载", icon: "arrow.down.circle.fill"),
        Item(tag: 1, title: "设置", icon: "gearshape.fill"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.tag) { item in
                dockButton(item)
            }
        }
        .padding(5)
        .frame(width: 168)
        .background {
            // Deeper tint under the glass so the Dock
            // reads clearly in both appearances.
            Capsule().fill(Color(.systemBackground).opacity(0.45))
        }
        .glassEffect(.regular.tint(Color.accentColor.opacity(0.10)).interactive(), in: Capsule())
        .overlay {
            // Specular top edge: the liquid-glass tell.
            Capsule()
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.06), Color.primary.opacity(0.14)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
    }

    private func dockButton(_ item: Item) -> some View {
        let selected = selectedTab == item.tag
        return Button {
            withAnimation(.spring(duration: 0.3)) { selectedTab = item.tag }
            if item.tag == 0 { onSelectDownloads() }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: item.icon)
                        .font(.system(size: 18, weight: .semibold))
                    if item.tag == 0 && manager.downloadingCount > 0 {
                        Text("\(manager.downloadingCount)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                            .offset(x: 10, y: -6)
                    }
                }
                Text(item.title)
                    .font(.caption2.weight(selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.72))
            .frame(width: 52)
            .padding(.vertical, 6)
            .background {
                if selected {
                    Capsule()
                        .fill(Color.accentColor.opacity(0.92))
                        .overlay {
                            Capsule().stroke(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.65), Color.white.opacity(0.05)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                        }
                        .shadow(color: Color.accentColor.opacity(0.45), radius: 6, y: 2)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
    }
}

/// Slim glass strip above the Dock while downloads run:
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
        .glassEffect(.regular, in: Capsule())
    }
}

// MARK: - Downloads tab (merged with files)

/// One page for everything: active downloads on top,
/// completed files below (storage bar, date grouping,
/// file actions). The kind chips filter both sections.
struct DownloadsView: View {
    @EnvironmentObject private var manager: DownloadManager
    @State private var linkText = ""
    @State private var clipboardCandidate: URL?
    @State private var kindFilter: FileKind?
    @State private var probing = false
    @State private var dismissedClipboard: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                SpeedCard()
                linkInput
                if let candidate = clipboardCandidate {
                    clipboardBanner(candidate)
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
                    CompletedFilesSection(kindFilter: kindFilter)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("FluxGo")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshClipboard() }
        }
        .onAppear { refreshClipboard() }
    }

    // MARK: Pieces

    private var linkInput: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
                TextField("粘贴链接，自动识别", text: $linkText)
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
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            Button {
                submitLink()
            } label: {
                if probing {
                    ProgressView().controlSize(.small)
                } else {
                    Text("前往")
                }
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(probing || linkText.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func clipboardBanner(_ candidate: URL) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard.fill")
                .foregroundStyle(Color.accentColor)
            Text("剪贴板有链接：\(candidate.host ?? candidate.absoluteString)")
                .font(.footnote)
                .lineLimit(1)
            Spacer()
            Button(clipboardActionTitle(candidate)) {
                manager.routeSmart(url: candidate)
                clipboardCandidate = nil
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            Button {
                dismissedClipboard = candidate.absoluteString
                clipboardCandidate = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
    }

    private var kindChips: some View {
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
    }

    private func chip(title: String, kind: FileKind?) -> some View {
        let selected = kindFilter == kind
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { kindFilter = kind }
        } label: {
            Text(title)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(selected ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(Color.accentColor.opacity(0.18), lineWidth: 14)
                    .frame(width: 112, height: 112)
                Circle()
                    .stroke(Color.accentColor.opacity(0.32), lineWidth: 10)
                    .frame(width: 82, height: 82)
                Image(systemName: "arrow.down")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.top, 28)
            Text(manager.tasks.isEmpty ? "暂无下载任务" : "这个类别下暂无任务")
                .font(.headline)
            Text("粘贴链接自动识别：直链直接下载，网页打开浏览器，抖音无水印解析。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 32)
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
        VStack(alignment: .leading, spacing: 8) {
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
        case .douyin, .download: return "下载"
        case .browse, .probe: return "打开"
        }
    }

    private func submitLink() {
        // One smart entry, never an error: a real link
        // routes by kind, a bare domain opens as a
        // webpage, anything else becomes a web search.
        // Only empty input does nothing.
        let text = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let url = LinkParser.extractURL(from: text) else {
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
                clipboardCandidate = nil
            }
            return
        }
        switch SmartRouter.classify(url) {
        case .douyin, .download:
            manager.addSmart(url: url)
            linkText = ""
            clipboardCandidate = nil
        case .browse:
            manager.openInBrowser(url)
            linkText = ""
            clipboardCandidate = nil
        case .probe:
            probing = true
            Task { @MainActor in
                let route = await SmartRouter.probe(url)
                probing = false
                if route == .download {
                    manager.addSmart(url: url)
                } else {
                    manager.openInBrowser(url)
                }
                linkText = ""
                clipboardCandidate = nil
            }
        }
    }

    private func refreshClipboard() {
        guard let url = manager.clipboardURL() else {
            clipboardCandidate = nil
            return
        }
        let already = manager.tasks.contains { $0.urlString == url.absoluteString && $0.state != .failed }
        // A dismissed candidate stays dismissed until the
        // clipboard content changes.
        clipboardCandidate = (already || url.absoluteString == dismissedClipboard) ? nil : url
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

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            KindIcon(kind: kind)
            VStack(alignment: .leading, spacing: 5) {
                Text(task.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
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
                Text("抖音解析中…")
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

    private var metaLine: some View {
        HStack(spacing: 4) {
            Text("\(Format.bytes(task.bytesWritten)) / \(Format.bytes(task.totalBytes))")
            if let host = task.url?.host {
                Text("· \(host)")
                    .lineLimit(1)
            }
            Spacer()
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

struct KindIcon: View {
    let kind: FileKind

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(kind.color.opacity(0.16))
            .frame(width: 38, height: 38)
            .overlay {
                Image(systemName: kind.iconName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(kind.color)
            }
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
