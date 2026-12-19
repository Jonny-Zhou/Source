import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var manager: DownloadManager
    @StateObject private var browser = BrowserModel()
    @State private var selectedTab = 0
    @State private var linkText = ""
    @State private var clipboardCandidate: URL?
    @State private var showInvalid = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                downloadsTab
            }
            .tabItem { Label("下载", systemImage: "arrow.down.circle") }
            .tag(0)

            NavigationStack {
                BrowserView(model: browser)
            }
            .tabItem { Label("浏览器", systemImage: "safari") }
            .tag(1)

            NavigationStack {
                FilesView()
            }
            .tabItem { Label("文件", systemImage: "folder") }
            .tag(2)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(3)
        }
        .onAppear {
            browser.onDownloadStarted = { selectedTab = 0 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fluxGoBrowseURL)) { note in
            if let url = note.object as? URL {
                selectedTab = 1
                browser.load(url)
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

    private var downloadsTab: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    TextField("粘贴下载链接", text: $linkText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { submitLink() }
                    Button("下载") { submitLink() }
                        .buttonStyle(.borderedProminent)
                        .disabled(linkText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let candidate = clipboardCandidate {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .foregroundStyle(.secondary)
                        Text("剪贴板有链接：\(candidate.host ?? candidate.absoluteString)")
                            .font(.footnote)
                            .lineLimit(1)
                        Spacer()
                        Button("下载") {
                            manager.add(url: candidate)
                            clipboardCandidate = nil
                        }
                        .font(.footnote.weight(.semibold))
                        Button {
                            clipboardCandidate = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section("下载任务") {
                if manager.activeTasks.isEmpty {
                    Text("暂无任务，粘贴链接开始下载。")
                        .foregroundStyle(.secondary)
                        .font(.footnote)
                }
                ForEach(manager.activeTasks) { task in
                    TaskRow(task: task)
                }
            }
        }
        .navigationTitle("FluxGo")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func submitLink() {
        guard let url = LinkParser.extractURL(from: linkText) else {
            showInvalid = true
            return
        }
        manager.add(url: url)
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

struct TaskRow: View {
    @EnvironmentObject private var manager: DownloadManager
    let task: DownloadTask

    private var speed: Double { manager.speeds[task.id] ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: stateIcon)
                    .foregroundStyle(stateColor)
                Text(task.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                controlButtons
            }
            if task.state == .downloading || task.state == .waiting {
                ProgressView(value: task.fraction)
                HStack {
                    Text("\(Format.bytes(task.bytesWritten)) / \(Format.bytes(task.totalBytes))")
                    Spacer()
                    Text(Format.speed(speed))
                    Text(Format.eta(remaining: max(0, task.totalBytes - task.bytesWritten), speed: speed))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else if task.state == .paused {
                ProgressView(value: task.fraction)
                Text("已暂停 · \(Format.bytes(task.bytesWritten)) / \(Format.bytes(task.totalBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if task.state == .failed {
                Text(task.errorMessage ?? "下载失败")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            Text(task.urlString)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                manager.cancelAndDelete(task.id)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var controlButtons: some View {
        switch task.state {
        case .downloading, .waiting:
            Button { manager.pause(task.id) } label: {
                Image(systemName: "pause.circle.fill").font(.title3)
            }
            .buttonStyle(.plain)
        case .paused:
            Button { manager.resume(task.id) } label: {
                Image(systemName: "play.circle.fill").font(.title3)
            }
            .buttonStyle(.plain)
        case .failed:
            Button { manager.retry(task.id) } label: {
                Image(systemName: "arrow.clockwise.circle.fill").font(.title3)
            }
            .buttonStyle(.plain)
        case .completed:
            EmptyView()
        }
    }

    private var stateIcon: String {
        switch task.state {
        case .downloading, .waiting: return "arrow.down.circle"
        case .paused: return "pause.circle"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        }
    }

    private var stateColor: Color {
        switch task.state {
        case .downloading, .waiting: return .accentColor
        case .paused: return .orange
        case .completed: return .green
        case .failed: return .red
        }
    }
}
