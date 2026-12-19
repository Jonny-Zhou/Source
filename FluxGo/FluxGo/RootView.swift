import SwiftUI
import UIKit
import Charts

// MARK: - Root with floating liquid-glass Dock

struct RootView: View {
    @EnvironmentObject private var manager: DownloadManager
    @StateObject private var browser = BrowserModel()
    @State private var selectedTab = 0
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
                page(0) { NavigationStack { DownloadsView() } }
                page(1) { NavigationStack { BrowserView(model: browser) } }
                page(2) { NavigationStack { SettingsView() } }
            }
            // Keep list content clear of the floating Dock.
            .safeAreaPadding(.bottom, 96)

            VStack(spacing: 8) {
                if manager.downloadingCount > 0 {
                    StatusPill()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                FloatingDock(selectedTab: $selectedTab)
            }
            .padding(.bottom, 6)
            .animation(.spring(duration: 0.35), value: manager.downloadingCount)
        }
        .tint(accent)
        .environment(\.appAccent, accent)
        .onAppear {
            browser.onDownloadStarted = { selectedTab = 0 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fluxGoBrowseURL)) { note in
            if let url = note.object as? URL {
                selectedTab = 1
                browser.load(url)
            }
        }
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
    @EnvironmentObject private var manager: DownloadManager
    @Environment(\.appAccent) private var accent

    private struct Item {
        let tag: Int
        let title: String
        let icon: String
    }

    private let items = [
        Item(tag: 0, title: "下载", icon: "arrow.down.circle.fill"),
        Item(tag: 1, title: "浏览器", icon: "safari.fill"),
        Item(tag: 2, title: "设置", icon: "gearshape.fill"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.tag) { item in
                dockButton(item)
            }
        }
        .padding(6)
        .glassEffect(.regular.interactive(), in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .padding(.horizontal, 18)
    }

    private func dockButton(_ item: Item) -> some View {
        let selected = selectedTab == item.tag
        return Button {
            withAnimation(.spring(duration: 0.3)) { selectedTab = item.tag }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: item.icon)
                        .font(.system(size: 20, weight: .semibold))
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
            .foregroundStyle(selected ? accent : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background {
                if selected {
                    Capsule().fill(accent.opacity(0.16))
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
                .font(.caption)
            Text("·")
                .foregroundStyle(.secondary)
            Text("上限 \(AppSettings.maxConnections) 连接")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: Capsule())
    }
}

// MARK: - Downloads tab (merged with files)

/// One page for everything: active downloads on top,
/// completed files below (storage bar, date grouping,
/// file actions). The kind chips filter both sections.
struct DownloadsView: View {
    @EnvironmentObject private var manager: DownloadManager
    @Environment(\.appAccent) private var accent
    @State private var linkText = ""
    @State private var clipboardCandidate: URL?
    @State private var showInvalid = false
    @State private var kindFilter: FileKind?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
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
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("FluxGo")
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshClipboard() }
        }
        .onAppear { refreshClipboard() }
        .alert("链接无效", isPresented: $showInvalid) {
            Button("好", role: .cancel) {}
        } message: {
            Text("没有找到有效的 http/https 下载链接。")
        }
    }

    // MARK: Pieces

    private var hasLinkText: Bool {
        !linkText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var linkInput: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
                TextField("粘贴下载链接", text: $linkText)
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
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            Button("下载") { submitLink() }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(hasLinkText ? accent : Color(.secondarySystemGroupedBackground), in: Capsule())
                .foregroundStyle(hasLinkText ? Color.white : Color.secondary)
                .disabled(!hasLinkText)
        }
    }

    private func clipboardBanner(_ candidate: URL) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard.fill")
                .foregroundStyle(accent)
            Text("剪贴板有链接：\(candidate.host ?? candidate.absoluteString)")
                .font(.footnote)
                .lineLimit(1)
            Spacer()
            Button("下载") {
                manager.addSmart(url: candidate)
                clipboardCandidate = nil
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            Button {
                clipboardCandidate = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.card))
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
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? accent : Color(.secondarySystemGroupedBackground), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(accent.opacity(0.18), lineWidth: 14)
                    .frame(width: 132, height: 132)
                Circle()
                    .stroke(accent.opacity(0.32), lineWidth: 10)
                    .frame(width: 96, height: 96)
                Image(systemName: "arrow.down")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(accent)
            }
            .padding(.top, 36)
            Text(manager.tasks.isEmpty ? "暂无下载任务" : "这个类别下暂无任务")
                .font(.headline)
            Text("粘贴链接开始下载，完成后文件会出现在这里；也可以去浏览器打开分发站拦截下载。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 40)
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
        if !downloading.isEmpty { result.append(TaskGroup(title: "下载中", dotColor: accent, tasks: downloading)) }
        if !paused.isEmpty { result.append(TaskGroup(title: "已暂停", dotColor: .orange, tasks: paused)) }
        if !failed.isEmpty { result.append(TaskGroup(title: "失败", dotColor: .red, tasks: failed)) }
        return result
    }

    private func groupSection(_ group: TaskGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(group.dotColor).frame(width: 8, height: 8)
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

    private func submitLink() {
        guard let url = LinkParser.extractURL(from: linkText) else {
            showInvalid = true
            return
        }
        manager.addSmart(url: url)
        linkText = ""
        clipboardCandidate = nil
    }

    private func refreshClipboard() {
        guard let url = manager.clipboardURL() else {
            clipboardCandidate = nil
            return
        }
        let already = manager.tasks.contains { $0.urlString == url.absoluteString && $0.state != .failed }
        clipboardCandidate = already ? nil : url
    }
}

// MARK: - Speed card

struct SpeedCard: View {
    @EnvironmentObject private var manager: DownloadManager
    @Environment(\.appAccent) private var accent

    private var isIdle: Bool {
        manager.downloadingCount == 0 && manager.totalSpeed == 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Format.speed(manager.totalSpeed))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(manager.totalSpeed > 0 ? accent : Color.secondary)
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
            // Idle: no chart — the flat zero line left a
            // large empty area under the speed readout.
            if !isIdle {
            Chart {
                ForEach(Array(manager.speedHistory.enumerated()), id: \.offset) { index, value in
                    AreaMark(
                        x: .value("t", index),
                        y: .value("speed", value)
                    )
                    .foregroundStyle(accent.opacity(0.22))
                    .interpolationMethod(.catmullRom)
                    LineMark(
                        x: .value("t", index),
                        y: .value("speed", value)
                    )
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.catmullRom)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 54)
            }
        }
        .padding(14)
        .animation(.easeInOut(duration: 0.2), value: isIdle)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Radius.card))
    }
}

// MARK: - Task card

struct TaskCard: View {
    @EnvironmentObject private var manager: DownloadManager
    @Environment(\.appAccent) private var accent
    let task: DownloadTask

    private var speed: Double { manager.speeds[task.id] ?? 0 }
    private var kind: FileKind { FileKind.of(fileName: task.fileName) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            KindIcon(kind: kind)
            VStack(alignment: .leading, spacing: 5) {
                Text(task.fileName)
                    .font(.subheadline.weight(.semibold))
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
        .padding(13)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Radius.card))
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
            Divider()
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
                    .foregroundStyle(accent)
            case .downloading, .waiting:
                Text("\(Format.speed(speed)) · \(Format.eta(remaining: max(0, task.totalBytes - task.bytesWritten), speed: speed))")
                    .foregroundStyle(accent)
            case .paused:
                Text("已暂停")
                    .foregroundStyle(.orange)
            case .failed:
                Text(task.errorMessage ?? "下载失败")
                    .foregroundStyle(.red)
                    .lineLimit(1)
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
        RoundedRectangle(cornerRadius: Radius.inner)
            .fill(kind.color.opacity(0.16))
            .frame(width: 44, height: 44)
            .overlay {
                Image(systemName: kind.iconName)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(kind.color)
            }
    }
}

/// FluxDown-style segment map: one bar per engine chunk,
/// 1pt gaps, active segments breathe, unfinished tail
/// translucent. Single-stream tasks fall back to a
/// plain capsule bar.
struct SegmentMapView: View {
    @Environment(\.appAccent) private var accent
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
        .frame(height: 5)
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
        case .resolving, .downloading, .waiting: return accent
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
    @Environment(\.appAccent) private var accent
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
                    .stroke(Color.primary.opacity(0.10), lineWidth: 3.5)
                Circle()
                    .trim(from: 0, to: max(0.001, task.fraction))
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: centerIcon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(ringColor)
            }
            .frame(width: 42, height: 42)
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
        case .resolving, .downloading, .waiting: return accent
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
